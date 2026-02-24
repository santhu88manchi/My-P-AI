import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

enum SharedKnowledgeSourceType {
  website,
  pdf,
  image,
  video,
  text,
  file,
}

class SharedKnowledgeEntry {
  const SharedKnowledgeEntry({
    required this.id,
    required this.sourceType,
    required this.sourceRef,
    required this.title,
    required this.language,
    required this.summary,
    required this.content,
    required this.keywords,
    required this.createdAtMs,
  });

  final String id;
  final SharedKnowledgeSourceType sourceType;
  final String sourceRef;
  final String title;
  final String language;
  final String summary;
  final String content;
  final List<String> keywords;
  final int createdAtMs;

  Map<String, Object> toJson() {
    return {
      'id': id,
      'source_type': sourceType.name,
      'source_ref': sourceRef,
      'title': title,
      'language': language,
      'summary': summary,
      'content': content,
      'keywords': keywords,
      'created_at_ms': createdAtMs,
    };
  }

  static SharedKnowledgeEntry? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      return null;
    }

    final id = json['id'];
    final sourceTypeRaw = json['source_type'];
    final sourceRef = json['source_ref'];
    final title = json['title'];
    final language = json['language'];
    final summary = json['summary'];
    final content = json['content'];
    final keywordsRaw = json['keywords'];
    final createdAtMs = json['created_at_ms'];

    if (id is! String ||
        sourceTypeRaw is! String ||
        sourceRef is! String ||
        title is! String ||
        language is! String ||
        summary is! String ||
        content is! String ||
        createdAtMs is! int) {
      return null;
    }

    SharedKnowledgeSourceType? sourceType;
    for (final value in SharedKnowledgeSourceType.values) {
      if (value.name == sourceTypeRaw) {
        sourceType = value;
        break;
      }
    }
    if (sourceType == null) {
      return null;
    }

    final keywords = <String>[];
    if (keywordsRaw is List) {
      for (final item in keywordsRaw) {
        if (item is String && item.trim().isNotEmpty) {
          keywords.add(item.trim());
        }
      }
    }

    return SharedKnowledgeEntry(
      id: id,
      sourceType: sourceType,
      sourceRef: sourceRef,
      title: title,
      language: language,
      summary: summary,
      content: content,
      keywords: keywords,
      createdAtMs: createdAtMs,
    );
  }
}

class SharedKnowledgeMatch {
  const SharedKnowledgeMatch({
    required this.entry,
    required this.score,
  });

  final SharedKnowledgeEntry entry;
  final int score;
}

class SharedKnowledgeMatcher {
  static SharedKnowledgeMatch? matchQuery(
    String query,
    List<SharedKnowledgeEntry> entries,
  ) {
    final normalized = _normalize(query);
    if (normalized.isEmpty || entries.isEmpty) {
      return null;
    }

    final tokens =
        normalized.split(' ').where((token) => token.isNotEmpty).toSet();
    if (tokens.isEmpty) {
      return null;
    }

    SharedKnowledgeMatch? best;
    for (final entry in entries) {
      int score = 0;

      final titleNormalized = _normalize(entry.title);
      if (titleNormalized.isNotEmpty && normalized.contains(titleNormalized)) {
        score += 5;
      }

      final refNormalized = _normalize(entry.sourceRef);
      final refSliceLen =
          refNormalized.length <= 80 ? refNormalized.length : 80;
      if (refNormalized.isNotEmpty &&
          normalized.contains(refNormalized.substring(0, refSliceLen))) {
        score += 3;
      }

      final summaryNormalized = _normalize(entry.summary);
      for (final token in tokens) {
        if (token.length <= 2) {
          continue;
        }
        if (summaryNormalized.contains(token)) {
          score += 1;
        }
      }

      for (final keyword in entry.keywords) {
        final normalizedKeyword = _normalize(keyword);
        if (normalizedKeyword.isEmpty) {
          continue;
        }
        if (normalized.contains(normalizedKeyword)) {
          score += normalizedKeyword.contains(' ') ? 4 : 2;
        }
      }

      if (score <= 0) {
        continue;
      }
      if (best == null || score > best.score) {
        best = SharedKnowledgeMatch(entry: entry, score: score);
      }
    }

    if (best == null || best.score < 3) {
      return null;
    }
    return best;
  }

  static String _normalize(String text) {
    final lower = text.toLowerCase();
    final normalized =
        lower.replaceAll(RegExp(r'[^a-z0-9\u0900-\u097F\u0C00-\u0C7F]+'), ' ');
    return normalized.replaceAll(RegExp(r'\s+'), ' ').trim();
  }
}

class SharedKnowledgeStore {
  SharedKnowledgeStore._();

  static const _version = 1;
  static final instance = SharedKnowledgeStore._();

  Future<List<SharedKnowledgeEntry>> load(String profileId) async {
    final file = await _resolveFile(profileId, createDir: false);
    if (file == null || !await file.exists()) {
      return const <SharedKnowledgeEntry>[];
    }

    try {
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) {
        return const <SharedKnowledgeEntry>[];
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return const <SharedKnowledgeEntry>[];
      }
      final version = decoded['version'];
      if (version is! int || version != _version) {
        return const <SharedKnowledgeEntry>[];
      }

      final itemsRaw = decoded['items'];
      if (itemsRaw is! List) {
        return const <SharedKnowledgeEntry>[];
      }

      final items = <SharedKnowledgeEntry>[];
      for (final itemRaw in itemsRaw) {
        final item = SharedKnowledgeEntry.fromJson(itemRaw);
        if (item != null) {
          items.add(item);
        }
      }
      return items;
    } catch (_) {
      return const <SharedKnowledgeEntry>[];
    }
  }

  Future<void> save(
      String profileId, List<SharedKnowledgeEntry> entries) async {
    final file = await _resolveFile(profileId, createDir: true);
    if (file == null) {
      return;
    }

    final payload = <String, Object>{
      'version': _version,
      'saved_at_ms': DateTime.now().millisecondsSinceEpoch,
      'items': entries.map((entry) => entry.toJson()).toList(growable: false),
    };

    try {
      await file.writeAsString(jsonEncode(payload));
    } catch (_) {
      // Best effort persistence.
    }
  }

  Future<void> clear(String profileId) async {
    final file = await _resolveFile(profileId, createDir: false);
    if (file == null || !await file.exists()) {
      return;
    }
    try {
      await file.delete();
    } catch (_) {
      // Ignore cleanup failures.
    }
  }

  Future<File?> _resolveFile(
    String profileId, {
    required bool createDir,
  }) async {
    try {
      final root = await getApplicationSupportDirectory();
      final dir = Directory('${root.path}/pa/knowledge_vault');
      if (createDir && !await dir.exists()) {
        await dir.create(recursive: true);
      }
      final safeId = _sanitizeProfileId(profileId);
      return File('${dir.path}/$safeId.json');
    } catch (_) {
      return null;
    }
  }

  static String _sanitizeProfileId(String profileId) {
    final replaced = profileId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_');
    if (replaced.isEmpty) {
      return 'profile';
    }
    return replaced;
  }
}
