/*
 * memory_pack_burst = auto (src/runtime/reclaim.c pack_burst and card_tick):
 * how hard the runtime packs memory when no map has failed and the free
 * memory is not falling fast. Portable: tested on the host
 * (tests/pack_policy.c).
 *
 * Zelda's game budget keeps its free memory near 100 MiB in plain play, so
 * the fixed edge of 96 MiB (PACK_HURRY) started a burst again and again.
 * Such a burst reads above every game thread, takes chunks as cold after 1
 * to 2 s and packs until 384 MiB are free; the card's copies of the store
 * went too, up to 384 MiB. EVT210c: 204 burst stages, 24305 of 42888 packed
 * chunks came back by touch, 9138 card reads took 56.8 s on the threads that
 * needed them, and one burst tick in 200 started for a fast fall.
 *
 * auto keeps every burst for a map that found no memory and for a fast fall,
 * as on, and all of on for O2N_PACK_OOM_RECENT_S after a map failed. For
 * less than PACK_HURRY free alone, otherwise:
 * - while the packing thrashes (below), no burst, and the steady packing
 *   takes chunks as cold only after O2N_PACK_THRASH_COLD_S;
 * - otherwise a gentle burst: stages up to O2N_PACK_BAND_TO free (not
 *   384 MiB) with the steady ages and back-offs (a chunk cold after 5 s, one
 *   that came back left alone for its time), at the low priority of the
 *   background passes down to O2N_PACK_BAND_HURRY_BELOW free;
 * - and the card's copies of the store go by the in-play limits
 *   (memory_pack_card_below), not the scene-load ones: more chunks stay
 *   packed in memory, where coming back takes no card read (6 ms each in
 *   EVT210c, on the thread that touched the chunk).
 *
 * Thrash: of the chunks packed lately, many came back within
 * O2N_PACK_YOUNG_S, or card reads took much of the time. Measured over
 * windows of some seconds, each counting half as much as the one after it.
 * It ends after O2N_PACK_CALM_WINDOWS calm windows in a row.
 */
#ifndef O2N_PACKPOLICY_H
#define O2N_PACKPOLICY_H

#include <stdbool.h>
#include <stdint.h>

#define O2N_PACK_BURST_OFF 0u
#define O2N_PACK_BURST_ON 1u
#define O2N_PACK_BURST_URGENT 2u
#define O2N_PACK_BURST_AUTO 3u

#define O2N_PACK_YOUNG_S 30u           /* a chunk back within this of its packing */
#define O2N_PACK_CHURN_MIN 64u         /* chunks packed (weighted) below which churn says nothing */
#define O2N_PACK_CHURN_HIGH 40u        /* % back young: thrash */
#define O2N_PACK_CHURN_LOW 20u         /* % back young: calm */
#define O2N_PACK_CARD_HIGH 15u         /* % of the window's time in card reads: thrash */
#define O2N_PACK_CARD_LOW 5u           /* % in card reads: calm */
#define O2N_PACK_CALM_WINDOWS 2u       /* calm windows in a row that end a thrash */
#define O2N_PACK_THRASH_COLD_S 10u     /* cold age of the steady packing in a thrash */
#define O2N_PACK_OOM_RECENT_S 60u      /* a failed map this recent: all as on */
#define O2N_PACK_BAND_TO (160ull << 20) /* a gentle burst packs up to this free */
#define O2N_PACK_BAND_HURRY_BELOW (64ull << 20) /* below it a gentle burst reads in a hurry */

/* One window's counts (deltas). */
typedef struct {
    uint64_t packs;     /* chunks packed */
    uint64_t young;     /* chunks back within O2N_PACK_YOUNG_S of their packing */
    uint64_t card_ns;   /* time in card reads (they take the pack lock: one at a time) */
    uint64_t window_ns; /* the window's length */
} O2nChurnSample;

typedef struct {
    uint64_t packs, young; /* weighted: each window counts half as much as the next */
    uint32_t churn_pct;    /* young * 100 / packs, 0 below O2N_PACK_CHURN_MIN */
    uint32_t card_pct;     /* the last window's share of time in card reads */
    uint32_t calm;         /* calm windows in a row while thrashing */
    bool thrash;
    uint32_t thrashes;     /* times a thrash began */
} O2nPackPolicy;

