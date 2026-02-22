#include "voice_pipeline.h"

#include <chrono>

#include "learning_manager.h"

namespace pa {

namespace {

int64_t NowMs() {
  const auto now = std::chrono::system_clock::now();
  return std::chrono::duration_cast<std::chrono::milliseconds>(
             now.time_since_epoch())
      .count();
}

}  // namespace

VoicePipeline::VoicePipeline(AudioCapture* audio_capture,
                             Vad* vad,
                             SttEngine* stt,
                             LlmEngine* llm,
                             TtsEngine* tts,
                             WakewordEngine* wakeword)
    : audio_capture_(audio_capture),
      vad_(vad),
      stt_(stt),
      llm_(llm),
      tts_(tts),
      wakeword_(wakeword),
      rolling_buffer_(static_cast<size_t>(16000 * 30), 1) {}

void VoicePipeline::SetEventCallback(EventCallback callback) {
  callback_ = std::move(callback);
}

bool VoicePipeline::Start(const VoicePipelineConfig& config) {
  config_ = config;
  wakeword_running_ = false;
  wakeword_mode_ = WakewordMode::kForegroundOnly;
  wakeword_sensitivity_ = 0.5f;
  speech_active_ = false;
  active_utterance_pcm_.clear();
  last_utterance_pcm_.clear();
  rolling_buffer_.Clear();
  if (vad_) {
    vad_->Reset();
  }
  Transition(PipelineState::kHotwordArmed);
  return true;
}

void VoicePipeline::Stop() {
  if (wakeword_) {
    wakeword_->Stop();
  }
  wakeword_running_ = false;
  if (audio_capture_) {
    audio_capture_->Stop();
  }
  speech_active_ = false;
  active_utterance_pcm_.clear();
  last_utterance_pcm_.clear();
  Transition(PipelineState::kIdle);
}

void VoicePipeline::StartListening() {
  if (vad_) {
    vad_->Reset();
  }
  speech_active_ = false;
  active_utterance_pcm_.clear();

  if (audio_capture_ && !audio_capture_->IsRunning()) {
    audio_capture_->Start(
        capture_config_,
        [this](const int16_t* pcm, size_t frames, int sample_rate_hz, int channels) {
          IngestAudioFrame(pcm, frames, sample_rate_hz, channels);
        });
  }

  Transition(PipelineState::kListening);
}

void VoicePipeline::StopListening() {
  if (audio_capture_ && audio_capture_->IsRunning()) {
    audio_capture_->Stop();
  }
  if (speech_active_) {
    speech_active_ = false;
    last_utterance_pcm_ = active_utterance_pcm_;
    active_utterance_pcm_.clear();
    EmitVadEvent(PipelineEvent::kVadSpeechEnd);
  }
  Transition(PipelineState::kTranscribing);
}

void VoicePipeline::Interrupt() {
  Transition(PipelineState::kInterrupted);
  Transition(PipelineState::kListening);
}

bool VoicePipeline::StartWakeword(WakewordMode mode, float sensitivity) {
  if (!wakeword_) {
    return false;
  }
  const bool started =
      wakeword_->Start(mode, sensitivity, [this]() { OnWakewordDetected(); });
  if (!started) {
    return false;
  }

  wakeword_running_ = true;
  wakeword_mode_ = mode;
  wakeword_sensitivity_ = sensitivity;
  if (state_ != PipelineState::kListening) {
    Transition(PipelineState::kHotwordArmed);
  }
  return true;
}

void VoicePipeline::StopWakeword() {
  if (wakeword_) {
    wakeword_->Stop();
  }
  wakeword_running_ = false;
  if (state_ == PipelineState::kHotwordArmed) {
    Transition(PipelineState::kIdle);
  }
}

bool VoicePipeline::TriggerWakewordForTest() {
  if (!wakeword_running_ || !wakeword_) {
    return false;
  }
  return wakeword_->TriggerDetectionForTest();
}

bool VoicePipeline::IngestAudioFrame(const int16_t* pcm,
                                     size_t frames,
                                     int sample_rate_hz,
                                     int channels) {
  if (!pcm || frames == 0 || sample_rate_hz <= 0 || channels <= 0) {
    return false;
  }
  if (sample_rate_hz != capture_config_.sample_rate_hz ||
      channels != capture_config_.channels) {
    return false;
  }

  rolling_buffer_.Push(pcm, frames);
  if (!vad_) {
    return true;
  }

  const VadDecision decision = vad_->Process(pcm, frames);
  switch (decision) {
    case VadDecision::kSilence:
      break;
    case VadDecision::kSpeechStart:
      if (state_ == PipelineState::kSpeaking) {
        Transition(PipelineState::kInterrupted);
        Transition(PipelineState::kListening);
      }
      speech_active_ = true;
      active_utterance_pcm_.clear();
      AppendUtterance(pcm, frames, channels);
      EmitVadEvent(PipelineEvent::kVadSpeechStart);
      break;
    case VadDecision::kSpeechContinue:
      if (speech_active_) {
        AppendUtterance(pcm, frames, channels);
      }
      break;
    case VadDecision::kSpeechEnd:
      if (speech_active_) {
        AppendUtterance(pcm, frames, channels);
      }
      speech_active_ = false;
      last_utterance_pcm_ = active_utterance_pcm_;
      active_utterance_pcm_.clear();
      EmitVadEvent(PipelineEvent::kVadSpeechEnd);
      Transition(PipelineState::kTranscribing);
      break;
  }
  return true;
}

size_t VoicePipeline::LastUtteranceFrames() const {
  const int channels =
      capture_config_.channels <= 0 ? 1 : capture_config_.channels;
  return last_utterance_pcm_.size() / static_cast<size_t>(channels);
}

std::vector<int16_t> VoicePipeline::LastUtterancePcm() const {
  return last_utterance_pcm_;
}

int VoicePipeline::CaptureSampleRateHz() const {
  return capture_config_.sample_rate_hz;
}

int VoicePipeline::CaptureChannels() const {
  return capture_config_.channels;
}

void VoicePipeline::AttachLearningManager(LearningManager* learning_manager) {
  learning_manager_ = learning_manager;
}

void VoicePipeline::OnTranscriptionFinal(const std::string& user_text,
                                         const std::string& language) {
  if (user_text.empty()) {
    return;
  }
  pending_user_text_ = user_text;
  pending_language_ = language.empty() ? config_.default_language : language;
  pending_turn_timestamp_ms_ = NowMs();
}

bool VoicePipeline::OnAssistantResponseFinal(const std::string& assistant_text,
                                             int32_t user_feedback) {
  if (!learning_manager_ || pending_user_text_.empty() || assistant_text.empty()) {
    return false;
  }

  const bool ingested = learning_manager_->IngestTurn(
      pending_user_text_, assistant_text, pending_language_, user_feedback,
      pending_turn_timestamp_ms_ > 0 ? pending_turn_timestamp_ms_ : NowMs());
  ClearPendingTurn();
  return ingested;
}

bool VoicePipeline::HasPendingTurn() const {
  return !pending_user_text_.empty();
}

std::string VoicePipeline::PendingUserText() const {
  return pending_user_text_;
}

std::string VoicePipeline::PendingLanguage() const {
  return pending_language_;
}

void VoicePipeline::ClearPendingTurn() {
  pending_user_text_.clear();
  pending_language_ = config_.default_language;
  pending_turn_timestamp_ms_ = 0;
}

PipelineState VoicePipeline::state() const {
  return state_;
}

void VoicePipeline::Transition(PipelineState next_state) {
  state_ = next_state;
  PipelineMessage message;
  message.event = PipelineEvent::kStateChanged;
  message.state = state_;
  message.code = 0;
  message.text = "";
  message.language = config_.default_language;
  Emit(message);
}

void VoicePipeline::OnWakewordDetected() {
  if (!wakeword_running_) {
    return;
  }

  PipelineMessage wakeword_message;
  wakeword_message.event = PipelineEvent::kWakewordDetected;
  wakeword_message.state = state_;
  wakeword_message.code = 0;
  wakeword_message.text = "";
  wakeword_message.language = config_.default_language;
  Emit(wakeword_message);

  if (state_ == PipelineState::kSpeaking) {
    Transition(PipelineState::kInterrupted);
  }

  if (state_ != PipelineState::kListening) {
    StartListening();
  }
}

void VoicePipeline::EmitVadEvent(PipelineEvent event) {
  PipelineMessage message;
  message.event = event;
  message.state = state_;
  message.code = 0;
  message.text = "";
  message.language = config_.default_language;
  Emit(message);
}

void VoicePipeline::Emit(const PipelineMessage& message) const {
  if (callback_) {
    callback_(message);
  }
}

void VoicePipeline::AppendUtterance(const int16_t* pcm,
                                    size_t frames,
                                    int channels) {
  const size_t samples = frames * static_cast<size_t>(channels);
  active_utterance_pcm_.insert(active_utterance_pcm_.end(), pcm, pcm + samples);
}

}  // namespace pa
