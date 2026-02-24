import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

// ignore_for_file: library_private_types_in_public_api

final class PaEventNative extends Struct {
  @Int32()
  external int type;

  @Int32()
  external int state;

  @Int32()
  external int code;

  external Pointer<Utf8> text;

  external Pointer<Utf8> language;

  @Int64()
  external int timestampMs;
}

final class PaSttResultNative extends Struct {
  external Pointer<Utf8> text;

  external Pointer<Utf8> language;

  @Float()
  external double confidence;
}

final class PaLearningHintNative extends Struct {
  external Pointer<Utf8> text;

  external Pointer<Utf8> language;

  @Float()
  external double confidence;
}

final class PaLearningExperienceNative extends Struct {
  external Pointer<Utf8> userText;

  external Pointer<Utf8> assistantText;

  external Pointer<Utf8> language;

  @Int32()
  external int userFeedback;

  @Int64()
  external int timestampMs;
}

typedef _PaInitNative = Int32 Function(Pointer<Utf8> appDataPath);
typedef _PaInitDart = int Function(Pointer<Utf8> appDataPath);

typedef _PaShutdownNative = Int32 Function();
typedef _PaShutdownDart = int Function();

typedef _PaProfileOpenNative = Int32 Function(
  Pointer<Utf8> profileId,
  Pointer<Utf8> encryptionKeyHandle,
);
typedef _PaProfileOpenDart = int Function(
  Pointer<Utf8> profileId,
  Pointer<Utf8> encryptionKeyHandle,
);

typedef _PaProfileCloseNative = Int32 Function();
typedef _PaProfileCloseDart = int Function();

typedef _PaWakewordStartNative = Int32 Function(Int32 mode, Float sensitivity);
typedef _PaWakewordStartDart = int Function(int mode, double sensitivity);

typedef _PaWakewordStopNative = Int32 Function();
typedef _PaWakewordStopDart = int Function();

typedef _PaPipelineStartListeningNative = Int32 Function();
typedef _PaPipelineStartListeningDart = int Function();

typedef _PaPipelineStopListeningNative = Int32 Function();
typedef _PaPipelineStopListeningDart = int Function();

typedef _PaPipelineInterruptNative = Int32 Function();
typedef _PaPipelineInterruptDart = int Function();

typedef _PaRuntimeSetBackendsNative = Int32 Function(
  Pointer<Utf8> wakewordBackend,
  Pointer<Utf8> sttBackend,
  Pointer<Utf8> llmBackend,
  Pointer<Utf8> ttsBackend,
);
typedef _PaRuntimeSetBackendsDart = int Function(
  Pointer<Utf8> wakewordBackend,
  Pointer<Utf8> sttBackend,
  Pointer<Utf8> llmBackend,
  Pointer<Utf8> ttsBackend,
);

typedef _PaSttLoadNative = Int32 Function(
  Pointer<Utf8> modelPath,
  Int32 threads,
  Pointer<Utf8> languageHint,
);
typedef _PaSttLoadDart = int Function(
  Pointer<Utf8> modelPath,
  int threads,
  Pointer<Utf8> languageHint,
);

typedef _PaSttTranscribeLastUtteranceNative = Int32 Function(
  Pointer<PaSttResultNative> outResult,
);
typedef _PaSttTranscribeLastUtteranceDart = int Function(
  Pointer<PaSttResultNative> outResult,
);

typedef _PaSttResultFreeNative = Void Function(Pointer<PaSttResultNative>);
typedef _PaSttResultFreeDart = void Function(Pointer<PaSttResultNative>);

typedef _PaLlmLoadNative = Int32 Function(
  Pointer<Utf8> modelPath,
  Int32 threads,
  Int32 contextTokens,
);
typedef _PaLlmLoadDart = int Function(
  Pointer<Utf8> modelPath,
  int threads,
  int contextTokens,
);

typedef _PaLlmUnloadNative = Int32 Function();
typedef _PaLlmUnloadDart = int Function();

typedef _PaLlmCancelNative = Int32 Function();
typedef _PaLlmCancelDart = int Function();

