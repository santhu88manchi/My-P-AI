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

std::string DetectTextLanguage(const std::string& text) {
  for (size_t i = 0; i < text.size(); ++i) {
    const unsigned char b0 = static_cast<unsigned char>(text[i]);
    if (b0 != 0xE0 || (i + 1) >= text.size()) {
      continue;
    }

    const unsigned char b1 = static_cast<unsigned char>(text[i + 1]);
    if (b1 == 0xA4 || b1 == 0xA5) {
      return "hi";
    }
    if (b1 == 0xB0 || b1 == 0xB1) {
      return "te";
    }
  }
  return "en";
}

std::string NormalizeForMatch(const std::string& text) {
  std::string normalized;
  normalized.reserve(text.size());

  bool previous_space = true;
  for (unsigned char uch : text) {
    if (uch < 128U && std::isalnum(uch)) {
      normalized.push_back(static_cast<char>(std::tolower(uch)));
      previous_space = false;
      continue;
    }

    if (uch < 128U &&
        (uch == '+' || uch == '-' || uch == '*' || uch == '/' || uch == 'x' ||
         uch == 'X')) {
      normalized.push_back(static_cast<char>(std::tolower(uch)));
      previous_space = false;
      continue;
    }

    if (uch >= 128U) {
      // Preserve UTF-8 bytes for Telugu/Hindi scripts. Whitespace remains an
      // ASCII separator and is handled below.
      normalized.push_back(static_cast<char>(uch));
      previous_space = false;
      continue;
    }

    if (!previous_space || std::isspace(uch) != 0) {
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
               const std::unordered_set<std::string>& query_tokens,
               const std::string& preferred_lang) {
  int score = ScoreKeywords(entry.keywords, normalized_query, query_tokens);

  const std::string category = NormalizeForMatch(entry.category);
  if (!category.empty() && normalized_query.find(category) != std::string::npos) {
    score += 1;
  }

  if (score <= 0) {
    return 0;
  }

  if (!preferred_lang.empty() &&
      DetectTextLanguage(entry.answer) == preferred_lang) {
    score += 3;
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

  if (score <= 0) {
    return 0;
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
      {"conversation",
       "Hello. I am here with you. What would you like to talk about?",
       {"hi", "hello", "hey", "good morning", "good evening"}},
      {"conversation",
       "I am doing well, thanks for asking. How are you feeling today?",
       {"how are you",
        "how are you doing",
        "how r u",
        "howre you",
        "what's up",
        "whats up"}},
      {"conversation",
       "I am PA, your offline assistant. I learn from what you teach me.",
       {"who are you", "what are you", "your name", "introduce yourself"}},
      {"conversation",
       "I can chat, remember what you teach me, and answer from local knowledge.",
       {"what can you do", "how can you help", "can you help"}},
      {"conversation",
       "Nice to meet you too. I am glad we are chatting.",
       {"nice to meet you", "pleasure to meet you", "glad to meet you"}},
      {"conversation",
       "No worries at all. We are good.",
       {"sorry", "my bad", "apologies"}},
      {"conversation",
       "If you are bored, we can do a quick quiz, a joke, or a 2-minute plan for your day.",
       {"i am bored", "im bored", "i'm bored", "bored"}},
      {"conversation",
       "Here is a small one: Why did the computer get cold? It forgot to close its Windows.",
       {"tell me a joke", "joke", "make me laugh", "funny"}},
      {"conversation",
       "You are making progress, even if it feels slow. One small step right now is enough.",
       {"motivate me", "need motivation", "encourage me", "i feel stuck"}},
      {"conversation",
       "I work fully offline on your device, so your chats stay local to your profile.",
       {"are you online", "internet", "privacy", "private", "offline"}},
      {"conversation",
       "You are welcome. I am glad to help.",
       {"thank you", "thanks", "thx", "appreciate it"}},
      {"conversation",
       "Take care. I am here whenever you want to talk again.",
       {"bye", "goodbye", "see you", "talk later", "take care"}},
      {"conversation",
       "Good night. Rest well, and we can continue tomorrow.",
       {"good night", "gn"}},
      {"conversation",
       "नमस्ते। मैं आपके साथ हूं। आप किस बारे में बात करना चाहेंगे?",
       {"नमस्ते",
        "हाय",
        "हेलो",
        "namaste",
        "hi",
        "hello",
        "hey",
        "good morning",
        "good evening"}},
      {"conversation",
       "मैं ठीक हूँ, पूछने के लिए धन्यवाद। आप कैसा महसूस कर रहे हैं?",
       {"कैसे हो",
        "कैसे हैं",
        "आप कैसे हैं",
        "what's up",
        "whats up"}},
      {"conversation",
       "मैं PA हूं, आपका ऑफलाइन सहायक। आप जो सिखाते हैं, मैं उसे याद रखता हूं।",
       {"आप कौन हो",
        "तुम कौन हो",
        "आपका नाम",
        "who are you",
        "what are you",
        "your name"}},
      {"conversation",
       "मैं बातचीत कर सकता हूं, आपकी सिखाई बातों को याद रख सकता हूं, और स्थानीय ज्ञान से जवाब दे सकता हूं।",
       {"क्या कर सकते हो",
        "कैसे मदद करोगे",
        "what can you do",
        "how can you help",
        "can you help"}},
      {"conversation",
       "आपसे मिलकर खुशी हुई।",
       {"आपसे मिलकर खुशी हुई", "मिलकर अच्छा लगा", "nice to meet you"}},
      {"conversation",
       "कोई बात नहीं, बिल्कुल ठीक है।",
       {"सॉरी", "माफ करना", "apologies", "sorry", "my bad"}},
      {"conversation",
       "अगर बोर लग रहा है, तो हम एक छोटा क्विज, एक जोक, या 2 मिनट का प्लान कर सकते हैं।",
       {"मैं बोर हो रहा हूं", "बोर लग रहा है", "bored", "i am bored"}},
      {"conversation",
       "एक छोटा जोक सुनिए: कंप्यूटर ठंडा क्यों हो गया? क्योंकि उसने अपनी विंडोज बंद नहीं की।",
       {"जोक सुनाओ", "मजाक सुनाओ", "tell me a joke", "joke"}},
      {"conversation",
       "आप अच्छा कर रहे हैं। अभी एक छोटा कदम भी बहुत मायने रखता है।",
       {"मोटिवेट करो", "प्रेरित करो", "motivate me", "encourage me"}},
      {"conversation",
       "मैं पूरी तरह ऑफलाइन आपके डिवाइस पर काम करता हूँ, इसलिए आपकी चैट आपके प्रोफाइल में ही रहती है।",
       {"ऑफलाइन", "प्राइवेसी", "private", "privacy", "internet"}},
      {"conversation",
       "आपका स्वागत है। मदद करके खुशी हुई।",
       {"धन्यवाद", "शुक्रिया", "thank you", "thanks"}},
      {"conversation",
       "अपना ध्यान रखें। जब चाहें फिर बात करेंगे।",
       {"अलविदा", "फिर मिलेंगे", "बाय", "bye", "goodbye", "see you"}},
      {"conversation",
       "शुभ रात्रि। आराम कीजिए, कल फिर बात करेंगे।",
       {"शुभ रात्रि", "गुड नाइट", "good night", "gn"}},
      {"conversation",
       "నమస్తే. నేను మీతోనే ఉన్నాను. మీరు ఏ విషయం గురించి మాట్లాడాలని అనుకుంటున్నారు?",
       {"నమస్తే",
        "హాయ్",
        "నమస్కారం",
        "namaskaram",
        "hi",
        "hello",
        "hey",
        "good morning",
        "good evening"}},
      {"conversation",
       "నేను బాగున్నాను, అడిగినందుకు ధన్యవాదాలు. మీరు ఎలా ఫీల్ అవుతున్నారు?",
       {"ఎలా ఉన్నావు", "ఎలా ఉన్నారు", "what's up", "whats up"}},
      {"conversation",
       "నేను PA, మీ ఆఫ్‌లైన్ సహాయకుడు. మీరు నేర్పినది నేను గుర్తుంచుకుంటాను.",
       {"నువ్వెవరు",
        "మీ పేరు ఏమిటి",
        "who are you",
        "what are you",
        "your name"}},
      {"conversation",
       "నేను మాట్లాడగలను, మీరు నేర్పిన విషయాలను గుర్తుంచుకోగలను, మరియు లోకల్ జ్ఞానంతో సమాధానం ఇవ్వగలను.",
       {"ఏం చేయగలవు",
        "ఎలా సహాయం చేస్తావు",
        "what can you do",
        "how can you help",
        "can you help"}},
      {"conversation",
       "మీతో పరిచయం కావడం ఆనందంగా ఉంది.",
       {"కలవడం ఆనందంగా ఉంది", "nice to meet you"}},
      {"conversation",
       "పర్లేదు, ఏ సమస్య లేదు.",
       {"సారీ", "క్షమించు", "sorry", "my bad"}},
      {"conversation",
       "బోర్ అనిపిస్తే, చిన్న క్విజ్, ఒక జోక్, లేదా 2 నిమిషాల ప్లాన్ చేద్దాం.",
       {"నాకు బోర్ గా ఉంది", "బోర్ గా ఉంది", "bored", "i am bored"}},
      {"conversation",
       "ఒక చిన్న జోక్: కంప్యూటర్‌కు చలి ఎందుకు వేసింది? ఎందుకంటే అది తన విండోస్ మూయలేదు.",
       {"జోక్ చెప్పు", "funny", "tell me a joke", "joke"}},
      {"conversation",
       "మీరు బాగా చేస్తున్నారు. ఇప్పుడే ఒక చిన్న అడుగు వేయడం సరిపోతుంది.",
       {"మోటివేట్ చేయి", "ప్రోత్సహించు", "motivate me", "encourage me"}},
      {"conversation",
       "నేను పూర్తిగా మీ డివైస్‌లో ఆఫ్‌లైన్‌గా పనిచేస్తాను, కాబట్టి మీ చాట్లు మీ ప్రొఫైల్‌లోనే ఉంటాయి.",
       {"ఆఫ్‌లైన్", "ప్రైవసీ", "private", "privacy", "internet"}},
      {"conversation",
       "మీకు స్వాగతం. సహాయం చేయడం ఆనందంగా ఉంది.",
       {"ధన్యవాదాలు", "thank you", "thanks"}},
      {"conversation",
       "జాగ్రత్తగా ఉండండి. మీరు ఎప్పుడైనా మళ్లీ మాట్లాడవచ్చు.",
       {"వీడ్కోలు", "మళ్లీ కలుద్దాం", "బై", "bye", "goodbye", "see you"}},
      {"conversation",
       "శుభ రాత్రి. బాగా విశ్రాంతి తీసుకోండి, రేపు మళ్లీ మాట్లాడుదాం.",
       {"శుభ రాత్రి", "గుడ్ నైట్", "good night", "gn"}},
      {"empathy",
       "I am sorry you are feeling sad. I am here with you, and we can take this one step at a time.",
       {"i feel sad", "feeling sad", "i am sad", "feeling low", "sad today"}},
      {"empathy",
       "That sounds stressful. Let us pause, take a slow breath, and break this into one small next step.",
       {"stressed", "anxious", "overwhelmed", "worried", "panic"}},
      {"empathy",
       "That sounds frustrating. Let us slow it down and handle one part first.",
       {"i am angry", "angry", "frustrated", "annoyed", "irritated"}},
      {"empathy",
       "You sound exhausted. It is okay to pause, drink water, and reset for a minute.",
       {"i am tired", "exhausted", "burned out", "burnout", "drained"}},
      {"empathy",
       "I hear you. It is okay to feel this way, and you do not have to handle it all at once.",
       {"lonely", "i feel alone", "nobody understands", "i feel empty"}},
      {"empathy",
       "I am here for you. If you want, tell me what happened and I will listen.",
       {"i need support", "i am upset", "i am not okay", "i feel broken"}},
      {"empathy",
       "मुझे अफसोस है कि आप उदास महसूस कर रहे हैं। मैं आपके साथ हूं, हम धीरे-धीरे आगे बढ़ेंगे।",
       {"मैं उदास हूं",
        "मैं दुखी हूं",
        "मेरा मन खराब है",
        "i feel sad",
        "feeling sad",
        "i am sad"}},
      {"empathy",
       "यह तनावपूर्ण लग रहा है। थोड़ी देर रुकते हैं, धीरे-धीरे सांस लेते हैं, और अगला छोटा कदम तय करते हैं।",
       {"मैं तनाव में हूं",
        "मुझे चिंता हो रही है",
        "मैं घबराया हुआ हूं",
        "stressed",
        "anxious",
        "overwhelmed"}},
      {"empathy",
       "यह सच में परेशान करने वाला लग रहा है। चलिए पहले एक हिस्से को धीरे-धीरे संभालते हैं।",
       {"मैं गुस्से में हूं", "मैं चिड़चिड़ा हूँ", "angry", "frustrated", "annoyed"}},
      {"empathy",
       "आप बहुत थके हुए लग रहे हैं। एक छोटा ब्रेक लेना बिल्कुल ठीक है।",
       {"मैं थक गया हूं", "मैं थक गई हूं", "exhausted", "burned out", "drained"}},
      {"empathy",
       "मैं आपकी बात समझ रहा हूं। ऐसा महसूस करना ठीक है, और आप अकेले नहीं हैं।",
       {"मैं अकेला महसूस कर रहा हूं",
        "कोई नहीं समझता",
        "मैं ठीक नहीं हूं",
        "lonely",
        "i feel alone"}},
      {"empathy",
       "मैं आपके लिए यहां हूं। अगर आप चाहें, तो बताइए क्या हुआ। मैं सुनूंगा।",
       {"मुझे सहारे की जरूरत है",
        "मैं बहुत परेशान हूं",
        "i need support",
        "i am upset"}},
      {"empathy",
       "మీరు బాధగా ఉన్నారని వినడం బాధగా ఉంది. నేను మీతోనే ఉన్నాను; మనం ఒక్కో అడుగు ముందుకు వెళ్దాం.",
       {"నేను బాధగా ఉన్నాను",
        "నాకు చాలా దుఃఖంగా ఉంది",
        "i feel sad",
        "feeling sad",
        "i am sad"}},
      {"empathy",
       "అది ఒత్తిడిగా అనిపిస్తోంది. కొంచెం ఆగి, నెమ్మదిగా శ్వాస తీసుకుని, తదుపరి చిన్న అడుగుపై దృష్టి పెట్టుదాం.",
       {"నాకు టెన్షన్ గా ఉంది",
        "నాకు ఆందోళనగా ఉంది",
        "నేను ఒత్తిడిలో ఉన్నాను",
        "stressed",
        "anxious",
        "overwhelmed"}},
      {"empathy",
       "అది చాలా ఫ్రస్ట్రేటింగ్‌గా అనిపిస్తోంది. ముందుగా ఒక చిన్న భాగాన్ని మాత్రమే చూసుకుందాం.",
       {"నాకు కోపంగా ఉంది", "frustrated", "angry", "annoyed"}},
      {"empathy",
       "మీరు చాలా అలసిపోయినట్లు ఉన్నారు. చిన్న విరామం తీసుకోవడం పూర్తిగా సరే.",
       {"నేను అలసిపోయాను", "exhausted", "burned out", "drained"}},
      {"empathy",
       "మీ భావనలు సహజం. మీరు ఒంటరిగా లేరు.",
       {"నేను ఒంటరిగా ఉన్నాను",
        "ఎవరూ అర్థం చేసుకోరు",
        "నేను బాగోలేను",
        "lonely",
        "i feel alone"}},
      {"empathy",
       "నేను మీకోసం ఇక్కడ ఉన్నాను. ఏం జరిగిందో చెప్పండి, నేను వింటాను.",
       {"నాకు సపోర్ట్ కావాలి",
        "నేను చాలా బాధలో ఉన్నాను",
        "i need support",
        "i am upset"}},
      {"science",
       "गुरुत्वाकर्षण वह बल है जो वस्तुओं को एक-दूसरे की ओर खींचता है।",
       {"गुरुत्वाकर्षण", "gravity"}},
      {"biology",
       "प्रकाश संश्लेषण में पौधे सूर्यप्रकाश, पानी और कार्बन डाइऑक्साइड से भोजन बनाते हैं।",
       {"प्रकाश संश्लेषण", "photosynthesis"}},
      {"biology",
       "कोशिका जीवन की मूल इकाई है।",
       {"कोशिका", "cell"}},
      {"geography",
       "पृथ्वी पर 7 महाद्वीप हैं।",
       {"महाद्वीप", "continents", "7 continents"}},
      {"geography",
       "भारत की राजधानी नई दिल्ली है।",
       {"भारत की राजधानी", "capital of india", "new delhi"}},
      {"science",
       "గురుత్వాకర్షణ అనేది వస్తువులను ఒకదానికొకటి లాగే శక్తి.",
       {"గురుత్వాకర్షణ", "gravity"}},
      {"biology",
       "ప్రకాశ సంయోగంలో మొక్కలు సూర్యకాంతి, నీరు, కార్బన్ డైఆక్సైడ్ తో ఆహారం తయారు చేస్తాయి.",
       {"ప్రకాశ సంయోగం", "photosynthesis"}},
      {"biology",
       "కణం జీవం యొక్క ప్రాథమిక ఘటకం.",
       {"కణం", "cell"}},
      {"geography",
       "భూమిపై 7 ఖండాలు ఉన్నాయి.",
       {"ఖండాలు", "continents", "7 continents"}},
      {"geography",
       "భారతదేశ రాజధాని న్యూ ఢిల్లీ.",
       {"భారతదేశ రాజధాని", "capital of india", "new delhi"}},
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
    const int score = ScoreEntry(entry, normalized_query, query_tokens, language);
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
