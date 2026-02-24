#ifndef PA_LEARNING_MANAGER_H_
#define PA_LEARNING_MANAGER_H_

#include <cstddef>
#include <cstdint>
#include <optional>
#include <string>

#include "experience_store.h"

namespace pa {

struct LearningHint {
  std::string text;
  std::string language;
  float confidence = 0.0f;
};

class LearningManager {
 public:
  void SetEnabled(bool enabled);
  bool IsEnabled() const;

  bool IngestTurn(const std::string& user_text,
                  const std::string& assistant_text,
                  const std::string& language,
                  int32_t user_feedback,
                  int64_t timestamp_ms);

  std::optional<LearningHint> BuildHint(const std::string& user_text,
                                        const std::string& language) const;

  std::optional<Experience> GetExperienceAt(size_t index) const;
  bool UpdateExperienceAt(size_t index,
                          const std::string& user_text,
                          const std::string& assistant_text,
                          const std::string& language,
                          int32_t user_feedback,
                          int64_t timestamp_ms);
  bool DeleteExperienceAt(size_t index);

  void ResetProfile();
  size_t ExperienceCount() const;

 private:
  bool enabled_ = true;
  ExperienceStore store_;
};

}  // namespace pa

#endif  // PA_LEARNING_MANAGER_H_
