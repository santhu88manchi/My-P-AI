import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image/image.dart' as img;
import 'package:video_thumbnail/video_thumbnail.dart';

class LocalMediaAiService {
  static const Duration _commandTimeout = Duration(seconds: 35);
  final Map<String, bool> _binaryAvailability = <String, bool>{};

  Future<bool> isTesseractAvailable() async {
    return _isBinaryAvailable('tesseract');
  }

  Future<bool> isFfmpegAvailable() async {
    return _isBinaryAvailable('ffmpeg');
  }

  Future<String?> runImageOcr(
    File imageFile, {
    required String languageCode,
  }) async {
    if (!await imageFile.exists()) {
      return null;
    }

    final mlKitText = await _runMlKitImageOcr(
      imageFile,
      languageCode: languageCode,
    );
    if (mlKitText != null && mlKitText.isNotEmpty) {
      return mlKitText;
    }

    if (!await isTesseractAvailable()) {
      return null;
    }

    final lang = _tesseractLang(languageCode);
    final result = await _runProcess(
      'tesseract',
      <String>[
        imageFile.path,
        'stdout',
        '-l',
        lang,
        '--psm',
        '6',
      ],
    );
    if (result == null || result.exitCode != 0) {
      return null;
    }

    final text = _normalizeExtractedText(result.stdout.toString());
    if (text.isEmpty) {
      return null;
    }
    return text;
  }

  Future<String?> runPdfOcr(
    File pdfFile, {
    required String languageCode,
    int maxPages = 4,
  }) async {
    if (!await pdfFile.exists() ||
        !await isTesseractAvailable() ||
        !await _isBinaryAvailable('pdftoppm')) {
      return null;
    }

    final tempDir = await Directory.systemTemp.createTemp('pa_pdf_ocr_');
    try {
      final pages = maxPages.clamp(1, 8);
      final outPrefix = '${tempDir.path}/page';
      final convert = await _runProcess(
        'pdftoppm',
        <String>[
          '-png',
          '-f',
          '1',
          '-l',
          '$pages',
          pdfFile.path,
          outPrefix,
        ],
        timeout: const Duration(seconds: 40),
      );
      if (convert == null || convert.exitCode != 0) {
        return null;
      }

      final pageImages = tempDir
          .listSync()
          .whereType<File>()
          .where(
            (file) =>
                file.path.toLowerCase().endsWith('.png') &&
                file.path.contains('page-'),
          )
          .toList(growable: false)
        ..sort((a, b) => a.path.compareTo(b.path));

      if (pageImages.isEmpty) {
        return null;
      }

      final buffer = StringBuffer();
      var pageIndex = 0;
      for (final page in pageImages) {
        pageIndex += 1;
        final text = await runImageOcr(
          page,
          languageCode: languageCode,
        );
        if (text == null || text.isEmpty) {
          continue;
        }
        buffer.write('[page $pageIndex] ');
        buffer.write(text);
        buffer.write('\n');
      }

      final merged = _normalizeExtractedText(buffer.toString());
      return merged.isEmpty ? null : merged;
    } finally {
      try {
        await tempDir.delete(recursive: true);
      } catch (_) {}
    }
  }

  Future<String?> buildVideoFrameSummary(
    File videoFile, {
    required String languageCode,
    int maxFrames = 6,
  }) async {
    if (!await videoFile.exists()) {
      return null;
    }

    final duration = await _probeDuration(videoFile);
    final frameCount = maxFrames.clamp(2, 10);
    final frameTimestamps = _buildFrameTimeline(
      durationSeconds: duration,
      frameCount: frameCount,
    );
    if (frameTimestamps.isEmpty) {
      return null;
    }

    final tempDir = await Directory.systemTemp.createTemp('pa_video_frames_');
    try {
      final frameFiles = await _extractFramesWithVideoThumbnail(
        videoFile: videoFile,
        frameTimestamps: frameTimestamps,
        outputDir: tempDir,
      );
      if (frameFiles.isEmpty &&
          await _isBinaryAvailable('ffmpeg') &&
          await _isBinaryAvailable('ffprobe')) {
        for (var i = 0; i < frameTimestamps.length; i++) {
          final timestamp = frameTimestamps[i];
          final outPath =
              '${tempDir.path}/frame_${(i + 1).toString().padLeft(3, '0')}.jpg';
          final extracted = await _extractVideoFrame(
            videoFile: videoFile,
            outputPath: outPath,
            timestampSeconds: timestamp,
          );
          if (extracted) {
            frameFiles.add(
              _FrameFile(path: outPath, timestampSeconds: timestamp),
            );
          }
        }
      }
      if (frameFiles.isEmpty) {
        return null;
      }

      final frameInsights = <_FrameInsight>[];
      for (final frame in frameFiles) {
        final insight = await _analyzeFrame(
          frame,
          languageCode: languageCode,
        );
        if (insight != null) {
          frameInsights.add(insight);
        }
      }
      if (frameInsights.isEmpty) {
        return null;
      }

      return _buildVideoNarrative(
        frameInsights: frameInsights,
        durationSeconds: duration,
      );
    } finally {
      try {
        await tempDir.delete(recursive: true);
      } catch (_) {}
    }
  }

