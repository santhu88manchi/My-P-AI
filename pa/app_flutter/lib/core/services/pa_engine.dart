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
    _lastBindings = _bindings;
  }

  final PaBindings _bindings;
  String? _activeLlmSignature;
  bool _llmSessionLoaded = false;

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
        _activeLlmSignature = null;
        _llmSessionLoaded = false;
      }
      return code;
    } finally {
      malloc.free(pathPtr);
    }
  }

  int shutdown() {
    final code = _bindings.paShutdown();
    if (code == 0) {
      _activeLlmSignature = null;
      _llmSessionLoaded = false;
    }
    return code;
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

  int setRuntimeBackends({
    required String wakewordBackend,
    required String sttBackend,
    required String llmBackend,
    required String ttsBackend,
  }) {
    final wakewordPtr = wakewordBackend.toNativeUtf8();
    final sttPtr = sttBackend.toNativeUtf8();
    final llmPtr = llmBackend.toNativeUtf8();
    final ttsPtr = ttsBackend.toNativeUtf8();
    try {
      return _bindings.paRuntimeSetBackends(
        wakewordPtr,
        sttPtr,
        llmPtr,
        ttsPtr,
      );
    } finally {
      malloc.free(wakewordPtr);
      malloc.free(sttPtr);
      malloc.free(llmPtr);
      malloc.free(ttsPtr);
    }
  }

  int sttLoad({
    required String modelPath,
    required int threads,
    String languageHint = '',
  }) {
    final modelPtr = modelPath.toNativeUtf8();
    final hintPtr = languageHint.toNativeUtf8();
    try {
      return _bindings.paSttLoad(modelPtr, threads, hintPtr);
    } finally {
      malloc.free(modelPtr);
      malloc.free(hintPtr);
    }
  }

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
      final code = _bindings.paLlmLoad(modelPathPtr, threads, contextTokens);
      if (code == 0) {
        _llmSessionLoaded = true;
        _activeLlmSignature = _buildLlmSignature(
          modelPath: modelPath,
          threads: threads,
          contextTokens: contextTokens,
        );
      }
      return code;
    } finally {
      malloc.free(modelPathPtr);
    }
  }

  int llmUnload() {
    final code = _bindings.paLlmUnload();
    if (code == 0) {
      _llmSessionLoaded = false;
      _activeLlmSignature = null;
    }
    return code;
  }

  int llmCancel() => _bindings.paLlmCancel();

  int ensureLlmLoaded({
    required String modelPath,
    required int threads,
    required int contextTokens,
    bool forceReload = false,
  }) {
    if (modelPath.trim().isEmpty || threads <= 0 || contextTokens <= 0) {
      return 1;
    }

    final signature = _buildLlmSignature(
      modelPath: modelPath,
      threads: threads,
      contextTokens: contextTokens,
    );
    if (!forceReload && _llmSessionLoaded && _activeLlmSignature == signature) {
      return 0;
    }

    if (_llmSessionLoaded) {
      final unloadCode = llmUnload();
      if (unloadCode != 0) {
        return unloadCode;
      }
    }
    return llmLoad(
      modelPath: modelPath,
      threads: threads,
      contextTokens: contextTokens,
    );
  }

  void invalidateLlmSession({bool unloadNative = false}) {
    if (unloadNative && _llmSessionLoaded) {
      llmUnload();
    }
    _llmSessionLoaded = false;
    _activeLlmSignature = null;
  }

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

  int? learningExperienceCount() {
    final out = malloc<Int32>();
    try {
      final code = _bindings.paLearningGetExperienceCount(out);
      if (code != 0) {
        return null;
      }
      return out.value;
    } finally {
      malloc.free(out);
    }
  }

  PaLearningExperience? learningExperienceAt(int index) {
    if (index < 0) {
      return null;
    }
    final out = malloc<PaLearningExperienceNative>();
    try {
      final code = _bindings.paLearningGetExperienceAt(index, out);
      if (code != 0) {
        return null;
      }
      final experience = PaLearningExperience(
        userText: _toNullableString(out.ref.userText) ?? '',
        assistantText: _toNullableString(out.ref.assistantText) ?? '',
        language: _toNullableString(out.ref.language) ?? 'en',
        userFeedback: out.ref.userFeedback,
        timestampMs: out.ref.timestampMs,
      );
      _bindings.paLearningExperienceFree(out);
      return experience;
    } finally {
      malloc.free(out);
    }
  }

  int updateLearningExperience({
    required int index,
    required String userText,
    required String assistantText,
    required String language,
    int userFeedback = 0,
  }) {
    final userPtr = userText.toNativeUtf8();
    final assistantPtr = assistantText.toNativeUtf8();
    final languagePtr = language.toNativeUtf8();
    try {
      return _bindings.paLearningUpdateExperienceAt(
        index,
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

  int deleteLearningExperience(int index) {
    return _bindings.paLearningDeleteExperienceAt(index);
  }

  void dispose() {
    _eventCallback.close();
    _llmTokenCallback.close();
    _llmDoneCallback.close();
    _ttsAudioCallback.close();
    _events.close();
    _llmSessionLoaded = false;
    _activeLlmSignature = null;
    if (identical(_singleton, this)) {
      _singleton = null;
    }
  }

  static void _onNativeEvent(Pointer<PaEventNative> eventPtr, Pointer<Void> _) {
    if (eventPtr == nullptr) {
      return;
    }

    final engine = _singleton;
    final bindings = engine?._bindings ?? _lastBindings;
    if (bindings == null) {
      return;
    }

    try {
      if (engine == null) {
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
    } finally {
      bindings.paEventFree(eventPtr);
    }
  }

  static String? _toNullableString(Pointer<Utf8> ptr) {
    if (ptr == nullptr) {
      return null;
    }
    try {
      return ptr.toDartString();
    } catch (_) {
      return null;
    }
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

  static String _buildLlmSignature({
    required String modelPath,
    required int threads,
    required int contextTokens,
  }) {
    return '${modelPath.trim()}|$threads|$contextTokens';
  }

  static PaEngine? _singleton;
  static PaBindings? _lastBindings;

  static PaEngine singleton({PaBindings? bindings}) {
    _singleton ??= PaEngine(bindings: bindings);
    return _singleton!;
  }
}
