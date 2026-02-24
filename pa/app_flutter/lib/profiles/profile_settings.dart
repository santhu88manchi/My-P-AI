class PaWakewordMode {
  static const foregroundOnly = 1;
  static const background = 2;
  static const alwaysOn = 3;

  static const all = <int>[
    foregroundOnly,
    background,
    alwaysOn,
  ];

  static String label(int mode) {
    switch (mode) {
      case foregroundOnly:
        return 'Foreground only';
      case background:
        return 'Background listener';
      case alwaysOn:
        return 'Always-on';
      default:
        return 'Unknown';
    }
  }
}

class PaProfileSettings {
  static const defaultLlmModelPath = 'local-model.gguf';
  static const defaultLlmThreads = 4;
  static const defaultLlmContextTokens = 4096;
  static const defaultSttModelPath = 'builtin-fallback-stt';
  static const defaultSttThreads = 1;
  static const defaultWakewordSensitivity = 0.6;
  static const defaultWakewordBackend = 'builtin';
  static const defaultSttBackend = 'builtin';
  static const defaultLlmBackend = 'builtin';
  static const defaultTtsBackend = 'builtin';
  static const defaultTtsVoiceGender = 'female';
  static const defaultAutoSpeakResponses = false;
  static const defaultPreferredLanguage = 'en';
  static const defaultUiScalePreset = 'medium';
  static const supportedPreferredLanguages = <String>['en', 'hi', 'te'];
  static const supportedUiScalePresets = <String>['small', 'medium', 'large'];
  static const supportedTtsVoiceGenders = <String>['female', 'male'];

  static String normalizePreferredLanguage(String languageCode) {
    final normalized = languageCode.trim().toLowerCase();
    return supportedPreferredLanguages.contains(normalized)
        ? normalized
        : defaultPreferredLanguage;
  }

  static String normalizeUiScalePreset(String preset) {
    final normalized = preset.trim().toLowerCase();
    return supportedUiScalePresets.contains(normalized)
        ? normalized
        : defaultUiScalePreset;
  }

  static String normalizeTtsVoiceGender(String voiceGender) {
    final normalized = voiceGender.trim().toLowerCase();
    return supportedTtsVoiceGenders.contains(normalized)
        ? normalized
        : defaultTtsVoiceGender;
  }

  static String ttsVoiceGenderLabel(String voiceGender) {
    switch (normalizeTtsVoiceGender(voiceGender)) {
      case 'male':
        return 'Male';
      case 'female':
      default:
        return 'Female';
    }
  }

  static List<String> ttsVoicePackCandidates(
    String languageCode,
    String voiceGender,
  ) {
    final language = normalizePreferredLanguage(languageCode);
    final gender = normalizeTtsVoiceGender(voiceGender);
    final candidates = <String>[
      'voice-pack-$language-$gender.onnx',
      'voice-pack-$gender-$language.onnx',
      'voice-$language-$gender.onnx',
      'voice-pack-$language.onnx',
    ];
    final deduped = <String>[];
    for (final candidate in candidates) {
      if (!deduped.contains(candidate)) {
        deduped.add(candidate);
      }
    }
    return deduped;
  }

  static String uiScaleLabel(String preset) {
    switch (normalizeUiScalePreset(preset)) {
      case 'small':
        return 'Small';
      case 'large':
        return 'Large';
      case 'medium':
      default:
        return 'Medium';
    }
  }

  static double iconScaleFactor(String preset) {
    switch (normalizeUiScalePreset(preset)) {
      case 'small':
        return 0.88;
      case 'large':
        return 1.16;
      case 'medium':
      default:
        return 1.0;
    }
  }

  static double textScaleFactor(String preset) {
    switch (normalizeUiScalePreset(preset)) {
      case 'small':
        return 0.92;
      case 'large':
        return 1.1;
      case 'medium':
      default:
        return 1.0;
    }
  }

  const PaProfileSettings({
    required this.profileId,
    required this.displayName,
    required this.ageVerified,
    required this.adultModeEnabled,
    required this.learningEnabled,
    required this.wakewordMode,
    required this.wakewordSensitivity,
    required this.customSystemInstructions,
    required this.llmModelPath,
    required this.llmThreads,
    required this.llmContextTokens,
    required this.sttModelPath,
    required this.sttThreads,
    required this.wakewordBackend,
    required this.sttBackend,
    required this.llmBackend,
    required this.ttsBackend,
    required this.ttsVoiceGender,
    required this.autoSpeakResponses,
    required this.preferredLanguage,
    required this.uiScalePreset,
  });

