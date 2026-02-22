#ifndef PA_PROMPT_CONTEXT_H_
#define PA_PROMPT_CONTEXT_H_

#include <string>

namespace pa {

struct PromptContextInput {
  std::string profile_persona;
  std::string conversation_window;
  std::string retrieval_block;
  std::string user_text;
  std::string detected_language;
  bool retrieval_empty = true;
};

struct PromptPolicyConfig {
  bool adult_mode_enabled = false;
  std::string custom_system_instructions;
};

class PromptContext {
 public:
  static std::string BuildSystemRules(const PromptPolicyConfig& policy);
  static std::string BuildUserTurnPrompt(const PromptContextInput& input,
                                         const PromptPolicyConfig& policy);
};

}  // namespace pa

#endif  // PA_PROMPT_CONTEXT_H_