static inline void o2n_pack_policy_window(O2nPackPolicy *p, const O2nChurnSample *s)
{
    p->packs = p->packs / 2 + s->packs;
    p->young = p->young / 2 + s->young;
    p->churn_pct = p->packs >= O2N_PACK_CHURN_MIN
                       ? (uint32_t)((p->young > p->packs ? p->packs : p->young) * 100u / p->packs)
                       : 0;
    p->card_pct = s->window_ns ? (uint32_t)((s->card_ns > s->window_ns ? s->window_ns : s->card_ns) *
                                            100u / s->window_ns)
                               : 0;
    const bool high = p->churn_pct >= O2N_PACK_CHURN_HIGH || p->card_pct >= O2N_PACK_CARD_HIGH;
    const bool low = p->churn_pct < O2N_PACK_CHURN_LOW && p->card_pct < O2N_PACK_CARD_LOW;
    if (!p->thrash) {
        if (high) {
            p->thrash = true;
            p->calm = 0;
            p->thrashes++;
        }
        return;
    }
    p->calm = low ? p->calm + 1 : 0;
    if (p->calm >= O2N_PACK_CALM_WINDOWS) {
        p->thrash = false;
        p->calm = 0;
    }
}

typedef enum {
    O2N_BURST_NO,     /* no burst */
    O2N_BURST_FULL,   /* a burst up to the usual target */
    O2N_BURST_BAND,   /* a gentle burst (auto) */
    O2N_BURST_HELD,   /* none: low free memory alone, while thrashing (auto) */
    O2N_BURST_URGENT_ONLY /* none: low free memory alone (urgent) */
} O2nBurstPlan;

/* Whether a burst runs now. mode: memory_pack_burst; oom: a map found no
   memory; fall: the free memory falls fast; low: less than PACK_HURRY free
   (with free memory under the burst edge already checked by the caller);
   oom_recent: a map failed within O2N_PACK_OOM_RECENT_S. */
static inline O2nBurstPlan o2n_pack_burst_plan(uint32_t mode, const O2nPackPolicy *p, bool oom,
                                               bool fall, bool low, bool oom_recent)
{
    if (mode == O2N_PACK_BURST_OFF || !(oom || fall || low)) {
        return O2N_BURST_NO;
    }
    if (oom || fall || mode == O2N_PACK_BURST_ON) {
        return O2N_BURST_FULL;
    }
    if (mode == O2N_PACK_BURST_URGENT) {
        return O2N_BURST_URGENT_ONLY;
    }
    /* auto, low free memory alone */
    if (oom_recent) {
        return O2N_BURST_FULL;
    }
    return p->thrash ? O2N_BURST_HELD : O2N_BURST_BAND;
}

/* A gentle burst's stages: at a low priority, or (true) in a hurry. */
static inline bool o2n_pack_band_hurry(uint64_t left)
{
    return left < O2N_PACK_BAND_HURRY_BELOW;
}

/* auto: whether the card's copies go by the scene-load limits for low free
   memory alone (true, as on) or by the in-play ones (memory_pack_card_below). */
static inline bool o2n_pack_card_fast(uint32_t mode, bool fall, bool low, bool oom_recent)
{
    if (fall) {
        return true;
    }
    if (!low) {
        return false;
    }
    return mode != O2N_PACK_BURST_AUTO || oom_recent;
}

/* The working set that is out of memory at any time, by Little's law: in a
   window of window_ns, young chunks came back within O2N_PACK_YOUNG_S of
   their packing, after packed_s whole seconds packed in all (each counted as
   half a second more: the seconds are whole). That many chunks were packed on
   average, and wanted back soon: bytes of 64 KiB chunks. During EVT219's
   fights the store's memory held almost none of them (4 to 70 MiB of store,
   500 MiB of it on the card only), so this is about how much more memory the
   game would have needed not to wait for them. */
static inline uint64_t o2n_pack_cycling_bytes(uint64_t young, uint64_t packed_s,
                                              uint64_t window_ns)
{
    if (!window_ns) {
        return 0;
    }
    const uint64_t half_s = 2 * packed_s + young; /* in half seconds */
    const uint64_t window_us = window_ns / 1000ull ? window_ns / 1000ull : 1;
    return half_s * 500000ull * 0x10000ull / window_us;
}

/* The steady packing's cold age (seconds). */
static inline uint32_t o2n_pack_calm_cold(uint32_t mode, const O2nPackPolicy *p, uint32_t usual)
{
    return mode == O2N_PACK_BURST_AUTO && p->thrash && O2N_PACK_THRASH_COLD_S > usual
               ? O2N_PACK_THRASH_COLD_S
               : usual;
}

#endif
