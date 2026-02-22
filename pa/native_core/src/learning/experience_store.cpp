#include "experience_store.h"

#include <sstream>
#include <unordered_set>

namespace pa {

void ExperienceStore::Add(const Experience& experience) {
  experiences_.push_back(experience);
}

void ExperienceStore::Clear() {
  experiences_.clear();
}

size_t ExperienceStore::Size() const {
  return experiences_.size();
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
  {
    std::istringstream q_stream(query);
    std::string token;
    while (q_stream >> token) {
      query_words.insert(token);
    }
  }

  int overlap = 0;
  {
    std::istringstream e_stream(experience.user_text);
    std::string token;
    while (e_stream >> token) {
      if (query_words.find(token) != query_words.end()) {
        ++overlap;
      }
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
