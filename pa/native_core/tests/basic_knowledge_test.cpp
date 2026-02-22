#include <cassert>
#include <fstream>
#include <iostream>
#include <string>

#include "basic_knowledge.h"

namespace {

void TestArithmeticLookup() {
  const auto hit = pa::BasicKnowledgeBase::Lookup("What is 12 + 8?", "en");
  assert(hit.has_value());
  assert(hit->category == "math");
  assert(hit->text.find("20") != std::string::npos);
}

void TestScienceLookup() {
  const auto hit = pa::BasicKnowledgeBase::Lookup(
      "Can you tell me the speed of light?", "en");
  assert(hit.has_value());
  assert(hit->category == "science");
  assert(hit->text.find("299,792,458") != std::string::npos);
}

void TestUnknownLookup() {
  const auto hit = pa::BasicKnowledgeBase::Lookup(
      "Explain quantum field renormalization.", "en");
  assert(!hit.has_value());
}

void TestExternalImportLookupAndClear() {
  const char* file_path = "/tmp/pa_basic_knowledge_import.txt";
  {
    std::ofstream out(file_path);
    out << "PA-KNOWLEDGE-V1\n";
    out << "science|en|quantum mechanics,quantum|Quantum mechanics studies very small particles.\n";
    out << "general knowledge|*|tokyo,japan capital|Tokyo is the capital of Japan.\n";
  }

  std::string import_message;
  assert(pa::BasicKnowledgeBase::ImportFromFile(file_path, &import_message));
  assert(pa::BasicKnowledgeBase::ImportedCount() == 2);
  assert(import_message.find("Knowledge imported") != std::string::npos);

  auto hit = pa::BasicKnowledgeBase::Lookup("Tell me quantum mechanics basics", "en");
  assert(hit.has_value());
  assert(hit->text.find("very small particles") != std::string::npos);

  hit = pa::BasicKnowledgeBase::Lookup("What is the capital of Japan?", "te");
  assert(hit.has_value());
  assert(hit->text.find("Tokyo") != std::string::npos);

  pa::BasicKnowledgeBase::ClearImported();
  assert(pa::BasicKnowledgeBase::ImportedCount() == 0);
}

}  // namespace

int main() {
  TestArithmeticLookup();
  TestScienceLookup();
  TestUnknownLookup();
  TestExternalImportLookupAndClear();

  std::cout << "Basic knowledge tests passed." << std::endl;
  return 0;
}
