#include <cassert>
#include <cstdint>
#include <fstream>
#include <iostream>
#include <string>
#include <vector>

#include "pa_api.h"

namespace {

struct EventSnapshot {
  pa_event_type_t type;
  pa_state_t state;
  std::string text;
  std::string language;
};

struct EventCollector {
  std::vector<EventSnapshot> events;
};

struct LlmCollector {
  std::string token_stream;
  std::vector<std::string> token_chunks;
  std::string final_text;
  int status_code = -1;
  bool cancel_on_first_token = false;
  bool cancel_invoked = false;
};

void EventCallback(const pa_event_t* event, void* user_data) {
  if (!event || !user_data) {
    return;
  }
  auto* collector = static_cast<EventCollector*>(user_data);
  EventSnapshot snapshot;
  snapshot.type = event->type;
  snapshot.state = event->state;
  snapshot.text = event->text ? event->text : "";
  snapshot.language = event->language ? event->language : "";
  collector->events.push_back(std::move(snapshot));
  pa_event_free(event);
}

void LlmTokenCallback(const char* token, void* user_data) {
  if (!user_data || !token) {
    return;
  }
  auto* collector = static_cast<LlmCollector*>(user_data);
  collector->token_chunks.emplace_back(token);
  collector->token_stream += token;
  if (collector->cancel_on_first_token && !collector->cancel_invoked) {
    collector->cancel_invoked = true;
    pa_llm_cancel();
  }
}

void LlmDoneCallback(int32_t status_code, const char* final_text, void* user_data) {
  if (!user_data) {
    return;
  }
  auto* collector = static_cast<LlmCollector*>(user_data);
  collector->status_code = status_code;
  collector->final_text = final_text ? final_text : "";
}

bool HasEvent(const EventCollector& collector, pa_event_type_t type) {
  for (const auto& event : collector.events) {
    if (event.type == type) {
      return true;
    }
  }
  return false;
}

bool IsSupportedLanguageCode(const char* code) {
  if (!code) {
    return false;
  }
  const std::string value(code);
  return value == "te" || value == "hi" || value == "en";
}

bool IsUtf8ContinuationByte(unsigned char byte) {
  return (byte & 0xC0U) == 0x80U;
}

bool IsValidUtf8(const std::string& text) {
  for (size_t index = 0; index < text.size();) {
    const unsigned char lead = static_cast<unsigned char>(text[index]);
    if ((lead & 0x80U) == 0U) {
      ++index;
      continue;
    }

    size_t expected_continuations = 0;
    unsigned char min_second = 0x80U;
    unsigned char max_second = 0xBFU;
    if (lead >= 0xC2U && lead <= 0xDFU) {
      expected_continuations = 1;
    } else if (lead == 0xE0U) {
      expected_continuations = 2;
      min_second = 0xA0U;
    } else if (lead >= 0xE1U && lead <= 0xECU) {
      expected_continuations = 2;
    } else if (lead == 0xEDU) {
      expected_continuations = 2;
      max_second = 0x9FU;
    } else if (lead >= 0xEEU && lead <= 0xEFU) {
      expected_continuations = 2;
    } else if (lead == 0xF0U) {
      expected_continuations = 3;
      min_second = 0x90U;
    } else if (lead >= 0xF1U && lead <= 0xF3U) {
      expected_continuations = 3;
    } else if (lead == 0xF4U) {
      expected_continuations = 3;
      max_second = 0x8FU;
    } else {
      return false;
    }

    if (index + expected_continuations >= text.size()) {
      return false;
    }

    const unsigned char second = static_cast<unsigned char>(text[index + 1]);
    if (second < min_second || second > max_second) {
      return false;
    }
    for (size_t offset = 1; offset <= expected_continuations; ++offset) {
      const unsigned char current =
          static_cast<unsigned char>(text[index + offset]);
      if (!IsUtf8ContinuationByte(current)) {
        return false;
      }
    }
    index += expected_continuations + 1;
  }
  return true;
}

void AssertCollectorTokenChunksAreUtf8(const LlmCollector& collector) {
  for (const auto& token : collector.token_chunks) {
    assert(IsValidUtf8(token));
  }
}

}  // namespace

