import 'dart:async';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../ffi/pa_bindings.dart';
import '../models/pa_event.dart';
import '../state_machine/pa_state.dart';

class PaEngine {
  PaEngine({PaBindings? bindings})
      : _bindings = bindings ?? PaBindings(PaBindings.loadLibrary()) {
    _eventCallback = NativeCallable<PaEventNativeCallback>.listener(
      _onNativeEvent,
    );
    _llmTokenCallback = NativeCallable<PaLlmTokenNativeCallback>.listener(
      _onLlmTokenNoop,
    );
    _llmDoneCallback = NativeCallable<PaLlmDoneNativeCallback>.listener(
      _onLlmDoneNoop,
    );
    _ttsAudioCallback = NativeCallable<PaTtsAudioNativeCallback>.listener(
      _onTtsAudioNoop,
    );
    _singleton ??= this;
  }

  final PaBindings _bindings;

  final _events = StreamController<PaEvent>.broadcast();
  late final NativeCallable<PaEventNativeCallback> _eventCallback;
  late final NativeCallable<PaLlmTokenNativeCallback> _llmTokenCallback;
  late final NativeCallable<PaLlmDoneNativeCallback> _llmDoneCallback;
  late final NativeCallable<PaTtsAudioNativeCallback> _ttsAudioCallback;

  Stream<PaEvent> get events => _events.stream;

  int init(String appDataPath) {
    final pathPtr = appDataPath.toNativeUtf8();
    try {
      final code = _bindings.paInit(pathPtr);
      if (code == 0) {
        _bindings.paSetEventCallback(_eventCallback.nativeFunction, nullptr);
      }
      return code;
    } finally {
      malloc.free(pathPtr);
    }
  }

  int shutdown() {
    return _bindings.paShutdown();
  }

  int profileOpen({required String profileId, required String keyHandle}) {
    final profilePtr = profileId.toNativeUtf8();
    final keyPtr = keyHandle.toNativeUtf8();
    try {
      return _bindings.paProfileOpen(profilePtr, keyPtr);
    } finally {
      malloc.free(profilePtr);
      malloc.free(keyPtr);
    }
  }

  int profileClose() => _bindings.paProfileClose();

  int wakewordStart({required int mode, required double sensitivity}) {
    return _bindings.paWakewordStart(mode, sensitivity);
  }

  int wakewordStop() => _bindings.paWakewordStop();

  int startListening() => _bindings.paPipelineStartListening();

  int stopListening() => _bindings.paPipelineStopListening();

  int interrupt() => _bindings.paPipelineInterrupt();

  PaSttResult? transcribeLastUtterance() {
    final out = malloc<PaSttResultNative>();
    try {
      final code = _bindings.paSttTranscribeLastUtterance(out);
      if (code != 0) {
        return null;
      }
      final result = PaSttResult(
        text: _toNullableString(out.ref.text) ?? '',
        language: _toNullableString(out.ref.language) ?? 'en',
        confidence: out.ref.confidence,
      );
      _bindings.paSttResultFree(out);
      return result;
    } finally {
      malloc.free(out);
    }
  }

  int llmLoad({
    required String modelPath,
    required int threads,
    required int contextTokens,
  }) {
    final modelPathPtr = modelPath.toNativeUtf8();
    try {
      return _bindings.paLlmLoad(modelPathPtr, threads, contextTokens);
    } finally {
      malloc.free(modelPathPtr);
    }
  }

  int llmUnload() => _bindings.paLlmUnload();

  int llmGenerate(String prompt) {
    final promptPtr = prompt.toNativeUtf8();
    try {
      return _bindings.paLlmGenerate(
        promptPtr,
        _llmTokenCallback.nativeFunction,
        _llmDoneCallback.nativeFunction,
        nullptr,
      );
    } finally {
      malloc.free(promptPtr);
    }
  }

  int ttsLoad({required String voicePackPath, required String lang}) {
    final voicePtr = voicePackPath.toNativeUtf8();
    final langPtr = lang.toNativeUtf8();
    try {
      return _bindings.paTtsLoad(voicePtr, langPtr);
    } finally {
      malloc.free(voicePtr);
      malloc.free(langPtr);
    }
  }

  int ttsStop() => _bindings.paTtsStop();

  int ttsSpeak(String text) {
    final textPtr = text.toNativeUtf8();
    try {
      return _bindings.paTtsSpeak(
        textPtr,
        _ttsAudioCallback.nativeFunction,
        nullptr,
      );
    } finally {
      malloc.free(textPtr);
    }
  }

  int setAdultMode(bool enabled) {
    return _bindings.paPolicySetAdultMode(enabled ? 1 : 0);
  }

