import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../core/offline/offline_mode.dart';
import 'local_media_ai_service.dart';
import 'shared_knowledge_store.dart';

enum SharedInputKind {
  websiteUrl,
  localFilePath,
  inlineText,
}

class SharedKnowledgeRequest {
  const SharedKnowledgeRequest({
    required this.kind,
    required this.payload,
    this.uri,
    this.file,
  });

  final SharedInputKind kind;
  final String payload;
  final Uri? uri;
  final File? file;
}

class SharedKnowledgeIngestionResult {
  const SharedKnowledgeIngestionResult({
    required this.entry,
    required this.userMessage,
  });

  final SharedKnowledgeEntry entry;
  final String userMessage;
}

class SharedKnowledgeIngestionService {
  static const _maxSourceChars = 12000;
  static const _maxSummaryChars = 640;
  final LocalMediaAiService _localMediaAi = LocalMediaAiService();

  static SharedKnowledgeRequest? parseRequest(String prompt) {
    final trimmed = prompt.trim();
    if (trimmed.isEmpty) {
      return null;
    }

    final lower = trimmed.toLowerCase();
    final prefixes = <String>[
      'share ',
      'ingest ',
      'learn from ',
      'remember this: ',
      'remember: ',
    ];
    String payload = trimmed;
    for (final prefix in prefixes) {
      if (lower.startsWith(prefix)) {
        payload = trimmed.substring(prefix.length).trim();
        break;
      }
    }
    if (payload.isEmpty) {
      return null;
    }

    final urlPattern = RegExp(r'https?://[^\s]+', caseSensitive: false);
    final urlMatch = urlPattern.firstMatch(payload);
    if (urlMatch != null) {
      final urlText = urlMatch.group(0)!;
      final uri = Uri.tryParse(urlText);
      if (uri != null &&
          (uri.scheme == 'http' || uri.scheme == 'https') &&
          uri.host.isNotEmpty) {
        return SharedKnowledgeRequest(
          kind: SharedInputKind.websiteUrl,
          payload: urlText,
          uri: uri,
        );
      }
    }

    if (payload.toLowerCase().startsWith('text:')) {
      final text = payload.substring(5).trim();
      if (text.isNotEmpty) {
        return SharedKnowledgeRequest(
          kind: SharedInputKind.inlineText,
          payload: text,
        );
      }
    }

    String filePath = payload;
    if (payload.startsWith('file://')) {
      final uri = Uri.tryParse(payload);
      if (uri != null && uri.toFilePath().isNotEmpty) {
        filePath = uri.toFilePath();
      }
    }

    final file = File(filePath);
    if (file.existsSync()) {
      return SharedKnowledgeRequest(
        kind: SharedInputKind.localFilePath,
        payload: filePath,
        file: file,
      );
    }

    if (lower.startsWith('share ') ||
        lower.startsWith('ingest ') ||
        lower.startsWith('remember this:') ||
        lower.startsWith('remember:')) {
      return SharedKnowledgeRequest(
        kind: SharedInputKind.inlineText,
        payload: payload,
      );
    }
    return null;
  }

  Future<SharedKnowledgeIngestionResult> ingest({
    required SharedKnowledgeRequest request,
    required String languageCode,
  }) async {
    switch (request.kind) {
      case SharedInputKind.websiteUrl:
        return _ingestWebsite(request.uri!, languageCode);
      case SharedInputKind.localFilePath:
        return _ingestFile(request.file!, languageCode);
      case SharedInputKind.inlineText:
        return _ingestInlineText(request.payload, languageCode);
    }
  }

  Future<SharedKnowledgeIngestionResult> _ingestWebsite(
    Uri uri,
    String languageCode,
  ) async {
    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 10);

