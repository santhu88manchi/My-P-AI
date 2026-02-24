import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../core/services/pa_engine.dart';
import 'profile_settings.dart';

class PaProfileController extends ChangeNotifier {
  PaProfileController._();

  static final PaProfileController instance = PaProfileController._();

  static const _storageVersion = 1;
  static const _storageFileName = 'profiles_v1.json';

  final Map<String, PaProfileSettings> _profiles =
      <String, PaProfileSettings>{};

  String? _activeProfileId;
  String _statusMessage = 'Create your first profile to start.';

  PaEngine? _engine;
  bool _engineReady = false;
  bool _engineInitAttempted = false;

  bool _initialized = false;
  bool _initializing = false;

  List<PaProfileSettings> get profiles =>
      _profiles.values.toList(growable: false);

  PaProfileSettings? get activeProfile {
    final id = _activeProfileId;
    if (id == null) {
      return null;
    }
    return _profiles[id];
  }

  String get statusMessage => _statusMessage;

  bool get hasProfile => _profiles.isNotEmpty;

  bool get isInitialized => _initialized;

  Future<void> initialize() async {
    if (_initialized || _initializing) {
      return;
    }
    _initializing = true;

    try {
      await _loadFromDisk();
      final profile = activeProfile;
      if (profile != null) {
        _openAndApplyProfile(profile);
      }
      _initialized = true;
    } finally {
      _initializing = false;
      notifyListeners();
    }
  }

  bool createProfile({
    required String displayName,
    required bool ageVerified,
    bool adultModeEnabled = true,
    bool learningEnabled = true,
    int wakewordMode = PaWakewordMode.background,
    double wakewordSensitivity = PaProfileSettings.defaultWakewordSensitivity,
    String customSystemInstructions = '',
    String llmModelPath = PaProfileSettings.defaultLlmModelPath,
    int llmThreads = PaProfileSettings.defaultLlmThreads,
    int llmContextTokens = PaProfileSettings.defaultLlmContextTokens,
    String sttModelPath = PaProfileSettings.defaultSttModelPath,
    int sttThreads = PaProfileSettings.defaultSttThreads,
    String wakewordBackend = PaProfileSettings.defaultWakewordBackend,
    String sttBackend = PaProfileSettings.defaultSttBackend,
    String llmBackend = PaProfileSettings.defaultLlmBackend,
    String ttsBackend = PaProfileSettings.defaultTtsBackend,
    String ttsVoiceGender = PaProfileSettings.defaultTtsVoiceGender,
    bool autoSpeakResponses = PaProfileSettings.defaultAutoSpeakResponses,
    String preferredLanguage = PaProfileSettings.defaultPreferredLanguage,
    String uiScalePreset = PaProfileSettings.defaultUiScalePreset,
  }) {
    if (displayName.trim().isEmpty) {
      _statusMessage = 'Profile name is required.';
      notifyListeners();
      return false;
    }
    if (!ageVerified) {
      _statusMessage = 'This app is for adults only. Please confirm 18+.';
      notifyListeners();
      return false;
    }

    final profileId = _newProfileId(displayName);
    final profile = PaProfileSettings(
      profileId: profileId,
      displayName: displayName.trim(),
      ageVerified: ageVerified,
      adultModeEnabled: adultModeEnabled,
      learningEnabled: learningEnabled,
      wakewordMode: wakewordMode,
      wakewordSensitivity: wakewordSensitivity,
      customSystemInstructions: customSystemInstructions.trim(),
      llmModelPath: llmModelPath.trim().isEmpty
          ? PaProfileSettings.defaultLlmModelPath
          : llmModelPath.trim(),
      llmThreads:
          llmThreads > 0 ? llmThreads : PaProfileSettings.defaultLlmThreads,
      llmContextTokens: llmContextTokens > 0
          ? llmContextTokens
          : PaProfileSettings.defaultLlmContextTokens,
      sttModelPath: sttModelPath.trim().isEmpty
          ? PaProfileSettings.defaultSttModelPath
          : sttModelPath.trim(),
      sttThreads:
          sttThreads > 0 ? sttThreads : PaProfileSettings.defaultSttThreads,
      wakewordBackend: wakewordBackend.trim().isEmpty
          ? PaProfileSettings.defaultWakewordBackend
          : wakewordBackend.trim(),
      sttBackend: sttBackend.trim().isEmpty
          ? PaProfileSettings.defaultSttBackend
          : sttBackend.trim(),
      llmBackend: llmBackend.trim().isEmpty
          ? PaProfileSettings.defaultLlmBackend
          : llmBackend.trim(),
      ttsBackend: ttsBackend.trim().isEmpty
          ? PaProfileSettings.defaultTtsBackend
          : ttsBackend.trim(),
      ttsVoiceGender: PaProfileSettings.normalizeTtsVoiceGender(ttsVoiceGender),
      autoSpeakResponses: autoSpeakResponses,
      preferredLanguage:
          PaProfileSettings.normalizePreferredLanguage(preferredLanguage),
      uiScalePreset: PaProfileSettings.normalizeUiScalePreset(uiScalePreset),
    );

    _profiles[profileId] = profile;
    _activeProfileId = profileId;

    _openAndApplyProfile(profile);
    _saveToDiskSoon();
    notifyListeners();
    return true;
  }

