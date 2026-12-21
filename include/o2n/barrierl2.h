/*
 * Which game barriers flush the GPU's L2 cache and wait for it under
 * gpu_barrier_l2 = compute or waits (nvn_dk.c's barrier(), o2n/config.h).
 *
 * Zelda's water shows hot red and green lines on the borders of its light
 * grid. They went away only with gpu_barrier_l2 on and gpu_l2_wait lists (or
 * barriers) together: every game barrier that invalidates texture or shader
 * caches then waits for the GPU and flushes the L2, about 85 a frame on the
 * presenting queue alone, which cost 20 to 30 ms of GPU time a frame. Either
 * switch alone left the lines. These modes keep that flush and wait only
 * where a queue hands over work it just did:
 *
 * compute: at the first such barrier after a game dispatch on the same queue
 * (only after the dispatches of the compute shaders the line names, when it
 * names any: Zelda's light lists are built by c109d8aafce9a7f3 on its compute
 * queue);
 * waits: at the first such barrier after a wait for an event or a sync (work
 * of another queue) on the same queue.
 *
 * A barrier that asks for the L2 flush itself (bit 0x100) counts as such a
 * barrier too. A queue is due from the dispatch or wait on until its next such
 * barrier, so a flush covers every dispatch or wait before it. Portable:
 * tested on the host (tests/barrier_l2.c).
 */
#ifndef O2N_BARRIERL2_H
#define O2N_BARRIERL2_H

#include <stdbool.h>
#include <stdint.h>

#include "o2n/config.h"

#define O2N_BL2_QUEUES 8u

typedef struct {
    uint32_t mode;  /* O2N_BARRIER_L2_*: only COMPUTE and WAITS do anything here */
    uint32_t nkeys; /* compute: the shaders that make a queue due; 0: every one */
    uint64_t keys[O2N_BARRIER_L2_KEYS_MAX];
    uint32_t due;                   /* bit q: queue q is due */
    uint64_t key[O2N_BL2_QUEUES];   /* the dispatch that made it due last (0: a wait) */
    uint64_t flushes[O2N_BL2_QUEUES]; /* barriers that flushed and waited, by queue */
} O2nBarrierL2;

static inline void o2n_bl2_init(O2nBarrierL2 *b, uint32_t mode, const uint64_t *keys, uint32_t n)
{
    *b = (O2nBarrierL2){0};
    b->mode = mode == O2N_BARRIER_L2_COMPUTE || mode == O2N_BARRIER_L2_WAITS ? mode : 0;
    for (uint32_t i = 0; b->mode == O2N_BARRIER_L2_COMPUTE && keys && i < n &&
                         i < O2N_BARRIER_L2_KEYS_MAX;
         i++) {
        b->keys[b->nkeys++] = keys[i];
    }
}

/* A game dispatch of compute shader key on queue q. */
static inline void o2n_bl2_dispatch(O2nBarrierL2 *b, uint32_t q, uint64_t key)
{
    if (b->mode != O2N_BARRIER_L2_COMPUTE || q >= O2N_BL2_QUEUES) {
        return;
    }
    bool listed = !b->nkeys;
    for (uint32_t i = 0; !listed && i < b->nkeys; i++) {
        listed = b->keys[i] == key;
    }
    if (listed) {
        b->due |= 1u << q;
        b->key[q] = key;
    }
}

/* A wait on queue q for an event or a sync. */
static inline void o2n_bl2_wait(O2nBarrierL2 *b, uint32_t q)
{
    if (b->mode != O2N_BARRIER_L2_WAITS || q >= O2N_BL2_QUEUES) {
        return;
    }
    b->due |= 1u << q;
    b->key[q] = 0;
}

/* A game barrier on queue q that invalidates texture or shader caches or
   asks for the L2 flush (flushes: as barrier_l2 = on would flush it): true
   when it is to wait for the GPU and flush the L2; the queue is no longer
   due then. */
static inline bool o2n_bl2_barrier(O2nBarrierL2 *b, uint32_t q, bool flushes)
{
    if (!flushes || q >= O2N_BL2_QUEUES || !(b->due & (1u << q))) {
        return false;
    }
    b->due &= ~(1u << q);
    b->flushes[q]++;
    return true;
}

#endif
