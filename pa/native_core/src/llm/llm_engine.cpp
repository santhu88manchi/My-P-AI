#include "llm_engine.h"

namespace pa {

bool LlmEngine::Load(const std::string& model_path,
                     int32_t threads,
                     int32_t context_tokens) {
  if (model_path.empty() || threads <= 0 || context_tokens <= 0) {
    return false;
  }
  model_path_ = model_path;
  loaded_ = true;
  return true;
}

void LlmEngine::Unload() {
  loaded_ = false;
  model_path_.clear();
}

bool LlmEngine::IsLoaded() const {
  return loaded_;
}

bool LlmEngine::Generate(const std::string& prompt,
                         const LlmGenerateOptions&,
                         TokenCallback on_token,
                         DoneCallback on_done) {
  if (!loaded_ || prompt.empty() || !on_token || !on_done) {
    return false;
  }

  on_token("I");
  on_token(" am");
  on_token(" PA.");
  on_done(0, "I am PA.");
  return true;
}

}  // namespace pa
