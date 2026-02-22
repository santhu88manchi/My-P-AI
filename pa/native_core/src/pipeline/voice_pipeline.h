#ifndef PA_VOICE_PIPELINE_H_
#define PA_VOICE_PIPELINE_H_

#include <cstddef>
#include <cstdint>
#include <functional>
#include <string>
#include <vector>

#include "audio_capture.h"
#include "audio_ring_buffer.h"
#include "vad.h"
#include "wakeword_engine.h"

namespace pa {

class LlmEngine;
class LearningManager;
class SttEngine;
class TtsEngine;

enum class PipelineState {
  kIdle = 0,
  kHotwordArmed = 1,
  kListening = 2,
  kTranscribing = 3,
  kThinking = 4,
  kSpeaking = 5,
  kInterrupted = 6,
};

enum class PipelineEvent {
  kWakewordDetected,
  kVadSpeechStart,
  kVadSpeechEnd,
  kSttPartial,
  kSttFinal,
  kLlmToken,
  kLlmDone,
  kTtsStarted,
  kTtsStopped,
  kError,
  kStateChanged,
};

struct VoicePipelineConfig {
  bool mode_b_enabled = true;
  std::string default_language = "en";
};

struct PipelineMessage {
  PipelineEvent event;
  PipelineState state;
  int32_t code;
  std::string text;
  std::string language;
};

class VoicePipeline {
 public:
  using EventCallback = std::function<void(const PipelineMessage&)>;

  VoicePipeline(AudioCapture* audio_capture,
                Vad* vad,
                SttEngine* stt,
                LlmEngine* llm,
                TtsEngine* tts,
                WakewordEngine* wakeword);

  void SetEventCallback(EventCallback callback);

  bool Start(const VoicePipelineConfig& config);
  void Stop();

  void StartListening();
  void StopListening();
  void Interrupt();
  bool StartWakeword(WakewordMode mode, float sensitivity);
  void StopWakeword();
  bool TriggerWakewordForTest();

  bool IngestAudioFrame(const int16_t* pcm,
                        size_t frames,
                        int sample_rate_hz,
                        int channels);
  size_t LastUtteranceFrames() const;
  std::vector<int16_t> LastUtterancePcm() const;
  int CaptureSampleRateHz() const;
  int CaptureChannels() const;

  void AttachLearningManager(LearningManager* learning_manager);
  void OnTranscriptionFinal(const std::string& user_text,
                            const std::string& language);
  bool OnAssistantResponseFinal(const std::string& assistant_text,
                                int32_t user_feedback = 0);

  bool HasPendingTurn() const;
  std::string PendingUserText() const;
  std::string PendingLanguage() const;
  void ClearPendingTurn();

  PipelineState state() const;

 private:
  void Transition(PipelineState next_state);
  void OnWakewordDetected();
  void EmitVadEvent(PipelineEvent event);
  void Emit(const PipelineMessage& message) const;
  void AppendUtterance(const int16_t* pcm, size_t frames, int channels);

  AudioCapture* audio_capture_;
  Vad* vad_;
  SttEngine* stt_;
  LlmEngine* llm_;
  TtsEngine* tts_;
  WakewordEngine* wakeword_;
  LearningManager* learning_manager_ = nullptr;

  VoicePipelineConfig config_{};
  AudioCapture::Config capture_config_{};
  AudioRingBuffer rolling_buffer_;
  PipelineState state_ = PipelineState::kIdle;
  EventCallback callback_;
  bool wakeword_running_ = false;
  WakewordMode wakeword_mode_ = WakewordMode::kForegroundOnly;
  float wakeword_sensitivity_ = 0.5f;
  bool speech_active_ = false;
  std::vector<int16_t> active_utterance_pcm_;
  std::vector<int16_t> last_utterance_pcm_;
  std::string pending_user_text_;
  std::string pending_language_ = "en";
  int64_t pending_turn_timestamp_ms_ = 0;
};

}  // namespace pa

#endif  // PA_VOICE_PIPELINE_H_
