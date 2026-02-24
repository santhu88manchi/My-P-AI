#include "tts_engine.h"

#include <algorithm>
#include <array>
#include <cctype>
#include <chrono>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <sstream>
#include <string_view>
#include <system_error>
#include <vector>

#include "tts_streamer.h"

namespace pa {

namespace {

constexpr const char* kPiperCliPrefix = "piper-cli:";

bool StartsWithIgnoreCase(std::string_view value, std::string_view prefix) {
  if (value.size() < prefix.size()) {
    return false;
  }
  for (size_t i = 0; i < prefix.size(); ++i) {
    const unsigned char lhs = static_cast<unsigned char>(value[i]);
    const unsigned char rhs = static_cast<unsigned char>(prefix[i]);
    if (std::tolower(lhs) != std::tolower(rhs)) {
      return false;
    }
  }
  return true;
}

bool EndsWithIgnoreCase(std::string_view value, std::string_view suffix) {
  if (value.size() < suffix.size()) {
    return false;
  }

  const size_t start = value.size() - suffix.size();
  for (size_t i = 0; i < suffix.size(); ++i) {
    const unsigned char lhs = static_cast<unsigned char>(value[start + i]);
    const unsigned char rhs = static_cast<unsigned char>(suffix[i]);
    if (std::tolower(lhs) != std::tolower(rhs)) {
      return false;
    }
  }
  return true;
}

std::string TrimCopy(std::string text) {
  auto is_space = [](unsigned char ch) { return std::isspace(ch) != 0; };
  text.erase(text.begin(),
             std::find_if(text.begin(),
                          text.end(),
                          [&](unsigned char ch) { return !is_space(ch); }));
  text.erase(std::find_if(text.rbegin(),
                          text.rend(),
                          [&](unsigned char ch) { return !is_space(ch); })
                 .base(),
             text.end());
  return text;
}

std::string ShellQuote(const std::string& value) {
  std::string quoted;
  quoted.reserve(value.size() + 2);
  quoted.push_back('\'');
  for (char ch : value) {
    if (ch == '\'') {
      quoted += "'\\''";
      continue;
    }
    quoted.push_back(ch);
  }
  quoted.push_back('\'');
  return quoted;
}

std::string CreateTempStem(const std::string& prefix) {
  const auto now = std::chrono::steady_clock::now().time_since_epoch();
  const auto now_ns =
      std::chrono::duration_cast<std::chrono::nanoseconds>(now).count();
  return prefix + "_" + std::to_string(now_ns) + "_" +
         std::to_string(static_cast<unsigned>(std::rand()));
}

void BestEffortRemove(const std::filesystem::path& path) {
  std::error_code ec;
  std::filesystem::remove(path, ec);
}

bool WriteTextFile(const std::filesystem::path& file_path, const std::string& text) {
  std::ofstream out(file_path);
  if (!out.is_open()) {
    return false;
  }
  out << text;
  return out.good();
}

uint16_t ReadLe16(const std::vector<uint8_t>& data, size_t offset) {
  if (offset + 1 >= data.size()) {
    return 0;
  }
  return static_cast<uint16_t>(data[offset]) |
         static_cast<uint16_t>(data[offset + 1] << 8);
}

uint32_t ReadLe32(const std::vector<uint8_t>& data, size_t offset) {
  if (offset + 3 >= data.size()) {
    return 0;
  }
  return static_cast<uint32_t>(data[offset]) |
         (static_cast<uint32_t>(data[offset + 1]) << 8) |
         (static_cast<uint32_t>(data[offset + 2]) << 16) |
         (static_cast<uint32_t>(data[offset + 3]) << 24);
}

struct WavData {
  std::vector<int16_t> pcm;
  int sample_rate_hz = 16000;
  int channels = 1;
};

bool LoadPcm16Wav(const std::filesystem::path& file_path, WavData* out_wav) {
  if (!out_wav) {
    return false;
  }

  std::ifstream in(file_path, std::ios::binary);
  if (!in.is_open()) {
    return false;
  }

  std::vector<uint8_t> bytes((std::istreambuf_iterator<char>(in)),
                             std::istreambuf_iterator<char>());
  if (bytes.size() < 44) {
    return false;
  }
  if (std::string(reinterpret_cast<const char*>(bytes.data()), 4) != "RIFF" ||
      std::string(reinterpret_cast<const char*>(bytes.data() + 8), 4) !=
          "WAVE") {
    return false;
  }

  bool has_fmt = false;
  bool has_data = false;
  uint16_t audio_format = 0;
  uint16_t channels = 0;
  uint32_t sample_rate_hz = 0;
  uint16_t bits_per_sample = 0;
  size_t data_offset = 0;
  uint32_t data_size = 0;

  size_t offset = 12;
  while (offset + 8 <= bytes.size()) {
    const std::string chunk_id(
        reinterpret_cast<const char*>(bytes.data() + offset), 4);
    const uint32_t chunk_size = ReadLe32(bytes, offset + 4);
    const size_t chunk_data = offset + 8;
    if (chunk_data > bytes.size() || chunk_data + chunk_size > bytes.size()) {
      break;
    }

    if (chunk_id == "fmt " && chunk_size >= 16) {
      audio_format = ReadLe16(bytes, chunk_data + 0);
      channels = ReadLe16(bytes, chunk_data + 2);
      sample_rate_hz = ReadLe32(bytes, chunk_data + 4);
      bits_per_sample = ReadLe16(bytes, chunk_data + 14);
      has_fmt = true;
    } else if (chunk_id == "data") {
      data_offset = chunk_data;
      data_size = chunk_size;
      has_data = true;
    }

    offset = chunk_data + chunk_size;
    if ((chunk_size % 2U) == 1U) {
      ++offset;
    }
  }

  if (!has_fmt || !has_data || audio_format != 1 || bits_per_sample != 16 ||
      channels == 0 || sample_rate_hz == 0 || data_size == 0 ||
      (data_size % 2U) != 0U || data_offset + data_size > bytes.size()) {
    return false;
  }

  out_wav->channels = static_cast<int>(channels);
  out_wav->sample_rate_hz = static_cast<int>(sample_rate_hz);
  out_wav->pcm.resize(data_size / 2U);
  std::memcpy(out_wav->pcm.data(), bytes.data() + data_offset, data_size);
  return true;
}

bool RunPiperCli(const std::string& model_path,
                 const std::string& text,
                 WavData* out_wav) {
  if (model_path.empty() || text.empty() || !out_wav) {
    return false;
  }

  std::error_code ec;
  std::filesystem::path temp_dir = std::filesystem::temp_directory_path(ec);
  if (ec || temp_dir.empty()) {
    temp_dir = "/tmp";
  }

  const std::string stem = CreateTempStem("pa_piper");
  const std::filesystem::path text_file = temp_dir / (stem + ".txt");
  const std::filesystem::path wav_file = temp_dir / (stem + ".wav");

  if (!WriteTextFile(text_file, text)) {
    return false;
  }

  const char* env_bin = std::getenv("PA_PIPER_BIN");
  const std::string piper_bin =
      (env_bin && env_bin[0] != '\0') ? std::string(env_bin) : "piper";

  const std::string command = ShellQuote(piper_bin) + " --model " +
                              ShellQuote(model_path) + " --output_file " +
                              ShellQuote(wav_file.string()) + " < " +
                              ShellQuote(text_file.string()) +
                              " >/dev/null 2>&1";

  const int command_code = std::system(command.c_str());
  const bool loaded = (command_code == 0) && LoadPcm16Wav(wav_file, out_wav);

  BestEffortRemove(text_file);
  BestEffortRemove(wav_file);
  return loaded;
}

}  // namespace

bool TtsEngine::Load(const std::string& voice_pack_path,
                     const std::string& language_code) {
  if (voice_pack_path.empty() || language_code.empty()) {
    return false;
  }

  voice_pack_path_ = voice_pack_path;
  language_ = TrimCopy(language_code);
  if (language_.empty()) {
    return false;
  }

  backend_ = BackendKind::kBuiltinSilence;
  if (StartsWithIgnoreCase(voice_pack_path_, kPiperCliPrefix)) {
    voice_pack_path_ = TrimCopy(voice_pack_path_.substr(std::strlen(kPiperCliPrefix)));
    if (voice_pack_path_.empty()) {
      return false;
    }
    backend_ = BackendKind::kPiperCli;
  } else if (EndsWithIgnoreCase(voice_pack_path_, ".onnx")) {
    std::error_code ec;
    if (std::filesystem::exists(voice_pack_path_, ec) && !ec) {
      backend_ = BackendKind::kPiperCli;
    }
  }

  loaded_ = true;
  return true;
}

void TtsEngine::Unload() {
  loaded_ = false;
  backend_ = BackendKind::kBuiltinSilence;
  voice_pack_path_.clear();
  language_.clear();
}

bool TtsEngine::IsLoaded() const {
  return loaded_;
}

bool TtsEngine::SpeakStreaming(const std::string& text, TtsStreamer* streamer) {
  if (!loaded_ || text.empty() || !streamer || !streamer->IsRunning()) {
    return false;
  }

  if (backend_ == BackendKind::kPiperCli) {
    WavData wav;
    if (RunPiperCli(voice_pack_path_, text, &wav) && !wav.pcm.empty()) {
      constexpr size_t kChunkFrames = 320;
      const size_t channels = static_cast<size_t>(std::max(1, wav.channels));
      const size_t total_frames = wav.pcm.size() / channels;
      size_t frame_offset = 0;
      while (frame_offset < total_frames) {
        const size_t frames_to_push =
            std::min(kChunkFrames, total_frames - frame_offset);
        const size_t sample_offset = frame_offset * channels;
        streamer->Push(wav.pcm.data() + sample_offset,
                       frames_to_push,
                       wav.sample_rate_hz,
                       wav.channels);
        frame_offset += frames_to_push;
      }
      return true;
    }
    return false;
  }

  std::array<int16_t, 160> silence{};
  streamer->Push(silence.data(), silence.size(), 16000, 1);
  return true;
}

void TtsEngine::Stop() {
  // Real implementation will stop decoder and flush stream state.
}

}  // namespace pa