    try {
      final html = await PaOfflineHttpOverrides.withTemporaryHostAccess(
        uri,
        () async {
          final request = await client.getUrl(uri);
          request.headers.set(
            HttpHeaders.userAgentHeader,
            'PA-Offine-Shared-URL/1.0',
          );
          final response = await request.close();
          if (response.statusCode < 200 || response.statusCode >= 300) {
            throw HttpException(
              'Request failed with status ${response.statusCode}',
              uri: uri,
            );
          }
          final bytes = BytesBuilder(copy: false);
          await for (final chunk in response) {
            bytes.add(chunk);
            if (bytes.length >= 1024 * 1024) {
              break;
            }
          }
          final rawBytes = bytes.takeBytes();
          try {
            return utf8.decode(rawBytes, allowMalformed: true);
          } catch (_) {
            return latin1.decode(rawBytes, allowInvalid: true);
          }
        },
      );

      final title = _extractHtmlTitle(html) ?? uri.host;
      final bodyText = _extractHtmlBodyText(html);
      final content =
          _truncate(bodyText.isEmpty ? title : bodyText, _maxSourceChars);
      final summary = _buildSummary(
        content: content,
        title: title,
        sourceLabel: uri.host,
        languageCode: languageCode,
      );
      final entry = SharedKnowledgeEntry(
        id: _buildEntryId('url'),
        sourceType: SharedKnowledgeSourceType.website,
        sourceRef: uri.toString(),
        title: title,
        language: languageCode,
        summary: summary,
        content: content,
        keywords: _extractKeywords('$title $content'),
        createdAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      return SharedKnowledgeIngestionResult(
        entry: entry,
        userMessage: _buildIngestMessage(
          languageCode: languageCode,
          sourceType: entry.sourceType,
          title: entry.title,
          summary: entry.summary,
        ),
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<SharedKnowledgeIngestionResult> _ingestFile(
    File file,
    String languageCode,
  ) async {
    final filePath = file.path;
    final name = _basename(filePath);
    final extension = _extensionOf(filePath);
    final bytes = await file.readAsBytes();

    SharedKnowledgeSourceType sourceType = SharedKnowledgeSourceType.file;
    String content = '';
    final title = name;

    if (_isTextExtension(extension)) {
      sourceType = SharedKnowledgeSourceType.text;
      content = _truncate(
        utf8.decode(bytes, allowMalformed: true),
        _maxSourceChars,
      );
    } else if (extension == 'pdf') {
      sourceType = SharedKnowledgeSourceType.pdf;
      final extractedPdfText = _extractPdfText(bytes);
      final ocrPdfText = extractedPdfText.length >= 120
          ? null
          : await _localMediaAi.runPdfOcr(
              file,
              languageCode: languageCode,
              maxPages: 5,
            );
      final merged = <String>[
        if (extractedPdfText.trim().isNotEmpty) extractedPdfText.trim(),
        if (ocrPdfText != null && ocrPdfText.trim().isNotEmpty)
          ocrPdfText.trim(),
      ].join('\n\n');
      content = _truncate(merged, _maxSourceChars);
      if (content.isEmpty) {
        content = _fallbackFileInfo(file, extension);
      }
    } else if (_isImageExtension(extension)) {
      sourceType = SharedKnowledgeSourceType.image;
      content = await _extractImageInfo(bytes, file, languageCode);
    } else if (_isVideoExtension(extension)) {
      sourceType = SharedKnowledgeSourceType.video;
      content = await _extractVideoInfo(bytes, file, languageCode);
    } else {
      content = _fallbackFileInfo(file, extension);
    }

    final summary = _buildSummary(
      content: content,
      title: title,
      sourceLabel: extension.isEmpty ? 'file' : extension.toUpperCase(),
      languageCode: languageCode,
    );

    final entry = SharedKnowledgeEntry(
      id: _buildEntryId('file'),
      sourceType: sourceType,
      sourceRef: filePath,
      title: title,
      language: languageCode,
      summary: summary,
      content: content,
      keywords: _extractKeywords('$title $content'),
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    return SharedKnowledgeIngestionResult(
      entry: entry,
      userMessage: _buildIngestMessage(
        languageCode: languageCode,
        sourceType: sourceType,
        title: title,
        summary: summary,
      ),
    );
  }

  SharedKnowledgeIngestionResult _ingestInlineText(
    String text,
    String languageCode,
  ) {
    final content = _truncate(text.trim(), _maxSourceChars);
    final title =
        content.length > 48 ? '${content.substring(0, 48)}...' : content;
    final summary = _buildSummary(
      content: content,
      title: title.isEmpty ? 'shared text' : title,
      sourceLabel: 'text',
      languageCode: languageCode,
    );

    final entry = SharedKnowledgeEntry(
      id: _buildEntryId('text'),
      sourceType: SharedKnowledgeSourceType.text,
      sourceRef: 'inline-text',
      title: title.isEmpty ? 'Shared text' : title,
      language: languageCode,
      summary: summary,
      content: content,
      keywords: _extractKeywords(content),
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    return SharedKnowledgeIngestionResult(
      entry: entry,
      userMessage: _buildIngestMessage(
        languageCode: languageCode,
        sourceType: entry.sourceType,
        title: entry.title,
        summary: entry.summary,
      ),
    );
  }

  String _buildIngestMessage({
    required String languageCode,
    required SharedKnowledgeSourceType sourceType,
    required String title,
    required String summary,
  }) {
    final lang = _normalizeLanguage(languageCode);
    final type = sourceType.name.toUpperCase();
    if (lang == 'hi') {
      return 'मैंने $type स्रोत "$title" से जानकारी सीखी और याद रख ली है। सार: $summary';
    }
    if (lang == 'te') {
      return 'నేను $type మూలం "$title" నుండి సమాచారాన్ని నేర్చుకుని గుర్తుంచుకున్నాను. సారాంశం: $summary';
    }
    return 'I learned and stored information from the $type source "$title". Summary: $summary';
  }

  String _buildSummary({
    required String content,
    required String title,
    required String sourceLabel,
    required String languageCode,
  }) {
    final normalized = content.replaceAll(RegExp(r'\s+'), ' ').trim();
    final brief = _truncate(
      normalized,
      _maxSummaryChars,
    );
    if (brief.isEmpty) {
      final lang = _normalizeLanguage(languageCode);
      if (lang == 'hi') {
        return '$sourceLabel से सामग्री मिली, लेकिन पाठ निकालना संभव नहीं हुआ।';
      }
      if (lang == 'te') {
        return '$sourceLabel నుండి కంటెంట్ వచ్చింది, కానీ పాఠ్యాన్ని వెలికితీయలేకపోయాను.';
      }
      return 'Content was received from $sourceLabel, but text extraction was limited.';
    }
    return brief;
  }

  String _extractHtmlBodyText(String html) {
    var text = html;
    text = text.replaceAll(
      RegExp(r'<script[^>]*>.*?</script>', caseSensitive: false, dotAll: true),
      ' ',
    );
    text = text.replaceAll(
      RegExp(r'<style[^>]*>.*?</style>', caseSensitive: false, dotAll: true),
      ' ',
    );
    text = text.replaceAll(
      RegExp(r'<noscript[^>]*>.*?</noscript>',
          caseSensitive: false, dotAll: true),
      ' ',
    );
    text = text.replaceAll(
      RegExp(r'<[^>]+>', caseSensitive: false, dotAll: true),
      ' ',
    );
    text = text
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', '\'');
    text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return text;
  }

  String? _extractHtmlTitle(String html) {
    final match =
        RegExp(r'<title[^>]*>(.*?)</title>', caseSensitive: false, dotAll: true)
            .firstMatch(html);
    if (match == null) {
      return null;
    }
    final title = match.group(1)?.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '';
    return title.isEmpty ? null : title;
  }

  String _extractPdfText(Uint8List bytes) {
    final raw = latin1.decode(bytes, allowInvalid: true);
    final matches = RegExp(r'\(([^()]*)\)').allMatches(raw);
    final buffer = StringBuffer();
    for (final match in matches) {
      final token = match.group(1);
      if (token == null || token.trim().isEmpty) {
        continue;
      }
      final decoded = _decodePdfEscapes(token).trim();
      if (decoded.length < 2) {
        continue;
      }
      if (RegExp(r'^[\x00-\x1F]+$').hasMatch(decoded)) {
        continue;
      }
      buffer.write(decoded);
      buffer.write(' ');
      if (buffer.length >= _maxSourceChars * 2) {
        break;
      }
    }
    return buffer.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  String _decodePdfEscapes(String input) {
    final out = StringBuffer();
    for (int i = 0; i < input.length; i++) {
      final ch = input[i];
      if (ch != r'\' || i + 1 >= input.length) {
        out.write(ch);
        continue;
      }
      final next = input[++i];
      switch (next) {
        case 'n':
          out.write('\n');
          break;
        case 'r':
          out.write('\r');
          break;
        case 't':
          out.write('\t');
          break;
        case 'b':
          out.write('\b');
          break;
        case 'f':
          out.write('\f');
          break;
        case '(':
        case ')':
        case r'\':
          out.write(next);
          break;
        default:
          if (RegExp(r'[0-7]').hasMatch(next)) {
            final octal = StringBuffer()..write(next);
            for (int j = 0; j < 2 && i + 1 < input.length; j++) {
              final c = input[i + 1];
              if (!RegExp(r'[0-7]').hasMatch(c)) {
                break;
              }
              i++;
              octal.write(c);
            }
            final value = int.tryParse(octal.toString(), radix: 8);
            if (value != null) {
              out.writeCharCode(value);
            }
          } else {
            out.write(next);
          }
      }
    }
    return out.toString();
  }

  Future<String> _extractImageInfo(
    Uint8List bytes,
    File file,
    String languageCode,
  ) async {
    final decoded = img.decodeImage(bytes);
    final sizeLabel = _formatFileSize(file.lengthSync());
    if (decoded == null) {
      return 'Image file received (${_basename(file.path)}, $sizeLabel). Could not decode pixels.';
    }

    var sumLuma = 0.0;
    int count = 0;
    final xStep = math.max(1, decoded.width ~/ 32);
    final yStep = math.max(1, decoded.height ~/ 32);
    for (int y = 0; y < decoded.height; y += yStep) {
      for (int x = 0; x < decoded.width; x += xStep) {
        final pixel = decoded.getPixel(x, y);
        final r = pixel.r.toDouble();
        final g = pixel.g.toDouble();
        final b = pixel.b.toDouble();
        final luma = (0.2126 * r) + (0.7152 * g) + (0.0722 * b);
        sumLuma += luma;
        count += 1;
      }
    }
    final avg = count > 0 ? sumLuma / count : 0.0;
    final brightness =
        avg < 70 ? 'dark' : (avg < 150 ? 'balanced lighting' : 'bright');
    final ocrText = await _localMediaAi.runImageOcr(
      file,
      languageCode: languageCode,
    );
    if (ocrText != null && ocrText.isNotEmpty) {
      return 'Image ${decoded.width}x${decoded.height}, size $sizeLabel, scene appears $brightness. '
          'OCR text: ${_truncate(ocrText, 700)}';
    }

    final ocrAvailability = await _localMediaAi.isTesseractAvailable();
    if (!ocrAvailability) {
      return 'Image ${decoded.width}x${decoded.height}, size $sizeLabel, scene appears $brightness. '
          'Offline OCR tool is not available on this device.';
    }
    return 'Image ${decoded.width}x${decoded.height}, size $sizeLabel, scene appears $brightness. '
        'No clear text was detected in the image.';
  }

  Future<String> _extractVideoInfo(
    Uint8List bytes,
    File file,
    String languageCode,
  ) async {
    final extension = _extensionOf(file.path).toUpperCase();
    final sizeLabel = _formatFileSize(file.lengthSync());
    final frameSummary = await _localMediaAi.buildVideoFrameSummary(
      file,
      languageCode: languageCode,
      maxFrames: 6,
    );
    if (frameSummary != null && frameSummary.trim().isNotEmpty) {
      return 'Video file received ($extension, $sizeLabel). $frameSummary';
    }

    final duration = _tryExtractMp4DurationSeconds(bytes);
    final ffmpegAvailability = await _localMediaAi.isFfmpegAvailable();
    if (!ffmpegAvailability) {
      return 'Video file received ($extension, $sizeLabel). Offline frame analysis tools are not available on this device.';
    }
    if (duration == null) {
      return 'Video file received ($extension, $sizeLabel). Stored for context. Could not extract robust frame-level details.';
    }
    return 'Video file received ($extension, $sizeLabel, duration about ${duration.toStringAsFixed(1)}s). Stored for context.';
  }

  double? _tryExtractMp4DurationSeconds(Uint8List bytes) {
    const minHeader = 32;
    if (bytes.length < minHeader) {
      return null;
    }

    for (int i = 0; i + 24 < bytes.length; i++) {
      final marker = String.fromCharCodes(bytes.sublist(i, i + 4));
      if (marker != 'mvhd') {
        continue;
      }
      final version = bytes[i + 4];
      if (version == 0 && i + 24 < bytes.length) {
        final timescale = _readUint32(bytes, i + 16);
        final duration = _readUint32(bytes, i + 20);
        if (timescale > 0 && duration > 0) {
          return duration / timescale;
        }
      } else if (version == 1 && i + 36 < bytes.length) {
        final timescale = _readUint32(bytes, i + 24);
        final durationHigh = _readUint32(bytes, i + 28);
        final durationLow = _readUint32(bytes, i + 32);
        final duration = (durationHigh << 32) + durationLow;
        if (timescale > 0 && duration > 0) {
          return duration / timescale;
        }
      }
    }
    return null;
  }

  int _readUint32(Uint8List bytes, int offset) {
    if (offset < 0 || offset + 3 >= bytes.length) {
      return 0;
    }
    return (bytes[offset] << 24) |
        (bytes[offset + 1] << 16) |
        (bytes[offset + 2] << 8) |
        bytes[offset + 3];
  }

  String _fallbackFileInfo(File file, String extension) {
    final size = _formatFileSize(file.lengthSync());
    final extLabel = extension.isEmpty ? 'unknown' : extension.toUpperCase();
    return 'File ${_basename(file.path)} ($extLabel, $size) received and stored for reference.';
  }

  List<String> _extractKeywords(String text) {
    final normalized = text
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9\u0900-\u097F\u0C00-\u0C7F]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (normalized.isEmpty) {
      return const <String>[];
    }
    final tokens = normalized
        .split(' ')
        .where((token) => token.length >= 3)
        .toSet()
        .toList(growable: false);
    tokens.sort((a, b) => b.length.compareTo(a.length));
    return tokens.take(20).toList(growable: false);
  }

  bool _isTextExtension(String ext) {
    const set = <String>{
      'txt',
      'md',
      'markdown',
      'log',
      'csv',
      'json',
      'yaml',
      'yml',
      'xml',
      'rtf',
      'ini',
      'conf',
    };
    return set.contains(ext);
  }

  bool _isImageExtension(String ext) {
    const set = <String>{
      'jpg',
      'jpeg',
      'png',
      'webp',
      'bmp',
      'gif',
      'heic',
      'heif',
    };
    return set.contains(ext);
  }

  bool _isVideoExtension(String ext) {
    const set = <String>{
      'mp4',
      'mov',
      'm4v',
      'mkv',
      'avi',
      'webm',
      '3gp',
    };
    return set.contains(ext);
  }

  String _normalizeLanguage(String code) {
    final normalized = code.trim().toLowerCase();
    if (normalized == 'hi' || normalized == 'te' || normalized == 'en') {
      return normalized;
    }
    return 'en';
  }

  String _truncate(String text, int maxChars) {
    if (text.length <= maxChars) {
      return text;
    }
    return '${text.substring(0, maxChars)}...';
  }

  String _buildEntryId(String prefix) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return '$prefix-$now-${math.Random().nextInt(1 << 20)}';
  }

  String _basename(String path) {
    final normalized = path.replaceAll('\\', '/');
    final index = normalized.lastIndexOf('/');
    return index >= 0 ? normalized.substring(index + 1) : normalized;
  }

  String _extensionOf(String path) {
    final name = _basename(path).toLowerCase();
    final dot = name.lastIndexOf('.');
    if (dot <= 0 || dot == name.length - 1) {
      return '';
    }
    return name.substring(dot + 1);
  }

  String _formatFileSize(int bytes) {
    if (bytes < 1024) {
      return '$bytes B';
    }
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}