  void switchProfile(String profileId) {
    final profile = _profiles[profileId];
    if (profile == null) {
      return;
    }

    _activeProfileId = profileId;
    _openAndApplyProfile(profile);
    _saveToDiskSoon();
    notifyListeners();
  }

  void updateAdultMode(bool enabled) {
    _updateActiveProfile((profile) {
      if (!profile.ageVerified && enabled) {
        _statusMessage = 'Adult mode requires 18+ verification.';
        return profile;
      }
      return profile.copyWith(adultModeEnabled: enabled);
    });
  }

  void updateLearningEnabled(bool enabled) {
    _updateActiveProfile(
        (profile) => profile.copyWith(learningEnabled: enabled));
  }

  void updateWakewordMode(int wakewordMode) {
    _updateActiveProfile(
        (profile) => profile.copyWith(wakewordMode: wakewordMode));
  }

  void updateWakewordSensitivity(double sensitivity) {
    final clamped = (sensitivity.clamp(0.05, 1.0) as num).toDouble();
    _updateActiveProfile(
      (profile) => profile.copyWith(wakewordSensitivity: clamped),
    );
  }

  void updateCustomInstructions(String customSystemInstructions) {
    _updateActiveProfile(
      (profile) => profile.copyWith(
        customSystemInstructions: customSystemInstructions.trim(),
      ),
    );
  }

  void updateLlmConfig({
    required String modelPath,
    required int threads,
    required int contextTokens,
  }) {
    _updateActiveProfile(
      (profile) => profile.copyWith(
        llmModelPath: modelPath.trim().isEmpty
            ? PaProfileSettings.defaultLlmModelPath
            : modelPath.trim(),
        llmThreads: threads > 0 ? threads : PaProfileSettings.defaultLlmThreads,
        llmContextTokens: contextTokens > 0
            ? contextTokens
            : PaProfileSettings.defaultLlmContextTokens,
      ),
    );
  }

  void updateSttConfig({
    required String modelPath,
    required int threads,
  }) {
    _updateActiveProfile(
      (profile) => profile.copyWith(
        sttModelPath: modelPath.trim().isEmpty
            ? PaProfileSettings.defaultSttModelPath
            : modelPath.trim(),
        sttThreads: threads > 0 ? threads : PaProfileSettings.defaultSttThreads,
      ),
    );
  }

