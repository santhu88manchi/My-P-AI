#ifndef PA_VAD_H_
#define PA_VAD_H_

#include <cstddef>
#include <cstdint>

namespace pa {

enum class VadDecision {
  kSilence,
  kSpeechStart,
  kSpeechContinue,
  kSpeechEnd,
};

struct VadConfig {
  int sample_rate_hz = 16000;
  int frame_ms = 20;
  float start_threshold = 700.0f;
  float end_threshold = 350.0f;
  int hangover_frames = 12;
};

class Vad {
 public:
  explicit Vad(VadConfig config);

  VadDecision Process(const int16_t* pcm, size_t frames);
  void Reset();
  bool in_speech() const;
  VadConfig config() const;

 private:
  float FrameEnergy(const int16_t* pcm, size_t frames) const;

  VadConfig config_;
  bool in_speech_ = false;
  int silence_run_ = 0;
};

}  // namespace pa

#endif  // PA_VAD_H_
