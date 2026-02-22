#ifndef PA_LLM_ENGINE_H_
#define PA_LLM_ENGINE_H_

#include <cstdint>
#include <functional>
#include <string>
#include <string_view>

namespace pa {

struct LlmGenerateOptions {
  int32_t max_tokens = 256;
  float temperature = 0.7f;
  float top_p = 0.9f;
};

class LlmEngine {
 public:
  using TokenCallback = std::function<void(std::string_view token)>;
  using DoneCallback =
      std::function<void(int32_t status_code, const std::string& final_text)>;

  bool Load(const std::string& model_path, int32_t threads, int32_t context_tokens);
  void Unload();

  bool IsLoaded() const;

  bool Generate(const std::string& prompt,
                const LlmGenerateOptions& options,
                TokenCallback on_token,
                DoneCallback on_done);

 private:
  bool loaded_ = false;
  std::string model_path_;
};

}  // namespace pa

#endif  // PA_LLM_ENGINE_H_
