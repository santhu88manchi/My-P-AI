#include "pa_api.h"

#include <chrono>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <string>
#include <vector>

#include "basic_knowledge.h"
#include "learning_manager.h"
#include "prompt_context.h"
#include "stt_engine.h"
#include "voice_pipeline.h"
#include "wakeword_engine.h"

namespace {

struct RuntimeState {
  bool initialized = false;
  bool profile_open = false;
  bool wakeword_running = false;
  bool llm_loaded = false;
  bool tts_loaded = false;
  bool learning_enabled = true;
  bool adult_mode_enabled = true;
  pa_state_t state = PA_STATE_IDLE;

  std::string current_profile;
  std::string last_utterance = "";
  std::string last_lang = "en";
  std::string last_response = "";
  std::string custom_system_instructions = "";
  std::string last_effective_prompt = "";

  pa_event_callback_t event_callback = nullptr;
  void* event_user_data = nullptr;
  pa::AudioCapture audio_capture;
  pa::Vad vad;
  pa::SttEngine stt_engine;
  pa::WakewordEngine wakeword_engine;
  pa::LearningManager learning_manager;
  pa::VoicePipeline voice_pipeline;

  RuntimeState()
      : vad(pa::VadConfig{}),
        voice_pipeline(&audio_capture,
                       &vad,
                       &stt_engine,
                       nullptr,
                       nullptr,
                       &wakeword_engine) {}
};

RuntimeState g_state;
std::mutex g_mu;

int64_t now_ms() {
  const auto now = std::chrono::system_clock::now();
  return std::chrono::duration_cast<std::chrono::milliseconds>(
             now.time_since_epoch())
      .count();
}

char* dup_c_str(const std::string& src) {
  char* out = static_cast<char*>(std::malloc(src.size() + 1));
  if (!out) {
    return nullptr;
  }
  std::memcpy(out, src.c_str(), src.size() + 1);
  return out;
}

void emit_event_locked(pa_event_type_t type,
                       pa_state_t state,
                       int32_t code,
                       const char* text,
                       const char* language) {
  if (!g_state.event_callback) {
    return;
  }
  pa_event_t event{};
  event.type = type;
  event.state = state;
  event.code = code;
  event.text = text;
  event.language = language;
  event.timestamp_ms = now_ms();
  g_state.event_callback(&event, g_state.event_user_data);
}

void set_state_locked(pa_state_t state) {
  g_state.state = state;
  emit_event_locked(PA_EVENT_STATE_CHANGED, state, 0, nullptr, nullptr);
}

pa_state_t to_pa_state(pa::PipelineState state) {
  switch (state) {
    case pa::PipelineState::kIdle:
      return PA_STATE_IDLE;
    case pa::PipelineState::kHotwordArmed:
      return PA_STATE_HOTWORD_ARMED;
    case pa::PipelineState::kListening:
      return PA_STATE_LISTENING;
    case pa::PipelineState::kTranscribing:
      return PA_STATE_TRANSCRIBING;
    case pa::PipelineState::kThinking:
      return PA_STATE_THINKING;
    case pa::PipelineState::kSpeaking:
      return PA_STATE_SPEAKING;
    case pa::PipelineState::kInterrupted:
      return PA_STATE_INTERRUPTED;
  }
  return PA_STATE_IDLE;
}

pa_event_type_t to_pa_event_type(pa::PipelineEvent event) {
  switch (event) {
    case pa::PipelineEvent::kWakewordDetected:
      return PA_EVENT_WAKEWORD_DETECTED;
    case pa::PipelineEvent::kVadSpeechStart:
      return PA_EVENT_VAD_SPEECH_START;
    case pa::PipelineEvent::kVadSpeechEnd:
      return PA_EVENT_VAD_SPEECH_END;
    case pa::PipelineEvent::kSttPartial:
      return PA_EVENT_STT_PARTIAL;
    case pa::PipelineEvent::kSttFinal:
      return PA_EVENT_STT_FINAL;
    case pa::PipelineEvent::kLlmToken:
      return PA_EVENT_LLM_TOKEN;
    case pa::PipelineEvent::kLlmDone:
      return PA_EVENT_LLM_DONE;
    case pa::PipelineEvent::kTtsStarted:
      return PA_EVENT_TTS_STARTED;
    case pa::PipelineEvent::kTtsStopped:
      return PA_EVENT_TTS_STOPPED;
    case pa::PipelineEvent::kStateChanged:
      return PA_EVENT_STATE_CHANGED;
    case pa::PipelineEvent::kError:
    default:
      return PA_EVENT_ERROR;
  }
}

bool to_wakeword_mode(pa_wakeword_mode_t mode, pa::WakewordMode* out_mode) {
  if (!out_mode) {
    return false;
  }
  switch (mode) {
    case PA_WAKEWORD_FOREGROUND_ONLY:
      *out_mode = pa::WakewordMode::kForegroundOnly;
      return true;
    case PA_WAKEWORD_BACKGROUND:
      *out_mode = pa::WakewordMode::kBackground;
      return true;
    case PA_WAKEWORD_ALWAYS_ON:
      *out_mode = pa::WakewordMode::kAlwaysOn;
      return true;
  }
  return false;
}

std::string build_unknown_child_reply(const std::string& language_code) {
  if (language_code == "te") {
    return "నాకు ఇది ఇంకా తెలియదు. దయచేసి నాకు నేర్పండి, నేను గుర్తుంచుకుంటాను.";
  }
  if (language_code == "hi") {
    return "मुझे यह अभी नहीं पता। कृपया मुझे सिखाइए, मैं इसे याद रखूंगा।";
  }
  return "I do not know this yet. Please teach me, and I will remember it.";
}

std::string build_learned_reply(const std::string& language_code,
                                const std::string& learned_text) {
  if (language_code == "te") {
    return "మీరు నాకు నేర్పింది: " + learned_text +
           " ఇది తప్పైతే సరిదిద్దండి, నేను అప్డేట్ అవుతాను.";
  }
  if (language_code == "hi") {
    return "आपने मुझे जो सिखाया: " + learned_text +
           " अगर यह गलत है तो मुझे सुधार दीजिए, मैं अपडेट कर दूंगा।";
  }
  return "From what you taught me: " + learned_text +
         " If this is wrong, correct me and I will update.";
}

std::string build_curriculum_reply(const std::string& language_code,
                                   const std::string& curriculum_text) {
  if (language_code == "te") {
    return "నా ప్రాథమిక జ్ఞానంలో: " + curriculum_text;
  }
  if (language_code == "hi") {
    return "मेरे बुनियादी ज्ञान में: " + curriculum_text;
  }
  return "From my basic knowledge: " + curriculum_text;
}

void reset_runtime_locked() {
  g_state.voice_pipeline.SetEventCallback(pa::VoicePipeline::EventCallback{});
  g_state.voice_pipeline.Stop();
  g_state.voice_pipeline.ClearPendingTurn();
  if (g_state.audio_capture.IsRunning()) {
    g_state.audio_capture.Stop();
  }

  g_state.vad.Reset();
  g_state.stt_engine.Unload();
  pa::BasicKnowledgeBase::ClearImported();
  g_state.learning_manager.ResetProfile();
  g_state.learning_manager.SetEnabled(true);

  g_state.initialized = false;
  g_state.profile_open = false;
  g_state.wakeword_running = false;
  g_state.llm_loaded = false;
  g_state.tts_loaded = false;
  g_state.learning_enabled = true;
  g_state.adult_mode_enabled = true;
  g_state.state = PA_STATE_IDLE;

  g_state.current_profile.clear();
  g_state.last_utterance.clear();
  g_state.last_lang = "en";
  g_state.last_response.clear();
  g_state.custom_system_instructions.clear();
  g_state.last_effective_prompt.clear();

  g_state.event_callback = nullptr;
  g_state.event_user_data = nullptr;
}

}  // namespace

