#ifndef PA_STT_ENGINE_H_
#define PA_STT_ENGINE_H_

#include <cstddef>
#include <cstdint>
#include <functional>
#include <optional>
#include <string>

namespace pa {

struct SttResult {
  std::string text;
  std::string language;
  float confidence = 0.0f;
};

class SttEngine {
 public:
  using PartialCallback = std::function<void(const SttResult&)>;

  bool Load(const std::string& model_path, int32_t threads);
  void Unload();

  bool IsLoaded() const;
  void SetLanguageHint(const std::string& language_code);
  std::string LanguageHint() const;

  std::optional<SttResult> Transcribe(const int16_t* pcm,
                                      size_t frames,
                                      int sample_rate_hz,
                                      PartialCallback on_partial = nullptr);

 private:
  enum class BackendKind {
    kBuiltinFallback,
    kWhisperCli,
  };

  bool loaded_ = false;
  std::string model_path_;
  int32_t threads_ = 0;
  std::string language_hint_ = "en";
  bool explicit_language_hint_ = false;
  BackendKind backend_ = BackendKind::kBuiltinFallback;
};

}  // namespace pa

#endif  // PA_STT_ENGINE_H_
