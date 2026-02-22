#include "tts_engine.h"

#include <array>

#include "tts_streamer.h"

namespace pa {

bool TtsEngine::Load(const std::string& voice_pack_path,
                     const std::string& language_code) {
  if (voice_pack_path.empty() || language_code.empty()) {
    return false;
  }
  loaded_ = true;
  language_ = language_code;
  return true;
}

void TtsEngine::Unload() {
  loaded_ = false;
  language_.clear();
}

bool TtsEngine::IsLoaded() const {
  return loaded_;
}

bool TtsEngine::SpeakStreaming(const std::string& text, TtsStreamer* streamer) {
  if (!loaded_ || text.empty() || !streamer || !streamer->IsRunning()) {
    return false;
  }

  std::array<int16_t, 160> silence{};
  streamer->Push(silence.data(), silence.size(), 16000, 1);
  return true;
}

void TtsEngine::Stop() {
  // Real implementation will stop decoder and flush stream state.
}

}  // namespace pa
