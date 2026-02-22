#include "basic_knowledge.h"

#include <algorithm>
#include <cctype>
#include <fstream>
#include <iomanip>
#include <mutex>
#include <optional>
#include <regex>
#include <sstream>
#include <string>
#include <unordered_set>
#include <vector>

namespace pa {

namespace {

struct KnowledgeEntry {
  const char* category;
  const char* answer;
  std::vector<std::string> keywords;
};

struct ImportedKnowledgeEntry {
  std::string category;
  std::string language;
  std::vector<std::string> keywords;
  std::string answer;
};

std::vector<ImportedKnowledgeEntry> g_imported_entries;
std::mutex g_imported_mu;

std::string Trim(std::string text) {
  auto is_space = [](unsigned char ch) { return std::isspace(ch) != 0; };

  text.erase(text.begin(),
             std::find_if(text.begin(), text.end(),
                          [&](unsigned char ch) { return !is_space(ch); }));
  text.erase(
      std::find_if(text.rbegin(), text.rend(),
                   [&](unsigned char ch) { return !is_space(ch); })
          .base(),
      text.end());
  return text;
}

std::vector<std::string> Split(const std::string& text, char delimiter) {
  std::vector<std::string> parts;
  std::string current;
  std::istringstream stream(text);
  while (std::getline(stream, current, delimiter)) {
    parts.push_back(current);
  }
  return parts;
}

std::string NormalizeLanguageCode(std::string language_code) {
  std::transform(language_code.begin(),
                 language_code.end(),
                 language_code.begin(),
                 [](unsigned char ch) { return static_cast<char>(std::tolower(ch)); });

  if (language_code == "te" || language_code == "hi" || language_code == "en" ||
      language_code == "*") {
    return language_code;
  }
  return "en";
}

std::string NormalizeForMatch(const std::string& text) {
  std::string normalized;
  normalized.reserve(text.size());

  bool previous_space = true;
  for (char ch : text) {
    const unsigned char uch = static_cast<unsigned char>(ch);
    if (std::isalnum(uch)) {
      normalized.push_back(static_cast<char>(std::tolower(uch)));
      previous_space = false;
      continue;
    }

    if (ch == '+' || ch == '-' || ch == '*' || ch == '/' || ch == 'x' ||
        ch == 'X') {
      normalized.push_back(static_cast<char>(std::tolower(uch)));
      previous_space = false;
      continue;
    }

    if (!previous_space) {
      normalized.push_back(' ');
      previous_space = true;
    }
  }

  while (!normalized.empty() && normalized.back() == ' ') {
    normalized.pop_back();
  }
  return normalized;
}

std::unordered_set<std::string> ToTokenSet(const std::string& normalized_text) {
  std::unordered_set<std::string> tokens;
  std::istringstream stream(normalized_text);
  std::string token;
  while (stream >> token) {
    tokens.insert(token);
  }
  return tokens;
}

int ScoreKeywords(const std::vector<std::string>& keywords,
                  const std::string& normalized_query,
                  const std::unordered_set<std::string>& query_tokens) {
  int score = 0;
  for (const auto& raw_keyword : keywords) {
    const std::string keyword = NormalizeForMatch(raw_keyword);
    if (keyword.empty()) {
      continue;
    }

    if (keyword.find(' ') != std::string::npos) {
      if (normalized_query.find(keyword) != std::string::npos) {
        score += 3;
      }
      continue;
    }

    if (query_tokens.find(keyword) != query_tokens.end()) {
      score += 2;
    }
  }
  return score;
}

int ScoreEntry(const KnowledgeEntry& entry,
               const std::string& normalized_query,
               const std::unordered_set<std::string>& query_tokens) {
  int score = ScoreKeywords(entry.keywords, normalized_query, query_tokens);

  const std::string category = NormalizeForMatch(entry.category);
  if (!category.empty() && normalized_query.find(category) != std::string::npos) {
    score += 1;
  }
  return score;
}

int ScoreImportedEntry(const ImportedKnowledgeEntry& entry,
                       const std::string& normalized_query,
                       const std::unordered_set<std::string>& query_tokens,
                       const std::string& preferred_lang) {
  int score = ScoreKeywords(entry.keywords, normalized_query, query_tokens);

  const std::string category = NormalizeForMatch(entry.category);
  if (!category.empty() && normalized_query.find(category) != std::string::npos) {
    score += 1;
  }

  if (entry.language == "*") {
    score += 1;
  } else if (!preferred_lang.empty() && entry.language == preferred_lang) {
    score += 3;
  }

  return score;
}

std::string FormatDivisionResult(long long lhs, long long rhs) {
  if (rhs == 0) {
    return "I cannot divide by zero.";
  }
  if (lhs % rhs == 0) {
    return std::to_string(lhs / rhs);
  }

  std::ostringstream out;
  out << std::fixed << std::setprecision(2)
      << static_cast<double>(lhs) / static_cast<double>(rhs);
  return out.str();
}

std::optional<std::string> TrySolveArithmetic(const std::string& query) {
  static const std::regex k_pattern(R"((-?\d+)\s*([+\-*/xX])\s*(-?\d+))");

  std::smatch match;
  if (!std::regex_search(query, match, k_pattern)) {
    return std::nullopt;
  }

  long long lhs = 0;
  long long rhs = 0;
  try {
    lhs = std::stoll(match[1].str());
    rhs = std::stoll(match[3].str());
  } catch (...) {
    return std::nullopt;
  }

  const char op = match[2].str()[0];
  std::string result;
  switch (op) {
    case '+':
      result = std::to_string(lhs + rhs);
      break;
    case '-':
      result = std::to_string(lhs - rhs);
      break;
    case '*':
    case 'x':
    case 'X':
      result = std::to_string(lhs * rhs);
      break;
    case '/':
      result = FormatDivisionResult(lhs, rhs);
      break;
    default:
      return std::nullopt;
  }

  if (result == "I cannot divide by zero.") {
    return result;
  }
  return match[1].str() + " " + std::string(1, op) + " " + match[3].str() +
         " = " + result;
}

const std::vector<KnowledgeEntry>& BuiltInKnowledgeEntries() {
  static const std::vector<KnowledgeEntry> entries = {
      {"math",
       "A prime number has exactly two positive divisors: 1 and itself.",
       {"prime", "prime number"}},
      {"math",
       "In a right triangle, a^2 + b^2 = c^2 (Pythagorean theorem).",
       {"pythagorean", "right triangle", "hypotenuse"}},
      {"math",
       "The area of a circle is pi * r * r.",
       {"area of circle", "circle area", "radius", "pi"}},
      {"math", "Percentage means 'out of 100'.", {"percentage", "percent"}},
      {"science",
       "Gravity is the force that pulls objects toward each other.",
       {"gravity", "force"}},
      {"science",
       "Pure water boils at about 100 C at sea level.",
       {"boil", "boiling", "water", "100 c"}},
      {"science",
       "Common states of matter are solid, liquid, and gas.",
       {"states of matter", "solid", "liquid", "gas"}},
      {"science",
       "The speed of light in vacuum is about 299,792,458 m/s.",
       {"speed of light", "light speed", "vacuum"}},
      {"science",
       "An atom has a nucleus with protons/neutrons and electrons around it.",
       {"atom", "nucleus", "electron", "proton"}},
      {"biology",
       "Photosynthesis lets plants make food using sunlight, water, and carbon dioxide.",
       {"photosynthesis", "plants", "chlorophyll"}},
      {"biology", "The cell is the basic unit of life.", {"cell", "unit of life"}},
      {"biology", "DNA carries genetic instructions for living things.", {"dna", "genetic"}},
      {"biology",
       "The heart pumps blood through the circulatory system.",
       {"heart", "blood", "circulation", "circulatory"}},
      {"biology", "An adult human typically has 206 bones.", {"bones", "206"}},
      {"geography", "Earth has 7 continents.", {"continents", "7 continents"}},
      {"geography",
       "The Pacific Ocean is the largest ocean on Earth.",
       {"pacific", "largest ocean", "ocean"}},
      {"geography",
       "The Equator is the imaginary line at 0 degrees latitude.",
       {"equator", "latitude", "0 degrees"}},
      {"geography", "The capital of India is New Delhi.", {"capital of india", "new delhi"}},
      {"general knowledge", "The Sun is a star.", {"sun", "star"}},
      {"general knowledge", "The Moon orbits Earth.", {"moon", "orbits", "earth"}},
      {"general knowledge", "There are 7 days in a week.", {"days in a week", "week", "7 days"}},
      {"general knowledge", "There are 12 months in a year.", {"months", "year", "12 months"}},
      {"general knowledge", "India became independent in 1947.", {"india independence", "1947", "independent"}},
  };
  return entries;
}

}  // namespace

std::optional<BasicKnowledgeHit> BasicKnowledgeBase::Lookup(
    const std::string& query,
    const std::string& preferred_lang) {
  if (query.empty()) {
    return std::nullopt;
  }

  if (const auto arithmetic = TrySolveArithmetic(query); arithmetic.has_value()) {
    BasicKnowledgeHit hit;
    hit.text = *arithmetic;
    hit.category = "math";
    hit.confidence = 0.95f;
    return hit;
  }

  const std::string normalized_query = NormalizeForMatch(query);
  if (normalized_query.empty()) {
    return std::nullopt;
  }
  const auto query_tokens = ToTokenSet(normalized_query);
  const std::string language = NormalizeLanguageCode(preferred_lang);

  ImportedKnowledgeEntry imported_best;
  int imported_best_score = 0;
  {
    std::lock_guard<std::mutex> lock(g_imported_mu);
    for (const auto& entry : g_imported_entries) {
      const int score =
          ScoreImportedEntry(entry, normalized_query, query_tokens, language);
      if (score > imported_best_score) {
        imported_best_score = score;
        imported_best = entry;
      }
    }
  }

  if (imported_best_score > 0) {
    BasicKnowledgeHit hit;
    hit.text = imported_best.answer;
    hit.category = imported_best.category;
    hit.confidence = std::min(0.95f, 0.4f + (0.08f * imported_best_score));
    return hit;
  }

  const KnowledgeEntry* best_entry = nullptr;
  int best_score = 0;
  for (const auto& entry : BuiltInKnowledgeEntries()) {
    const int score = ScoreEntry(entry, normalized_query, query_tokens);
    if (score > best_score) {
      best_score = score;
      best_entry = &entry;
    }
  }

  if (!best_entry || best_score <= 0) {
    return std::nullopt;
  }

  BasicKnowledgeHit hit;
  hit.text = best_entry->answer;
  hit.category = best_entry->category;
  hit.confidence = std::min(0.9f, 0.35f + (0.08f * best_score));
  return hit;
}

bool BasicKnowledgeBase::ImportFromFile(const std::string& file_path,
                                        std::string* error_message) {
  if (file_path.empty()) {
    if (error_message) {
      *error_message = "Knowledge file path is empty.";
    }
    return false;
  }

  std::ifstream input(file_path);
  if (!input.is_open()) {
    if (error_message) {
      *error_message = "Failed to open knowledge file: " + file_path;
    }
    return false;
  }

  std::vector<ImportedKnowledgeEntry> parsed_entries;
  int line_no = 0;
  int skipped_lines = 0;
  bool first_content_line = true;

  std::string line;
  while (std::getline(input, line)) {
    ++line_no;

    std::string trimmed = Trim(line);
    if (trimmed.empty() || trimmed[0] == '#') {
      continue;
    }

    if (first_content_line && trimmed == "PA-KNOWLEDGE-V1") {
      first_content_line = false;
      continue;
    }
    first_content_line = false;

    const auto fields = Split(trimmed, '|');
    if (fields.size() != 4) {
      ++skipped_lines;
      continue;
    }

    ImportedKnowledgeEntry entry;
    entry.category = Trim(fields[0]);
    entry.language = NormalizeLanguageCode(Trim(fields[1]));
    entry.answer = Trim(fields[3]);

    if (entry.category.empty()) {
      entry.category = "custom";
    }

    const auto keyword_parts = Split(fields[2], ',');
    for (const auto& raw_keyword : keyword_parts) {
      const std::string keyword = NormalizeForMatch(Trim(raw_keyword));
      if (!keyword.empty()) {
        entry.keywords.push_back(keyword);
      }
    }

    if (entry.answer.empty() || entry.keywords.empty()) {
      ++skipped_lines;
      continue;
    }

    parsed_entries.push_back(std::move(entry));
  }

  if (parsed_entries.empty()) {
    if (error_message) {
      *error_message = "No valid knowledge records found in file.";
    }
    return false;
  }

  {
    std::lock_guard<std::mutex> lock(g_imported_mu);
    g_imported_entries = std::move(parsed_entries);
  }

  if (error_message) {
    *error_message =
        "Knowledge imported. Skipped lines: " + std::to_string(skipped_lines);
  }
  return true;
}

void BasicKnowledgeBase::ClearImported() {
  std::lock_guard<std::mutex> lock(g_imported_mu);
  g_imported_entries.clear();
}

size_t BasicKnowledgeBase::ImportedCount() {
  std::lock_guard<std::mutex> lock(g_imported_mu);
  return g_imported_entries.size();
}

}  // namespace pa