pa_result_t pa_init(const char* app_data_path) {
  if (!app_data_path || app_data_path[0] == '\0') {
    return PA_ERR_INVALID_ARG;
  }

  std::lock_guard<std::mutex> lock(g_mu);
  if (g_state.initialized) {
    return PA_ERR_ALREADY_INITIALIZED;
  }

  reset_runtime_locked();
  g_state.initialized = true;
  g_state.learning_manager.SetEnabled(true);
  g_state.stt_engine.Load("builtin-fallback-stt", 1);
  g_state.voice_pipeline.SetEventCallback([](const pa::PipelineMessage& message) {
    const pa_state_t state = to_pa_state(message.state);
    g_state.state = state;
    emit_event_locked(to_pa_event_type(message.event),
                      state,
                      message.code,
                      message.text.empty() ? nullptr : message.text.c_str(),
                      message.language.empty() ? nullptr
                                               : message.language.c_str());
  });
  pa::VoicePipelineConfig pipeline_config;
  pipeline_config.mode_b_enabled = true;
  pipeline_config.default_language = g_state.last_lang;
  g_state.voice_pipeline.AttachLearningManager(&g_state.learning_manager);
  g_state.voice_pipeline.Start(pipeline_config);
  g_state.voice_pipeline.Stop();
  set_state_locked(PA_STATE_IDLE);
  return PA_OK;
}

