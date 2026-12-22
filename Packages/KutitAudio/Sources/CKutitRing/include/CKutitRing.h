#ifndef CKUTITRING_H
#define CKUTITRING_H

#include <stdint.h>

/* Single-producer / single-consumer ring of interleaved stereo Int32 frames.
   kp_ring_read is safe on the realtime thread: no locks, no allocation. */
typedef struct kp_ring kp_ring;

kp_ring *kp_ring_create(uint32_t min_frames);
void kp_ring_destroy(kp_ring *ring);
/* Only while neither side is running. */
void kp_ring_reset(kp_ring *ring);
uint32_t kp_ring_writable(const kp_ring *ring);
uint32_t kp_ring_readable(const kp_ring *ring);
uint32_t kp_ring_write(kp_ring *ring, const int32_t *frames, uint32_t count);
/* Fills `out` with `count` frames, padding with silence; returns frames actually read. */
uint32_t kp_ring_read(kp_ring *ring, int32_t *out, uint32_t count);
uint64_t kp_ring_frames_read(const kp_ring *ring);
/* Reads that came up short while the producer had not marked the end of the stream. */
uint32_t kp_ring_underruns(const kp_ring *ring);
void kp_ring_set_ended(kp_ring *ring);
/* The producer has more to write after all. */
void kp_ring_clear_ended(kp_ring *ring);

#endif
