#include <algorithm>
#include <cassert>
#include <cstdint>
#include <iostream>
#include <vector>

#include "audio_capture.h"
#include "audio_ring_buffer.h"
#include "vad.h"
#include "voice_pipeline.h"
#include "wakeword_engine.h"

namespace {

void TestAudioRingBufferOverflowAndCopyLatest() {
  pa::AudioRingBuffer ring_buffer(/*capacity_frames=*/4, /*channels=*/1);

  const int16_t first_chunk[] = {1, 2};
  const int16_t second_chunk[] = {3, 4, 5};

  ring_buffer.Push(first_chunk, 2);
  ring_buffer.Push(second_chunk, 3);

  assert(ring_buffer.SizeFrames() == 4);

  int16_t latest_three[3] = {0, 0, 0};
  const size_t copied = ring_buffer.CopyLatest(latest_three, 3);
  assert(copied == 3);
  assert(latest_three[0] == 3);
  assert(latest_three[1] == 4);
  assert(latest_three[2] == 5);

  int16_t popped[4] = {0, 0, 0, 0};
  const size_t popped_frames = ring_buffer.Pop(popped, 4);
  assert(popped_frames == 4);
  assert(popped[0] == 2);
  assert(popped[1] == 3);
  assert(popped[2] == 4);
  assert(popped[3] == 5);
  assert(ring_buffer.SizeFrames() == 0);
}

void TestVadTransitions() {
  pa::VadConfig config;
  config.start_threshold = 100.0f;
  config.end_threshold = 30.0f;
  config.hangover_frames = 2;

  pa::Vad vad(config);

  std::vector<int16_t> silence(160, 0);
  std::vector<int16_t> speech(160, 300);

  assert(vad.Process(silence.data(), silence.size()) == pa::VadDecision::kSilence);
  assert(vad.Process(speech.data(), speech.size()) == pa::VadDecision::kSpeechStart);
  assert(vad.in_speech());

  assert(vad.Process(speech.data(), speech.size()) == pa::VadDecision::kSpeechContinue);
  assert(vad.Process(silence.data(), silence.size()) == pa::VadDecision::kSpeechContinue);
  assert(vad.in_speech());

  assert(vad.Process(silence.data(), silence.size()) == pa::VadDecision::kSpeechEnd);
  assert(!vad.in_speech());
  assert(vad.Process(silence.data(), silence.size()) == pa::VadDecision::kSilence);
}

void TestWakewordEngineModesAndTrigger() {
  pa::WakewordEngine wakeword;
  bool detected = false;

  assert(wakeword.Start(pa::WakewordMode::kBackground, 0.65f,
                        [&]() { detected = true; }));
  assert(wakeword.IsRunning());
  assert(wakeword.mode() == pa::WakewordMode::kBackground);
  assert(wakeword.sensitivity() == 0.65f);
  assert(wakeword.TriggerDetectionForTest());
  assert(detected);

  wakeword.Stop();
  assert(!wakeword.IsRunning());
  assert(!wakeword.TriggerDetectionForTest());
}

void TestVoicePipelineIngestAndVadEvents() {
  pa::AudioCapture audio_capture;
  pa::WakewordEngine wakeword;

  pa::VadConfig vad_config;
  vad_config.start_threshold = 100.0f;
  vad_config.end_threshold = 30.0f;
  vad_config.hangover_frames = 1;
  pa::Vad vad(vad_config);

  pa::VoicePipeline pipeline(&audio_capture, &vad, nullptr, nullptr, nullptr,
                             &wakeword);

  std::vector<pa::PipelineEvent> events;
  std::vector<pa::PipelineState> state_events;
  pipeline.SetEventCallback([&](const pa::PipelineMessage& message) {
    if (message.event == pa::PipelineEvent::kStateChanged) {
      state_events.push_back(message.state);
    } else {
      events.push_back(message.event);
    }
  });

  pa::VoicePipelineConfig config;
  config.default_language = "en";
  assert(pipeline.Start(config));
  assert(pipeline.state() == pa::PipelineState::kHotwordArmed);

  assert(pipeline.StartWakeword(pa::WakewordMode::kForegroundOnly, 0.5f));
  assert(pipeline.state() == pa::PipelineState::kHotwordArmed);
  assert(pipeline.TriggerWakewordForTest());
  assert(audio_capture.IsRunning());
  assert(pipeline.state() == pa::PipelineState::kListening);

  std::vector<int16_t> silence(160, 0);
  std::vector<int16_t> speech(160, 300);

  assert(audio_capture.PushExternalFrame(silence.data(), silence.size()));
  assert(audio_capture.PushExternalFrame(speech.data(), speech.size()));
  assert(audio_capture.PushExternalFrame(speech.data(), speech.size()));
  assert(audio_capture.PushExternalFrame(silence.data(), silence.size()));

  assert(pipeline.state() == pa::PipelineState::kTranscribing);
  assert(pipeline.LastUtteranceFrames() >= 320);

  assert(std::find(events.begin(), events.end(), pa::PipelineEvent::kVadSpeechStart) !=
         events.end());
  assert(std::find(events.begin(), events.end(), pa::PipelineEvent::kVadSpeechEnd) !=
         events.end());
  assert(std::find(events.begin(), events.end(), pa::PipelineEvent::kWakewordDetected) !=
         events.end());

  pipeline.Interrupt();
  assert(pipeline.state() == pa::PipelineState::kListening);

  pipeline.StopWakeword();
  pipeline.Stop();
  assert(!audio_capture.IsRunning());
  assert(pipeline.state() == pa::PipelineState::kIdle);

  assert(!state_events.empty());
}

}  // namespace

int main() {
  TestAudioRingBufferOverflowAndCopyLatest();
  TestVadTransitions();
  TestWakewordEngineModesAndTrigger();
  TestVoicePipelineIngestAndVadEvents();

  std::cout << "PR2 native audio tests passed." << std::endl;
  return 0;
}