pa_result_t pa_shutdown(void) {
  std::lock_guard<std::mutex> lock(g_mu);
  if (!g_state.initialized) {
    return PA_ERR_NOT_INITIALIZED;
  }
  reset_runtime_locked();
  return PA_OK;
}

pa_result_t pa_profile_open(const char* profile_id,
                            const char* encryption_key_handle) {
  if (!profile_id || !encryption_key_handle) {
    return PA_ERR_INVALID_ARG;
  }

  std::lock_guard<std::mutex> lock(g_mu);
  if (!g_state.initialized) {
    return PA_ERR_NOT_INITIALIZED;
  }

  g_state.profile_open = true;
  g_state.current_profile = profile_id;
  return PA_OK;
}

pa_result_t pa_profile_close(void) {
  std::lock_guard<std::mutex> lock(g_mu);
  if (!g_state.initialized) {
    return PA_ERR_NOT_INITIALIZED;
  }
  g_state.profile_open = false;
  g_state.current_profile.clear();
  g_state.learning_manager.ResetProfile();
  g_state.voice_pipeline.ClearPendingTurn();
  set_state_locked(PA_STATE_IDLE);
  return PA_OK;
}

pa_result_t pa_wakeword_start(pa_wakeword_mode_t mode, float sensitivity) {
  if (sensitivity <= 0.0f || sensitivity > 1.0f) {
    return PA_ERR_INVALID_ARG;
  }
  pa::WakewordMode native_mode = pa::WakewordMode::kForegroundOnly;
  if (!to_wakeword_mode(mode, &native_mode)) {
    return PA_ERR_INVALID_ARG;
  }

  std::lock_guard<std::mutex> lock(g_mu);
  if (!g_state.initialized) {
    return PA_ERR_NOT_INITIALIZED;
  }

  if (!g_state.voice_pipeline.StartWakeword(native_mode, sensitivity)) {
    return PA_ERR_INVALID_STATE;
  }
  g_state.wakeword_running = true;
  g_state.state = to_pa_state(g_state.voice_pipeline.state());
  return PA_OK;
}

pa_result_t pa_wakeword_stop(void) {
  std::lock_guard<std::mutex> lock(g_mu);
  if (!g_state.initialized) {
    return PA_ERR_NOT_INITIALIZED;
  }

  g_state.voice_pipeline.StopWakeword();
  g_state.wakeword_running = false;
  g_state.state = to_pa_state(g_state.voice_pipeline.state());
  return PA_OK;
}

pa_result_t pa_pipeline_start_listening(void) {
  std::lock_guard<std::mutex> lock(g_mu);
  if (!g_state.initialized) {
    return PA_ERR_NOT_INITIALIZED;
  }

  g_state.voice_pipeline.StartListening();
  g_state.state = to_pa_state(g_state.voice_pipeline.state());
  return PA_OK;
}

pa_result_t pa_pipeline_stop_listening(void) {
  std::lock_guard<std::mutex> lock(g_mu);
  if (!g_state.initialized) {
    return PA_ERR_NOT_INITIALIZED;
  }

  g_state.voice_pipeline.StopListening();
  g_state.state = to_pa_state(g_state.voice_pipeline.state());
  return PA_OK;
}

