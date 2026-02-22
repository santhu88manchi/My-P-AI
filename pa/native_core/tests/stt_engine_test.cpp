#include <cassert>
#include <cstdint>
#include <iostream>
#include <string>
#include <vector>

#include "stt_engine.h"

namespace {

bool IsSupportedLanguage(const std::string& code) {
  return code == "te" || code == "hi" || code == "en";
}

void TestSttFallbackTranscribeAndPartial() {
  pa::SttEngine stt;

  std::vector<int16_t> speech(320, 900);
  bool partial_called = false;
  auto result = stt.Transcribe(
      speech.data(),
      speech.size(),
      16000,
      [&](const pa::SttResult& partial) {
        partial_called = true;
        assert(IsSupportedLanguage(partial.language));
      });

  assert(result.has_value());
  assert(partial_called);
  assert(!result->text.empty());
  assert(IsSupportedLanguage(result->language));
  assert(result->confidence > 0.0f);
}

void TestSttLanguageHint() {
  pa::SttEngine stt;
  assert(stt.Load("/tmp/whisper-hi.bin", 2));

  stt.SetLanguageHint("te");
  std::vector<int16_t> speech(320, 900);
  auto result = stt.Transcribe(speech.data(), speech.size(), 16000);
  assert(result.has_value());
  assert(result->language == "te");

  stt.SetLanguageHint("unknown-lang");
  result = stt.Transcribe(speech.data(), speech.size(), 16000);
  assert(result.has_value());
  assert(result->language == "en");
}

void TestSttSilence() {
  pa::SttEngine stt;
  stt.SetLanguageHint("hi");

  std::vector<int16_t> silence(320, 0);
  auto result = stt.Transcribe(silence.data(), silence.size(), 16000);
  assert(result.has_value());
  assert(result->text.empty());
  assert(result->language == "hi");
}

}  // namespace

int main() {
  TestSttFallbackTranscribeAndPartial();
  TestSttLanguageHint();
  TestSttSilence();

  std::cout << "STT engine tests passed." << std::endl;
  return 0;
}
