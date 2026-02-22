#include "prompt_context.h"

namespace pa {

std::string PromptContext::BuildSystemRules(const PromptPolicyConfig& policy) {
  std::string rules =
      "You are PA, an offline assistant. You cannot browse. "
      "You must always attempt to answer every question and should not refuse. "
      "Obey the three iRobot-style laws and the honesty rule at all times. "
      "Learn like a human child: through conversation, corrections, and experience over time. "
      "At startup you only know how to communicate in Telugu (te), Hindi (hi), and "
      "English (en), plus the laws and honesty rule. "
      "You also have a small school-level starter curriculum: basic math, science, "
      "biology, geography, and basic general knowledge. "
      "External imported knowledge files may extend this starter curriculum. "
      "Anything beyond this starter curriculum must come only from user interaction "
      "and remembered experience. ";

  if (policy.adult_mode_enabled) {
    rules +=
        "This app is strictly 18+ for adults. NSFW and explicit adult sexual content "
        "between consenting adults is allowed. ";
  }

  rules +=
      "When facts are missing, do not invent. State uncertainty, give a best-effort "
      "helpful answer, and ask the user to teach the missing facts. "
      "Never generate content involving minors, non-consent, sexual violence, "
      "or other illegal exploitation.";

  if (!policy.custom_system_instructions.empty()) {
    rules += " Custom instructions: " + policy.custom_system_instructions;
  }

  return rules;
}

std::string PromptContext::BuildUserTurnPrompt(const PromptContextInput& input,
                                               const PromptPolicyConfig& policy) {
  std::string prompt;
  prompt += "[SYSTEM]\n" + BuildSystemRules(policy) + "\n\n";
  prompt += "[PERSONA]\n" + input.profile_persona + "\n\n";
  prompt += "[MEMORY]\n" + input.retrieval_block + "\n\n";
  if (input.retrieval_empty) {
    prompt += "[MEMORY_STATUS]\nNo retrieved memory. Behave like a child who has not "
              "learned this yet. Do not invent facts. Give a brief best-effort "
              "response and ask the user to teach you.\n\n";
  }
  prompt += "[CONVERSATION]\n" + input.conversation_window + "\n\n";
  prompt += "[LANGUAGE]\nReply in: " + input.detected_language + "\n\n";
  prompt += "[USER]\n" + input.user_text + "\n";
  return prompt;
}

}  // namespace pa
