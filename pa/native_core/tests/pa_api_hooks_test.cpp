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
  std::string final_text;
  int status_code = -1;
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
}

void LlmTokenCallback(const char* token, void* user_data) {
  if (!user_data || !token) {
    return;
  }
  auto* collector = static_cast<LlmCollector*>(user_data);
  collector->token_stream += token;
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

}  // namespace

int main() {
  EventCollector collector;

  assert(pa_init("/tmp/pa_test") == PA_OK);
  assert(pa_set_event_callback(EventCallback, &collector) == PA_OK);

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
  assert(learned_reply.final_text.find("From what you taught me:") !=
         std::string::npos);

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
