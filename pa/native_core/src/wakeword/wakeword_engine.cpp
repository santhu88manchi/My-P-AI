#include "wakeword_engine.h"

namespace pa {

bool WakewordEngine::Start(WakewordMode mode,
                           float sensitivity,
                           DetectedCallback on_detected) {
  if (!IsModeSupported(mode) || sensitivity <= 0.0f || sensitivity > 1.0f ||
      !on_detected) {
    return false;
  }

  std::lock_guard<std::mutex> lock(mu_);
  mode_ = mode;
  sensitivity_ = sensitivity;
  callback_ = std::move(on_detected);
  running_ = true;
  return true;
}

void WakewordEngine::Stop() {
  std::lock_guard<std::mutex> lock(mu_);
  running_ = false;
  callback_ = nullptr;
}

bool WakewordEngine::TriggerDetectionForTest() {
  DetectedCallback callback;
  {
    std::lock_guard<std::mutex> lock(mu_);
    if (!running_ || !callback_) {
      return false;
    }
    callback = callback_;
  }
  callback();
  return true;
}

bool WakewordEngine::IsRunning() const {
  std::lock_guard<std::mutex> lock(mu_);
  return running_;
}

WakewordMode WakewordEngine::mode() const {
  std::lock_guard<std::mutex> lock(mu_);
  return mode_;
}

float WakewordEngine::sensitivity() const {
  std::lock_guard<std::mutex> lock(mu_);
  return sensitivity_;
}

bool WakewordEngine::IsModeSupported(WakewordMode mode) const {
  switch (mode) {
    case WakewordMode::kForegroundOnly:
    case WakewordMode::kBackground:
    case WakewordMode::kAlwaysOn:
      return true;
  }
  return false;
}

}  // namespace pa
