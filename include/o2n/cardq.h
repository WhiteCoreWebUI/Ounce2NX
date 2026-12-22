/*
 * The SD card's reads against the pack store's writes to it (memory_pack_card,
 * o2n/packcard.h).
 *
 * The card serves one command at a time. A read that comes while the store
 * writes waits for the write in flight: EVT216's console log has single reads of
 * 0.5 to 1 s while the store was written in runs of 2 MiB during a scene's load,
 * and shader loads of 371 and 484 ms that were all reading. So a run is written
 * in pieces (memory_pack_card_piece_kib), and before each piece the writer
 * waits (o2n_cardq_pause): a read then waits behind one piece at most, not
 * behind the whole run.
 *
 * Runs 224, 232 and 233 (Zelda, EVT221 builds) still had about half of the
 * gameplay frames of 250 ms or more that card reads filled with a read that
 * began behind a store piece (median 350-410 ms behind it; docked frame 2897:
 * a read 203 ms behind one 512 KiB piece that took 442 ms). Three reasons:
 * the first piece of a run never looked at the readers, and in play a run is
 * one piece (512 KiB); the wait ended as soon as no read was in flight, which
 * in a burst of reads (a thread that touches packed chunk after chunk) is the
 * gap of a fraction of a millisecond before the next one; and a piece of
 * 512 KiB took up to 0.4 s on a busy card. Now every piece, the first too,
 * waits while a read is in flight (urgent ones too, briefly: reads take some
 * 4 ms), and, unless urgent, until no read began or ended for
 * O2N_CARDQ_QUIET_NS; the pieces are 128 KiB. The log's writes and fsyncs
 * and the shader lists' writes wait the same way (src/runtime/logfile.c,
 * nvn_dk.c o2n_nvn_lists_write), unless they must reach the card now (a stop).
 * The store's pages are given up only after the whole write ended well
 * (src/runtime/pack.c o2n_pack_card_write): a wait changes when a piece goes,
 * never what counts as written.
 *
 * The reads counted: the store's own (packed chunks back from the card, on the
 * thread that needs them, the exception entry's included), the shader pack's
 * (the graphics service thread and the shader prefetch) and the RomFS image's
 * (the game's file reads). Each read notes whether a store write was in flight
 * when it began, so the frame pacing lines tell how long reads waited behind
 * writes and how long reads took in all. It also notes whether a write of the
 * runtime's own files (the log, the shader lists) was in flight, or a store
 * piece or such a write had ended in the second before: the SD status line
 * ("SD card:", src/runtime/boot.c) gives the longest read of each class, so a
 * run shows whether the card's slow reads follow its writes.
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
#define O2N_CARDQ_PIECE_KIB 128u
#define O2N_CARDQ_PIECE_MIN_KIB 64u
#define O2N_CARDQ_PIECE_MAX_KIB 2048u
/* Before a piece (or a log write, an fsync, a list write) the writer looks at
   the readers every STEP. While a read is in flight it waits, up to HOLD for
   one piece (URGENT_HOLD when a thread waits for memory the write makes room
   for): only a read that stands still that long lets a write go behind it.
   With none in flight it also waits until no read began or ended for QUIET,
   so a burst of reads goes first, up to PAUSE for one piece and RUN_PAUSE
   for all of a run's (none when urgent). */
#define O2N_CARDQ_STEP_NS 1000000ull
#define O2N_CARDQ_QUIET_NS 2000000ull
#define O2N_CARDQ_HOLD_NS 100000000ull
#define O2N_CARDQ_URGENT_HOLD_NS 20000000ull
#define O2N_CARDQ_PAUSE_NS 25000000ull
#define O2N_CARDQ_RUN_PAUSE_NS 150000000ull

/* Where a read stood against the runtime's SD writes when it began (the bits
   o2n_cardq_begin gives): a store piece in flight, a write of the runtime's own
   files in flight (the log, the shader lists: o2n_cardq_file_begin), a store
   piece or a file write that ended less than O2N_CARDQ_AFTER_TICKS before. */
#define O2N_CARDQ_IN_STORE 1u
#define O2N_CARDQ_IN_FILE 2u
#define O2N_CARDQ_AFTER_STORE 4u
#define O2N_CARDQ_AFTER_FILE 8u
/* The system counter's rate on the console (armGetSystemTick), and the
   "after" window: 1 s. */
