#ifndef PA_TTS_STREAMER_H_
#define PA_TTS_STREAMER_H_

#include <cstddef>
#include <cstdint>
#include <functional>

namespace pa {

class TtsStreamer {
 public:
  using AudioChunkCallback = std::function<void(const int16_t* pcm,
                                                size_t frames,
                                                int sample_rate_hz,
                                                int channels)>;

  void Start(AudioChunkCallback callback);
  void Push(const int16_t* pcm, size_t frames, int sample_rate_hz, int channels);
  void Stop();

  bool IsRunning() const;

 private:
  bool running_ = false;
  AudioChunkCallback callback_;
};

}  // namespace pa

#endif  // PA_TTS_STREAMER_H_
