#ifndef PA_TTS_ENGINE_H_
#define PA_TTS_ENGINE_H_

#include <string>

namespace pa {

class TtsStreamer;

class TtsEngine {
 public:
  bool Load(const std::string& voice_pack_path, const std::string& language_code);
  void Unload();

  bool IsLoaded() const;

  bool SpeakStreaming(const std::string& text, TtsStreamer* streamer);
  void Stop();

 private:
  enum class BackendKind {
    kBuiltinSilence,
    kPiperCli,
  };

  bool loaded_ = false;
  BackendKind backend_ = BackendKind::kBuiltinSilence;
  std::string voice_pack_path_;
  std::string language_;
};

}  // namespace pa

#endif  // PA_TTS_ENGINE_H_
