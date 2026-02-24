#include "experience_store.h"

#include <cctype>
#include <cstddef>
#include <sstream>
#include <string>
#include <unordered_set>
#include <vector>

namespace pa {

namespace {

std::vector<std::string> ExtractNormalizedTokens(const std::string& text) {
  if (text.empty()) {
    return {};
  }

  bool has_non_ascii = false;
  for (unsigned char uch : text) {
    if (uch >= 128U) {
      has_non_ascii = true;
      break;
    }
  }

  std::string normalized;
  normalized.reserve(text.size());
  for (unsigned char uch : text) {
    if (uch < 128U) {
      if (std::isalnum(uch)) {
        normalized.push_back(static_cast<char>(std::tolower(uch)));
      } else {
        normalized.push_back(' ');
      }
      continue;
    }

    // Preserve UTF-8 bytes for non-Latin scripts so token overlap works for
    // Telugu/Hindi memory entries.
    normalized.push_back(static_cast<char>(uch));
  }

  std::vector<std::string> tokens;
  std::istringstream stream(normalized);
  std::string token;
  while (stream >> token) {
    tokens.push_back(token);
  }
  return tokens;
}

}  // namespace

void ExperienceStore::Add(const Experience& experience) {
  experiences_.push_back(experience);
}

void ExperienceStore::Clear() {
  experiences_.clear();
}

size_t ExperienceStore::Size() const {
  return experiences_.size();
}

std::optional<Experience> ExperienceStore::GetByIndex(size_t index) const {
  if (index >= experiences_.size()) {
    return std::nullopt;
  }
  return experiences_[index];
}

bool ExperienceStore::UpdateByIndex(size_t index, const Experience& experience) {
  if (index >= experiences_.size()) {
    return false;
  }
  experiences_[index] = experience;
  return true;
}

bool ExperienceStore::DeleteByIndex(size_t index) {
  if (index >= experiences_.size()) {
    return false;
  }
  experiences_.erase(experiences_.begin() + static_cast<std::ptrdiff_t>(index));
  return true;
}

std::optional<Experience> ExperienceStore::FindMostRelevant(
    const std::string& query,
    const std::string& preferred_lang) const {
  if (experiences_.empty() || query.empty()) {
    return std::nullopt;
  }

  int best_score = -1;
  std::optional<Experience> best;
  for (const auto& experience : experiences_) {
    const int score = Score(experience, query, preferred_lang);
    if (score > best_score) {
      best_score = score;
      best = experience;
    }
  }

  if (best_score <= 0) {
    return std::nullopt;
  }
  return best;
}

int ExperienceStore::Score(const Experience& experience,
                           const std::string& query,
                           const std::string& preferred_lang) const {
  std::unordered_set<std::string> query_words;
  for (const auto& token : ExtractNormalizedTokens(query)) {
    query_words.insert(token);
  }
  if (query_words.empty()) {
    return 0;
  }

  int overlap = 0;
  std::unordered_set<std::string> experience_words;
  for (const auto& token : ExtractNormalizedTokens(experience.user_text)) {
    experience_words.insert(token);
  }
  for (const auto& token : experience_words) {
    if (query_words.find(token) != query_words.end()) {
      ++overlap;
    }
  }

  if (overlap == 0) {
    return 0;
  }

  int score = overlap * 10;
  if (!preferred_lang.empty() && experience.language == preferred_lang) {
    score += 5;
  }
  score += experience.user_feedback;
  return score;
}

}  // namespace pa
