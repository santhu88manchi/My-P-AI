#include "pa_api.h"

#include <algorithm>
#include <cctype>
#include <chrono>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <regex>
#include <string>
#include <vector>

#include "basic_knowledge.h"
#include "learning_manager.h"
#include "prompt_context.h"
#include "stt_engine.h"
#include "tts_engine.h"
#include "tts_streamer.h"
#include "voice_pipeline.h"
#include "wakeword_engine.h"

namespace {

struct RuntimeState {
  bool initialized = false;
  bool profile_open = false;
  bool wakeword_running = false;
  bool llm_loaded = false;
  bool llm_cancel_requested = false;
  bool tts_loaded = false;
  bool learning_enabled = true;
  bool adult_mode_enabled = true;
  pa_state_t state = PA_STATE_IDLE;

  std::string wakeword_backend = "builtin";
  std::string stt_backend = "builtin";
  std::string llm_backend = "builtin";
  std::string tts_backend = "builtin";
  std::string stt_model_path = "builtin-fallback-stt";
  int32_t stt_threads = 1;

  std::string current_profile;
  std::string last_utterance = "";
  std::string preferred_text_language = "en";
  std::string last_lang = "en";
  std::string last_response = "";
  std::string custom_system_instructions = "";
  std::string last_effective_prompt = "";

