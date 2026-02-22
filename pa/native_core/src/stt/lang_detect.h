#ifndef PA_LANG_DETECT_H_
#define PA_LANG_DETECT_H_

#include <string>

namespace pa {

enum class SupportedLang {
  kTe,
  kHi,
  kEn,
  kUnknown,
};

class LangDetect {
 public:
  static SupportedLang Normalize(const std::string& code);
  static const char* ToCode(SupportedLang lang);
};

}  // namespace pa

#endif  // PA_LANG_DETECT_H_
