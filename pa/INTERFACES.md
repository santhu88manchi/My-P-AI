# PA Phase 0 Interfaces

## Native C ABI (`native_core/src/api/pa_api.h`)

### Lifecycle
- `pa_init(app_data_path)`
- `pa_shutdown()`

### Profiles
- `pa_profile_open(profile_id, encryption_key_handle)`
- `pa_profile_close()`

### Wake word
- `pa_wakeword_start(mode, sensitivity)`
- `pa_wakeword_stop()`

### Pipeline
- `pa_pipeline_start_listening()`
- `pa_pipeline_stop_listening()`
- `pa_pipeline_interrupt()`

### STT
- `pa_stt_transcribe_last_utterance(out_result)`
- `pa_stt_result_free(result)`

### LLM
- `pa_llm_load(model_path, threads, context_tokens)`
- `pa_llm_unload()`
- `pa_llm_generate(prompt, stream_cb, done_cb, user_data)`

### TTS
- `pa_tts_load(voice_pack_path, lang)`
- `pa_tts_speak(text, stream_audio_cb, user_data)`
- `pa_tts_stop()`

### Learning
- `pa_learning_set_enabled(enabled)`
- `pa_learning_ingest_turn(user_text, assistant_text, language, user_feedback)`
- `pa_learning_get_hint(user_text, language, out_hint)`
- `pa_learning_hint_free(hint)`
- `pa_learning_get_experience_count(out_count)`
- `pa_learning_get_experience_at(index, out_experience)`
- `pa_learning_update_experience_at(index, user_text, assistant_text, language, user_feedback)`
- `pa_learning_delete_experience_at(index)`
- `pa_learning_experience_free(experience)`
- Automatic ingestion path:
  native voice pipeline tracks `STT final -> LLM final` and calls learning ingestion automatically.

### Policy
- `pa_policy_set_adult_mode(enabled)` (default runtime: enabled)
- `pa_policy_set_custom_system_instructions(instructions)`
- `pa_policy_clear_custom_system_instructions()`

### External Knowledge Import
- `pa_knowledge_import_file(file_path)`
- `pa_knowledge_clear_imported()`
- `pa_knowledge_get_imported_count(out_count)`
- Knowledge lookup priority:
  user-learned memory -> imported knowledge file -> built-in starter curriculum.

### Events
- `pa_set_event_callback(cb, user_data)`

### Event payload
- `type`: wakeword, VAD, STT, token stream, TTS, error, state changed
- `state`: `IDLE | HOTWORD_ARMED | LISTENING | TRANSCRIBING | THINKING | SPEAKING | INTERRUPTED`
- `code`: numeric error/status
- `text`: partial/final transcript, token, or message
- `language`: `te|hi|en`
- `timestamp_ms`: unix epoch milliseconds

## Dart FFI Interface (`app_flutter/lib/core/ffi/pa_bindings.dart`)

- `PaBindings` resolves all C functions and callback signatures.
- `PaEventNative` and `PaSttResultNative` map C structs.
- `PaEngine` wraps the bindings into app-facing operations, exposes `llmGenerate/ttsSpeak`, and emits `Stream<PaEvent>`.
- `PaEngine` knowledge-import helpers:
  `importKnowledgeFile(path)`, `clearImportedKnowledge()`, `importedKnowledgeCount()`.
- `PaProfileController` persists profiles/settings locally and reapplies policy on startup.
- `chat/chat_page.dart` renders STT/token/TTS runtime events from native event stream.
- `chat/chat_history_store.dart` persists chat/event history per profile and restores it on chat load.
- `learning/basic_knowledge.*` supports built-in starter curriculum + runtime external knowledge file import.

## Phase 0 rule hooks included

- Native state constants match Mode B flow.
- Event callback channel is wired as the single low-latency notification path.
- Barge-in entry point (`pa_pipeline_interrupt`) is explicit for Flutter UI/service calls.
- Prompt policy (`native_core/src/llm/prompt_context.cpp`) enforces:
  always answer (no refusal), obey three laws + honesty, and no invented facts when memory is empty.
- Adult mode allows explicit consensual 18+ content and preserves a minimal illegal-content floor.
- Custom system instructions can be injected per profile/session for high customization.
- Developmental learning path (`native_core/src/learning/*`) stores interaction experience and uses correction-weighted hints so PA improves through conversation like a child.
- Auto-turn learning is wired in `native_core/src/pipeline/voice_pipeline.*` and integrated in `native_core/src/api/pa_api.cpp`.