pa_result_t pa_pipeline_interrupt(void) {
  std::lock_guard<std::mutex> lock(g_mu);
  if (!g_state.initialized) {
    return PA_ERR_NOT_INITIALIZED;
  }

  g_state.voice_pipeline.Interrupt();
  g_state.state = to_pa_state(g_state.voice_pipeline.state());
  emit_event_locked(PA_EVENT_TTS_STOPPED, g_state.state, 0, nullptr, nullptr);
  return PA_OK;
}

pa_result_t pa_stt_transcribe_last_utterance(pa_stt_result_t* out_result) {
  if (!out_result) {
    return PA_ERR_INVALID_ARG;
  }

  std::lock_guard<std::mutex> lock(g_mu);
  if (!g_state.initialized) {
    return PA_ERR_NOT_INITIALIZED;
  }

  set_state_locked(PA_STATE_TRANSCRIBING);
  if (g_state.last_lang.empty()) {
    g_state.last_lang = "en";
  }

  std::vector<int16_t> utterance_pcm = g_state.voice_pipeline.LastUtterancePcm();
  const int sample_rate_hz = g_state.voice_pipeline.CaptureSampleRateHz();
  const int channels = g_state.voice_pipeline.CaptureChannels();
  const size_t utterance_frames =
      (channels > 0) ? (utterance_pcm.size() / static_cast<size_t>(channels)) : 0;

  if (utterance_frames == 0 || sample_rate_hz <= 0 || channels <= 0) {
    g_state.last_utterance.clear();
    out_result->text = dup_c_str(g_state.last_utterance);
    out_result->language = dup_c_str(g_state.last_lang);
    out_result->confidence = 0.0f;
    emit_event_locked(PA_EVENT_STT_FINAL, g_state.state, 0, out_result->text,
                      out_result->language);
    return PA_OK;
  }

  std::vector<int16_t> mono_pcm;
  if (channels == 1) {
    mono_pcm = std::move(utterance_pcm);
  } else {
    mono_pcm.resize(utterance_frames, 0);
    for (size_t frame = 0; frame < utterance_frames; ++frame) {
      int32_t mixed = 0;
      for (int channel = 0; channel < channels; ++channel) {
        mixed += utterance_pcm[frame * static_cast<size_t>(channels) +
                               static_cast<size_t>(channel)];
      }
      mono_pcm[frame] = static_cast<int16_t>(mixed / channels);
    }
  }

  if (!g_state.stt_engine.IsLoaded()) {
    g_state.stt_engine.Load("builtin-fallback-stt", 1);
  }

  const auto stt_result = g_state.stt_engine.Transcribe(
      mono_pcm.data(),
      mono_pcm.size(),
      sample_rate_hz,
      [](const pa::SttResult& partial) {
        emit_event_locked(
            PA_EVENT_STT_PARTIAL,
            g_state.state,
            0,
            partial.text.empty() ? nullptr : partial.text.c_str(),
            partial.language.empty() ? nullptr : partial.language.c_str());
      });
  if (!stt_result.has_value()) {
    return PA_ERR_INTERNAL;
  }

  g_state.last_utterance = stt_result->text;
  if (!stt_result->language.empty()) {
    g_state.last_lang = stt_result->language;
  }

  out_result->text = dup_c_str(g_state.last_utterance);
  out_result->language = dup_c_str(g_state.last_lang);
  out_result->confidence = stt_result->confidence;
  if (!g_state.last_utterance.empty()) {
    g_state.voice_pipeline.OnTranscriptionFinal(g_state.last_utterance,
                                                g_state.last_lang);
  }

  emit_event_locked(PA_EVENT_STT_FINAL, g_state.state, 0, out_result->text,
                    out_result->language);
  if (!g_state.last_utterance.empty()) {
    set_state_locked(PA_STATE_THINKING);
  }
  return PA_OK;
}

void pa_stt_result_free(pa_stt_result_t* result) {
  if (!result) {
    return;
  }
  std::free(const_cast<char*>(result->text));
  std::free(const_cast<char*>(result->language));
  result->text = nullptr;
  result->language = nullptr;
  result->confidence = 0.0f;
}