  final String profileId;
  final String displayName;
  final bool ageVerified;
  final bool adultModeEnabled;
  final bool learningEnabled;
  final int wakewordMode;
  final double wakewordSensitivity;
  final String customSystemInstructions;
  final String llmModelPath;
  final int llmThreads;
  final int llmContextTokens;
  final String sttModelPath;
  final int sttThreads;
  final String wakewordBackend;
  final String sttBackend;
  final String llmBackend;
  final String ttsBackend;
  final String ttsVoiceGender;
  final bool autoSpeakResponses;
  final String preferredLanguage;
  final String uiScalePreset;

  Map<String, Object> toJson() {
    return {
      'profile_id': profileId,
      'display_name': displayName,
      'age_verified': ageVerified,
      'adult_mode_enabled': adultModeEnabled,
      'learning_enabled': learningEnabled,
      'wakeword_mode': wakewordMode,
      'wakeword_sensitivity': wakewordSensitivity,
      'custom_system_instructions': customSystemInstructions,
      'llm_model_path': llmModelPath,
      'llm_threads': llmThreads,
      'llm_context_tokens': llmContextTokens,
      'stt_model_path': sttModelPath,
      'stt_threads': sttThreads,
      'wakeword_backend': wakewordBackend,
      'stt_backend': sttBackend,
      'llm_backend': llmBackend,
      'tts_backend': ttsBackend,
      'tts_voice_gender': ttsVoiceGender,
      'auto_speak_responses': autoSpeakResponses,
      'preferred_language': preferredLanguage,
      'ui_scale_preset': uiScalePreset,
    };
  }

  static PaProfileSettings? fromJson(Map<String, dynamic> json) {
    final profileId = json['profile_id'];
    final displayName = json['display_name'];
    final ageVerified = json['age_verified'];
    final adultModeEnabled = json['adult_mode_enabled'];
    final learningEnabled = json['learning_enabled'];
    final wakewordMode = json['wakeword_mode'];
    final wakewordSensitivity = json['wakeword_sensitivity'];
    final customSystemInstructions = json['custom_system_instructions'];
    final llmModelPath = json['llm_model_path'];
    final llmThreads = json['llm_threads'];
    final llmContextTokens = json['llm_context_tokens'];
    final sttModelPath = json['stt_model_path'];
    final sttThreads = json['stt_threads'];
    final wakewordBackend = json['wakeword_backend'];
    final sttBackend = json['stt_backend'];
    final llmBackend = json['llm_backend'];
    final ttsBackend = json['tts_backend'];
    final ttsVoiceGender = json['tts_voice_gender'];
    final autoSpeakResponses = json['auto_speak_responses'];
    final preferredLanguage = json['preferred_language'];
    final uiScalePreset = json['ui_scale_preset'];

    if (profileId is! String ||
        displayName is! String ||
        ageVerified is! bool ||
        adultModeEnabled is! bool ||
        learningEnabled is! bool ||
        wakewordMode is! int ||
        customSystemInstructions is! String) {
      return null;
    }

    final parsedWakewordSensitivity = wakewordSensitivity is num &&
            wakewordSensitivity > 0.0 &&
            wakewordSensitivity <= 1.0
        ? wakewordSensitivity.toDouble()
        : defaultWakewordSensitivity;
    final parsedLlmModelPath =
        llmModelPath is String && llmModelPath.trim().isNotEmpty
            ? llmModelPath.trim()
            : defaultLlmModelPath;
    final parsedLlmThreads =
        llmThreads is int && llmThreads > 0 ? llmThreads : defaultLlmThreads;
    final parsedLlmContextTokens =
        llmContextTokens is int && llmContextTokens > 0
            ? llmContextTokens
            : defaultLlmContextTokens;
    final parsedSttModelPath =
        sttModelPath is String && sttModelPath.trim().isNotEmpty
            ? sttModelPath.trim()
            : defaultSttModelPath;
    final parsedSttThreads =
        sttThreads is int && sttThreads > 0 ? sttThreads : defaultSttThreads;

    final parsedWakewordBackend =
        wakewordBackend is String && wakewordBackend.trim().isNotEmpty
            ? wakewordBackend.trim()
            : defaultWakewordBackend;
    final parsedSttBackend =
        sttBackend is String && sttBackend.trim().isNotEmpty
            ? sttBackend.trim()
            : defaultSttBackend;
    final parsedLlmBackend =
        llmBackend is String && llmBackend.trim().isNotEmpty
            ? llmBackend.trim()
            : defaultLlmBackend;
    final parsedTtsBackend =
        ttsBackend is String && ttsBackend.trim().isNotEmpty
            ? ttsBackend.trim()
            : defaultTtsBackend;
    final parsedTtsVoiceGender = ttsVoiceGender is String
        ? normalizeTtsVoiceGender(ttsVoiceGender)
        : defaultTtsVoiceGender;
    final parsedAutoSpeakResponses = autoSpeakResponses is bool
        ? autoSpeakResponses
        : defaultAutoSpeakResponses;
    final parsedPreferredLanguage = preferredLanguage is String
        ? normalizePreferredLanguage(preferredLanguage)
        : defaultPreferredLanguage;
    final parsedUiScalePreset = uiScalePreset is String
        ? normalizeUiScalePreset(uiScalePreset)
        : defaultUiScalePreset;

    return PaProfileSettings(
      profileId: profileId,
      displayName: displayName,
      ageVerified: ageVerified,
      adultModeEnabled: adultModeEnabled,
      learningEnabled: learningEnabled,
      wakewordMode: wakewordMode,
      wakewordSensitivity: parsedWakewordSensitivity,
      customSystemInstructions: customSystemInstructions,
      llmModelPath: parsedLlmModelPath,
      llmThreads: parsedLlmThreads,
      llmContextTokens: parsedLlmContextTokens,
      sttModelPath: parsedSttModelPath,
      sttThreads: parsedSttThreads,
      wakewordBackend: parsedWakewordBackend,
      sttBackend: parsedSttBackend,
      llmBackend: parsedLlmBackend,
      ttsBackend: parsedTtsBackend,
      ttsVoiceGender: parsedTtsVoiceGender,
      autoSpeakResponses: parsedAutoSpeakResponses,
      preferredLanguage: parsedPreferredLanguage,
      uiScalePreset: parsedUiScalePreset,
    );
  }

