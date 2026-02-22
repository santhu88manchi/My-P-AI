#ifndef PA_LEARNING_EXPERIENCE_H_
#define PA_LEARNING_EXPERIENCE_H_

#include <cstdint>
#include <string>

namespace pa {

// A single interaction the assistant can learn from.
struct Experience {
  std::string user_text;
  std::string assistant_text;
  std::string language;
  int32_t user_feedback = 0;
  int64_t timestamp_ms = 0;
};

}  // namespace pa

#endif  // PA_LEARNING_EXPERIENCE_H_
