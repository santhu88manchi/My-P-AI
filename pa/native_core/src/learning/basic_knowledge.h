#ifndef PA_BASIC_KNOWLEDGE_H_
#define PA_BASIC_KNOWLEDGE_H_

#include <cstddef>
#include <optional>
#include <string>

namespace pa {

struct BasicKnowledgeHit {
  std::string text;
  std::string category;
  float confidence = 0.0f;
};

class BasicKnowledgeBase {
 public:
  static std::optional<BasicKnowledgeHit> Lookup(const std::string& query,
                                                 const std::string& preferred_lang);
  static bool ImportFromFile(const std::string& file_path,
                             std::string* error_message = nullptr);
  static void ClearImported();
  static size_t ImportedCount();
};

}  // namespace pa

#endif  // PA_BASIC_KNOWLEDGE_H_