#define O2N_CARDQ_TICK_HZ 19200000ull
#define O2N_CARDQ_AFTER_TICKS O2N_CARDQ_TICK_HZ
/* The classes the reads are counted in, the first that applies. */
enum {
    O2N_CARDQ_NEAR_STORE,       /* a store piece in flight */
    O2N_CARDQ_NEAR_FILE,        /* a log or list write (or fsync) in flight */
    O2N_CARDQ_NEAR_AFTER_STORE, /* within 1 s after a store piece */
    O2N_CARDQ_NEAR_AFTER_FILE,  /* within 1 s after a file write */
    O2N_CARDQ_NEAR_CLEAR,       /* none of those */
    O2N_CARDQ_NEARS
};

typedef struct {
    uint32_t readers; /* reads in flight, every kind */
    uint32_t writing; /* 1 while a piece of a store write is in flight */
    uint32_t file_writing; /* 1 while a write or fsync of the log or a list is in flight */
    uint64_t reads[O2N_CARDQ_KINDS], read_ticks[O2N_CARDQ_KINDS];
    /* Reads that began while a store write was in flight, and their ticks. */
    uint64_t behind[O2N_CARDQ_KINDS], behind_ticks[O2N_CARDQ_KINDS];
    /* The longest read that began behind a write since the frame pacing last
       took it (ticks). */
    uint64_t behind_max;
    /* Store writes: pieces written, their ticks, pauses for readers and their
       ticks, pauses that ended at a limit with reads still in flight. */
    uint64_t pieces, piece_ticks, pauses, pause_ticks, pause_cut;
    /* When the last store piece and the last file write ended (ticks, 0: none
       yet). */
    uint64_t store_end, file_end;
    /* Reads of every kind by class (O2N_CARDQ_NEAR_*): count, ticks, and the
       longest since the SD status line last took it. */
    uint64_t near_reads[O2N_CARDQ_NEARS], near_ticks[O2N_CARDQ_NEARS];
    uint64_t near_max[O2N_CARDQ_NEARS];
    /* For the supervisor's watch from the graphics service thread (boot.c
       o2n_sup_watch_tick; run 231: the log file stopped while the process
       went on, so the card's state goes on the screen): when the store piece
       and the file write in flight began (ticks; read with writing and
       file_writing), and the reads that ended so far (none ending for long
       with readers in flight: the card's reads stand still). */
    uint64_t write_t0, file_t0, reads_ended;
    /* When a read last began or ended (ticks, 0: none yet): the writers'
       quiet gap (o2n_cardq_pause). */
    uint64_t read_last;
} O2nCardQ;

/* The run's counters (src/runtime/packcard_io.c). */
extern O2nCardQ g_o2n_cardq;

static inline void o2n_cardq_max(uint64_t *m, uint64_t v)
{
    uint64_t was = __atomic_load_n(m, __ATOMIC_RELAXED);
    while (v > was &&
           !__atomic_compare_exchange_n(m, &was, v, true, __ATOMIC_RELAXED, __ATOMIC_RELAXED)) {
    }
}

/* A read began or ended at tick now (read_last only moves forward). */
static inline void o2n_cardq_last(O2nCardQ *q, uint64_t now)
{
    o2n_cardq_max(&q->read_last, now);
}

/* A read begins at tick now: O2N_CARDQ_IN_STORE and the other bits above. */
static inline uint32_t o2n_cardq_begin(O2nCardQ *q, uint64_t now)
{
    o2n_cardq_last(q, now);
    __atomic_add_fetch(&q->readers, 1u, __ATOMIC_ACQ_REL);
    uint32_t b = __atomic_load_n(&q->writing, __ATOMIC_ACQUIRE) ? O2N_CARDQ_IN_STORE : 0u;
    b |= __atomic_load_n(&q->file_writing, __ATOMIC_ACQUIRE) ? O2N_CARDQ_IN_FILE : 0u;
    const uint64_t se = __atomic_load_n(&q->store_end, __ATOMIC_RELAXED);
    const uint64_t fe = __atomic_load_n(&q->file_end, __ATOMIC_RELAXED);
    b |= se && now >= se && now - se < O2N_CARDQ_AFTER_TICKS ? O2N_CARDQ_AFTER_STORE : 0u;
    b |= fe && now >= fe && now - fe < O2N_CARDQ_AFTER_TICKS ? O2N_CARDQ_AFTER_FILE : 0u;
    return b;
}

/* The class of a read that began with bits b. */
static inline uint32_t o2n_cardq_near(uint32_t b)
{
    return b & O2N_CARDQ_IN_STORE      ? O2N_CARDQ_NEAR_STORE
           : b & O2N_CARDQ_IN_FILE     ? O2N_CARDQ_NEAR_FILE
           : b & O2N_CARDQ_AFTER_STORE ? O2N_CARDQ_NEAR_AFTER_STORE
           : b & O2N_CARDQ_AFTER_FILE  ? O2N_CARDQ_NEAR_AFTER_FILE
                                       : O2N_CARDQ_NEAR_CLEAR;
}

