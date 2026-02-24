#ifndef PA_API_H_
#define PA_API_H_

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define PA_API_VERSION 9

typedef enum pa_result_t {
  PA_OK = 0,
  PA_ERR_INVALID_ARG = 1,
  PA_ERR_NOT_INITIALIZED = 2,
  PA_ERR_ALREADY_INITIALIZED = 3,
  PA_ERR_INVALID_STATE = 4,
  PA_ERR_INTERNAL = 100,
} pa_result_t;

typedef enum pa_state_t {
  PA_STATE_IDLE = 0,
  PA_STATE_HOTWORD_ARMED = 1,
  PA_STATE_LISTENING = 2,
  PA_STATE_TRANSCRIBING = 3,
  PA_STATE_THINKING = 4,
  PA_STATE_SPEAKING = 5,
  PA_STATE_INTERRUPTED = 6,
} pa_state_t;

typedef enum pa_wakeword_mode_t {
  PA_WAKEWORD_FOREGROUND_ONLY = 1,
  PA_WAKEWORD_BACKGROUND = 2,
  PA_WAKEWORD_ALWAYS_ON = 3,
} pa_wakeword_mode_t;

typedef enum pa_event_type_t {
  PA_EVENT_WAKEWORD_DETECTED = 1,
  PA_EVENT_VAD_SPEECH_START = 2,
  PA_EVENT_VAD_SPEECH_END = 3,
  PA_EVENT_STT_PARTIAL = 4,
  PA_EVENT_STT_FINAL = 5,
  PA_EVENT_LLM_TOKEN = 6,
  PA_EVENT_LLM_DONE = 7,
  PA_EVENT_TTS_STARTED = 8,
  PA_EVENT_TTS_STOPPED = 9,
  PA_EVENT_ERROR = 10,
  PA_EVENT_STATE_CHANGED = 11,
} pa_event_type_t;

typedef struct pa_event_t {
  pa_event_type_t type;
  pa_state_t state;
  int32_t code;
  const char* text;
  const char* language;
  int64_t timestamp_ms;
} pa_event_t;

typedef struct pa_stt_result_t {
  const char* text;
  const char* language;
  float confidence;
} pa_stt_result_t;

typedef struct pa_learning_hint_t {
  const char* text;
  const char* language;
  float confidence;
} pa_learning_hint_t;

typedef struct pa_learning_experience_t {
  const char* user_text;
  const char* assistant_text;
  const char* language;
  int32_t user_feedback;
  int64_t timestamp_ms;
} pa_learning_experience_t;

typedef void (*pa_event_callback_t)(const pa_event_t* event, void* user_data);
typedef void (*pa_llm_token_callback_t)(const char* token, void* user_data);
typedef void (*pa_llm_done_callback_t)(int32_t status_code, const char* final_text,
                                       void* user_data);
typedef void (*pa_tts_audio_callback_t)(const int16_t* pcm,
                                        int32_t frames,
                                        int32_t sample_rate_hz,
                                        int32_t channels,
                                        void* user_data);

// Lifecycle
pa_result_t pa_init(const char* app_data_path);
pa_result_t pa_shutdown(void);

// Profiles
pa_result_t pa_profile_open(const char* profile_id,
                            const char* encryption_key_handle);
pa_result_t pa_profile_close(void);

// Wake word
pa_result_t pa_wakeword_start(pa_wakeword_mode_t mode, float sensitivity);
pa_result_t pa_wakeword_stop(void);

// Voice pipeline
pa_result_t pa_pipeline_start_listening(void);
pa_result_t pa_pipeline_stop_listening(void);
pa_result_t pa_pipeline_interrupt(void);

// Runtime engine selection
pa_result_t pa_runtime_set_backends(const char* wakeword_backend,
                                    const char* stt_backend,
                                    const char* llm_backend,
                                    const char* tts_backend);

// STT
pa_result_t pa_stt_load(const char* model_path,
                        int32_t threads,
                        const char* language_hint);
pa_result_t pa_stt_transcribe_last_utterance(pa_stt_result_t* out_result);
void pa_stt_result_free(pa_stt_result_t* result);

// LLM
pa_result_t pa_llm_load(const char* model_path,
                        int32_t threads,
                        int32_t context_tokens);
pa_result_t pa_llm_unload(void);
pa_result_t pa_llm_cancel(void);
pa_result_t pa_llm_generate(const char* prompt,
                            pa_llm_token_callback_t stream_cb,
                            pa_llm_done_callback_t done_cb,
                            void* user_data);

// TTS
pa_result_t pa_tts_load(const char* voice_pack_path, const char* lang);
pa_result_t pa_tts_speak(const char* text,
                         pa_tts_audio_callback_t stream_audio_cb,
                         void* user_data);
pa_result_t pa_tts_stop(void);

// Learning (developmental, child-like)
pa_result_t pa_learning_set_enabled(int32_t enabled);
pa_result_t pa_learning_ingest_turn(const char* user_text,
                                    const char* assistant_text,
                                    const char* language,
                                    int32_t user_feedback);
pa_result_t pa_learning_get_hint(const char* user_text,
                                 const char* language,
                                 pa_learning_hint_t* out_hint);
void pa_learning_hint_free(pa_learning_hint_t* hint);
pa_result_t pa_learning_get_experience_count(int32_t* out_count);
pa_result_t pa_learning_get_experience_at(int32_t index,
                                          pa_learning_experience_t* out_experience);
pa_result_t pa_learning_update_experience_at(int32_t index,
                                             const char* user_text,
                                             const char* assistant_text,
                                             const char* language,
                                             int32_t user_feedback);
pa_result_t pa_learning_delete_experience_at(int32_t index);
void pa_learning_experience_free(pa_learning_experience_t* experience);

// Policy and customization
pa_result_t pa_policy_set_adult_mode(int32_t enabled);
pa_result_t pa_policy_set_custom_system_instructions(const char* instructions);
pa_result_t pa_policy_clear_custom_system_instructions(void);

// Knowledge import
pa_result_t pa_knowledge_import_file(const char* file_path);
pa_result_t pa_knowledge_clear_imported(void);
pa_result_t pa_knowledge_get_imported_count(int32_t* out_count);

// Events
pa_result_t pa_set_event_callback(pa_event_callback_t cb, void* user_data);
void pa_event_free(const pa_event_t* event);

// Test hooks (debug/dev only)
pa_result_t pa_test_inject_audio_frame(const int16_t* pcm,
                                       int32_t frames,
                                       int32_t sample_rate_hz,
                                       int32_t channels);
pa_result_t pa_test_trigger_wakeword(void);

#ifdef __cplusplus
}
#endif

#endif  // PA_API_H_