  void updateRuntimeBackends({
    required String wakewordBackend,
    required String sttBackend,
    required String llmBackend,
    required String ttsBackend,
  }) {
    _updateActiveProfile(
      (profile) => profile.copyWith(
        wakewordBackend: wakewordBackend.trim().isEmpty
            ? PaProfileSettings.defaultWakewordBackend
            : wakewordBackend.trim(),
        sttBackend: sttBackend.trim().isEmpty
            ? PaProfileSettings.defaultSttBackend
            : sttBackend.trim(),
        llmBackend: llmBackend.trim().isEmpty
            ? PaProfileSettings.defaultLlmBackend
            : llmBackend.trim(),
        ttsBackend: ttsBackend.trim().isEmpty
            ? PaProfileSettings.defaultTtsBackend
            : ttsBackend.trim(),
      ),
    );
  }

  void updateAutoSpeakResponses(bool enabled) {
    _updateActiveProfile(
      (profile) => profile.copyWith(autoSpeakResponses: enabled),
    );
  }

  void updateTtsVoiceGender(String voiceGender) {
    _updateActiveProfile(
      (profile) => profile.copyWith(
        ttsVoiceGender: PaProfileSettings.normalizeTtsVoiceGender(voiceGender),
      ),
    );
  }

  void updatePreferredLanguage(String languageCode) {
    _updateActiveProfile(
      (profile) => profile.copyWith(
        preferredLanguage:
            PaProfileSettings.normalizePreferredLanguage(languageCode),
      ),
    );
  }

  void updateUiScalePreset(String uiScalePreset) {
    _updateActiveProfile(
      (profile) => profile.copyWith(
        uiScalePreset: PaProfileSettings.normalizeUiScalePreset(uiScalePreset),
      ),
    );
  }

  PaEngine? _resolveEngine() {
    if (_engine != null) {
      return _engine;
    }
    try {
      _engine = PaEngine.singleton();
      return _engine;
    } catch (_) {
      _statusMessage = 'Native engine is unavailable on this platform.';
      return null;
    }
  }

  void _openAndApplyProfile(PaProfileSettings profile) {
    final engine = _resolveEngine();
    if (engine == null) {
      return;
    }

    _ensureEngineInitialized(engine);
    if (!_engineReady) {
      return;
    }

    engine.profileClose();
    final profileCode = engine.profileOpen(
      profileId: profile.profileId,
      keyHandle: 'profile-key-${profile.profileId}',
    );
    if (profileCode != 0) {
      _statusMessage = 'Profile open failed (code $profileCode).';
      return;
    }

    _applyPolicy(engine, profile);
    if (!_statusMessage.startsWith('Some profile settings failed')) {
      _statusMessage =
          'Active profile: ${profile.displayName} (${PaWakewordMode.label(profile.wakewordMode)}).';
    }
  }

  void _applyPolicy(PaEngine engine, PaProfileSettings profile) {
    final adultCode = engine.setAdultMode(profile.adultModeEnabled);
    final learningCode = engine.setLearningEnabled(profile.learningEnabled);
    final runtimeCode = engine.setRuntimeBackends(
      wakewordBackend: profile.wakewordBackend,
      sttBackend: profile.sttBackend,
      llmBackend: profile.llmBackend,
      ttsBackend: profile.ttsBackend,
    );
    final sttCode = engine.sttLoad(
      modelPath: profile.sttModelPath,
      threads: profile.sttThreads,
      languageHint: profile.preferredLanguage,
    );
    engine.invalidateLlmSession(unloadNative: true);

    final instructions = profile.customSystemInstructions;
    final instructionsCode = instructions.isEmpty
        ? engine.clearCustomSystemInstructions()
        : engine.setCustomSystemInstructions(instructions);

    engine.wakewordStop();
    final wakewordCode = engine.wakewordStart(
      mode: profile.wakewordMode,
      sensitivity: profile.wakewordSensitivity,
    );

    if (adultCode != 0 ||
        learningCode != 0 ||
        runtimeCode != 0 ||
        sttCode != 0 ||
        instructionsCode != 0 ||
        wakewordCode != 0) {
      _statusMessage =
          'Some profile settings failed to sync (codes: adult=$adultCode, learning=$learningCode, runtime=$runtimeCode, stt=$sttCode, instructions=$instructionsCode, wakeword=$wakewordCode).';
    }
  }

