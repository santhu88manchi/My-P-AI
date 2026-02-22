#ifndef PA_AUDIO_RING_BUFFER_H_
#define PA_AUDIO_RING_BUFFER_H_

#include <cstddef>
#include <cstdint>
#include <mutex>
#include <vector>

namespace pa {

class AudioRingBuffer {
 public:
  AudioRingBuffer(size_t capacity_frames, int channels);

  void Push(const int16_t* pcm, size_t frame_count);
  size_t Pop(int16_t* out_pcm, size_t max_frames);
  size_t CopyLatest(int16_t* out_pcm, size_t max_frames) const;

  size_t SizeFrames() const;
  size_t CapacityFrames() const;
  int Channels() const;

  void Clear();

 private:
  const size_t capacity_frames_;
  const int channels_;

  std::vector<int16_t> data_;
  size_t read_frame_ = 0;
  size_t write_frame_ = 0;
  size_t size_frames_ = 0;

  mutable std::mutex mu_;
};

}  // namespace pa

#endif  // PA_AUDIO_RING_BUFFER_H_
