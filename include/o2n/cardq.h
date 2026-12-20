/*
 * The SD card's reads against the pack store's writes to it (memory_pack_card,
 * o2n/packcard.h).
 *
 * The card serves one command at a time. A read that comes while the store
 * writes waits for the write in flight: EVT216's console log has single reads of
 * 0.5 to 1 s while the store was written in runs of 2 MiB during a scene's load,
 * and shader loads of 371 and 484 ms that were all reading. So a run is written
 * in pieces (memory_pack_card_piece_kib), and before each piece after the first
 * the writer waits while reads are in flight, a short time at most: a read then
 * waits behind one piece, not behind the whole run.
 *
 * The reads counted: the store's own (packed chunks back from the card, on the
 * thread that needs them, the exception entry's included), the shader pack's
 * (the graphics service thread and the shader prefetch) and the RomFS image's
 * (the game's file reads). Each read notes whether a store write was in flight
 * when it began, so the frame pacing lines tell how long reads waited behind
 * writes and how long reads took in all.
 *
 * Portable (tested on the host, tests/cardq.c); the counters are in
 * src/runtime/packcard_io.c, read and written with atomics only (general
 * registers: the exception entry counts its reads too).
 */
#ifndef O2N_CARDQ_H
#define O2N_CARDQ_H

#include <stdbool.h>
#include <stdint.h>

enum { O2N_CARDQ_PACK, O2N_CARDQ_SHADER, O2N_CARDQ_ROMFS, O2N_CARDQ_KINDS };

/* memory_pack_card_piece_kib: its default, and the limits of the switch. */
#define O2N_CARDQ_PIECE_KIB 512u
#define O2N_CARDQ_PIECE_MIN_KIB 64u
#define O2N_CARDQ_PIECE_MAX_KIB 2048u
/* Between two pieces the writer looks at the readers every STEP, waits at most
   PAUSE, and at most RUN_PAUSE in all for one run. A run of 2 MiB takes some
   100 ms on a card that keeps up; the pauses add at most 3/4 of that. */
#define O2N_CARDQ_STEP_NS 1000000ull
#define O2N_CARDQ_PAUSE_NS 25000000ull
#define O2N_CARDQ_RUN_PAUSE_NS 75000000ull

typedef struct {
    uint32_t readers; /* reads in flight, every kind */
    uint32_t writing; /* 1 while a piece of a store write is in flight */
    uint64_t reads[O2N_CARDQ_KINDS], read_ticks[O2N_CARDQ_KINDS];
    /* Reads that began while a store write was in flight, and their ticks. */
    uint64_t behind[O2N_CARDQ_KINDS], behind_ticks[O2N_CARDQ_KINDS];
    /* The longest read that began behind a write since the frame pacing last
       took it (ticks). */
    uint64_t behind_max;
    /* Store writes: pieces written, their ticks, pauses for readers and their
       ticks, pauses that ended at a limit with reads still in flight. */
    uint64_t pieces, piece_ticks, pauses, pause_ticks, pause_cut;
} O2nCardQ;

/* The run's counters (src/runtime/packcard_io.c). */
extern O2nCardQ g_o2n_cardq;

/* A read begins: whether a store write is in flight. */
static inline uint32_t o2n_cardq_begin(O2nCardQ *q)
{
    __atomic_add_fetch(&q->readers, 1u, __ATOMIC_ACQ_REL);
    return __atomic_load_n(&q->writing, __ATOMIC_ACQUIRE);
}

/* The read of kind that began with behind (o2n_cardq_begin) ended, ticks after. */
static inline void o2n_cardq_end(O2nCardQ *q, uint32_t kind, uint32_t behind, uint64_t ticks)
{
    __atomic_sub_fetch(&q->readers, 1u, __ATOMIC_ACQ_REL);
    if (kind >= O2N_CARDQ_KINDS) {
        return;
    }
    __atomic_add_fetch(&q->reads[kind], 1u, __ATOMIC_RELAXED);
    __atomic_add_fetch(&q->read_ticks[kind], ticks, __ATOMIC_RELAXED);
    if (!behind) {
        return;
    }
    __atomic_add_fetch(&q->behind[kind], 1u, __ATOMIC_RELAXED);
    __atomic_add_fetch(&q->behind_ticks[kind], ticks, __ATOMIC_RELAXED);
    uint64_t m = __atomic_load_n(&q->behind_max, __ATOMIC_RELAXED);
    while (ticks > m && !__atomic_compare_exchange_n(&q->behind_max, &m, ticks, true,
                                                     __ATOMIC_RELAXED, __ATOMIC_RELAXED)) {
    }
}

/* The next piece of a write with left bytes to go: piece bytes (0: all of it). */
static inline uint32_t o2n_cardq_piece(uint32_t left, uint32_t piece)
{
    return piece && piece < left ? piece : left;
}

/* Before the next piece, with readers in flight, after paused_ns of this pause
   and run_ns of all of the run's: how long to sleep before looking again, 0 to
   write now. urgent: a thread waits for memory, which the write makes room for. */
static inline uint64_t o2n_cardq_pause(uint32_t readers, bool urgent, uint64_t paused_ns,
                                       uint64_t run_ns)
{
    if (!readers || urgent || paused_ns >= O2N_CARDQ_PAUSE_NS ||
        run_ns >= O2N_CARDQ_RUN_PAUSE_NS) {
        return 0;
    }
    return O2N_CARDQ_STEP_NS;
}

#endif
