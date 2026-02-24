import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

class PaChatEntry {
  const PaChatEntry({
    required this.role,
    required this.text,
    required this.timestampMs,
  });

  final String role;
  final String text;
  final int timestampMs;

  Map<String, Object> toJson() {
    return {
      'role': role,
      'text': text,
      'timestamp_ms': timestampMs,
    };
  }

  static PaChatEntry? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      return null;
    }

    final role = json['role'];
    final text = json['text'];
    final timestamp = json['timestamp_ms'];
    if (role is! String || text is! String) {
      return null;
    }
    if (role != 'user' && role != 'assistant') {
      return null;
    }

    return PaChatEntry(
      role: role,
      text: text,
      timestampMs: timestamp is int ? timestamp : 0,
    );
  }
}

class PaChatHistorySnapshot {
  const PaChatHistorySnapshot({
    required this.conversation,
    required this.eventLines,
    required this.tokenStream,
    required this.lastTranscript,
    required this.lastLanguage,
    required this.lastAssistantResponse,
    required this.actionStatus,
    required this.perfTurns,
    required this.perfErrors,
    required this.perfAvgFirstTokenMs,
    required this.perfAvgTotalMs,
    required this.promptText,
    required this.ttsText,
    required this.knowledgePath,
  });

  static const empty = PaChatHistorySnapshot(
    conversation: <PaChatEntry>[],
    eventLines: <String>[],
    tokenStream: '',
    lastTranscript: '',
    lastLanguage: 'en',
    lastAssistantResponse: '',
    actionStatus: '',
    perfTurns: 0,
    perfErrors: 0,
    perfAvgFirstTokenMs: 0,
    perfAvgTotalMs: 0,
    promptText: 'Teach me something new.',
    ttsText: 'Hello. I am ready to talk.',
    knowledgePath: '/tmp/pa_knowledge_import.txt',
  );

  final List<PaChatEntry> conversation;
  final List<String> eventLines;
  final String tokenStream;
  final String lastTranscript;
  final String lastLanguage;
  final String lastAssistantResponse;
  final String actionStatus;
  final int perfTurns;
  final int perfErrors;
  final int perfAvgFirstTokenMs;
  final int perfAvgTotalMs;
  final String promptText;
  final String ttsText;
  final String knowledgePath;

  Map<String, Object> toJson() {
    return {
      'conversation': conversation.map((entry) => entry.toJson()).toList(),
      'event_lines': eventLines,
      'token_stream': tokenStream,
      'last_transcript': lastTranscript,
      'last_language': lastLanguage,
      'last_assistant_response': lastAssistantResponse,
      'action_status': actionStatus,
      'perf_turns': perfTurns,
      'perf_errors': perfErrors,
      'perf_avg_first_token_ms': perfAvgFirstTokenMs,
      'perf_avg_total_ms': perfAvgTotalMs,
      'prompt_text': promptText,
      'tts_text': ttsText,
      'knowledge_path': knowledgePath,
    };
  }

  static PaChatHistorySnapshot fromJson(Map<String, dynamic> json) {
    final conversationRaw = json['conversation'];
    final eventLinesRaw = json['event_lines'];
    final tokenStream = json['token_stream'];
    final lastTranscript = json['last_transcript'];
    final lastLanguage = json['last_language'];
    final lastAssistantResponse = json['last_assistant_response'];
    final actionStatus = json['action_status'];
    final perfTurns = json['perf_turns'];
    final perfErrors = json['perf_errors'];
    final perfAvgFirstTokenMs = json['perf_avg_first_token_ms'];
    final perfAvgTotalMs = json['perf_avg_total_ms'];
    final promptText = json['prompt_text'];
    final ttsText = json['tts_text'];
    final knowledgePath = json['knowledge_path'];

    final conversation = <PaChatEntry>[];
    if (conversationRaw is List) {
      for (final item in conversationRaw) {
        final entry = PaChatEntry.fromJson(item);
        if (entry != null) {
          conversation.add(entry);
        }
      }
    }

    final eventLines = <String>[];
    if (eventLinesRaw is List) {
      for (final item in eventLinesRaw) {
        if (item is String) {
          eventLines.add(item);
        }
      }
    }

    if (conversation.isEmpty &&
        lastAssistantResponse is String &&
        lastAssistantResponse.isNotEmpty) {
      conversation.add(
        PaChatEntry(
          role: 'assistant',
          text: lastAssistantResponse,
          timestampMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
    }

    return PaChatHistorySnapshot(
      conversation: conversation,
      eventLines: eventLines,
      tokenStream: tokenStream is String ? tokenStream : '',
      lastTranscript: lastTranscript is String ? lastTranscript : '',
      lastLanguage: lastLanguage is String && lastLanguage.isNotEmpty
          ? lastLanguage
          : 'en',
      lastAssistantResponse:
          lastAssistantResponse is String ? lastAssistantResponse : '',
      actionStatus: actionStatus is String ? actionStatus : '',
      perfTurns: perfTurns is int && perfTurns >= 0 ? perfTurns : 0,
      perfErrors: perfErrors is int && perfErrors >= 0 ? perfErrors : 0,
      perfAvgFirstTokenMs:
          perfAvgFirstTokenMs is int && perfAvgFirstTokenMs >= 0
              ? perfAvgFirstTokenMs
              : 0,
      perfAvgTotalMs:
          perfAvgTotalMs is int && perfAvgTotalMs >= 0 ? perfAvgTotalMs : 0,
      promptText: promptText is String && promptText.isNotEmpty
          ? promptText
          : 'Teach me something new.',
      ttsText: ttsText is String && ttsText.isNotEmpty
          ? ttsText
          : 'Hello. I am ready to talk.',
      knowledgePath: knowledgePath is String && knowledgePath.isNotEmpty
          ? knowledgePath
          : '/tmp/pa_knowledge_import.txt',
    );
  }
}

class PaChatHistoryStore {
  PaChatHistoryStore._();

  static const _storageVersion = 1;
  static final instance = PaChatHistoryStore._();

  Future<PaChatHistorySnapshot> load(String profileId) async {
    final file = await _resolveFile(profileId, createDir: false);
    if (file == null || !await file.exists()) {
      return PaChatHistorySnapshot.empty;
    }

    try {
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) {
        return PaChatHistorySnapshot.empty;
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return PaChatHistorySnapshot.empty;
      }

      final version = decoded['version'];
      if (version is! int || version != _storageVersion) {
        return PaChatHistorySnapshot.empty;
      }

      return PaChatHistorySnapshot.fromJson(decoded);
    } catch (_) {
      return PaChatHistorySnapshot.empty;
    }
  }

  Future<void> save(String profileId, PaChatHistorySnapshot snapshot) async {
    final file = await _resolveFile(profileId, createDir: true);
    if (file == null) {
      return;
    }

    final payload = <String, Object>{
      'version': _storageVersion,
      'saved_at_ms': DateTime.now().millisecondsSinceEpoch,
      ...snapshot.toJson(),
    };

    try {
      await file.writeAsString(jsonEncode(payload));
    } catch (_) {
      // Best-effort persistence; chat remains functional even if save fails.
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

  Future<File?> _resolveFile(String profileId,
      {required bool createDir}) async {
    try {
      final root = await getApplicationSupportDirectory();
      final dir = Directory('${root.path}/pa/chat_history');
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