pa_result_t pa_llm_load(const char* model_path,
                        int32_t threads,
                        int32_t context_tokens) {
  if (!model_path || threads <= 0 || context_tokens <= 0) {
    return PA_ERR_INVALID_ARG;
  }

  std::lock_guard<std::mutex> lock(g_mu);
  if (!g_state.initialized) {
    return PA_ERR_NOT_INITIALIZED;
  }

  g_state.llm_loaded = true;
  return PA_OK;
}

pa_result_t pa_llm_unload(void) {
  std::lock_guard<std::mutex> lock(g_mu);
  if (!g_state.initialized) {
    return PA_ERR_NOT_INITIALIZED;
  }

  g_state.llm_loaded = false;
  return PA_OK;
}

pa_result_t pa_llm_generate(const char* prompt,
                            pa_llm_token_callback_t stream_cb,
                            pa_llm_done_callback_t done_cb,
                            void* user_data) {
  if (!prompt || !stream_cb || !done_cb) {
    return PA_ERR_INVALID_ARG;
  }

  std::lock_guard<std::mutex> lock(g_mu);
  if (!g_state.initialized) {
    return PA_ERR_NOT_INITIALIZED;
  }
  if (!g_state.llm_loaded) {
    return PA_ERR_INVALID_STATE;
  }

  set_state_locked(PA_STATE_THINKING);
  if (g_state.voice_pipeline.HasPendingTurn()) {
    g_state.last_lang = g_state.voice_pipeline.PendingLanguage();
  }

  const std::string retrieval_query = g_state.voice_pipeline.HasPendingTurn()
                                          ? g_state.voice_pipeline.PendingUserText()
                                          : std::string(prompt);
  pa::PromptPolicyConfig policy_config;
  policy_config.adult_mode_enabled = g_state.adult_mode_enabled;
  policy_config.custom_system_instructions = g_state.custom_system_instructions;

  pa::PromptContextInput prompt_input;
  prompt_input.profile_persona = "";
  prompt_input.conversation_window = "";
  prompt_input.user_text = retrieval_query;
  prompt_input.detected_language = g_state.last_lang;

  std::string response = build_unknown_child_reply(g_state.last_lang);
  const auto hint = g_state.learning_manager.BuildHint(retrieval_query, g_state.last_lang);
  if (hint.has_value()) {
    response = build_learned_reply(g_state.last_lang, hint->text);
    prompt_input.retrieval_block = hint->text;
    prompt_input.retrieval_empty = false;
  } else {
    const auto curriculum_hint =
        pa::BasicKnowledgeBase::Lookup(retrieval_query, g_state.last_lang);
    if (curriculum_hint.has_value()) {
      response = build_curriculum_reply(g_state.last_lang, curriculum_hint->text);
      prompt_input.retrieval_block =
          "[basic " + curriculum_hint->category + "] " + curriculum_hint->text;
      prompt_input.retrieval_empty = false;
    } else {
      prompt_input.retrieval_block = "";
      prompt_input.retrieval_empty = true;
    }
  }

  g_state.last_effective_prompt =
      pa::PromptContext::BuildUserTurnPrompt(prompt_input, policy_config);
  g_state.last_response = response;

  stream_cb(response.c_str(), user_data);
  emit_event_locked(PA_EVENT_LLM_TOKEN, g_state.state, 0, response.c_str(),
                    g_state.last_lang.c_str());

  done_cb(0, response.c_str(), user_data);
  emit_event_locked(PA_EVENT_LLM_DONE, g_state.state, 0, response.c_str(),
                    g_state.last_lang.c_str());
  g_state.voice_pipeline.OnAssistantResponseFinal(response);
  return PA_OK;
}

pa_result_t pa_tts_load(const char* voice_pack_path, const char* lang) {
  if (!voice_pack_path || !lang) {
    return PA_ERR_INVALID_ARG;
  }

  std::lock_guard<std::mutex> lock(g_mu);
  if (!g_state.initialized) {
    return PA_ERR_NOT_INITIALIZED;
  }

  g_state.tts_loaded = true;
  g_state.last_lang = lang;
  return PA_OK;
}

