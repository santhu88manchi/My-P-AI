import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'live_scene_analyzer.dart';

class VisionMemoryStore {
  VisionMemoryStore._();

  static const _version = 1;
  static final instance = VisionMemoryStore._();

  Future<List<LearnedVisionItem>> load(String profileId) async {
    final file = await _resolveFile(profileId, createDir: false);
    if (file == null || !await file.exists()) {
      return const <LearnedVisionItem>[];
    }

    try {
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) {
        return const <LearnedVisionItem>[];
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return const <LearnedVisionItem>[];
      }
      final version = decoded['version'];
      if (version is! int || version != _version) {
        return const <LearnedVisionItem>[];
      }

      final entries = decoded['items'];
      if (entries is! List) {
        return const <LearnedVisionItem>[];
      }

      final learned = <LearnedVisionItem>[];
      for (final entry in entries) {
        final item = LearnedVisionItem.fromJson(entry);
        if (item != null) {
          learned.add(item);
        }
      }
      return learned;
    } catch (_) {
      return const <LearnedVisionItem>[];
    }
  }

  Future<void> save(String profileId, List<LearnedVisionItem> items) async {
    final file = await _resolveFile(profileId, createDir: true);
    if (file == null) {
      return;
    }

    final payload = <String, Object>{
      'version': _version,
      'saved_at_ms': DateTime.now().millisecondsSinceEpoch,
      'items': items.map((item) => item.toJson()).toList(growable: false),
    };

    try {
      await file.writeAsString(jsonEncode(payload));
    } catch (_) {
      // Best effort.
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
      // Ignore.
    }
  }

  Future<File?> _resolveFile(String profileId,
      {required bool createDir}) async {
    try {
      final root = await getApplicationSupportDirectory();
      final dir = Directory('${root.path}/pa/vision_memory');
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