typedef PaLlmTokenNativeCallback = Void Function(
  Pointer<Utf8> token,
  Pointer<Void> userData,
);
typedef PaLlmDoneNativeCallback = Void Function(
  Int32 statusCode,
  Pointer<Utf8> finalText,
  Pointer<Void> userData,
);

typedef _PaLlmGenerateNative = Int32 Function(
  Pointer<Utf8> prompt,
  Pointer<NativeFunction<PaLlmTokenNativeCallback>> streamCb,
  Pointer<NativeFunction<PaLlmDoneNativeCallback>> doneCb,
  Pointer<Void> userData,
);
typedef _PaLlmGenerateDart = int Function(
  Pointer<Utf8> prompt,
  Pointer<NativeFunction<PaLlmTokenNativeCallback>> streamCb,
  Pointer<NativeFunction<PaLlmDoneNativeCallback>> doneCb,
  Pointer<Void> userData,
);

typedef _PaTtsLoadNative = Int32 Function(
  Pointer<Utf8> voicePackPath,
  Pointer<Utf8> lang,
);
typedef _PaTtsLoadDart = int Function(
  Pointer<Utf8> voicePackPath,
  Pointer<Utf8> lang,
);

typedef PaTtsAudioNativeCallback = Void Function(
  Pointer<Int16> pcm,
  Int32 frames,
  Int32 sampleRateHz,
  Int32 channels,
  Pointer<Void> userData,
);

typedef _PaTtsSpeakNative = Int32 Function(
  Pointer<Utf8> text,
  Pointer<NativeFunction<PaTtsAudioNativeCallback>> streamAudioCb,
  Pointer<Void> userData,
);
typedef _PaTtsSpeakDart = int Function(
  Pointer<Utf8> text,
  Pointer<NativeFunction<PaTtsAudioNativeCallback>> streamAudioCb,
  Pointer<Void> userData,
);

typedef _PaTtsStopNative = Int32 Function();
typedef _PaTtsStopDart = int Function();

typedef _PaLearningSetEnabledNative = Int32 Function(Int32 enabled);
typedef _PaLearningSetEnabledDart = int Function(int enabled);

typedef _PaLearningIngestTurnNative = Int32 Function(
  Pointer<Utf8> userText,
  Pointer<Utf8> assistantText,
  Pointer<Utf8> language,
  Int32 userFeedback,
);
typedef _PaLearningIngestTurnDart = int Function(
  Pointer<Utf8> userText,
  Pointer<Utf8> assistantText,
  Pointer<Utf8> language,
  int userFeedback,
);

typedef _PaLearningGetHintNative = Int32 Function(
  Pointer<Utf8> userText,
  Pointer<Utf8> language,
  Pointer<PaLearningHintNative> outHint,
);
typedef _PaLearningGetHintDart = int Function(
  Pointer<Utf8> userText,
  Pointer<Utf8> language,
  Pointer<PaLearningHintNative> outHint,
);

typedef _PaLearningHintFreeNative = Void Function(
    Pointer<PaLearningHintNative>);
typedef _PaLearningHintFreeDart = void Function(Pointer<PaLearningHintNative>);

typedef _PaLearningGetExperienceCountNative = Int32 Function(
    Pointer<Int32> outCount);
typedef _PaLearningGetExperienceCountDart = int Function(
    Pointer<Int32> outCount);

typedef _PaLearningGetExperienceAtNative = Int32 Function(
  Int32 index,
  Pointer<PaLearningExperienceNative> outExperience,
);
typedef _PaLearningGetExperienceAtDart = int Function(
  int index,
  Pointer<PaLearningExperienceNative> outExperience,
);

typedef _PaLearningUpdateExperienceAtNative = Int32 Function(
  Int32 index,
  Pointer<Utf8> userText,
  Pointer<Utf8> assistantText,
  Pointer<Utf8> language,
  Int32 userFeedback,
);
typedef _PaLearningUpdateExperienceAtDart = int Function(
  int index,
  Pointer<Utf8> userText,
  Pointer<Utf8> assistantText,
  Pointer<Utf8> language,
  int userFeedback,
);

typedef _PaLearningDeleteExperienceAtNative = Int32 Function(Int32 index);
typedef _PaLearningDeleteExperienceAtDart = int Function(int index);

