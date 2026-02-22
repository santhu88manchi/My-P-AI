# Phase 0 PR Plan (Android + iOS)

## PR 1: Repo Bootstrap + FFI Contract
- Create monorepo layout (`app_flutter`, `native_core`, `assets_manifest`).
- Add `pa_api.h` + stub `pa_api.cpp` and `CMakeLists.txt`.
- Add Flutter FFI bindings (`pa_bindings.dart`) and `PaEngine` wrapper.
- Output: builds compile and functions resolve through FFI.

## PR 2: Audio Ingest + VAD + Ring Buffer
- Implement `audio_capture`, `vad`, `audio_ring_buffer` modules in `native_core/src/audio`.
- Emit `PA_EVENT_VAD_SPEECH_START/END` events.
- Add smoke tests for ring buffer bounds and VAD transitions.
- Output: pipeline can detect speech segments in realtime.

## PR 3: Wake word Engine Integration
- Implement `wakeword_engine` module with mode handling (foreground/background/always-on).
- Emit `PA_EVENT_WAKEWORD_DETECTED` and transition to `LISTENING`.
- Wire Android foreground service scaffold; iOS best-effort lifecycle handling.
- Output: wake-word trigger enters capture flow reliably.

## PR 4: STT (whisper.cpp) + Language Detect
- Implement `stt_engine` and `lang_detect` wrappers.
- Wire `pa_stt_transcribe_last_utterance` to ring-buffer utterance extraction.
- Emit partial/final transcript events with `te|hi|en` language.
- Output: speech-to-text with detected response language.

## PR 5: LLM Streaming (llama.cpp)
- Implement `llm_engine` and `prompt_context` with system gating rules.
- Add token streaming callback and `PA_EVENT_LLM_TOKEN`/`PA_EVENT_LLM_DONE`.
- Validate no-hallucination fallback when retrieval is empty.
- Validate non-refusal behavior: always provide a best-effort answer while obeying three laws + honesty.
- Output: low-latency token stream for realtime response UX.

## PR 6: TTS Streaming (Piper) + Early Speak
- Implement `tts_engine` and `tts_streamer` for language-specific voice packs.
- Trigger TTS at first sentence boundary while tokens continue.
- Emit `PA_EVENT_TTS_STARTED/STOPPED`.
- Output: streaming spoken responses in matching language.

## PR 7: Native Voice Pipeline State Machine
- Implement `voice_pipeline` state machine in native.
- Encode transitions: `IDLE -> HOTWORD_ARMED -> LISTENING -> TRANSCRIBING -> THINKING -> SPEAKING`.
- Implement barge-in: speaking speech-start event causes immediate `INTERRUPTED -> LISTENING`.
- Output: Mode B conversational behavior.

## PR 8: Flutter UX Wiring + Onboarding
- Build onboarding for wakeword mode + profile creation.
- Build chat/voice view that reacts to event stream.
- Add settings toggle `learningEnabled=true` (hook only, no extraction yet).
- Add per-profile adult mode and custom-instruction controls in Settings.
- Persist profile/settings locally on device.
- Show realtime STT/token/TTS event stream in chat for debugging and UX feedback.
- Persist chat/event history per profile and restore on app launch.
- Output: end-to-end demo path from wakeword to spoken response.

## PR 9: Platform Stabilization + First Build
- Android: ABI packaging, service permissions, audio focus handling.
- iOS: AVAudioSession tuning, framework packaging, background capability labels.
- Run latency and interruption checks on device matrix.
- Output: first installable Android + iOS offline build.

## PR 10: Developmental Learning Loop
- Persist experiences per profile from each user/assistant turn.
- Add correction-first update path (explicit user corrections increase confidence).
- Inject top experience hint into prompt context before generation.
- Expose memory timeline in UI for review/edit/delete.
- Output: assistant behavior improves over repeated conversations like child learning.

## PR 11: Adult Customization Controls
- Add onboarding age gate and explicit 18+ legal consent flow.
- Add settings for adult mode and custom system instructions.
- Keep only minimal illegal-content floor while allowing consensual 18+ NSFW behavior in adult mode.
- Output: highly customizable adult-focused assistant policy per profile.