  Future<String?> _runMlKitImageOcr(
    File imageFile, {
    required String languageCode,
  }) async {
    TextRecognizer? recognizer;
    try {
      final script = _mlKitScript(languageCode);
      recognizer = TextRecognizer(script: script);
      final inputImage = InputImage.fromFilePath(imageFile.path);
      final recognized = await recognizer.processImage(inputImage);
      final text = _normalizeExtractedText(recognized.text);
      if (text.isEmpty) {
        return null;
      }
      return text;
    } catch (_) {
      return null;
    } finally {
      if (recognizer != null) {
        try {
          await recognizer.close();
        } catch (_) {}
      }
    }
  }

  Future<_FrameInsight?> _analyzeFrame(
    _FrameFile frame, {
    required String languageCode,
  }) async {
    final file = File(frame.path);
    if (!await file.exists()) {
      return null;
    }

    final bytes = await file.readAsBytes();
    final decoded = img.decodeImage(bytes);
    if (decoded == null) {
      return null;
    }

    var sumLuma = 0.0;
    var count = 0;
    final xStep = math.max(1, decoded.width ~/ 28);
    final yStep = math.max(1, decoded.height ~/ 28);
    for (int y = 0; y < decoded.height; y += yStep) {
      for (int x = 0; x < decoded.width; x += xStep) {
        final pixel = decoded.getPixel(x, y);
        final luma =
            (0.2126 * pixel.r) + (0.7152 * pixel.g) + (0.0722 * pixel.b);
        sumLuma += luma;
        count += 1;
      }
    }
    final meanLuma = count > 0 ? sumLuma / count : 0.0;
    final brightness =
        meanLuma < 70 ? 'dark' : (meanLuma < 150 ? 'balanced' : 'bright');

    final ocrText = await runImageOcr(file, languageCode: languageCode);
    return _FrameInsight(
      timestampSeconds: frame.timestampSeconds,
      brightness: brightness,
      meanLuma: meanLuma,
      ocrText: ocrText,
    );
  }

  String _buildVideoNarrative({
    required List<_FrameInsight> frameInsights,
    required double? durationSeconds,
  }) {
    final brightnessCounts = <String, int>{};
    final ocrSnippets = <String>[];
    final frameNotes = <String>[];
    final lumaValues = <double>[];

    for (final insight in frameInsights) {
      brightnessCounts.update(
        insight.brightness,
        (value) => value + 1,
        ifAbsent: () => 1,
      );
      lumaValues.add(insight.meanLuma);

      final timeLabel = insight.timestampSeconds.toStringAsFixed(1);
      final ocrSegment = (insight.ocrText == null || insight.ocrText!.isEmpty)
          ? ''
          : '; text="${_truncate(insight.ocrText!, 80)}"';
      frameNotes.add('t=$timeLabel s: ${insight.brightness}$ocrSegment');

      if (insight.ocrText != null && insight.ocrText!.isNotEmpty) {
        ocrSnippets.add(_truncate(insight.ocrText!, 120));
      }
    }

    var dominantBrightness = 'balanced';
    var bestCount = -1;
    brightnessCounts.forEach((key, value) {
      if (value > bestCount) {
        bestCount = value;
        dominantBrightness = key;
      }
    });

    final lumaRange = lumaValues.isEmpty
        ? 0.0
        : (lumaValues.reduce(math.max) - lumaValues.reduce(math.min));
    final sceneVariability = lumaRange >= 55
        ? 'high scene change'
        : (lumaRange >= 25 ? 'moderate scene change' : 'low scene change');

    final durationLabel = durationSeconds == null
        ? ''
        : ' across ~${durationSeconds.toStringAsFixed(1)} seconds';
    final ocrSummary = ocrSnippets.isEmpty
        ? 'No strong on-screen text detected.'
        : 'On-screen text snippets: ${ocrSnippets.take(3).join(' | ')}.';

    return 'Frame-level video analysis sampled ${frameInsights.length} frames$durationLabel. '
        'Lighting is mostly $dominantBrightness with $sceneVariability. '
        '$ocrSummary '
        'Frame notes: ${frameNotes.take(5).join('; ')}.';
  }

  Future<double?> _probeDuration(File videoFile) async {
    if (!await _isBinaryAvailable('ffprobe')) {
      return null;
    }
    final probe = await _runProcess(
      'ffprobe',
      <String>[
        '-v',
        'error',
        '-show_entries',
        'format=duration',
        '-of',
        'default=noprint_wrappers=1:nokey=1',
        videoFile.path,
      ],
      timeout: const Duration(seconds: 15),
    );
    if (probe == null || probe.exitCode != 0) {
      return null;
    }
    final raw = probe.stdout.toString().trim();
    return double.tryParse(raw);
  }