typedef _PaLearningExperienceFreeNative = Void Function(
    Pointer<PaLearningExperienceNative> experience);
typedef _PaLearningExperienceFreeDart = void Function(
    Pointer<PaLearningExperienceNative> experience);

typedef _PaPolicySetAdultModeNative = Int32 Function(Int32 enabled);
typedef _PaPolicySetAdultModeDart = int Function(int enabled);

typedef _PaPolicySetCustomSystemInstructionsNative = Int32 Function(
  Pointer<Utf8> instructions,
);
typedef _PaPolicySetCustomSystemInstructionsDart = int Function(
  Pointer<Utf8> instructions,
);

typedef _PaPolicyClearCustomSystemInstructionsNative = Int32 Function();
typedef _PaPolicyClearCustomSystemInstructionsDart = int Function();

typedef _PaKnowledgeImportFileNative = Int32 Function(Pointer<Utf8> filePath);
typedef _PaKnowledgeImportFileDart = int Function(Pointer<Utf8> filePath);

typedef _PaKnowledgeClearImportedNative = Int32 Function();
typedef _PaKnowledgeClearImportedDart = int Function();

typedef _PaKnowledgeGetImportedCountNative = Int32 Function(
    Pointer<Int32> outCount);
typedef _PaKnowledgeGetImportedCountDart = int Function(
    Pointer<Int32> outCount);

typedef PaEventNativeCallback = Void Function(
  Pointer<PaEventNative> event,
  Pointer<Void> userData,
);

typedef _PaSetEventCallbackNative = Int32 Function(
  Pointer<NativeFunction<PaEventNativeCallback>> cb,
  Pointer<Void> userData,
);
typedef _PaSetEventCallbackDart = int Function(
  Pointer<NativeFunction<PaEventNativeCallback>> cb,
  Pointer<Void> userData,
);

typedef _PaEventFreeNative = Void Function(Pointer<PaEventNative> event);
typedef _PaEventFreeDart = void Function(Pointer<PaEventNative> event);

typedef _PaTestInjectAudioFrameNative = Int32 Function(
  Pointer<Int16> pcm,
  Int32 frames,
  Int32 sampleRateHz,
  Int32 channels,
);
typedef _PaTestInjectAudioFrameDart = int Function(
  Pointer<Int16> pcm,
  int frames,
  int sampleRateHz,
  int channels,
);

typedef _PaTestTriggerWakewordNative = Int32 Function();
typedef _PaTestTriggerWakewordDart = int Function();

