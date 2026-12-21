/*
 * Where the pack store's pages lie in its file on the SD card
 * (memory_pack_card_layout = log, o2n/packcard.h).
 *
 * Up to EVT219 a store page had its copy at its own offset of the file
 * (scatter): a write went wherever the pages that were ready lay, and the
 * runs were as long as those pages were next to each other. EVT219 wrote
 * 721 MiB in 1202 writes; its 5 s status lines show what that cost: writes of
 * 2 MiB went at 23 to 32 MiB/s, writes of 64 to 110 KiB (one or two pages at
 * scattered offsets, late in the run) at 3.6 to 9 MiB/s, some 17 ms a write.
 * A card serves one command at a time, so the game's reads waited behind
 * those writes.
 *
 * Here the file is a log of 64 KiB slots. A write takes the slots at the
 * write head, one after the other, whatever store pages it writes, so the
 * card sees one address after the other. The head goes on through the file
 * and wraps. Slots free one by one as their pages lose their copy; the file
 * is cut into segments of O2N_CARDLOG_SEG slots (2 MiB), and when the head
 * leaves a segment it goes to the next one with nothing in it, or, with no
 * such segment, to the one with the most free slots, and takes its free
 * slots in order. Nothing is ever moved (no compaction): the store's copies
 * never filled half of the file in EVT219 (531 MiB of 1024 at the most), and
 * a slot is freed as soon as nothing reads it.
 *
 * What the file holds means nothing once the game has stopped (packcard.h),
 * so nothing of this table is ever written. A page's copy is read from the
 * slot its last write that succeeded gave it: a slot is taken before the
 * write starts and only freed under the pack lock when its page no longer
 * needs it, so no write ever goes to a slot another page's copy is in.
 *
 * No libc, no FP registers (pack.c). Host test: tests/test_cardlog.py.
 */
#ifndef O2N_CARDLOG_H
#define O2N_CARDLOG_H

#include <stdbool.h>
#include <stdint.h>

#define O2N_CARDLOG_SEG 32u /* slots a segment: 2 MiB */
#define O2N_CARDLOG_NONE 0xffffffffu

typedef struct {
    uint32_t nslots;   /* the file's 64 KiB pages */
    uint32_t nsegs;    /* (nslots + SEG - 1) / SEG */
    uint64_t *bits;    /* taken slots: (nslots + 63) / 64 words */
    uint8_t *seg_used; /* taken slots of each segment */
    uint32_t head;     /* where the next write goes; nslots: look for a segment */
    uint32_t taken;    /* slots taken */
    /* For the log: runs handed out and those that began where the one before
       ended; slots handed out in segments that were empty when the head came
       to them, and in segments that were not (their holes); times the head
       went past the file's end. */
    uint64_t runs, seq, fresh, holes, wraps;
    bool in_holes; /* the head's segment was not empty when it came there */
} O2nCardLog;

static inline bool o2n_cardlog_is_taken(const O2nCardLog *l, uint32_t i)
{
    return (l->bits[i / 64] >> (i % 64)) & 1u;
}

static inline void o2n_cardlog_init(O2nCardLog *l, uint32_t nslots, uint64_t *bits,
                                    uint8_t *seg_used)
{
    l->nslots = nslots;
    l->nsegs = (nslots + O2N_CARDLOG_SEG - 1) / O2N_CARDLOG_SEG;
    l->bits = bits;
    l->seg_used = seg_used;
    for (uint32_t i = 0; i < (nslots + 63) / 64; i++) {
        bits[i] = 0;
    }
    for (uint32_t i = 0; i < l->nsegs; i++) {
        seg_used[i] = 0;
    }
    l->head = 0;
    l->taken = 0;
    l->runs = l->seq = l->fresh = l->holes = l->wraps = 0;
    l->in_holes = false;
}

static inline uint32_t o2n_cardlog_seg_size(const O2nCardLog *l, uint32_t g)
{
    const uint32_t from = g * O2N_CARDLOG_SEG;
    return l->nslots - from < O2N_CARDLOG_SEG ? l->nslots - from : O2N_CARDLOG_SEG;
}

/* The segment the head goes to next, after segment g: the first empty one
   (wrapping), else the one with the most free slots; O2N_CARDLOG_NONE when
   the file is full. */
static inline uint32_t o2n_cardlog_next_seg(const O2nCardLog *l, uint32_t g)
{
    uint32_t best = O2N_CARDLOG_NONE, best_free = 0;
    for (uint32_t i = 1; i <= l->nsegs; i++) {
        const uint32_t s = (g + i) % l->nsegs;
        const uint32_t size = o2n_cardlog_seg_size(l, s);
        const uint32_t free = size - l->seg_used[s];
        if (!l->seg_used[s]) {
            return s;
        }
        if (free > best_free) {
            best = s;
            best_free = free;
        }
    }
    return best;
}

/* Up to want slots, one after the other, from the head on: how many (0: the
   file is full), from *first on. Call again for the rest. */
static inline uint32_t o2n_cardlog_take(O2nCardLog *l, uint32_t want, uint32_t *first)
{
    if (!want || l->taken >= l->nslots) {
        return 0;
    }
    const uint32_t was = l->head;
    uint32_t h = l->head;
    /* The rest of the head's segment, its free slots in order. */
    if (h < l->nslots) {
        const uint32_t end = (h / O2N_CARDLOG_SEG) * O2N_CARDLOG_SEG +
                             o2n_cardlog_seg_size(l, h / O2N_CARDLOG_SEG);
        while (h < end && o2n_cardlog_is_taken(l, h)) {
            h++;
        }
        if (h >= end) {
            h = l->nslots;
        }
    }
    if (h >= l->nslots) {
        const uint32_t g0 = was < l->nslots ? was / O2N_CARDLOG_SEG : l->nsegs - 1;
        const uint32_t g = o2n_cardlog_next_seg(l, g0);
        if (g == O2N_CARDLOG_NONE) {
            return 0;
        }
        l->wraps += g <= g0;
        l->in_holes = l->seg_used[g] != 0;
        h = g * O2N_CARDLOG_SEG;
        while (o2n_cardlog_is_taken(l, h)) {
            h++;
        }
    }
    const uint32_t g = h / O2N_CARDLOG_SEG;
    const uint32_t end = g * O2N_CARDLOG_SEG + o2n_cardlog_seg_size(l, g);
    uint32_t n = 0;
    while (n < want && h + n < end && !o2n_cardlog_is_taken(l, h + n)) {
        l->bits[(h + n) / 64] |= 1ull << ((h + n) % 64);
        n++;
    }
    l->seg_used[g] = (uint8_t)(l->seg_used[g] + n);
    l->taken += n;
    l->runs++;
    l->seq += h == was;
    if (l->in_holes) {
        l->holes += n;
    } else {
        l->fresh += n;
    }
    *first = h;
    l->head = h + n;
    return n;
}

/* The n slots from first on hold nothing any more. */
static inline void o2n_cardlog_free(O2nCardLog *l, uint32_t first, uint32_t n)
{
    for (uint32_t i = first; i < first + n && i < l->nslots; i++) {
        if (o2n_cardlog_is_taken(l, i)) {
            l->bits[i / 64] &= ~(1ull << (i % 64));
            l->seg_used[i / O2N_CARDLOG_SEG]--;
            l->taken--;
        }
    }
}

/* Segments with nothing in them. */
static inline uint32_t o2n_cardlog_empty_segs(const O2nCardLog *l)
{
    uint32_t n = 0;
    for (uint32_t g = 0; g < l->nsegs; g++) {
        n += !l->seg_used[g];
    }
    return n;
}

#endif
