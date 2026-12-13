#pragma once
/*
 * Room in the pack store (src/runtime/pack.c): 64 KiB pages of 512-byte
 * units, a blob a run of units. The store is one address range, so a run may
 * go over the end of a page into the next one (EVT163). Up to EVT162 it could
 * not: a blob over 32 KiB left the rest of its page to small ones only. In
 * EVT161's load 120 MiB more packed took 106 MiB more store (stages 29 to
 * 35), and at the end of that run 717 MiB packed to 40% sat in 354 MiB.
 *
 * Some empty pages stay mapped (keep). With 0 MiB free the store found no
 * page for the next blob, and packing, which is what makes memory free then,
 * stopped for good: EVT162 ran out of memory that way at the temple's door.
 *
 * No libc and no FP registers: freeing runs in the exception entry too. The
 * caller holds the pack lock. Host test: tests/test_packstore.py.
 */
#include <stdbool.h>
#include <stdint.h>

#define O2N_PSTORE_PAGE 0x10000u
#define O2N_PSTORE_UNIT 512u
#define O2N_PSTORE_UPP 128u /* units a page */

typedef unsigned __int128 O2nUnits;

typedef struct {
    uint64_t npages;
    uint64_t (*bits)[2]; /* a page's taken units */
    uint8_t *used;       /* how many they are */
    uint8_t *mapped;
    uint64_t top;   /* no page from here on was ever mapped */
    uint64_t pages; /* mapped ones */
    uint64_t units; /* taken ones */
    uint32_t spare; /* mapped pages with nothing in them */
    uint32_t keep;  /* that many of them stay mapped */
    /* A page of the store: 0 when done. */
    uint32_t (*map)(uint64_t page);
    uint32_t (*unmap)(uint64_t page);
} O2nPackStore;

static inline O2nUnits o2n_pstore_taken(const O2nPackStore *s, uint64_t p)
{
    return (O2nUnits)s->bits[p][1] << 64 | s->bits[p][0];
}

/* The lowest set bit of x, O2N_PSTORE_UPP for none. */
static inline uint32_t o2n_pstore_low(O2nUnits x)
{
    uint64_t lo = (uint64_t)x, hi = (uint64_t)(x >> 64);
    return lo ? (uint32_t)__builtin_ctzll(lo) : hi ? 64u + (uint32_t)__builtin_ctzll(hi)
                                                   : O2N_PSTORE_UPP;
}

/* The first run of k (1 to 128) free units of a page, O2N_PSTORE_UPP for none. */
static inline uint32_t o2n_pstore_run(O2nUnits taken, uint32_t k)
{
    /* Bit i of x: units i to i + have - 1 are free. */
    O2nUnits x = ~taken;
    uint32_t have = 1;
    while (x && have < k) {
        uint32_t step = k - have < have ? k - have : have;
        x &= x >> step;
        have += step;
    }
    return o2n_pstore_low(x);
}

/* Free units at a page's start and at its end. */
static inline uint32_t o2n_pstore_head(O2nUnits taken)
{
    return o2n_pstore_low(taken);
}

static inline uint32_t o2n_pstore_tail(O2nUnits taken)
{
    uint64_t lo = (uint64_t)taken, hi = (uint64_t)(taken >> 64);
    return hi ? (uint32_t)__builtin_clzll(hi) : lo ? 64u + (uint32_t)__builtin_clzll(lo)
                                                   : O2N_PSTORE_UPP;
}

static inline bool o2n_pstore_map_page(O2nPackStore *s, uint64_t p)
{
    if (p >= s->npages || s->map(p)) {
        return false;
    }
    s->mapped[p] = 1;
    s->pages++;
    s->spare++;
    if (p >= s->top) {
        s->top = p + 1;
    }
    return true;
}