class PaBindings {
  PaBindings(DynamicLibrary lib)
      : paInit = lib.lookupFunction<_PaInitNative, _PaInitDart>('pa_init'),
        paShutdown = lib.lookupFunction<_PaShutdownNative, _PaShutdownDart>(
          'pa_shutdown',
        ),
        paProfileOpen =
            lib.lookupFunction<_PaProfileOpenNative, _PaProfileOpenDart>(
          'pa_profile_open',
        ),
        paProfileClose =
            lib.lookupFunction<_PaProfileCloseNative, _PaProfileCloseDart>(
          'pa_profile_close',
        ),
        paWakewordStart =
            lib.lookupFunction<_PaWakewordStartNative, _PaWakewordStartDart>(
          'pa_wakeword_start',
        ),
        paWakewordStop =
            lib.lookupFunction<_PaWakewordStopNative, _PaWakewordStopDart>(
          'pa_wakeword_stop',
        ),
        paPipelineStartListening = lib.lookupFunction<
            _PaPipelineStartListeningNative,
            _PaPipelineStartListeningDart>('pa_pipeline_start_listening'),
        paPipelineStopListening = lib.lookupFunction<
            _PaPipelineStopListeningNative,
            _PaPipelineStopListeningDart>('pa_pipeline_stop_listening'),
        paPipelineInterrupt = lib.lookupFunction<_PaPipelineInterruptNative,
            _PaPipelineInterruptDart>('pa_pipeline_interrupt'),
        paRuntimeSetBackends = lib.lookupFunction<_PaRuntimeSetBackendsNative,
            _PaRuntimeSetBackendsDart>('pa_runtime_set_backends'),
        paSttLoad = lib.lookupFunction<_PaSttLoadNative, _PaSttLoadDart>(
          'pa_stt_load',
        ),
        paSttTranscribeLastUtterance = lib.lookupFunction<
                _PaSttTranscribeLastUtteranceNative,
                _PaSttTranscribeLastUtteranceDart>(
            'pa_stt_transcribe_last_utterance'),
        paSttResultFree =
            lib.lookupFunction<_PaSttResultFreeNative, _PaSttResultFreeDart>(
                'pa_stt_result_free'),
        paLlmLoad = lib.lookupFunction<_PaLlmLoadNative, _PaLlmLoadDart>(
          'pa_llm_load',
        ),
        paLlmUnload = lib.lookupFunction<_PaLlmUnloadNative, _PaLlmUnloadDart>(
          'pa_llm_unload',
        ),
        paLlmCancel = lib.lookupFunction<_PaLlmCancelNative, _PaLlmCancelDart>(
          'pa_llm_cancel',
        ),
        paLlmGenerate =
            lib.lookupFunction<_PaLlmGenerateNative, _PaLlmGenerateDart>(
                'pa_llm_generate'),
        paTtsLoad = lib.lookupFunction<_PaTtsLoadNative, _PaTtsLoadDart>(
          'pa_tts_load',
        ),
        paTtsSpeak = lib.lookupFunction<_PaTtsSpeakNative, _PaTtsSpeakDart>(
          'pa_tts_speak',
        ),
        paTtsStop = lib.lookupFunction<_PaTtsStopNative, _PaTtsStopDart>(
          'pa_tts_stop',
        ),
        paLearningSetEnabled = lib.lookupFunction<_PaLearningSetEnabledNative,
            _PaLearningSetEnabledDart>('pa_learning_set_enabled'),
        paLearningIngestTurn = lib.lookupFunction<_PaLearningIngestTurnNative,
            _PaLearningIngestTurnDart>('pa_learning_ingest_turn'),
        paLearningGetHint = lib.lookupFunction<_PaLearningGetHintNative,
            _PaLearningGetHintDart>('pa_learning_get_hint'),
        paLearningHintFree = lib.lookupFunction<_PaLearningHintFreeNative,
            _PaLearningHintFreeDart>('pa_learning_hint_free'),
        paLearningGetExperienceCount = lib.lookupFunction<
                _PaLearningGetExperienceCountNative,
                _PaLearningGetExperienceCountDart>(
            'pa_learning_get_experience_count'),
        paLearningGetExperienceAt = lib.lookupFunction<
            _PaLearningGetExperienceAtNative,
            _PaLearningGetExperienceAtDart>('pa_learning_get_experience_at'),
        paLearningUpdateExperienceAt = lib.lookupFunction<
                _PaLearningUpdateExperienceAtNative,
                _PaLearningUpdateExperienceAtDart>(
            'pa_learning_update_experience_at'),
        paLearningDeleteExperienceAt = lib.lookupFunction<
                _PaLearningDeleteExperienceAtNative,
                _PaLearningDeleteExperienceAtDart>(
            'pa_learning_delete_experience_at'),
        paLearningExperienceFree = lib.lookupFunction<
            _PaLearningExperienceFreeNative,
            _PaLearningExperienceFreeDart>('pa_learning_experience_free'),
        paPolicySetAdultMode = lib.lookupFunction<_PaPolicySetAdultModeNative,
            _PaPolicySetAdultModeDart>('pa_policy_set_adult_mode'),
        paPolicySetCustomSystemInstructions = lib.lookupFunction<
                _PaPolicySetCustomSystemInstructionsNative,
                _PaPolicySetCustomSystemInstructionsDart>(
            'pa_policy_set_custom_system_instructions'),
        paPolicyClearCustomSystemInstructions = lib.lookupFunction<
                _PaPolicyClearCustomSystemInstructionsNative,
                _PaPolicyClearCustomSystemInstructionsDart>(
            'pa_policy_clear_custom_system_instructions'),
        paKnowledgeImportFile = lib.lookupFunction<_PaKnowledgeImportFileNative,
            _PaKnowledgeImportFileDart>('pa_knowledge_import_file'),
        paKnowledgeClearImported = lib.lookupFunction<
            _PaKnowledgeClearImportedNative,
            _PaKnowledgeClearImportedDart>('pa_knowledge_clear_imported'),
        paKnowledgeGetImportedCount = lib.lookupFunction<
                _PaKnowledgeGetImportedCountNative,
                _PaKnowledgeGetImportedCountDart>(
            'pa_knowledge_get_imported_count'),
        paSetEventCallback = lib.lookupFunction<_PaSetEventCallbackNative,
            _PaSetEventCallbackDart>('pa_set_event_callback'),
        paEventFree = lib.lookupFunction<_PaEventFreeNative, _PaEventFreeDart>(
            'pa_event_free'),
        paTestInjectAudioFrame = lib.lookupFunction<
            _PaTestInjectAudioFrameNative,
            _PaTestInjectAudioFrameDart>('pa_test_inject_audio_frame'),
        paTestTriggerWakeword = lib.lookupFunction<_PaTestTriggerWakewordNative,
            _PaTestTriggerWakewordDart>('pa_test_trigger_wakeword');

