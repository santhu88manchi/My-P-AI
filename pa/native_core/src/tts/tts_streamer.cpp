#include "tts_streamer.h"

namespace pa {

void TtsStreamer::Start(AudioChunkCallback callback) {
  callback_ = std::move(callback);
  running_ = true;
}

void TtsStreamer::Push(const int16_t* pcm,
                       size_t frames,
                       int sample_rate_hz,
                       int channels) {
  if (!running_ || !callback_) {
    return;
  }
  callback_(pcm, frames, sample_rate_hz, channels);
}

void TtsStreamer::Stop() {
  running_ = false;
  callback_ = nullptr;
}

bool TtsStreamer::IsRunning() const {
  return running_;
}

}  // namespace pa