/* The read of kind that began with behind (o2n_cardq_begin) ended, ticks after. */
static inline void o2n_cardq_end(O2nCardQ *q, uint32_t kind, uint32_t behind, uint64_t ticks)
{
    __atomic_add_fetch(&q->reads_ended, 1u, __ATOMIC_RELAXED);
    __atomic_sub_fetch(&q->readers, 1u, __ATOMIC_ACQ_REL);
    if (kind >= O2N_CARDQ_KINDS) {
        return;
    }
    __atomic_add_fetch(&q->reads[kind], 1u, __ATOMIC_RELAXED);
    __atomic_add_fetch(&q->read_ticks[kind], ticks, __ATOMIC_RELAXED);
    const uint32_t c = o2n_cardq_near(behind);
    __atomic_add_fetch(&q->near_reads[c], 1u, __ATOMIC_RELAXED);
    __atomic_add_fetch(&q->near_ticks[c], ticks, __ATOMIC_RELAXED);
    o2n_cardq_max(&q->near_max[c], ticks);
    if (!(behind & O2N_CARDQ_IN_STORE)) {
        return;
    }
    __atomic_add_fetch(&q->behind[kind], 1u, __ATOMIC_RELAXED);
    __atomic_add_fetch(&q->behind_ticks[kind], ticks, __ATOMIC_RELAXED);
    o2n_cardq_max(&q->behind_max, ticks);
}

/* The same, for a read that began at tick t0 and ended at tick t1: read_last
   moves to t1 before the read leaves the readers, so a writer that sees no
   reader also sees when the last one ended. */
static inline void o2n_cardq_end_at(O2nCardQ *q, uint32_t kind, uint32_t behind, uint64_t t0,
                                    uint64_t t1)
{
    o2n_cardq_last(q, t1);
    o2n_cardq_end(q, kind, behind, t1 - t0);
}

/* A write of the runtime's own files (the log, a list) or its fsync: begins at
   tick now, and ends at tick now. One writer at a time (the supervisor's, or a
   stop's). */
static inline void o2n_cardq_file_begin(O2nCardQ *q, uint64_t now)
{
    __atomic_store_n(&q->file_t0, now, __ATOMIC_RELAXED);
    __atomic_store_n(&q->file_writing, 1u, __ATOMIC_RELEASE);
}

static inline void o2n_cardq_file_end(O2nCardQ *q, uint64_t now)
{
    __atomic_store_n(&q->file_end, now, __ATOMIC_RELAXED);
    __atomic_store_n(&q->file_writing, 0u, __ATOMIC_RELEASE);
}

/* The next piece of a write with left bytes to go: piece bytes (0: all of it). */
static inline uint32_t o2n_cardq_piece(uint32_t left, uint32_t piece)
{
    return piece && piece < left ? piece : left;
}

/* Before a write (a store piece, a log write or fsync, a list write), with
   readers reads in flight and idle_ns since a read last began or ended, after
   paused_ns of this wait and run_ns of all of the run's waits before it: how
   long to sleep before looking again, 0 to write now. urgent: a thread waits
   for memory, which the write makes room for. */
static inline uint64_t o2n_cardq_pause(uint32_t readers, uint64_t idle_ns, bool urgent,
                                       uint64_t paused_ns, uint64_t run_ns)
{
    if (readers) {
        const uint64_t hold = urgent ? O2N_CARDQ_URGENT_HOLD_NS : O2N_CARDQ_HOLD_NS;
        return paused_ns < hold ? O2N_CARDQ_STEP_NS : 0;
    }
    if (urgent || idle_ns >= O2N_CARDQ_QUIET_NS || paused_ns >= O2N_CARDQ_PAUSE_NS ||
        run_ns >= O2N_CARDQ_RUN_PAUSE_NS) {
        return 0;
    }
    const uint64_t left = O2N_CARDQ_QUIET_NS - idle_ns;
    return left < O2N_CARDQ_STEP_NS ? left : O2N_CARDQ_STEP_NS;
}

/* idle_ns for o2n_cardq_pause: the ns (to_ns of ticks) from read_last to tick
   now; all the time in the world if no read came yet. */
static inline uint64_t o2n_cardq_idle_ns(const O2nCardQ *q, uint64_t now,
                                         uint64_t (*to_ns)(uint64_t ticks))
{
    const uint64_t last = __atomic_load_n(&q->read_last, __ATOMIC_ACQUIRE);
    return !last ? ~0ull : now > last ? to_ns(now - last) : 0;
}

#endif