  void _ensureEngineInitialized(PaEngine engine) {
    if (_engineReady || _engineInitAttempted) {
      return;
    }
    _engineInitAttempted = true;

    final initCode = engine.init(Directory.systemTemp.path);
    if (initCode == 0 || initCode == 3) {
      _engineReady = true;
      return;
    }

    _statusMessage = 'Engine init failed (code $initCode).';
  }

  void _updateActiveProfile(
    PaProfileSettings Function(PaProfileSettings profile) transform,
  ) {
    final current = activeProfile;
    if (current == null) {
      _statusMessage = 'No active profile.';
      notifyListeners();
      return;
    }

    final updated = transform(current);
    if (identical(updated, current)) {
      notifyListeners();
      return;
    }
    _profiles[updated.profileId] = updated;

    final engine = _resolveEngine();
    if (engine != null) {
      _ensureEngineInitialized(engine);
      if (_engineReady) {
        _applyPolicy(engine, updated);
      }
    }

    if (_statusMessage.startsWith('Some profile settings failed')) {
      // Keep detailed sync errors.
    } else {
      _statusMessage = 'Updated ${updated.displayName} settings.';
    }

    _saveToDiskSoon();
    notifyListeners();
  }

  Future<void> _loadFromDisk() async {
    final file = await _resolveStorageFile(createDir: false);
    if (file == null || !await file.exists()) {
      return;
    }

    try {
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) {
        return;
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return;
      }

      final version = decoded['version'];
      if (version is! int || version != _storageVersion) {
        return;
      }

      final profilesJson = decoded['profiles'];
      if (profilesJson is! List) {
        return;
      }

      _profiles.clear();
      for (final item in profilesJson) {
        if (item is! Map<String, dynamic>) {
          continue;
        }
        final profile = PaProfileSettings.fromJson(item);
        if (profile == null) {
          continue;
        }
        _profiles[profile.profileId] = profile;
      }

      final activeId = decoded['active_profile_id'];
      if (activeId is String && _profiles.containsKey(activeId)) {
        _activeProfileId = activeId;
      } else if (_profiles.isNotEmpty) {
        _activeProfileId = _profiles.keys.first;
      }

      if (_profiles.isNotEmpty) {
        _statusMessage =
            'Loaded ${_profiles.length} profile(s) from local storage.';
      }
    } catch (_) {
      _statusMessage =
          'Failed to load saved profiles; continuing with in-memory state.';
    }
  }

  void _saveToDiskSoon() {
    unawaited(_saveToDisk());
  }

  Future<void> _saveToDisk() async {
    final file = await _resolveStorageFile(createDir: true);
    if (file == null) {
      return;
    }

    final payload = {
      'version': _storageVersion,
      'active_profile_id': _activeProfileId,
      'profiles': _profiles.values.map((profile) => profile.toJson()).toList(),
    };

    try {
      await file.writeAsString(jsonEncode(payload));
    } catch (_) {
      _statusMessage = 'Failed to persist profile settings locally.';
      notifyListeners();
    }
  }

  Future<File?> _resolveStorageFile({required bool createDir}) async {
    try {
      final root = await getApplicationSupportDirectory();
      final dir = Directory('${root.path}/pa');
      if (createDir && !await dir.exists()) {
        await dir.create(recursive: true);
      }
      return File('${dir.path}/$_storageFileName');
    } catch (_) {
      return null;
    }
  }

  static String _newProfileId(String displayName) {
    final slug = _slugify(displayName);
    final stamp = DateTime.now().millisecondsSinceEpoch;
    return '$slug-$stamp';
  }

  static String _slugify(String input) {
    final lower = input.toLowerCase();
    final replaced = lower.replaceAll(RegExp(r'[^a-z0-9]+'), '-');
    final trimmed = replaced.replaceAll(RegExp(r'^-+|-+$'), '');
    if (trimmed.isEmpty) {
      return 'profile';
    }
    return trimmed;
  }
}