  final _PaInitDart paInit;
  final _PaShutdownDart paShutdown;

  final _PaProfileOpenDart paProfileOpen;
  final _PaProfileCloseDart paProfileClose;

  final _PaWakewordStartDart paWakewordStart;
  final _PaWakewordStopDart paWakewordStop;

  final _PaPipelineStartListeningDart paPipelineStartListening;
  final _PaPipelineStopListeningDart paPipelineStopListening;
  final _PaPipelineInterruptDart paPipelineInterrupt;

  final _PaRuntimeSetBackendsDart paRuntimeSetBackends;
  final _PaSttLoadDart paSttLoad;
  final _PaSttTranscribeLastUtteranceDart paSttTranscribeLastUtterance;
  final _PaSttResultFreeDart paSttResultFree;

  final _PaLlmLoadDart paLlmLoad;
  final _PaLlmUnloadDart paLlmUnload;
  final _PaLlmCancelDart paLlmCancel;
  final _PaLlmGenerateDart paLlmGenerate;

  final _PaTtsLoadDart paTtsLoad;
  final _PaTtsSpeakDart paTtsSpeak;
  final _PaTtsStopDart paTtsStop;

  final _PaLearningSetEnabledDart paLearningSetEnabled;
  final _PaLearningIngestTurnDart paLearningIngestTurn;
  final _PaLearningGetHintDart paLearningGetHint;
  final _PaLearningHintFreeDart paLearningHintFree;
  final _PaLearningGetExperienceCountDart paLearningGetExperienceCount;
  final _PaLearningGetExperienceAtDart paLearningGetExperienceAt;
  final _PaLearningUpdateExperienceAtDart paLearningUpdateExperienceAt;
  final _PaLearningDeleteExperienceAtDart paLearningDeleteExperienceAt;
  final _PaLearningExperienceFreeDart paLearningExperienceFree;

  final _PaPolicySetAdultModeDart paPolicySetAdultMode;
  final _PaPolicySetCustomSystemInstructionsDart
      paPolicySetCustomSystemInstructions;
  final _PaPolicyClearCustomSystemInstructionsDart
      paPolicyClearCustomSystemInstructions;
  final _PaKnowledgeImportFileDart paKnowledgeImportFile;
  final _PaKnowledgeClearImportedDart paKnowledgeClearImported;
  final _PaKnowledgeGetImportedCountDart paKnowledgeGetImportedCount;

  final _PaSetEventCallbackDart paSetEventCallback;
  final _PaEventFreeDart paEventFree;
  final _PaTestInjectAudioFrameDart paTestInjectAudioFrame;
  final _PaTestTriggerWakewordDart paTestTriggerWakeword;

  static DynamicLibrary loadLibrary() {
    if (Platform.isAndroid) {
      return DynamicLibrary.open('libpa_native_core.so');
    }
    if (Platform.isIOS) {
      return DynamicLibrary.process();
    }
    throw UnsupportedError('PA engine is only supported on Android and iOS.');
  }
}