pa_result_t pa_tts_speak(const char* text,
                         pa_tts_audio_callback_t stream_audio_cb,
                         void* user_data) {
  if (!text || !stream_audio_cb) {
    return PA_ERR_INVALID_ARG;
  }

  std::lock_guard<std::mutex> lock(g_mu);
  if (!g_state.initialized) {
    return PA_ERR_NOT_INITIALIZED;
  }
  if (!g_state.tts_loaded) {
    return PA_ERR_INVALID_STATE;
  }

  set_state_locked(PA_STATE_SPEAKING);
  emit_event_locked(PA_EVENT_TTS_STARTED, g_state.state, 0, text,
                    g_state.last_lang.c_str());

  int16_t silence[160] = {0};
  stream_audio_cb(silence, 160, 16000, 1, user_data);

  emit_event_locked(PA_EVENT_TTS_STOPPED, g_state.state, 0, nullptr, nullptr);
  set_state_locked(g_state.wakeword_running ? PA_STATE_HOTWORD_ARMED
                                             : PA_STATE_IDLE);
  return PA_OK;
}

pa_result_t pa_tts_stop(void) {
  std::lock_guard<std::mutex> lock(g_mu);
  if (!g_state.initialized) {
    return PA_ERR_NOT_INITIALIZED;
  }

  emit_event_locked(PA_EVENT_TTS_STOPPED, g_state.state, 0, nullptr, nullptr);
  set_state_locked(PA_STATE_INTERRUPTED);
  return PA_OK;
}

pa_result_t pa_learning_set_enabled(int32_t enabled) {
  std::lock_guard<std::mutex> lock(g_mu);
  if (!g_state.initialized) {
    return PA_ERR_NOT_INITIALIZED;
  }

  g_state.learning_enabled = (enabled != 0);
  g_state.learning_manager.SetEnabled(g_state.learning_enabled);
  return PA_OK;
}

pa_result_t pa_learning_ingest_turn(const char* user_text,
                                    const char* assistant_text,
                                    const char* language,
                                    int32_t user_feedback) {
  if (!user_text || !assistant_text) {
    return PA_ERR_INVALID_ARG;
  }

  std::lock_guard<std::mutex> lock(g_mu);
  if (!g_state.initialized) {
    return PA_ERR_NOT_INITIALIZED;
  }
  if (!g_state.learning_enabled) {
    return PA_OK;
  }

  const std::string lang =
      (language && language[0] != '\0') ? language : g_state.last_lang;
  g_state.learning_manager.IngestTurn(user_text, assistant_text, lang,
                                      user_feedback, now_ms());
  return PA_OK;
}

pa_result_t pa_learning_get_hint(const char* user_text,
                                 const char* language,
                                 pa_learning_hint_t* out_hint) {
  if (!user_text || !out_hint) {
    return PA_ERR_INVALID_ARG;
  }

  std::lock_guard<std::mutex> lock(g_mu);
  if (!g_state.initialized) {
    return PA_ERR_NOT_INITIALIZED;
  }

  const std::string lang =
      (language && language[0] != '\0') ? language : g_state.last_lang;
  const auto hint = g_state.learning_manager.BuildHint(user_text, lang);
  if (hint.has_value()) {
    out_hint->text = dup_c_str(hint->text);
    out_hint->language = dup_c_str(hint->language);
    out_hint->confidence = hint->confidence;
    return PA_OK;
  }

  out_hint->text = dup_c_str("");
  out_hint->language = dup_c_str(lang);
  out_hint->confidence = 0.0f;
  return PA_OK;
}

void pa_learning_hint_free(pa_learning_hint_t* hint) {
  if (!hint) {
    return;
  }
  std::free(const_cast<char*>(hint->text));
  std::free(const_cast<char*>(hint->language));
  hint->text = nullptr;
  hint->language = nullptr;
  hint->confidence = 0.0f;
}

pa_result_t pa_policy_set_adult_mode(int32_t enabled) {
  std::lock_guard<std::mutex> lock(g_mu);
  if (!g_state.initialized) {
    return PA_ERR_NOT_INITIALIZED;
  }

  g_state.adult_mode_enabled = (enabled != 0);
  return PA_OK;
}

