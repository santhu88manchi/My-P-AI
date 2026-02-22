#include "stt_engine.h"

#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstdlib>
#include <string_view>

#include "lang_detect.h"

namespace pa {

namespace {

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
  if (!explicit_language_hint_) {
    language_hint_ = DetectLanguageFromModelPath(model_path);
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

  result.text = "speech captured";
  result.confidence = std::min(0.9f, 0.2f + (mean_abs / 2000.0f));
  return result;
}

}  // namespace pa
