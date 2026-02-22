#include "vad.h"

#include <cmath>

namespace pa {

Vad::Vad(VadConfig config) : config_(config) {
  if (config_.sample_rate_hz <= 0) {
    config_.sample_rate_hz = 16000;
  }
  if (config_.frame_ms <= 0) {
    config_.frame_ms = 20;
  }
  if (config_.start_threshold < 0.0f) {
    config_.start_threshold = 0.0f;
  }
  if (config_.end_threshold < 0.0f) {
    config_.end_threshold = 0.0f;
  }
  if (config_.hangover_frames <= 0) {
    config_.hangover_frames = 1;
  }
}

VadDecision Vad::Process(const int16_t* pcm, size_t frames) {
  if (!pcm || frames == 0) {
    return VadDecision::kSilence;
  }

  const float energy = FrameEnergy(pcm, frames);

  if (!in_speech_) {
    if (energy >= config_.start_threshold) {
      in_speech_ = true;
      silence_run_ = 0;
      return VadDecision::kSpeechStart;
    }
    return VadDecision::kSilence;
  }

  if (energy <= config_.end_threshold) {
    ++silence_run_;
    if (silence_run_ >= config_.hangover_frames) {
      in_speech_ = false;
      silence_run_ = 0;
      return VadDecision::kSpeechEnd;
    }
    return VadDecision::kSpeechContinue;
  }

  silence_run_ = 0;
  return VadDecision::kSpeechContinue;
}

void Vad::Reset() {
  in_speech_ = false;
  silence_run_ = 0;
}

bool Vad::in_speech() const {
  return in_speech_;
}

VadConfig Vad::config() const {
  return config_;
}

float Vad::FrameEnergy(const int16_t* pcm, size_t frames) const {
  double sum = 0.0;
  for (size_t i = 0; i < frames; ++i) {
    sum += std::abs(static_cast<int>(pcm[i]));
  }
  return static_cast<float>(sum / static_cast<double>(frames));
}

}  // namespace pa
