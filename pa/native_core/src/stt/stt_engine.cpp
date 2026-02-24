#include "stt_engine.h"

#include <algorithm>
#include <cctype>
#include <chrono>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <sstream>
#include <string_view>
#include <system_error>

#include "lang_detect.h"

namespace pa {

namespace {

constexpr const char* kWhisperCliPrefix = "whisper-cli:";

std::string ToLower(std::string text) {
  std::transform(text.begin(), text.end(), text.begin(),
                 [](unsigned char ch) { return static_cast<char>(std::tolower(ch)); });
  return text;
}

std::string NormalizeLanguageCode(const std::string& code) {
  return LangDetect::ToCode(LangDetect::Normalize(ToLower(code)));
}

bool ContainsToken(std::string_view text, std::string_view token) {
  return text.find(token) != std::string_view::npos;
}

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

std::string DetectLanguageFromModelPath(const std::string& model_path) {
  const std::string lower = ToLower(model_path);
  if (ContainsToken(lower, "telugu") || ContainsToken(lower, "_te") ||
      ContainsToken(lower, "-te") || ContainsToken(lower, ".te.")) {
    return "te";
  }
  if (ContainsToken(lower, "hindi") || ContainsToken(lower, "_hi") ||
      ContainsToken(lower, "-hi") || ContainsToken(lower, ".hi.")) {
    return "hi";
  }
  if (ContainsToken(lower, "english") || ContainsToken(lower, "_en") ||
      ContainsToken(lower, "-en") || ContainsToken(lower, ".en.")) {
    return "en";
  }
  return "en";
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

bool WritePcm16Wav(const std::filesystem::path& file_path,
                   const int16_t* pcm,
                   size_t frames,
                   int sample_rate_hz) {
  if (!pcm || frames == 0 || sample_rate_hz <= 0) {
    return false;
  }

  std::ofstream out(file_path, std::ios::binary);
  if (!out.is_open()) {
    return false;
  }

  const uint16_t channels = 1;
  const uint16_t bits_per_sample = 16;
  const uint32_t byte_rate = static_cast<uint32_t>(sample_rate_hz) * channels *
                             (bits_per_sample / 8);
  const uint16_t block_align = channels * (bits_per_sample / 8);
  const uint32_t data_bytes =
      static_cast<uint32_t>(frames * (bits_per_sample / 8));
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
  out.write(reinterpret_cast<const char*>(pcm),
            static_cast<std::streamsize>(data_bytes));

  return out.good();
}

std::string ReadTextFile(const std::filesystem::path& file_path) {
  std::ifstream in(file_path);
  if (!in.is_open()) {
    return "";
  }
  std::ostringstream buffer;
  buffer << in.rdbuf();
  return TrimCopy(buffer.str());
}

bool RunWhisperCliTranscription(const std::string& model_path,
                                const std::string& language,
                                const int16_t* pcm,
                                size_t frames,
                                int sample_rate_hz,
                                std::string* out_transcript) {
  if (!out_transcript || model_path.empty() || language.empty()) {
    return false;
  }

  std::error_code ec;
  std::filesystem::path temp_dir = std::filesystem::temp_directory_path(ec);
  if (ec || temp_dir.empty()) {
    temp_dir = "/tmp";
  }

  const std::string stem = CreateTempStem("pa_whisper");
  const std::filesystem::path wav_path = temp_dir / (stem + ".wav");
  const std::filesystem::path out_base = temp_dir / stem;
  const std::filesystem::path out_txt = temp_dir / (stem + ".txt");

  if (!WritePcm16Wav(wav_path, pcm, frames, sample_rate_hz)) {
    return false;
  }

  const char* env_cli = std::getenv("PA_WHISPER_CLI");
  const std::string whisper_cli =
      (env_cli && env_cli[0] != '\0') ? std::string(env_cli) : "whisper-cli";

  const std::string command = ShellQuote(whisper_cli) + " -m " +
                              ShellQuote(model_path) + " -f " +
                              ShellQuote(wav_path.string()) + " -l " +
                              ShellQuote(language) + " -otxt -of " +
                              ShellQuote(out_base.string()) +
                              " -np >/dev/null 2>&1";

  const int command_code = std::system(command.c_str());
  const std::string transcript = ReadTextFile(out_txt);

  BestEffortRemove(wav_path);
  BestEffortRemove(out_txt);
  BestEffortRemove(temp_dir / (stem + ".json"));
  BestEffortRemove(temp_dir / (stem + ".srt"));
  BestEffortRemove(temp_dir / (stem + ".vtt"));
  BestEffortRemove(temp_dir / (stem + ".csv"));

  if (command_code == 0 && !transcript.empty()) {
    *out_transcript = transcript;
    return true;
  }
  return false;
}

float MeanAbsoluteAmplitude(const int16_t* pcm, size_t frames) {
  if (!pcm || frames == 0) {
    return 0.0f;
  }
  double sum = 0.0;
  for (size_t i = 0; i < frames; ++i) {
    sum += std::abs(static_cast<int>(pcm[i]));
  }
  return static_cast<float>(sum / static_cast<double>(frames));
}

std::string DetectLanguageFromAcousticHeuristic(const int16_t* pcm, size_t frames) {
  if (!pcm || frames < 2) {
    return "en";
  }

  size_t zero_crossings = 0;
  for (size_t i = 1; i < frames; ++i) {
    const bool previous_non_negative = pcm[i - 1] >= 0;
    const bool current_non_negative = pcm[i] >= 0;
    if (previous_non_negative != current_non_negative) {
      ++zero_crossings;
    }
  }

  const float zcr =
      static_cast<float>(zero_crossings) / static_cast<float>(frames - 1);
  if (zcr < 0.04f) {
    return "hi";
  }
  if (zcr > 0.13f) {
    return "te";
  }
  return "en";
}

}  // namespace

bool SttEngine::Load(const std::string& model_path, int32_t threads) {
  if (model_path.empty() || threads <= 0) {
    return false;
  }
  model_path_ = model_path;
  threads_ = threads;

  backend_ = BackendKind::kBuiltinFallback;
  if (StartsWithIgnoreCase(model_path_, kWhisperCliPrefix)) {
    model_path_ = model_path_.substr(std::strlen(kWhisperCliPrefix));
    model_path_ = TrimCopy(model_path_);
    if (model_path_.empty()) {
      return false;
    }
    backend_ = BackendKind::kWhisperCli;
  }

  if (!explicit_language_hint_) {
    language_hint_ = DetectLanguageFromModelPath(model_path_);
  }

  if (const char* forced = std::getenv("PA_STT_FORCE_LANG"); forced != nullptr) {
    const std::string normalized = NormalizeLanguageCode(forced);
    if (!normalized.empty() && !explicit_language_hint_) {
      language_hint_ = normalized;
    }
  }

  loaded_ = true;
  return true;
}

void SttEngine::Unload() {
  loaded_ = false;
  model_path_.clear();
  threads_ = 0;
  language_hint_ = "en";
  explicit_language_hint_ = false;
  backend_ = BackendKind::kBuiltinFallback;
}

bool SttEngine::IsLoaded() const {
  return loaded_;
}

void SttEngine::SetLanguageHint(const std::string& language_code) {
  const std::string normalized = NormalizeLanguageCode(language_code);
  language_hint_ = normalized.empty() ? "en" : normalized;
  explicit_language_hint_ = true;
}

std::string SttEngine::LanguageHint() const {
  return language_hint_;
}

std::optional<SttResult> SttEngine::Transcribe(const int16_t* pcm,
                                               size_t frames,
                                               int sample_rate_hz,
                                               PartialCallback on_partial) {
  if (!pcm || frames == 0 || sample_rate_hz <= 0) {
    return std::nullopt;
  }

  // Phase 0 fallback path: keep STT available even before whisper.cpp assets are
  // packaged on-device.
  if (!loaded_) {
    if (!Load("builtin-fallback-stt", 1)) {
      return std::nullopt;
    }
  }
  if (sample_rate_hz != 16000) {
    return std::nullopt;
  }

  const float mean_abs = MeanAbsoluteAmplitude(pcm, frames);

  std::string language = NormalizeLanguageCode(language_hint_);
  if (!explicit_language_hint_ && model_path_ == "builtin-fallback-stt") {
    language = DetectLanguageFromAcousticHeuristic(pcm, frames);
  }
  if (mean_abs >= 45.0f && on_partial) {
    SttResult partial;
    partial.text = "...";
    partial.language = language;
    partial.confidence = 0.15f;
    on_partial(partial);
  }

  SttResult result;
  result.language = language;

  if (mean_abs < 45.0f || frames < 80) {
    result.text = "";
    result.confidence = 0.05f;
    return result;
  }

  if (backend_ == BackendKind::kWhisperCli) {
    std::string whisper_text;
    if (RunWhisperCliTranscription(model_path_,
                                   language,
                                   pcm,
                                   frames,
                                   sample_rate_hz,
                                   &whisper_text)) {
      result.text = whisper_text;
      result.confidence = 0.86f;
      return result;
    }
  }

  result.text = "speech captured";
  result.confidence = std::min(0.9f, 0.2f + (mean_abs / 2000.0f));
  return result;
}

}  // namespace pa
