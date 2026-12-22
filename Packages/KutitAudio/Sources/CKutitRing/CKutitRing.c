#include "CKutitRing.h"

#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

struct kp_ring {
    uint32_t capacity; /* power of two, in frames */
    int32_t *samples;
    _Atomic uint64_t written;
    _Atomic uint64_t read;
    _Atomic uint32_t underruns;
    _Atomic int ended;
};

kp_ring *kp_ring_create(uint32_t min_frames) {
    uint32_t capacity = 1;
    while (capacity < min_frames) capacity <<= 1;
    kp_ring *ring = calloc(1, sizeof *ring);
    if (!ring) return NULL;
    ring->capacity = capacity;
    ring->samples = calloc((size_t)capacity * 2, sizeof(int32_t));
    if (!ring->samples) { free(ring); return NULL; }
    return ring;
}

void kp_ring_destroy(kp_ring *ring) {
    if (!ring) return;
    free(ring->samples);
    free(ring);
}

void kp_ring_reset(kp_ring *ring) {
    atomic_store(&ring->written, 0);
    atomic_store(&ring->read, 0);
    atomic_store(&ring->underruns, 0);
    atomic_store(&ring->ended, 0);
}

uint32_t kp_ring_readable(const kp_ring *ring) {
    return (uint32_t)(atomic_load_explicit(&ring->written, memory_order_acquire)
                      - atomic_load_explicit(&ring->read, memory_order_acquire));
}

uint32_t kp_ring_writable(const kp_ring *ring) {
    return ring->capacity - kp_ring_readable(ring);
}

/* Copies `count` frames between the ring (starting at `index`) and a flat buffer. */
static void kp_copy(const kp_ring *ring, uint64_t index, int32_t *flat, uint32_t count, int into_ring) {
    uint32_t start = (uint32_t)(index & (ring->capacity - 1));
    uint32_t first = ring->capacity - start < count ? ring->capacity - start : count;
    int32_t *head = ring->samples + (size_t)start * 2;
    size_t head_bytes = (size_t)first * 2 * sizeof(int32_t);
    size_t tail_bytes = (size_t)(count - first) * 2 * sizeof(int32_t);
    if (into_ring) {
        memcpy(head, flat, head_bytes);
        memcpy(ring->samples, flat + (size_t)first * 2, tail_bytes);
    } else {
        memcpy(flat, head, head_bytes);
        memcpy(flat + (size_t)first * 2, ring->samples, tail_bytes);
    }
}

uint32_t kp_ring_write(kp_ring *ring, const int32_t *frames, uint32_t count) {
    uint32_t space = kp_ring_writable(ring);
    if (count > space) count = space;
    uint64_t written = atomic_load_explicit(&ring->written, memory_order_relaxed);
    kp_copy(ring, written, (int32_t *)frames, count, 1);
    atomic_store_explicit(&ring->written, written + count, memory_order_release);
    return count;
}

uint32_t kp_ring_read(kp_ring *ring, int32_t *out, uint32_t count) {
    /* Load `ended` before the fill level so a final write is never counted as an underrun. */
    int ended = atomic_load_explicit(&ring->ended, memory_order_acquire);
    uint32_t available = kp_ring_readable(ring);
    uint32_t n = count < available ? count : available;
    uint64_t read = atomic_load_explicit(&ring->read, memory_order_relaxed);
    kp_copy(ring, read, out, n, 0);
    atomic_store_explicit(&ring->read, read + n, memory_order_release);
    if (n < count) {
        memset(out + (size_t)n * 2, 0, (size_t)(count - n) * 2 * sizeof(int32_t));
        if (!ended) atomic_fetch_add_explicit(&ring->underruns, 1, memory_order_relaxed);
    }
    return n;
}

uint64_t kp_ring_frames_read(const kp_ring *ring) {
    return atomic_load_explicit(&ring->read, memory_order_acquire);
}

uint32_t kp_ring_underruns(const kp_ring *ring) {
    return atomic_load_explicit(&ring->underruns, memory_order_relaxed);
}

void kp_ring_set_ended(kp_ring *ring) {
    atomic_store_explicit(&ring->ended, 1, memory_order_release);
}

void kp_ring_clear_ended(kp_ring *ring) {
    atomic_store_explicit(&ring->ended, 0, memory_order_release);
}
