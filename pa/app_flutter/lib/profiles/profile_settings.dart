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
  const PaProfileSettings({
    required this.profileId,
    required this.displayName,
    required this.ageVerified,
    required this.adultModeEnabled,
    required this.learningEnabled,
    required this.wakewordMode,
    required this.customSystemInstructions,
  });

  final String profileId;
  final String displayName;
  final bool ageVerified;
  final bool adultModeEnabled;
  final bool learningEnabled;
  final int wakewordMode;
  final String customSystemInstructions;

  Map<String, Object> toJson() {
    return {
      'profile_id': profileId,
      'display_name': displayName,
      'age_verified': ageVerified,
      'adult_mode_enabled': adultModeEnabled,
      'learning_enabled': learningEnabled,
      'wakeword_mode': wakewordMode,
      'custom_system_instructions': customSystemInstructions,
    };
  }

  static PaProfileSettings? fromJson(Map<String, dynamic> json) {
    final profileId = json['profile_id'];
    final displayName = json['display_name'];
    final ageVerified = json['age_verified'];
    final adultModeEnabled = json['adult_mode_enabled'];
    final learningEnabled = json['learning_enabled'];
    final wakewordMode = json['wakeword_mode'];
    final customSystemInstructions = json['custom_system_instructions'];

    if (profileId is! String ||
        displayName is! String ||
        ageVerified is! bool ||
        adultModeEnabled is! bool ||
        learningEnabled is! bool ||
        wakewordMode is! int ||
        customSystemInstructions is! String) {
      return null;
    }

    return PaProfileSettings(
      profileId: profileId,
      displayName: displayName,
      ageVerified: ageVerified,
      adultModeEnabled: adultModeEnabled,
      learningEnabled: learningEnabled,
      wakewordMode: wakewordMode,
      customSystemInstructions: customSystemInstructions,
    );
  }

  PaProfileSettings copyWith({
    String? displayName,
    bool? ageVerified,
    bool? adultModeEnabled,
    bool? learningEnabled,
    int? wakewordMode,
    String? customSystemInstructions,
  }) {
    return PaProfileSettings(
      profileId: profileId,
      displayName: displayName ?? this.displayName,
      ageVerified: ageVerified ?? this.ageVerified,
      adultModeEnabled: adultModeEnabled ?? this.adultModeEnabled,
      learningEnabled: learningEnabled ?? this.learningEnabled,
      wakewordMode: wakewordMode ?? this.wakewordMode,
      customSystemInstructions:
          customSystemInstructions ?? this.customSystemInstructions,
    );
  }
}