  int setCustomSystemInstructions(String instructions) {
    final ptr = instructions.toNativeUtf8();
    try {
      return _bindings.paPolicySetCustomSystemInstructions(ptr);
    } finally {
      malloc.free(ptr);
    }
  }

  int clearCustomSystemInstructions() {
    return _bindings.paPolicyClearCustomSystemInstructions();
  }

  int importKnowledgeFile(String filePath) {
    final ptr = filePath.toNativeUtf8();
    try {
      return _bindings.paKnowledgeImportFile(ptr);
    } finally {
      malloc.free(ptr);
    }
  }

  int clearImportedKnowledge() => _bindings.paKnowledgeClearImported();

  int? importedKnowledgeCount() {
    final out = malloc<Int32>();
    try {
      final code = _bindings.paKnowledgeGetImportedCount(out);
      if (code != 0) {
        return null;
      }
      return out.value;
    } finally {
      malloc.free(out);
    }
  }

  int testTriggerWakeword() => _bindings.paTestTriggerWakeword();

  int testInjectAudioFrame(
    Int16List pcm, {
    required int sampleRateHz,
    required int channels,
  }) {
    if (pcm.isEmpty ||
        sampleRateHz <= 0 ||
        channels <= 0 ||
        pcm.length % channels != 0) {
      return 1;
    }
    final ptr = malloc<Int16>(pcm.length);
    try {
      ptr.asTypedList(pcm.length).setAll(0, pcm);
      return _bindings.paTestInjectAudioFrame(
        ptr,
        pcm.length ~/ channels,
        sampleRateHz,
        channels,
      );
    } finally {
      malloc.free(ptr);
    }
  }

  int setLearningEnabled(bool enabled) {
    return _bindings.paLearningSetEnabled(enabled ? 1 : 0);
  }

  int ingestLearningTurn({
    required String userText,
    required String assistantText,
    required String language,
    int userFeedback = 0,
  }) {
    final userPtr = userText.toNativeUtf8();
    final assistantPtr = assistantText.toNativeUtf8();
    final languagePtr = language.toNativeUtf8();
    try {
      return _bindings.paLearningIngestTurn(
        userPtr,
        assistantPtr,
        languagePtr,
        userFeedback,
      );
    } finally {
      malloc.free(userPtr);
      malloc.free(assistantPtr);
      malloc.free(languagePtr);
    }
  }

  PaLearningHint? getLearningHint({
    required String userText,
    required String language,
  }) {
    final userPtr = userText.toNativeUtf8();
    final languagePtr = language.toNativeUtf8();
    final out = malloc<PaLearningHintNative>();
    try {
      final code = _bindings.paLearningGetHint(userPtr, languagePtr, out);
      if (code != 0) {
        return null;
      }
      final hint = PaLearningHint(
        text: _toNullableString(out.ref.text) ?? '',
        language: _toNullableString(out.ref.language) ?? language,
        confidence: out.ref.confidence,
      );
      _bindings.paLearningHintFree(out);
      return hint;
    } finally {
      malloc.free(userPtr);
      malloc.free(languagePtr);
      malloc.free(out);
    }
  }

  void dispose() {
    _eventCallback.close();
    _llmTokenCallback.close();
    _llmDoneCallback.close();
    _ttsAudioCallback.close();
    _events.close();
    if (identical(_singleton, this)) {
      _singleton = null;
    }
  }

  static void _onNativeEvent(Pointer<PaEventNative> eventPtr, Pointer<Void> _) {
    final engine = _singleton;
    if (engine == null || eventPtr == nullptr) {
      return;
    }
    final event = eventPtr.ref;
    engine._events.add(
      PaEvent(
        type: paEventTypeFromNative(event.type),
        state: paStateFromNative(event.state),
        code: event.code,
        timestampMs: event.timestampMs,
        text: _toNullableString(event.text),
        language: _toNullableString(event.language),
      ),
    );
  }

  static String? _toNullableString(Pointer<Utf8> ptr) {
    if (ptr == nullptr) {
      return null;
    }
    return ptr.toDartString();
  }

  static void _onLlmTokenNoop(Pointer<Utf8> _, Pointer<Void> __) {}

  static void _onLlmDoneNoop(int _, Pointer<Utf8> __, Pointer<Void> ___) {}

  static void _onTtsAudioNoop(
    Pointer<Int16> _,
    int __,
    int ___,
    int ____,
    Pointer<Void> _____,
  ) {}

  static PaEngine? _singleton;

  static PaEngine singleton({PaBindings? bindings}) {
    _singleton ??= PaEngine(bindings: bindings);
    return _singleton!;
  }
}
