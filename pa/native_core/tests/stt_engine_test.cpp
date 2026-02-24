#include <cassert>
#include <cstdint>
#include <cstdlib>
#include <filesystem>
#include <fstream>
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

void TestWhisperCliBackendTranscribe() {
  std::error_code ec;
  const std::filesystem::path temp_dir = std::filesystem::temp_directory_path(ec);
  assert(!ec);

  const std::filesystem::path script_path =
      temp_dir / "pa_fake_whisper_cli.sh";
  {
    std::ofstream script(script_path);
    assert(script.is_open());
    script << "#!/bin/sh\n";
    script << "out_base=\"\"\n";
    script << "while [ \"$#\" -gt 0 ]; do\n";
    script << "  if [ \"$1\" = \"-of\" ]; then\n";
    script << "    shift\n";
    script << "    out_base=\"$1\"\n";
    script << "  fi\n";
    script << "  shift\n";
    script << "done\n";
    script << "if [ -z \"$out_base\" ]; then\n";
    script << "  exit 2\n";
    script << "fi\n";
    script << "printf \"recognized speech from whisper-cli\\n\" > \"${out_base}.txt\"\n";
    script << "exit 0\n";
  }

  std::filesystem::permissions(
      script_path,
      std::filesystem::perms::owner_all |
          std::filesystem::perms::group_read |
          std::filesystem::perms::group_exec |
          std::filesystem::perms::others_read |
          std::filesystem::perms::others_exec,
      std::filesystem::perm_options::replace,
      ec);
  assert(!ec);

  assert(setenv("PA_WHISPER_CLI", script_path.c_str(), 1) == 0);
  pa::SttEngine stt;
  assert(stt.Load("whisper-cli:/tmp/offline-whisper.bin", 2));

  std::vector<int16_t> speech(320, 900);
  auto result = stt.Transcribe(speech.data(), speech.size(), 16000);
  assert(result.has_value());
  assert(result->text.find("recognized speech from whisper-cli") !=
         std::string::npos);
  assert(result->language == "en");

  assert(unsetenv("PA_WHISPER_CLI") == 0);
  std::filesystem::remove(script_path, ec);
}

}  // namespace

int main() {
  TestSttFallbackTranscribeAndPartial();
  TestSttLanguageHint();
  TestSttSilence();
  TestWhisperCliBackendTranscribe();

  std::cout << "STT engine tests passed." << std::endl;
  return 0;
}
