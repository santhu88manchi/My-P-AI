import '../state_machine/pa_state.dart';

enum PaEventType {
  wakewordDetected,
  vadSpeechStart,
  vadSpeechEnd,
  sttPartial,
  sttFinal,
  llmToken,
  llmDone,
  ttsStarted,
  ttsStopped,
  error,
  stateChanged,
  unknown,
}

PaEventType paEventTypeFromNative(int value) {
  switch (value) {
    case 1:
      return PaEventType.wakewordDetected;
    case 2:
      return PaEventType.vadSpeechStart;
    case 3:
      return PaEventType.vadSpeechEnd;
    case 4:
      return PaEventType.sttPartial;
    case 5:
      return PaEventType.sttFinal;
    case 6:
      return PaEventType.llmToken;
    case 7:
      return PaEventType.llmDone;
    case 8:
      return PaEventType.ttsStarted;
    case 9:
      return PaEventType.ttsStopped;
    case 10:
      return PaEventType.error;
    case 11:
      return PaEventType.stateChanged;
    default:
      return PaEventType.unknown;
  }
}

class PaEvent {
  PaEvent({
    required this.type,
    required this.state,
    required this.code,
    required this.timestampMs,
    this.text,
    this.language,
  });

  final PaEventType type;
  final PaState state;
  final int code;
  final int timestampMs;
  final String? text;
  final String? language;
}

class PaSttResult {
  const PaSttResult({
    required this.text,
    required this.language,
    required this.confidence,
  });

  final String text;
  final String language;
  final double confidence;
}

class PaLearningHint {
  const PaLearningHint({
    required this.text,
    required this.language,
    required this.confidence,
  });

  final String text;
  final String language;
  final double confidence;
}

class PaLearningExperience {
  const PaLearningExperience({
    required this.userText,
    required this.assistantText,
    required this.language,
    required this.userFeedback,
    required this.timestampMs,
  });

  final String userText;
  final String assistantText;
  final String language;
  final int userFeedback;
  final int timestampMs;
}
