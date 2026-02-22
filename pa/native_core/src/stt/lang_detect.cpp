#include "lang_detect.h"

namespace pa {

SupportedLang LangDetect::Normalize(const std::string& code) {
  if (code == "te") {
    return SupportedLang::kTe;
  }
  if (code == "hi") {
    return SupportedLang::kHi;
  }
  if (code == "en") {
    return SupportedLang::kEn;
  }
  return SupportedLang::kUnknown;
}

const char* LangDetect::ToCode(SupportedLang lang) {
  switch (lang) {
    case SupportedLang::kTe:
      return "te";
    case SupportedLang::kHi:
      return "hi";
    case SupportedLang::kEn:
      return "en";
    case SupportedLang::kUnknown:
    default:
      return "en";
  }
}

}  // namespace pa
