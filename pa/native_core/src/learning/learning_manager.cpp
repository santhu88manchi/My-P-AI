#include "learning_manager.h"

namespace pa {

void LearningManager::SetEnabled(bool enabled) {
  enabled_ = enabled;
}

bool LearningManager::IsEnabled() const {
  return enabled_;
}

bool LearningManager::IngestTurn(const std::string& user_text,
                                 const std::string& assistant_text,
                                 const std::string& language,
                                 int32_t user_feedback,
                                 int64_t timestamp_ms) {
  if (!enabled_ || user_text.empty() || assistant_text.empty()) {
    return false;
  }

  Experience experience;
  experience.user_text = user_text;
  experience.assistant_text = assistant_text;
  experience.language = language;
  experience.user_feedback = user_feedback;
  experience.timestamp_ms = timestamp_ms;
  store_.Add(experience);
  return true;
}

std::optional<LearningHint> LearningManager::BuildHint(const std::string& user_text,
                                                       const std::string& language) const {
  if (!enabled_) {
    return std::nullopt;
  }

  const auto match = store_.FindMostRelevant(user_text, language);
  if (!match.has_value()) {
    return std::nullopt;
  }

  LearningHint hint;
  hint.text = match->assistant_text;
  hint.language = match->language;
  hint.confidence = match->user_feedback > 0 ? 0.75f : 0.45f;
  return hint;
}

std::optional<Experience> LearningManager::GetExperienceAt(size_t index) const {
  return store_.GetByIndex(index);
}

bool LearningManager::UpdateExperienceAt(size_t index,
                                         const std::string& user_text,
                                         const std::string& assistant_text,
                                         const std::string& language,
                                         int32_t user_feedback,
                                         int64_t timestamp_ms) {
  if (user_text.empty() || assistant_text.empty()) {
    return false;
  }

  Experience experience;
  experience.user_text = user_text;
  experience.assistant_text = assistant_text;
  experience.language = language;
  experience.user_feedback = user_feedback;
  experience.timestamp_ms = timestamp_ms;
  return store_.UpdateByIndex(index, experience);
}

bool LearningManager::DeleteExperienceAt(size_t index) {
  return store_.DeleteByIndex(index);
}

void LearningManager::ResetProfile() {
  store_.Clear();
}

size_t LearningManager::ExperienceCount() const {
  return store_.Size();
}

}  // namespace pa