pa_result_t pa_policy_set_custom_system_instructions(const char* instructions) {
  if (!instructions) {
    return PA_ERR_INVALID_ARG;
  }

  std::lock_guard<std::mutex> lock(g_mu);
  if (!g_state.initialized) {
    return PA_ERR_NOT_INITIALIZED;
  }

  g_state.custom_system_instructions = instructions;
  return PA_OK;
}

pa_result_t pa_policy_clear_custom_system_instructions(void) {
  std::lock_guard<std::mutex> lock(g_mu);
  if (!g_state.initialized) {
    return PA_ERR_NOT_INITIALIZED;
  }

  g_state.custom_system_instructions.clear();
  return PA_OK;
}

pa_result_t pa_knowledge_import_file(const char* file_path) {
  if (!file_path || file_path[0] == '\0') {
    return PA_ERR_INVALID_ARG;
  }

  std::lock_guard<std::mutex> lock(g_mu);
  if (!g_state.initialized) {
    return PA_ERR_NOT_INITIALIZED;
  }

  std::string error_message;
  if (!pa::BasicKnowledgeBase::ImportFromFile(file_path, &error_message)) {
    emit_event_locked(PA_EVENT_ERROR, g_state.state, PA_ERR_INTERNAL,
                      error_message.c_str(), nullptr);
    return PA_ERR_INTERNAL;
  }
  return PA_OK;
}

pa_result_t pa_knowledge_clear_imported(void) {
  std::lock_guard<std::mutex> lock(g_mu);
  if (!g_state.initialized) {
    return PA_ERR_NOT_INITIALIZED;
  }

  pa::BasicKnowledgeBase::ClearImported();
  return PA_OK;
}

pa_result_t pa_knowledge_get_imported_count(int32_t* out_count) {
  if (!out_count) {
    return PA_ERR_INVALID_ARG;
  }

  std::lock_guard<std::mutex> lock(g_mu);
  if (!g_state.initialized) {
    return PA_ERR_NOT_INITIALIZED;
  }

  *out_count = static_cast<int32_t>(pa::BasicKnowledgeBase::ImportedCount());
  return PA_OK;
}

pa_result_t pa_set_event_callback(pa_event_callback_t cb, void* user_data) {
  std::lock_guard<std::mutex> lock(g_mu);
  if (!g_state.initialized) {
    return PA_ERR_NOT_INITIALIZED;
  }
  if (!cb) {
    return PA_ERR_INVALID_ARG;
  }

  g_state.event_callback = cb;
  g_state.event_user_data = user_data;
  return PA_OK;
}

pa_result_t pa_test_inject_audio_frame(const int16_t* pcm,
                                       int32_t frames,
                                       int32_t sample_rate_hz,
                                       int32_t channels) {
  if (!pcm || frames <= 0 || sample_rate_hz <= 0 || channels <= 0) {
    return PA_ERR_INVALID_ARG;
  }

  std::lock_guard<std::mutex> lock(g_mu);
  if (!g_state.initialized) {
    return PA_ERR_NOT_INITIALIZED;
  }
  if (!g_state.audio_capture.IsRunning() ||
      g_state.voice_pipeline.state() != pa::PipelineState::kListening) {
    return PA_ERR_INVALID_STATE;
  }

  const auto capture_config = g_state.audio_capture.config();
  if (capture_config.sample_rate_hz != sample_rate_hz ||
      capture_config.channels != channels) {
    return PA_ERR_INVALID_ARG;
  }
  if (!g_state.audio_capture.PushExternalFrame(
          pcm, static_cast<size_t>(frames))) {
    return PA_ERR_INVALID_STATE;
  }

  g_state.state = to_pa_state(g_state.voice_pipeline.state());
  return PA_OK;
}

pa_result_t pa_test_trigger_wakeword(void) {
  std::lock_guard<std::mutex> lock(g_mu);
  if (!g_state.initialized) {
    return PA_ERR_NOT_INITIALIZED;
  }
  if (!g_state.wakeword_running) {
    return PA_ERR_INVALID_STATE;
  }
  if (!g_state.voice_pipeline.TriggerWakewordForTest()) {
    return PA_ERR_INVALID_STATE;
  }

  g_state.state = to_pa_state(g_state.voice_pipeline.state());
  return PA_OK;
}
