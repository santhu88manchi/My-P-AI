#include <cassert>
#include <cstdint>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <string>
#include <vector>

#include "tts_engine.h"
#include "tts_streamer.h"

namespace {

void WriteMonoPcm16Wav(const std::filesystem::path& file_path,
                       const std::vector<int16_t>& pcm,
                       int sample_rate_hz) {
  std::ofstream out(file_path, std::ios::binary);
  assert(out.is_open());

  const uint16_t channels = 1;
  const uint16_t bits_per_sample = 16;
  const uint32_t data_bytes =
      static_cast<uint32_t>(pcm.size() * sizeof(int16_t));
  const uint32_t byte_rate = static_cast<uint32_t>(sample_rate_hz) * channels *
                             (bits_per_sample / 8);
  const uint16_t block_align = channels * (bits_per_sample / 8);
  const uint32_t riff_bytes = 36U + data_bytes;

  out.write("RIFF", 4);
  out.write(reinterpret_cast<const char*>(&riff_bytes), sizeof(riff_bytes));
  out.write("WAVE", 4);
  out.write("fmt ", 4);
  const uint32_t fmt_chunk_size = 16;
  const uint16_t audio_format = 1;
  out.write(reinterpret_cast<const char*>(&fmt_chunk_size),
            sizeof(fmt_chunk_size));
  out.write(reinterpret_cast<const char*>(&audio_format), sizeof(audio_format));
  out.write(reinterpret_cast<const char*>(&channels), sizeof(channels));
  const uint32_t sample_rate_u32 = static_cast<uint32_t>(sample_rate_hz);
  out.write(reinterpret_cast<const char*>(&sample_rate_u32),
            sizeof(sample_rate_u32));
  out.write(reinterpret_cast<const char*>(&byte_rate), sizeof(byte_rate));
  out.write(reinterpret_cast<const char*>(&block_align), sizeof(block_align));
  out.write(reinterpret_cast<const char*>(&bits_per_sample),
            sizeof(bits_per_sample));
  out.write("data", 4);
  out.write(reinterpret_cast<const char*>(&data_bytes), sizeof(data_bytes));
  if (!pcm.empty()) {
    out.write(reinterpret_cast<const char*>(pcm.data()),
              static_cast<std::streamsize>(data_bytes));
  }
  assert(out.good());
}

void TestBuiltinSilenceTts() {
  pa::TtsEngine tts;
  assert(tts.Load("builtin-voice-pack", "en"));

  pa::TtsStreamer streamer;
  size_t frames_seen = 0;
  int sample_rate_hz = 0;
  int channels = 0;
  streamer.Start([&](const int16_t* pcm,
                     size_t frames,
                     int sample_rate,
                     int channel_count) {
    assert(pcm != nullptr);
    frames_seen += frames;
    sample_rate_hz = sample_rate;
    channels = channel_count;
  });

  assert(tts.SpeakStreaming("hello", &streamer));
  streamer.Stop();

  assert(frames_seen > 0);
  assert(sample_rate_hz == 16000);
  assert(channels == 1);
}

void TestPiperCliTtsBackend() {
  std::error_code ec;
  const std::filesystem::path temp_dir = std::filesystem::temp_directory_path(ec);
  assert(!ec);

  const std::filesystem::path source_wav = temp_dir / "pa_fake_piper_source.wav";
  WriteMonoPcm16Wav(source_wav, std::vector<int16_t>(480, 1200), 22050);

  const std::filesystem::path script_path = temp_dir / "pa_fake_piper_cli.sh";
  {
    std::ofstream script(script_path);
    assert(script.is_open());
    script << "#!/bin/sh\n";
    script << "out_file=\"\"\n";
    script << "while [ \"$#\" -gt 0 ]; do\n";
    script << "  if [ \"$1\" = \"--output_file\" ]; then\n";
    script << "    shift\n";
    script << "    out_file=\"$1\"\n";
    script << "  fi\n";
    script << "  shift\n";
    script << "done\n";
    script << "if [ -z \"$out_file\" ]; then\n";
    script << "  exit 2\n";
    script << "fi\n";
    script << "cp '" << source_wav.string() << "' \"$out_file\"\n";
    script << "exit 0\n";
  }

  std::filesystem::permissions(
      script_path,
      std::filesystem::perms::owner_all |
          std::filesystem::perms::group_read |
          std::filesystem::perms::group_exec |
          std::filesystem::perms::others_read |
          std::filesystem::perms::others_exec,
      std::filesystem::perm_options::replace,
      ec);
  assert(!ec);

  assert(setenv("PA_PIPER_BIN", script_path.c_str(), 1) == 0);

  pa::TtsEngine tts;
  assert(tts.Load("piper-cli:/tmp/fake_voice.onnx", "te"));

  pa::TtsStreamer streamer;
  size_t frames_seen = 0;
  int sample_rate_hz = 0;
  int channels = 0;
  streamer.Start([&](const int16_t* pcm,
                     size_t frames,
                     int sample_rate,
                     int channel_count) {
    assert(pcm != nullptr);
    frames_seen += frames;
    sample_rate_hz = sample_rate;
    channels = channel_count;
  });

  assert(tts.SpeakStreaming("నమస్తే", &streamer));
  streamer.Stop();

  assert(frames_seen == 480);
  assert(sample_rate_hz == 22050);
  assert(channels == 1);

  assert(unsetenv("PA_PIPER_BIN") == 0);
  std::filesystem::remove(script_path, ec);
  std::filesystem::remove(source_wav, ec);
}

}  // namespace

int main() {
  TestBuiltinSilenceTts();
  TestPiperCliTtsBackend();

  std::cout << "TTS engine tests passed." << std::endl;
  return 0;
}