/* Takes or frees the k units from unit on, over one or two pages. */
static inline void o2n_pstore_mark(O2nPackStore *s, uint64_t unit, uint32_t k, bool take)
{
    while (k) {
        const uint64_t p = unit / O2N_PSTORE_UPP;
        const uint32_t at = (uint32_t)(unit % O2N_PSTORE_UPP);
        const uint32_t n = O2N_PSTORE_UPP - at < k ? O2N_PSTORE_UPP - at : k;
        const O2nUnits m = (n == O2N_PSTORE_UPP ? ~(O2nUnits)0 : ((O2nUnits)1 << n) - 1) << at;
        if (take) {
            if (!s->used[p]) {
                s->spare--;
            }
            s->bits[p][0] |= (uint64_t)m;
            s->bits[p][1] |= (uint64_t)(m >> 64);
            s->used[p] = (uint8_t)(s->used[p] + n);
            s->units += n;
        } else {
            s->bits[p][0] &= ~(uint64_t)m;
            s->bits[p][1] &= ~(uint64_t)(m >> 64);
            s->used[p] = (uint8_t)(s->used[p] - n);
            s->units -= n;
            if (!s->used[p]) {
                if (s->spare >= s->keep && !s->unmap(p)) {
                    s->mapped[p] = 0;
                    s->pages--;
                } else {
                    s->spare++;
                }
            }
        }
        unit += n;
        k -= n;
    }
}

static inline uint32_t o2n_pstore_take(O2nPackStore *s, uint64_t unit, uint32_t k)
{
    o2n_pstore_mark(s, unit, k, true);
    return (uint32_t)(unit + 1);
}

/* Room for k units (1 to 128): the first one's number + 1, or 0. In order:
   a page with data that has the room, or whose free end has it together with
   the start of the next mapped page; an empty mapped page; a page mapped now,
   behind a page with a free end if there is one. */
static inline uint32_t o2n_pstore_alloc(O2nPackStore *s, uint32_t k)
{
    const uint64_t none = ~0ull;
    uint64_t empty = none, hole = none, grow = none;
    uint32_t grow_tail = 0;
    if (!k || k > O2N_PSTORE_UPP) {
        return 0;
    }
    for (uint64_t p = 0; p < s->top; p++) {
        if (!s->mapped[p]) {
            hole = hole == none ? p : hole;
            continue;
        }
        if (!s->used[p]) {
            empty = empty == none ? p : empty;
            continue;
        }
        const uint32_t left = O2N_PSTORE_UPP - s->used[p];
        if (!left) {
            continue;
        }
        const O2nUnits taken = o2n_pstore_taken(s, p);
        if (left >= k) {
            const uint32_t at = o2n_pstore_run(taken, k);
            if (at < O2N_PSTORE_UPP) {
                return o2n_pstore_take(s, p * O2N_PSTORE_UPP + at, k);
            }
        }
        /* Fewer than k: the page has no such run. */
        const uint32_t t = o2n_pstore_tail(taken);
        if (!t || p + 1 >= s->npages) {
            continue;
        }
        if (!s->mapped[p + 1]) {
            if (grow == none) {
                grow = p;
                grow_tail = t;
            }
        } else if (o2n_pstore_head(o2n_pstore_taken(s, p + 1)) >= k - t) {
            return o2n_pstore_take(s, (p + 1) * O2N_PSTORE_UPP - t, k);
        }
    }
    if (empty != none) {
        return o2n_pstore_take(s, empty * O2N_PSTORE_UPP, k);
    }
    if (grow != none) {
        return o2n_pstore_map_page(s, grow + 1)
                   ? o2n_pstore_take(s, (grow + 1) * O2N_PSTORE_UPP - grow_tail, k)
                   : 0;
    }
    const uint64_t p = hole != none ? hole : s->top;
    return o2n_pstore_map_page(s, p) ? o2n_pstore_take(s, p * O2N_PSTORE_UPP, k) : 0;
}

/* Frees what alloc gave for k units. */
static inline void o2n_pstore_free(O2nPackStore *s, uint32_t ref, uint32_t k)
{
    o2n_pstore_mark(s, ref - 1, k, false);
}

/* Maps empty pages until keep of them are there, or no page can be had. */
static inline void o2n_pstore_fill(O2nPackStore *s)
{
    for (uint64_t p = 0; p < s->npages && s->spare < s->keep; p++) {
        if (!s->mapped[p] && !o2n_pstore_map_page(s, p)) {
            return;
        }
    }
}