  PaProfileSettings copyWith({
    String? displayName,
    bool? ageVerified,
    bool? adultModeEnabled,
    bool? learningEnabled,
    int? wakewordMode,
    double? wakewordSensitivity,
    String? customSystemInstructions,
    String? llmModelPath,
    int? llmThreads,
    int? llmContextTokens,
    String? sttModelPath,
    int? sttThreads,
    String? wakewordBackend,
    String? sttBackend,
    String? llmBackend,
    String? ttsBackend,
    String? ttsVoiceGender,
    bool? autoSpeakResponses,
    String? preferredLanguage,
    String? uiScalePreset,
  }) {
    return PaProfileSettings(
      profileId: profileId,
      displayName: displayName ?? this.displayName,
      ageVerified: ageVerified ?? this.ageVerified,
      adultModeEnabled: adultModeEnabled ?? this.adultModeEnabled,
      learningEnabled: learningEnabled ?? this.learningEnabled,
      wakewordMode: wakewordMode ?? this.wakewordMode,
      wakewordSensitivity: wakewordSensitivity ?? this.wakewordSensitivity,
      customSystemInstructions:
          customSystemInstructions ?? this.customSystemInstructions,
      llmModelPath: llmModelPath ?? this.llmModelPath,
      llmThreads: llmThreads ?? this.llmThreads,
      llmContextTokens: llmContextTokens ?? this.llmContextTokens,
      sttModelPath: sttModelPath ?? this.sttModelPath,
      sttThreads: sttThreads ?? this.sttThreads,
      wakewordBackend: wakewordBackend ?? this.wakewordBackend,
      sttBackend: sttBackend ?? this.sttBackend,
      llmBackend: llmBackend ?? this.llmBackend,
      ttsBackend: ttsBackend ?? this.ttsBackend,
      ttsVoiceGender: ttsVoiceGender ?? this.ttsVoiceGender,
      autoSpeakResponses: autoSpeakResponses ?? this.autoSpeakResponses,
      preferredLanguage: preferredLanguage ?? this.preferredLanguage,
      uiScalePreset: uiScalePreset ?? this.uiScalePreset,
    );
  }
}
