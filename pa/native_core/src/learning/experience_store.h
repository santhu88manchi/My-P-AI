#ifndef PA_LEARNING_EXPERIENCE_STORE_H_
#define PA_LEARNING_EXPERIENCE_STORE_H_

#include <optional>
#include <string>
#include <vector>

#include "experience.h"

namespace pa {

class ExperienceStore {
 public:
  void Add(const Experience& experience);
  void Clear();

  size_t Size() const;
  std::optional<Experience> FindMostRelevant(const std::string& query,
                                             const std::string& preferred_lang) const;

 private:
  int Score(const Experience& experience,
            const std::string& query,
            const std::string& preferred_lang) const;

  std::vector<Experience> experiences_;
};

}  // namespace pa

#endif  // PA_LEARNING_EXPERIENCE_STORE_H_
