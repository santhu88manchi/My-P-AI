#include "audio_ring_buffer.h"

#include <algorithm>
#include <cstring>

namespace pa {

AudioRingBuffer::AudioRingBuffer(size_t capacity_frames, int channels)
    : capacity_frames_(capacity_frames == 0 ? 1 : capacity_frames),
      channels_(channels <= 0 ? 1 : channels),
      data_(capacity_frames_ * static_cast<size_t>(channels_), 0) {}

void AudioRingBuffer::Push(const int16_t* pcm, size_t frame_count) {
  if (!pcm || frame_count == 0) {
    return;
  }

  std::lock_guard<std::mutex> lock(mu_);

  for (size_t frame = 0; frame < frame_count; ++frame) {
    const size_t input_idx = frame * static_cast<size_t>(channels_);
    const size_t write_idx = write_frame_ * static_cast<size_t>(channels_);

    std::memcpy(&data_[write_idx], &pcm[input_idx],
                sizeof(int16_t) * static_cast<size_t>(channels_));

    write_frame_ = (write_frame_ + 1) % capacity_frames_;
    if (size_frames_ == capacity_frames_) {
      read_frame_ = (read_frame_ + 1) % capacity_frames_;
    } else {
      ++size_frames_;
    }
  }
}

size_t AudioRingBuffer::Pop(int16_t* out_pcm, size_t max_frames) {
  if (!out_pcm || max_frames == 0) {
    return 0;
  }

  std::lock_guard<std::mutex> lock(mu_);
  const size_t frames_to_read = std::min(max_frames, size_frames_);

  for (size_t frame = 0; frame < frames_to_read; ++frame) {
    const size_t read_idx = read_frame_ * static_cast<size_t>(channels_);
    const size_t output_idx = frame * static_cast<size_t>(channels_);

    std::memcpy(&out_pcm[output_idx], &data_[read_idx],
                sizeof(int16_t) * static_cast<size_t>(channels_));

    read_frame_ = (read_frame_ + 1) % capacity_frames_;
  }

  size_frames_ -= frames_to_read;
  return frames_to_read;
}

size_t AudioRingBuffer::CopyLatest(int16_t* out_pcm, size_t max_frames) const {
  if (!out_pcm || max_frames == 0) {
    return 0;
  }

  std::lock_guard<std::mutex> lock(mu_);
  const size_t frames_to_copy = std::min(max_frames, size_frames_);
  const size_t first_frame =
      (write_frame_ + capacity_frames_ - frames_to_copy) % capacity_frames_;

  for (size_t frame = 0; frame < frames_to_copy; ++frame) {
    const size_t source_frame = (first_frame + frame) % capacity_frames_;
    const size_t source_idx = source_frame * static_cast<size_t>(channels_);
    const size_t output_idx = frame * static_cast<size_t>(channels_);

    std::memcpy(&out_pcm[output_idx], &data_[source_idx],
                sizeof(int16_t) * static_cast<size_t>(channels_));
  }

  return frames_to_copy;
}

size_t AudioRingBuffer::SizeFrames() const {
  std::lock_guard<std::mutex> lock(mu_);
  return size_frames_;
}

size_t AudioRingBuffer::CapacityFrames() const {
  return capacity_frames_;
}

int AudioRingBuffer::Channels() const {
  return channels_;
}

void AudioRingBuffer::Clear() {
  std::lock_guard<std::mutex> lock(mu_);
  read_frame_ = 0;
  write_frame_ = 0;
  size_frames_ = 0;
}

}  // namespace pa