  pa_event_callback_t event_callback = nullptr;
  void* event_user_data = nullptr;
  pa::AudioCapture audio_capture;
  pa::Vad vad;
  pa::SttEngine stt_engine;
  pa::TtsEngine tts_engine;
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

char* dup_c_str_nullable(const char* src) {
  if (!src) {
    return nullptr;
  }
  const size_t len = std::strlen(src);
  char* out = static_cast<char*>(std::malloc(len + 1));
  if (!out) {
    return nullptr;
  }
  std::memcpy(out, src, len + 1);
  return out;
}

void free_event_heap(pa_event_t* event) {
  if (!event) {
    return;
  }
  std::free(const_cast<char*>(event->text));
  std::free(const_cast<char*>(event->language));
  std::free(event);
}

void emit_event_locked(pa_event_type_t type,
                       pa_state_t state,
                       int32_t code,
                       const char* text,
                       const char* language) {
  if (!g_state.event_callback) {
    return;
  }

  pa_event_t* event = static_cast<pa_event_t*>(std::malloc(sizeof(pa_event_t)));
  if (!event) {
    return;
  }
  event->type = type;
  event->state = state;
  event->code = code;
  event->text = dup_c_str_nullable(text);
  event->language = dup_c_str_nullable(language);
  event->timestamp_ms = now_ms();
  g_state.event_callback(event, g_state.event_user_data);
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

std::string normalize_language_code(std::string language_code,
                                    const std::string& fallback) {
  std::string normalized;
  normalized.reserve(language_code.size());
  for (unsigned char uch : language_code) {
    if (std::isspace(uch) != 0) {
      continue;
    }
    normalized.push_back(static_cast<char>(std::tolower(uch)));
  }

  if (normalized == "en" || normalized == "hi" || normalized == "te") {
    return normalized;
  }
  return fallback;
}

std::string build_unknown_child_reply(const std::string& language_code) {
  if (language_code == "te") {
    return "ఇది గురించి పూర్తి సమాధానం నాకు ఇంకా తెలియదు, కానీ నేర్చుకోవాలనుకుంటున్నాను. మీరు ఒక్కసారి నేర్పితే, తర్వాత గుర్తుంచుకుంటాను.";
  }
  if (language_code == "hi") {
    return "मुझे इसका पूरा जवाब अभी नहीं पता, लेकिन मैं सीखना चाहता हूँ। आप एक बार सिखाइए, मैं अगली बार याद रखूंगा।";
  }
  return "I am not fully sure about this yet, but I want to help. Teach me once and I will remember it next time.";
}

std::string build_learned_reply(const std::string& language_code,
                                const std::string& learned_text) {
  if (language_code == "te") {
    return "మీ నుంచి నేర్చుకున్నది ఇది: " + learned_text +
           " ఏదైనా మార్చాలి అనిపిస్తే చెప్పండి, వెంటనే అప్డేట్ చేస్తాను.";
  }
  if (language_code == "hi") {
    return "आपसे मैंने यह सीखा है: " + learned_text +
           " इसमें बदलाव चाहिए तो बताइए, मैं तुरंत अपडेट कर दूंगा।";
  }
  return "Here is what I remember from you: " + learned_text +
         " If you want any change, tell me and I will update it.";
}

std::string build_curriculum_reply(const std::string& language_code,
                                   const std::string& curriculum_text) {
  if (language_code == "te") {
    return "సరే. " + curriculum_text;
  }
  if (language_code == "hi") {
    return "ज़रूर। " + curriculum_text;
  }
  return "Sure. " + curriculum_text;
}

bool is_conversational_category(const std::string& category) {
  auto is_space = [](unsigned char ch) { return std::isspace(ch) != 0; };
  std::string normalized = category;
  normalized.erase(
      normalized.begin(),
      std::find_if(normalized.begin(), normalized.end(), [&](unsigned char ch) {
        return !is_space(ch);
      }));
  normalized.erase(std::find_if(normalized.rbegin(),
                                normalized.rend(),
                                [&](unsigned char ch) { return !is_space(ch); })
                       .base(),
                   normalized.end());
  std::transform(normalized.begin(),
                 normalized.end(),
                 normalized.begin(),
                 [](unsigned char ch) {
                   return static_cast<char>(std::tolower(ch));
                 });
  return normalized == "conversation" || normalized == "conversational" ||
         normalized == "empathy";
}

std::string lower_ascii_copy(std::string text) {
  std::transform(text.begin(),
                 text.end(),
                 text.begin(),
                 [](unsigned char ch) -> char {
                   if (ch < 128U) {
                     return static_cast<char>(std::tolower(ch));
                   }
                   return static_cast<char>(ch);
                 });
  return text;
}

bool contains_marker(const std::string& haystack, const std::string& marker) {
  return haystack.find(marker) != std::string::npos;
}

std::string detect_language_from_text(const std::string& text,
                                      const std::string& preferred_language,
                                      const std::string& fallback_language) {
  const std::string preferred = normalize_language_code(preferred_language, "");
  const std::string fallback = normalize_language_code(fallback_language, "en");
  const std::string default_language = preferred.empty() ? fallback : preferred;
  if (text.empty()) {
    return default_language;
  }

  bool has_ascii_letters = false;
  for (size_t i = 0; i < text.size(); ++i) {
    const unsigned char b0 = static_cast<unsigned char>(text[i]);
    if (b0 < 128U) {
      if (std::isalpha(b0) != 0) {
        has_ascii_letters = true;
      }
      continue;
    }

    if (b0 == 0xE0 && (i + 1) < text.size()) {
      const unsigned char b1 = static_cast<unsigned char>(text[i + 1]);
      // Devanagari block U+0900-U+097F -> UTF-8 starts with E0 A4/A5.
      if (b1 == 0xA4 || b1 == 0xA5) {
        return "hi";
      }
      // Telugu block U+0C00-U+0C7F -> UTF-8 starts with E0 B0/B1.
      if (b1 == 0xB0 || b1 == 0xB1) {
        return "te";
      }
    }
  }

  const std::string lower = lower_ascii_copy(text);
  if (contains_marker(lower, "namaste") || contains_marker(lower, "dhanyavaad") ||
      contains_marker(lower, "dhanyavad") ||
      contains_marker(lower, "shukriya") || contains_marker(lower, "kaise ho") ||
      contains_marker(lower, "aap kaise")) {
    return "hi";
  }
  if (contains_marker(lower, "namaskaram") ||
      contains_marker(lower, "dhanyavadalu") ||
      contains_marker(lower, "ela unnaru") ||
      contains_marker(lower, "bagunnara") || contains_marker(lower, "meeru") ||
      contains_marker(lower, "nenu")) {
    return "te";
  }

  if (has_ascii_letters) {
    if (!preferred.empty()) {
      return preferred;
    }
    return "en";
  }
  return default_language;
}

std::string trim_copy(std::string text) {
  auto is_space = [](unsigned char ch) { return std::isspace(ch) != 0; };
  text.erase(text.begin(),
             std::find_if(text.begin(),
                          text.end(),
                          [&](unsigned char ch) { return !is_space(ch); }));
  text.erase(std::find_if(text.rbegin(),
                          text.rend(),
                          [&](unsigned char ch) { return !is_space(ch); })
                 .base(),
             text.end());
  return text;
}

std::string strip_wrapping_quotes_and_punct(std::string text) {
  text = trim_copy(std::move(text));
  if (text.size() >= 2) {
    const char first = text.front();
    const char last = text.back();
    if ((first == '"' && last == '"') || (first == '\'' && last == '\'')) {
      text = text.substr(1, text.size() - 2);
    }
  }

  while (!text.empty()) {
    const char last = text.back();
    if (last == '.' || last == '!' || last == '?' || last == ';' ||
        last == ':') {
      text.pop_back();
    } else {
      break;
    }
  }
  return trim_copy(std::move(text));
}

bool extract_teaching_mapping(const std::string& prompt,
                              std::string* out_trigger,
                              std::string* out_response) {
  if (!out_trigger || !out_response) {
    return false;
  }

  static const std::regex k_when_pattern(
      R"(\b(?:when|whenever)\s+i\s+say\s+(.+?)\s*(?:,|then)?\s*(?:please\s+)?(?:respond|reply|say)\s+(?:with\s+)?(.+?)\s*$)",
      std::regex::icase);
  static const std::regex k_response_first_pattern(
      R"(\b(?:respond|reply|say)\s+(?:with\s+)?(.+?)\s*(?:,|then)?\s*(?:when|whenever)\s+i\s+say\s+(.+?)\s*$)",
      std::regex::icase);
  static const std::regex k_teach_when_pattern(
      R"(\b(?:teach|learn|remember|tell)(?:\s+me)?(?:\s+to)?\s+(?:that\s+)?(?:when|whenever)\s+i\s+say\s+(.+?)\s*(?:,|then)?\s*(?:please\s+)?(?:respond|reply|say)\s+(?:with\s+)?(.+?)\s*$)",
      std::regex::icase);
  static const std::regex k_teach_response_first_pattern(
      R"(\b(?:teach|learn|remember|tell)(?:\s+me)?(?:\s+to)?\s+(?:respond|reply|say)\s+(?:with\s+)?(.+?)\s*(?:,|then)?\s*(?:when|whenever)\s+i\s+say\s+(.+?)\s*$)",
      std::regex::icase);
  static const std::regex k_hindi_when_pattern(
      u8R"((?:जब(?:\s+भी)?\s*मैं)\s+(.+?)\s*(?:कहूं|कहूँ|बोलूं|बोलूँ|कहता\s+हूं|कहता\s+हूँ)\s*(?:,|तो|तब)?\s*(?:कहो|बोलो|जवाब\s+दो|उत्तर\s+दो|रिप्लाई\s+दो)\s+(?:कि\s+)?(.+?)\s*$)");
  static const std::regex k_hindi_response_first_pattern(
      u8R"((?:जब(?:\s+भी)?\s*मैं)\s+(.+?)\s*(?:कहूं|कहूँ|बोलूं|बोलूँ|कहता\s+हूं|कहता\s+हूँ)\s*(?:,|तो|तब)?\s*(.+?)\s*(?:कहो|बोलो|जवाब\s+दो|उत्तर\s+दो|रिप्लाई\s+दो)\s*$)");
  static const std::regex k_telugu_when_pattern(
      u8R"((?:నేను|నేనెప్పుడు)\s+(.+?)\s*(?:అంటే|అన్నప్పుడు|చెప్తే|చెప్పితే)\s*(?:,|అప్పుడు)?\s*(?:చెప్పు|సమాధానం\s+ఇవ్వు|జవాబు\s+ఇవ్వు)\s+(?:అని\s+)?(.+?)\s*$)");
  static const std::regex k_telugu_response_first_pattern(
      u8R"((?:నేను|నేనెప్పుడు)\s+(.+?)\s*(?:అంటే|అన్నప్పుడు|చెప్తే|చెప్పితే)\s*(?:,|అప్పుడు)?\s*(.+?)\s*(?:అని\s+)?(?:చెప్పు|సమాధానం\s+ఇవ్వు|జవాబు\s+ఇవ్వు)\s*$)");

  std::smatch match;
  auto extract_with = [&](const std::regex& pattern,
                          bool response_first) -> bool {
    if (!std::regex_search(prompt, match, pattern) || match.size() < 3) {
      return false;
    }

    std::string trigger;
    std::string response;
    if (response_first) {
      response = strip_wrapping_quotes_and_punct(match[1].str());
      trigger = strip_wrapping_quotes_and_punct(match[2].str());
    } else {
      trigger = strip_wrapping_quotes_and_punct(match[1].str());
      response = strip_wrapping_quotes_and_punct(match[2].str());
    }
    if (trigger.empty() || response.empty()) {
      return false;
    }

    *out_trigger = std::move(trigger);
    *out_response = std::move(response);
    return true;
  };

  if (!extract_with(k_when_pattern, false) &&
      !extract_with(k_teach_when_pattern, false) &&
      !extract_with(k_response_first_pattern, true) &&
      !extract_with(k_teach_response_first_pattern, true) &&
      !extract_with(k_hindi_when_pattern, false) &&
      !extract_with(k_hindi_response_first_pattern, false) &&
      !extract_with(k_telugu_when_pattern, false) &&
      !extract_with(k_telugu_response_first_pattern, false)) {
    return false;
  }
  return true;
}

bool looks_like_teaching_request(const std::string& prompt) {
  static const std::regex k_teaching_intent_pattern(
      R"(\b(?:teach|learn|remember|tell)\b.*\b(?:when|whenever)\s+i\s+say\b)",
      std::regex::icase);
  if (std::regex_search(prompt, k_teaching_intent_pattern)) {
    return true;
  }

  const bool hindi_pattern =
      (contains_marker(prompt, "जब मैं") || contains_marker(prompt, "जब भी मैं")) &&
      (contains_marker(prompt, "कहूं") || contains_marker(prompt, "कहूँ") ||
       contains_marker(prompt, "बोलूं") || contains_marker(prompt, "बोलूँ"));
  if (hindi_pattern) {
    return true;
  }

  const bool telugu_pattern =
      contains_marker(prompt, "నేను") &&
      (contains_marker(prompt, "అంటే") || contains_marker(prompt, "అన్నప్పుడు") ||
       contains_marker(prompt, "చెప్తే") ||
       contains_marker(prompt, "చెప్పితే"));
  return telugu_pattern;
}

std::string build_teaching_ack_reply(const std::string& language_code,
                                     const std::string& trigger,
                                     const std::string& response) {
  if (language_code == "te") {
    return "అద్భుతం. మీరు \"" + trigger + "\" అంటే, నేను \"" + response +
           "\" అంటాను.";
  }
  if (language_code == "hi") {
    return "बढ़िया। जब आप \"" + trigger + "\" कहेंगे, मैं \"" + response +
           "\" कहूंगा।";
  }
  return "Perfect. When you say \"" + trigger + "\", I will respond: " +
         response;
}

std::string build_learning_disabled_reply(const std::string& language_code) {
  if (language_code == "te") {
    return "నేను ఇది నేర్చుకోగలను, కానీ లెర్నింగ్ సెట్టింగ్ ఆఫ్‌లో ఉంది. సెట్టింగ్స్‌లో ఆన్ చేస్తే గుర్తుంచుకుంటాను.";
  }
  if (language_code == "hi") {
    return "मैं यह सीख सकता हूँ, लेकिन लर्निंग सेटिंग बंद है। सेटिंग्स में इसे चालू करें, फिर मैं याद रखूंगा।";
  }
  return "I can learn this, but learning is turned off in settings. Turn it on and I will remember.";
}

std::string build_teaching_example_reply(const std::string& language_code) {
  if (language_code == "te") {
    return "నేను ఇది నేర్చుకోగలను. ఇలా చెప్పండి: \"నేను హాయ్ అంటే, నమస్కారం అని చెప్పు\".";
  }
  if (language_code == "hi") {
    return "मैं यह सीख सकता हूँ। ऐसे कहें: \"जब मैं हाय कहूं, नमस्ते बोलो\"।";
  }
  return "I can learn this. Try: \"When I say hi, respond with Hello\".";
}

size_t utf8_codepoint_length(unsigned char lead_byte) {
  if ((lead_byte & 0x80U) == 0U) {
    return 1;
  }
  if ((lead_byte & 0xE0U) == 0xC0U) {
    return 2;
  }
  if ((lead_byte & 0xF0U) == 0xE0U) {
    return 3;
  }
  if ((lead_byte & 0xF8U) == 0xF0U) {
    return 4;
  }
  return 1;
}

std::vector<std::string> split_response_chunks(const std::string& text) {
  std::vector<std::string> chunks;
  if (text.empty()) {
    return chunks;
  }

  std::string chunk;
  chunk.reserve(48);
  int codepoints_in_chunk = 0;
  for (size_t index = 0; index < text.size();) {
    const unsigned char lead = static_cast<unsigned char>(text[index]);
    size_t cp_len = utf8_codepoint_length(lead);
    if (index + cp_len > text.size()) {
      cp_len = 1;
    }

    chunk.append(text, index, cp_len);
    ++codepoints_in_chunk;

    const bool ascii_split_char =
        cp_len == 1 &&
        (lead == ' ' || lead == '\n' || lead == '\t' || lead == '.' ||
         lead == '!' || lead == '?' || lead == ',' || lead == ';');
    if (ascii_split_char || codepoints_in_chunk >= 24) {
      chunks.push_back(chunk);
      chunk.clear();
      codepoints_in_chunk = 0;
    }
    index += cp_len;
  }
  if (!chunk.empty()) {
    chunks.push_back(chunk);
  }
  return chunks;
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
  g_state.tts_engine.Unload();
  pa::BasicKnowledgeBase::ClearImported();
  g_state.learning_manager.ResetProfile();
  g_state.learning_manager.SetEnabled(true);

  g_state.initialized = false;
  g_state.profile_open = false;
  g_state.wakeword_running = false;
  g_state.llm_loaded = false;
  g_state.llm_cancel_requested = false;
  g_state.tts_loaded = false;
  g_state.learning_enabled = true;
  g_state.adult_mode_enabled = true;
  g_state.state = PA_STATE_IDLE;

  g_state.current_profile.clear();
  g_state.wakeword_backend = "builtin";
  g_state.stt_backend = "builtin";
  g_state.llm_backend = "builtin";
  g_state.tts_backend = "builtin";
  g_state.stt_model_path = "builtin-fallback-stt";
  g_state.stt_threads = 1;
  g_state.last_utterance.clear();
  g_state.preferred_text_language = "en";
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
  g_state.stt_engine.Load(g_state.stt_model_path, g_state.stt_threads);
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

  g_state.llm_cancel_requested = true;
  g_state.voice_pipeline.Interrupt();
  g_state.state = to_pa_state(g_state.voice_pipeline.state());
  emit_event_locked(PA_EVENT_TTS_STOPPED, g_state.state, 0, nullptr, nullptr);
  return PA_OK;
}

pa_result_t pa_runtime_set_backends(const char* wakeword_backend,
                                    const char* stt_backend,
                                    const char* llm_backend,
                                    const char* tts_backend) {
  if (!wakeword_backend || !stt_backend || !llm_backend || !tts_backend) {
    return PA_ERR_INVALID_ARG;
  }

  std::lock_guard<std::mutex> lock(g_mu);
  if (!g_state.initialized) {
    return PA_ERR_NOT_INITIALIZED;
  }

  const std::string normalized_wakeword = trim_copy(wakeword_backend);
  const std::string normalized_stt = trim_copy(stt_backend);
  const std::string normalized_llm = trim_copy(llm_backend);
  const std::string normalized_tts = trim_copy(tts_backend);
  g_state.wakeword_backend =
      normalized_wakeword.empty() ? "builtin" : normalized_wakeword;
  g_state.stt_backend = normalized_stt.empty() ? "builtin" : normalized_stt;
  g_state.llm_backend = normalized_llm.empty() ? "builtin" : normalized_llm;
  g_state.tts_backend = normalized_tts.empty() ? "builtin" : normalized_tts;
  return PA_OK;
}

pa_result_t pa_stt_load(const char* model_path,
                        int32_t threads,
                        const char* language_hint) {
  if (!model_path || model_path[0] == '\0' || threads <= 0) {
    return PA_ERR_INVALID_ARG;
  }

  std::lock_guard<std::mutex> lock(g_mu);
  if (!g_state.initialized) {
    return PA_ERR_NOT_INITIALIZED;
  }
  if (!g_state.stt_engine.Load(model_path, threads)) {
    return PA_ERR_INVALID_STATE;
  }
  g_state.stt_model_path = model_path;
  g_state.stt_threads = threads;
  if (language_hint && language_hint[0] != '\0') {
    const std::string normalized_hint = normalize_language_code(language_hint, "");
    if (!normalized_hint.empty()) {
      g_state.stt_engine.SetLanguageHint(normalized_hint);
      g_state.preferred_text_language = normalized_hint;
      g_state.last_lang = normalized_hint;
    }
  }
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
    g_state.stt_engine.Load(g_state.stt_model_path, g_state.stt_threads);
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
  g_state.llm_cancel_requested = false;
  return PA_OK;
}

pa_result_t pa_llm_cancel(void) {
  std::lock_guard<std::mutex> lock(g_mu);
  if (!g_state.initialized) {
    return PA_ERR_NOT_INITIALIZED;
  }
  if (!g_state.llm_loaded) {
    return PA_ERR_INVALID_STATE;
  }

  g_state.llm_cancel_requested = true;
  set_state_locked(PA_STATE_INTERRUPTED);
  return PA_OK;
}

pa_result_t pa_llm_generate(const char* prompt,
                            pa_llm_token_callback_t stream_cb,
                            pa_llm_done_callback_t done_cb,
                            void* user_data) {
  if (!prompt || !stream_cb || !done_cb) {
    return PA_ERR_INVALID_ARG;
  }

  std::string response;
  std::string response_language = "en";
  {
    std::lock_guard<std::mutex> lock(g_mu);
    if (!g_state.initialized) {
      return PA_ERR_NOT_INITIALIZED;
    }
    if (!g_state.llm_loaded) {
      return PA_ERR_INVALID_STATE;
    }

    g_state.llm_cancel_requested = false;
    set_state_locked(PA_STATE_THINKING);
    if (g_state.voice_pipeline.HasPendingTurn()) {
      g_state.last_lang = g_state.voice_pipeline.PendingLanguage();
    }

    const std::string retrieval_query = g_state.voice_pipeline.HasPendingTurn()
                                            ? g_state.voice_pipeline.PendingUserText()
                                            : std::string(prompt);
    g_state.last_lang = detect_language_from_text(retrieval_query,
                                                  g_state.preferred_text_language,
                                                  g_state.last_lang);
    if (g_state.last_lang.empty()) {
      g_state.last_lang = "en";
    }
    pa::PromptPolicyConfig policy_config;
    policy_config.adult_mode_enabled = g_state.adult_mode_enabled;
    policy_config.custom_system_instructions =
        g_state.custom_system_instructions;

    pa::PromptContextInput prompt_input;
    prompt_input.profile_persona = "";
    prompt_input.conversation_window = "";
    prompt_input.user_text = retrieval_query;
    prompt_input.detected_language = g_state.last_lang;

    std::string teach_trigger;
    std::string teach_response;
    if (extract_teaching_mapping(retrieval_query, &teach_trigger,
                                 &teach_response)) {
      if (!g_state.learning_enabled) {
        response = build_learning_disabled_reply(g_state.last_lang);
        prompt_input.retrieval_block = "";
        prompt_input.retrieval_empty = true;
      } else {
        g_state.learning_manager.IngestTurn(teach_trigger,
                                            teach_response,
                                            g_state.last_lang,
                                            /*user_feedback=*/2,
                                            now_ms());
        response = build_teaching_ack_reply(g_state.last_lang, teach_trigger,
                                            teach_response);
        prompt_input.retrieval_block = "[teaching rule] " + teach_trigger +
                                       " => " + teach_response;
        prompt_input.retrieval_empty = false;
      }
    } else if (looks_like_teaching_request(retrieval_query)) {
      response = build_teaching_example_reply(g_state.last_lang);
      prompt_input.retrieval_block = "";
      prompt_input.retrieval_empty = true;
    } else {
      response = build_unknown_child_reply(g_state.last_lang);
      const auto hint =
          g_state.learning_manager.BuildHint(retrieval_query, g_state.last_lang);
      const auto curriculum_hint =
          pa::BasicKnowledgeBase::Lookup(retrieval_query, g_state.last_lang);
      const bool has_conversational_curriculum =
          curriculum_hint.has_value() &&
          is_conversational_category(curriculum_hint->category);
      const bool prefer_conversational_curriculum =
          hint.has_value() && has_conversational_curriculum &&
          hint->confidence < 0.7f;

      if (hint.has_value() && !prefer_conversational_curriculum) {
        response = build_learned_reply(g_state.last_lang, hint->text);
        prompt_input.retrieval_block = hint->text;
        prompt_input.retrieval_empty = false;
      } else if (curriculum_hint.has_value()) {
        if (is_conversational_category(curriculum_hint->category)) {
          response = curriculum_hint->text;
        } else {
          response =
              build_curriculum_reply(g_state.last_lang, curriculum_hint->text);
        }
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
    response_language = g_state.last_lang.empty() ? "en" : g_state.last_lang;
  }

  const std::vector<std::string> chunks = split_response_chunks(response);
  int32_t done_status = 0;
  std::string streamed_text;
  for (const auto& chunk : chunks) {
    {
      std::lock_guard<std::mutex> lock(g_mu);
      if (g_state.llm_cancel_requested) {
        done_status = 1;
        break;
      }
    }

    stream_cb(chunk.c_str(), user_data);
    streamed_text += chunk;

    {
      std::lock_guard<std::mutex> lock(g_mu);
      emit_event_locked(PA_EVENT_LLM_TOKEN,
                        g_state.state,
                        0,
                        chunk.c_str(),
                        response_language.c_str());
    }
  }

  if (done_status != 0 && streamed_text.empty()) {
    streamed_text = "Generation cancelled.";
  }

  done_cb(done_status, streamed_text.c_str(), user_data);

  {
    std::lock_guard<std::mutex> lock(g_mu);
    if (!g_state.initialized) {
      return PA_ERR_NOT_INITIALIZED;
    }

    emit_event_locked(PA_EVENT_LLM_DONE,
                      g_state.state,
                      done_status,
                      streamed_text.empty() ? nullptr : streamed_text.c_str(),
                      response_language.c_str());
    g_state.last_response = streamed_text;
    if (done_status == 0 && !streamed_text.empty()) {
      g_state.voice_pipeline.OnAssistantResponseFinal(streamed_text);
    }
    g_state.llm_cancel_requested = false;
    if (done_status != 0) {
      set_state_locked(PA_STATE_INTERRUPTED);
    }
    set_state_locked(g_state.wakeword_running ? PA_STATE_HOTWORD_ARMED
                                              : PA_STATE_IDLE);
  }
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

  const std::string normalized_lang = normalize_language_code(lang, "en");
  if (!g_state.tts_engine.Load(voice_pack_path, normalized_lang)) {
    return PA_ERR_INVALID_STATE;
  }

  g_state.tts_loaded = true;
  g_state.last_lang = normalized_lang;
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

  pa::TtsStreamer streamer;
  streamer.Start([&](const int16_t* pcm,
                     size_t frames,
                     int sample_rate_hz,
                     int channels) {
    if (!pcm || frames == 0 || sample_rate_hz <= 0 || channels <= 0) {
      return;
    }
    stream_audio_cb(pcm,
                    static_cast<int32_t>(frames),
                    static_cast<int32_t>(sample_rate_hz),
                    static_cast<int32_t>(channels),
                    user_data);
  });
  const bool spoke = g_state.tts_engine.SpeakStreaming(text, &streamer);
  streamer.Stop();

  emit_event_locked(PA_EVENT_TTS_STOPPED, g_state.state, 0, nullptr, nullptr);
  set_state_locked(g_state.wakeword_running ? PA_STATE_HOTWORD_ARMED
                                             : PA_STATE_IDLE);
  return spoke ? PA_OK : PA_ERR_INVALID_STATE;
}

pa_result_t pa_tts_stop(void) {
  std::lock_guard<std::mutex> lock(g_mu);
  if (!g_state.initialized) {
    return PA_ERR_NOT_INITIALIZED;
  }

  g_state.tts_engine.Stop();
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

pa_result_t pa_learning_get_experience_count(int32_t* out_count) {
  if (!out_count) {
    return PA_ERR_INVALID_ARG;
  }

  std::lock_guard<std::mutex> lock(g_mu);
  if (!g_state.initialized) {
    return PA_ERR_NOT_INITIALIZED;
  }

  *out_count = static_cast<int32_t>(g_state.learning_manager.ExperienceCount());
  return PA_OK;
}

pa_result_t pa_learning_get_experience_at(int32_t index,
                                          pa_learning_experience_t* out_experience) {
  if (index < 0 || !out_experience) {
    return PA_ERR_INVALID_ARG;
  }

  std::lock_guard<std::mutex> lock(g_mu);
  if (!g_state.initialized) {
    return PA_ERR_NOT_INITIALIZED;
  }

  const auto experience =
      g_state.learning_manager.GetExperienceAt(static_cast<size_t>(index));
  if (!experience.has_value()) {
    return PA_ERR_INVALID_ARG;
  }

  const std::string language =
      experience->language.empty() ? g_state.last_lang : experience->language;
  out_experience->user_text = dup_c_str(experience->user_text);
  out_experience->assistant_text = dup_c_str(experience->assistant_text);
  out_experience->language = dup_c_str(language.empty() ? "en" : language);
  out_experience->user_feedback = experience->user_feedback;
  out_experience->timestamp_ms = experience->timestamp_ms;

  if (!out_experience->user_text || !out_experience->assistant_text ||
      !out_experience->language) {
    std::free(const_cast<char*>(out_experience->user_text));
    std::free(const_cast<char*>(out_experience->assistant_text));
    std::free(const_cast<char*>(out_experience->language));
    out_experience->user_text = nullptr;
    out_experience->assistant_text = nullptr;
    out_experience->language = nullptr;
    out_experience->user_feedback = 0;
    out_experience->timestamp_ms = 0;
    return PA_ERR_INTERNAL;
  }

  return PA_OK;
}

pa_result_t pa_learning_update_experience_at(int32_t index,
                                             const char* user_text,
                                             const char* assistant_text,
                                             const char* language,
                                             int32_t user_feedback) {
  if (index < 0 || !user_text || !assistant_text || user_text[0] == '\0' ||
      assistant_text[0] == '\0') {
    return PA_ERR_INVALID_ARG;
  }

  std::lock_guard<std::mutex> lock(g_mu);
  if (!g_state.initialized) {
    return PA_ERR_NOT_INITIALIZED;
  }

  const std::string lang =
      (language && language[0] != '\0') ? language : g_state.last_lang;
  if (!g_state.learning_manager.UpdateExperienceAt(
          static_cast<size_t>(index),
          user_text,
          assistant_text,
          lang,
          user_feedback,
          now_ms())) {
    return PA_ERR_INVALID_ARG;
  }
  return PA_OK;
}

pa_result_t pa_learning_delete_experience_at(int32_t index) {
  if (index < 0) {
    return PA_ERR_INVALID_ARG;
  }

  std::lock_guard<std::mutex> lock(g_mu);
  if (!g_state.initialized) {
    return PA_ERR_NOT_INITIALIZED;
  }

  if (!g_state.learning_manager.DeleteExperienceAt(static_cast<size_t>(index))) {
    return PA_ERR_INVALID_ARG;
  }
  return PA_OK;
}

void pa_learning_experience_free(pa_learning_experience_t* experience) {
  if (!experience) {
    return;
  }
  std::free(const_cast<char*>(experience->user_text));
  std::free(const_cast<char*>(experience->assistant_text));
  std::free(const_cast<char*>(experience->language));
  experience->user_text = nullptr;
  experience->assistant_text = nullptr;
  experience->language = nullptr;
  experience->user_feedback = 0;
  experience->timestamp_ms = 0;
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

void pa_event_free(const pa_event_t* event) {
  free_event_heap(const_cast<pa_event_t*>(event));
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