  Future<List<_FrameFile>> _extractFramesWithVideoThumbnail({
    required File videoFile,
    required List<double> frameTimestamps,
    required Directory outputDir,
  }) async {
    final frames = <_FrameFile>[];
    for (var i = 0; i < frameTimestamps.length; i++) {
      final timestamp = frameTimestamps[i];
      final outPath =
          '${outputDir.path}/frame_${(i + 1).toString().padLeft(3, '0')}.jpg';
      try {
        final Uint8List? data = await VideoThumbnail.thumbnailData(
          video: videoFile.path,
          imageFormat: ImageFormat.JPEG,
          timeMs: (timestamp * 1000).round(),
          quality: 75,
          maxWidth: 720,
        );
        if (data == null || data.isEmpty) {
          continue;
        }
        final outFile = File(outPath);
        await outFile.writeAsBytes(data, flush: true);
        frames.add(_FrameFile(path: outFile.path, timestampSeconds: timestamp));
      } catch (_) {
        // Plugin not available on this platform or frame extraction failed.
      }
    }
    return frames;
  }

  List<double> _buildFrameTimeline({
    required double? durationSeconds,
    required int frameCount,
  }) {
    if (frameCount <= 0) {
      return const <double>[];
    }
    if (durationSeconds == null || durationSeconds <= 0.2) {
      return List<double>.generate(
        frameCount,
        (index) => (index * 1.5).toDouble(),
        growable: false,
      );
    }

    final safeDuration = durationSeconds;
    return List<double>.generate(
      frameCount,
      (index) {
        final fraction = (index + 1) / (frameCount + 1);
        return (safeDuration * fraction).clamp(0.0, safeDuration);
      },
      growable: false,
    );
  }

  Future<bool> _extractVideoFrame({
    required File videoFile,
    required String outputPath,
    required double timestampSeconds,
  }) async {
    final result = await _runProcess(
      'ffmpeg',
      <String>[
        '-hide_banner',
        '-loglevel',
        'error',
        '-ss',
        timestampSeconds.toStringAsFixed(3),
        '-i',
        videoFile.path,
        '-frames:v',
        '1',
        '-q:v',
        '3',
        '-y',
        outputPath,
      ],
      timeout: const Duration(seconds: 25),
    );
    if (result == null || result.exitCode != 0) {
      return false;
    }
    return File(outputPath).existsSync();
  }

  Future<bool> _isBinaryAvailable(String command) async {
    final cached = _binaryAvailability[command];
    if (cached != null) {
      return cached;
    }

    final checks = <List<String>>[
      const <String>['--version'],
      const <String>['-version'],
      const <String>['-h'],
    ];
    for (final args in checks) {
      final result = await _runProcess(
        command,
        args,
        timeout: const Duration(seconds: 6),
      );
      if (result != null) {
        if (result.exitCode == 0 ||
            result.stdout.toString().isNotEmpty ||
            result.stderr.toString().isNotEmpty) {
          _binaryAvailability[command] = true;
          return true;
        }
      }
    }

    _binaryAvailability[command] = false;
    return false;
  }

  Future<ProcessResult?> _runProcess(
    String executable,
    List<String> arguments, {
    Duration timeout = _commandTimeout,
  }) async {
    try {
      final result = await Process.run(
        executable,
        arguments,
        runInShell: false,
      ).timeout(timeout);
      return result;
    } on TimeoutException {
      return null;
    } catch (_) {
      return null;
    }
  }

  String _normalizeExtractedText(String text) {
    return text
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceAll(RegExp(r'[^\S\r\n]+'), ' ')
        .trim();
  }

  String _tesseractLang(String languageCode) {
    switch (languageCode.trim().toLowerCase()) {
      case 'hi':
        return 'hin+eng';
      case 'te':
        return 'tel+eng';
      case 'en':
      default:
        return 'eng';
    }
  }

  TextRecognitionScript _mlKitScript(String languageCode) {
    switch (languageCode.trim().toLowerCase()) {
      case 'hi':
        return TextRecognitionScript.devanagiri;
      case 'te':
      case 'en':
      default:
        return TextRecognitionScript.latin;
    }
  }

  String _truncate(String text, int maxChars) {
    if (text.length <= maxChars) {
      return text;
    }
    return '${text.substring(0, maxChars)}...';
  }
}

class _FrameFile {
  const _FrameFile({
    required this.path,
    required this.timestampSeconds,
  });

  final String path;
  final double timestampSeconds;
}

class _FrameInsight {
  const _FrameInsight({
    required this.timestampSeconds,
    required this.brightness,
    required this.meanLuma,
    required this.ocrText,
  });

  final double timestampSeconds;
  final String brightness;
  final double meanLuma;
  final String? ocrText;
}
