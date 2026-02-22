#ifndef PA_WAKEWORD_ENGINE_H_
#define PA_WAKEWORD_ENGINE_H_

#include <functional>
#include <mutex>

namespace pa {

enum class WakewordMode {
  kForegroundOnly = 1,
  kBackground = 2,
  kAlwaysOn = 3,
};

class WakewordEngine {
 public:
  using DetectedCallback = std::function<void()>;

  bool Start(WakewordMode mode, float sensitivity, DetectedCallback on_detected);
  void Stop();
  bool TriggerDetectionForTest();

  bool IsRunning() const;
  WakewordMode mode() const;
  float sensitivity() const;

 private:
  bool IsModeSupported(WakewordMode mode) const;

  bool running_ = false;
  WakewordMode mode_ = WakewordMode::kForegroundOnly;
  float sensitivity_ = 0.5f;
  DetectedCallback callback_;
  mutable std::mutex mu_;
};

}  // namespace pa

#endif  // PA_WAKEWORD_ENGINE_H_
