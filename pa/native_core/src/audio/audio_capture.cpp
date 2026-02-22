#include "audio_capture.h"

namespace pa {

bool AudioCapture::Start(const Config& config, FrameCallback callback) {
  if (config.sample_rate_hz <= 0 || config.channels <= 0 ||
      config.frames_per_buffer <= 0 || !callback) {
    return false;
  }

  std::lock_guard<std::mutex> lock(mu_);
  if (running_) {
    return false;
  }

  config_ = config;
  callback_ = std::move(callback);
  running_ = true;
  return true;
}

void AudioCapture::Stop() {
  std::lock_guard<std::mutex> lock(mu_);
  running_ = false;
  callback_ = nullptr;
}

bool AudioCapture::PushExternalFrame(const int16_t* pcm, size_t frames) {
  FrameCallback callback;
  Config config;

  {
    std::lock_guard<std::mutex> lock(mu_);
    if (!running_ || !callback_ || !pcm || frames == 0) {
      return false;
    }
    callback = callback_;
    config = config_;
  }

  callback(pcm, frames, config.sample_rate_hz, config.channels);
  return true;
}

bool AudioCapture::IsRunning() const {
  std::lock_guard<std::mutex> lock(mu_);
  return running_;
}

AudioCapture::Config AudioCapture::config() const {
  std::lock_guard<std::mutex> lock(mu_);
  return config_;
}

}  // namespace pa
