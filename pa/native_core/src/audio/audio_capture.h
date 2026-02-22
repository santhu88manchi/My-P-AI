#ifndef PA_AUDIO_CAPTURE_H_
#define PA_AUDIO_CAPTURE_H_

#include <cstddef>
#include <cstdint>
#include <functional>
#include <mutex>

namespace pa {

class AudioCapture {
 public:
  struct Config {
    int sample_rate_hz = 16000;
    int channels = 1;
    int frames_per_buffer = 160;
  };

  using FrameCallback = std::function<void(const int16_t* pcm,
                                           size_t frames,
                                           int sample_rate_hz,
                                           int channels)>;

  AudioCapture() = default;

  bool Start(const Config& config, FrameCallback callback);
  void Stop();
  bool PushExternalFrame(const int16_t* pcm, size_t frames);

  bool IsRunning() const;
  Config config() const;

 private:
  bool running_ = false;
  Config config_{};
  FrameCallback callback_;

  mutable std::mutex mu_;
};

}  // namespace pa

#endif  // PA_AUDIO_CAPTURE_H_