int main() {
  EventCollector collector;

  assert(pa_init("/tmp/pa_test") == PA_OK);
  assert(pa_set_event_callback(EventCallback, &collector) == PA_OK);
  assert(pa_runtime_set_backends("builtin", "builtin", "builtin", "builtin") ==
         PA_OK);
  assert(pa_stt_load("builtin-fallback-stt", 1, "en") == PA_OK);

  const char* imported_knowledge_path = "/tmp/pa_imported_knowledge.txt";
  {
    std::ofstream out(imported_knowledge_path);
    out << "PA-KNOWLEDGE-V1\n";
    out << "science|en|quantum mechanics,quantum|Quantum mechanics studies very small particles.\n";
  }
  assert(pa_knowledge_import_file(imported_knowledge_path) == PA_OK);
  int32_t imported_count = 0;
  assert(pa_knowledge_get_imported_count(&imported_count) == PA_OK);
  assert(imported_count == 1);

  assert(pa_llm_load("/tmp/model.gguf", 4, 2048) == PA_OK);
  const char* basic_math_query = "What is 12 + 8?";
  LlmCollector math_reply;
  assert(pa_llm_generate(basic_math_query, LlmTokenCallback, LlmDoneCallback,
                         &math_reply) == PA_OK);
  assert(math_reply.status_code == 0);
  assert(math_reply.final_text.find("20") != std::string::npos);

  LlmCollector hindi_script_reply;
  assert(pa_llm_generate("नमस्ते", LlmTokenCallback, LlmDoneCallback,
                         &hindi_script_reply) == PA_OK);
  assert(hindi_script_reply.status_code == 0);
  AssertCollectorTokenChunksAreUtf8(hindi_script_reply);
  assert(hindi_script_reply.final_text.find("नमस्ते") != std::string::npos ||
         hindi_script_reply.final_text.find("आप") != std::string::npos);

  LlmCollector telugu_script_reply;
  assert(pa_llm_generate("నమస్తే", LlmTokenCallback, LlmDoneCallback,
                         &telugu_script_reply) == PA_OK);
  assert(telugu_script_reply.status_code == 0);
  AssertCollectorTokenChunksAreUtf8(telugu_script_reply);
  assert(telugu_script_reply.final_text.find("నమస్తే") != std::string::npos ||
         telugu_script_reply.final_text.find("మీ") != std::string::npos);

  assert(pa_stt_load("builtin-fallback-stt", 1, "hi") == PA_OK);
  LlmCollector preferred_hindi_reply;
  assert(pa_llm_generate("Hi there", LlmTokenCallback, LlmDoneCallback,
                         &preferred_hindi_reply) == PA_OK);
  assert(preferred_hindi_reply.status_code == 0);
  assert(preferred_hindi_reply.final_text.find("नमस्ते") != std::string::npos ||
         preferred_hindi_reply.final_text.find("आप") != std::string::npos);

  assert(pa_stt_load("builtin-fallback-stt", 1, "te") == PA_OK);
  LlmCollector preferred_telugu_reply;
  assert(pa_llm_generate("Hello there", LlmTokenCallback, LlmDoneCallback,
                         &preferred_telugu_reply) == PA_OK);
  assert(preferred_telugu_reply.status_code == 0);
  assert(preferred_telugu_reply.final_text.find("నమస్తే") != std::string::npos ||
         preferred_telugu_reply.final_text.find("మీ") != std::string::npos);

  assert(pa_stt_load("builtin-fallback-stt", 1, "en") == PA_OK);

  assert(pa_learning_ingest_turn("hi",
                                 "I do not know this yet. Please teach me, and I will remember it.",
                                 "en",
                                 0) == PA_OK);

  LlmCollector greeting_reply;
  assert(pa_llm_generate("Hi there", LlmTokenCallback, LlmDoneCallback,
                         &greeting_reply) == PA_OK);
  assert(greeting_reply.status_code == 0);
  assert(greeting_reply.final_text.find("Hello") != std::string::npos);

  LlmCollector empathy_reply;
  assert(pa_llm_generate("I feel sad today", LlmTokenCallback, LlmDoneCallback,
                         &empathy_reply) == PA_OK);
  assert(empathy_reply.status_code == 0);
  assert(empathy_reply.final_text.find("sorry") != std::string::npos ||
         empathy_reply.final_text.find("here with you") != std::string::npos);

  LlmCollector cancelled_reply;
  cancelled_reply.cancel_on_first_token = true;
  assert(pa_llm_generate("Explain photosynthesis in detail",
                         LlmTokenCallback,
                         LlmDoneCallback,
                         &cancelled_reply) == PA_OK);
  assert(cancelled_reply.cancel_invoked);
  assert(cancelled_reply.status_code != 0);

  const char* knowledge_query = "What is quantum mechanics?";
  LlmCollector unknown_reply;
  assert(pa_llm_generate(knowledge_query, LlmTokenCallback, LlmDoneCallback,
                         &unknown_reply) == PA_OK);
  assert(unknown_reply.status_code == 0);
  assert(!unknown_reply.final_text.empty());
  assert(unknown_reply.final_text.find("Quantum mechanics studies very small particles.") !=
         std::string::npos);

  assert(pa_learning_ingest_turn(knowledge_query,
                                 "It studies physics at very small scales.",
                                 "en",
                                 1) == PA_OK);
  LlmCollector learned_reply;
  assert(pa_llm_generate(knowledge_query, LlmTokenCallback, LlmDoneCallback,
                         &learned_reply) == PA_OK);
  assert(learned_reply.status_code == 0);
  assert(learned_reply.final_text.find("Here is what I remember from you:") !=
             std::string::npos ||
         learned_reply.final_text.find("From what you taught me:") !=
             std::string::npos);

  const char* teach_prompt = "When I say hi, respond with Hello boss";
  LlmCollector teach_ack;
  assert(pa_llm_generate(teach_prompt, LlmTokenCallback, LlmDoneCallback,
                         &teach_ack) == PA_OK);
  assert(teach_ack.status_code == 0);
  assert(teach_ack.final_text.find("When you say") != std::string::npos);

  LlmCollector taught_hi_reply;
  assert(pa_llm_generate("HI!", LlmTokenCallback, LlmDoneCallback,
                         &taught_hi_reply) == PA_OK);
  assert(taught_hi_reply.status_code == 0);
  assert(taught_hi_reply.final_text.find("Here is what I remember from you:") !=
             std::string::npos ||
         taught_hi_reply.final_text.find("From what you taught me:") !=
             std::string::npos);
  assert(taught_hi_reply.final_text.find("Hello boss") != std::string::npos);

  const char* teach_prompt_response_first =
      "Teach me to respond with Welcome back when I say hello";
  LlmCollector teach_response_first_ack;
  assert(pa_llm_generate(teach_prompt_response_first,
                         LlmTokenCallback,
                         LlmDoneCallback,
                         &teach_response_first_ack) == PA_OK);
  assert(teach_response_first_ack.status_code == 0);
  assert(teach_response_first_ack.final_text.find("When you say") !=
         std::string::npos);

  LlmCollector taught_hello_reply;
  assert(pa_llm_generate("HELLO!!", LlmTokenCallback, LlmDoneCallback,
                         &taught_hello_reply) == PA_OK);
  assert(taught_hello_reply.status_code == 0);
  assert(taught_hello_reply.final_text.find("Here is what I remember from you:") !=
             std::string::npos ||
         taught_hello_reply.final_text.find("From what you taught me:") !=
             std::string::npos);
  assert(taught_hello_reply.final_text.find("Welcome back") !=
         std::string::npos);

  LlmCollector incomplete_teach_request;
  assert(pa_llm_generate("Teach me what to respond whenever I say hi",
                         LlmTokenCallback,
                         LlmDoneCallback,
                         &incomplete_teach_request) == PA_OK);
  assert(incomplete_teach_request.status_code == 0);
  assert(incomplete_teach_request.final_text.find(
             "Try: \"When I say hi, respond with Hello\"") !=
         std::string::npos);

  const char* teach_prompt_hindi = u8"जब मैं नमस्ते कहूं, नमस्कार बोलो";
  LlmCollector teach_hindi_ack;
  assert(pa_llm_generate(teach_prompt_hindi,
                         LlmTokenCallback,
                         LlmDoneCallback,
                         &teach_hindi_ack) == PA_OK);
  assert(teach_hindi_ack.status_code == 0);
  AssertCollectorTokenChunksAreUtf8(teach_hindi_ack);
  assert(teach_hindi_ack.final_text.find(u8"ठीक है") != std::string::npos ||
         teach_hindi_ack.final_text.find(u8"बढ़िया") != std::string::npos);

  LlmCollector taught_hindi_reply;
  assert(pa_llm_generate(u8"नमस्ते!", LlmTokenCallback, LlmDoneCallback,
                         &taught_hindi_reply) == PA_OK);
  assert(taught_hindi_reply.status_code == 0);
  AssertCollectorTokenChunksAreUtf8(taught_hindi_reply);
  assert(taught_hindi_reply.final_text.find(u8"आपने मुझे जो सिखाया") !=
         std::string::npos);
  assert(taught_hindi_reply.final_text.find(u8"नमस्कार") != std::string::npos);

  const char* teach_prompt_telugu = u8"నేను హాయ్ అంటే, నమస్కారం అని చెప్పు";
  LlmCollector teach_telugu_ack;
  assert(pa_llm_generate(teach_prompt_telugu,
                         LlmTokenCallback,
                         LlmDoneCallback,
                         &teach_telugu_ack) == PA_OK);
  assert(teach_telugu_ack.status_code == 0);
  AssertCollectorTokenChunksAreUtf8(teach_telugu_ack);
  assert(teach_telugu_ack.final_text.find(u8"సరే") != std::string::npos ||
         teach_telugu_ack.final_text.find(u8"అద్భుతం") != std::string::npos);

  LlmCollector taught_telugu_reply;
  assert(pa_llm_generate(u8"హాయ్", LlmTokenCallback, LlmDoneCallback,
                         &taught_telugu_reply) == PA_OK);
  assert(taught_telugu_reply.status_code == 0);
  AssertCollectorTokenChunksAreUtf8(taught_telugu_reply);
  assert(taught_telugu_reply.final_text.find(u8"మీరు నాకు నేర్పింది") !=
         std::string::npos);
  assert(taught_telugu_reply.final_text.find(u8"నమస్కారం") !=
         std::string::npos);

  LlmCollector incomplete_hindi_teach_request;
  assert(pa_llm_generate(u8"जब मैं hi कहूं क्या बोलना है",
                         LlmTokenCallback,
                         LlmDoneCallback,
                         &incomplete_hindi_teach_request) == PA_OK);
  assert(incomplete_hindi_teach_request.status_code == 0);
  AssertCollectorTokenChunksAreUtf8(incomplete_hindi_teach_request);
  assert(incomplete_hindi_teach_request.final_text.find(u8"ऐसे कहें") !=
         std::string::npos);

  LlmCollector incomplete_telugu_teach_request;
  assert(pa_llm_generate(u8"నేను hi అంటే ఏమి చెప్పాలి",
                         LlmTokenCallback,
                         LlmDoneCallback,
                         &incomplete_telugu_teach_request) == PA_OK);
  assert(incomplete_telugu_teach_request.status_code == 0);
  AssertCollectorTokenChunksAreUtf8(incomplete_telugu_teach_request);
  assert(incomplete_telugu_teach_request.final_text.find(u8"ఇలా చెప్పండి") !=
         std::string::npos);

  int32_t memory_count = 0;
  assert(pa_learning_get_experience_count(&memory_count) == PA_OK);
  assert(memory_count >= 5);

  const int32_t memory_index = memory_count - 1;
  pa_learning_experience_t experience{};
  assert(pa_learning_get_experience_at(memory_index, &experience) == PA_OK);
  assert(experience.user_text != nullptr);
  assert(experience.assistant_text != nullptr);
  assert(experience.language != nullptr);
  assert(experience.timestamp_ms > 0);
  pa_learning_experience_free(&experience);

  assert(pa_learning_update_experience_at(
             memory_index, "hello", "Howdy partner", "en", 2) == PA_OK);
  pa_learning_experience_t updated_experience{};
  assert(pa_learning_get_experience_at(memory_index, &updated_experience) ==
         PA_OK);
  assert(std::string(updated_experience.assistant_text).find("Howdy partner") !=
         std::string::npos);
  pa_learning_experience_free(&updated_experience);

  assert(pa_learning_delete_experience_at(memory_index) == PA_OK);
  int32_t memory_count_after_delete = 0;
  assert(pa_learning_get_experience_count(&memory_count_after_delete) == PA_OK);
  assert(memory_count_after_delete == memory_count - 1);

  assert(pa_knowledge_clear_imported() == PA_OK);
  assert(pa_knowledge_get_imported_count(&imported_count) == PA_OK);
  assert(imported_count == 0);

  assert(pa_wakeword_start(PA_WAKEWORD_BACKGROUND, 0.55f) == PA_OK);
  assert(pa_test_trigger_wakeword() == PA_OK);
  assert(HasEvent(collector, PA_EVENT_WAKEWORD_DETECTED));

  std::vector<int16_t> speech(160, 1200);
  std::vector<int16_t> silence(160, 0);

  assert(pa_test_inject_audio_frame(speech.data(), 160, 16000, 1) == PA_OK);
  for (int i = 0; i < 12; ++i) {
    assert(pa_test_inject_audio_frame(silence.data(), 160, 16000, 1) == PA_OK);
  }

  assert(HasEvent(collector, PA_EVENT_VAD_SPEECH_START));
  assert(HasEvent(collector, PA_EVENT_VAD_SPEECH_END));

  pa_stt_result_t stt_result{};
  assert(pa_stt_transcribe_last_utterance(&stt_result) == PA_OK);
  assert(stt_result.text != nullptr);
  assert(stt_result.language != nullptr);
  assert(IsSupportedLanguageCode(stt_result.language));
  assert(HasEvent(collector, PA_EVENT_STT_PARTIAL));
  assert(HasEvent(collector, PA_EVENT_STT_FINAL));
  pa_stt_result_free(&stt_result);

  assert(pa_wakeword_stop() == PA_OK);
  assert(pa_shutdown() == PA_OK);

  std::cout << "PA API wakeword + test hook checks passed." << std::endl;
  return 0;
}
