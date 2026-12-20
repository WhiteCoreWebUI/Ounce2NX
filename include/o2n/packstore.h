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
 * A page may have a copy on the SD card (memory_pack_card, EVT168), at the
 * same offset of a file: so a blob's place in the store is its place in the
 * file, and no table says which blob lies where. A page that is written there
 * takes no more blobs (its copy would be wrong), is freed unit by unit like
 * any other, and can be unmapped with its blobs still in it: memory for one
 * UnmapPhysicalMemory. While its memory is still there, a page that falls
 * under half full gives its copy up and takes blobs again.
 *
 * With memory_pack_card_layout = log (EVT220) a page's copy is wherever the
 * file's write head was when it was written (o2n/cardlog.h): slot[] says
 * where, and the slot is freed as soon as the page no longer needs that copy
 * (emptied, or given up to take blobs again). Blobs then go to the page the
 * blob before went to while it has room (open), so chunks packed one after
 * the other lie together, go to the card together and come back in one read.
 *
 * Chunks that came back soon after their packing last time (warm: during
 * EVT219's fights in Hyrule Field 60 to 95% of the chunks packed came back
 * within 30 s, and the store's pages went to the card and were unmapped as
 * soon as they were written) go to pages of their own (warm[]), which go to
 * the card, and are unmapped, after all others: what the game keeps coming
 * back to stays packed in memory, 40% of its size, while there is anything
 * colder to send to the card.
 *
 * A page on the card only can come back whole, the run of pages next to it in
 * the file with it (o2n_pstore_read_begin): its other blobs then need no read
 * of their own. Such a page is marked unchecked: each chunk from it is checked
 * against its hash before it goes back (as a chunk from the card is), and it
 * keeps its copy on the card until it is empty or unmapped again.
 *
 * No libc and no FP registers: freeing runs in the exception entry too. The
 * caller holds the pack lock. Host tests: tests/test_packstore.py,
 * tests/test_cardlog.py.
 */
#include <stdbool.h>
#include <stdint.h>

#include "o2n/cardlog.h"

#define O2N_PSTORE_PAGE 0x10000u
#define O2N_PSTORE_UNIT 512u
#define O2N_PSTORE_UPP 128u /* units a page */
#define O2N_PSTORE_HALF (O2N_PSTORE_UPP / 2)

/* What a page is (mapped[]). */
#define O2N_PSTORE_NONE 0u    /* nothing: not mapped, no blob */
#define O2N_PSTORE_RAM 1u     /* mapped; takes blobs */
#define O2N_PSTORE_WRITING 2u /* mapped, being written to the card */
#define O2N_PSTORE_BOTH 3u    /* mapped, the same bytes on the card */
#define O2N_PSTORE_CARD 4u    /* its blobs are on the card only */

typedef unsigned __int128 O2nUnits;

typedef struct {
    uint64_t npages;
    uint64_t (*bits)[2]; /* a page's taken units */
    uint8_t *used;       /* how many they are */
    uint8_t *mapped;     /* O2N_PSTORE_NONE to _CARD */
    uint32_t *at;        /* when a page last took a blob (now), or NULL */
    uint32_t now;        /* the caller's clock */
    uint64_t both;       /* pages of O2N_PSTORE_BOTH */
    uint64_t carded;     /* pages of O2N_PSTORE_CARD */
    uint64_t top;   /* no page from here on was ever mapped */
    uint64_t pages; /* mapped ones */
    uint64_t units; /* taken ones */
    uint32_t spare; /* mapped pages with nothing in them */
    uint32_t keep;  /* that many of them stay mapped */
    /* Units freed (a chunk back, or discarded) from a page that was in memory
       only (or being written), in memory with its copy on the card (that copy
       was never needed for them), on the card only; and pages that gave their
       copy up to take blobs again (their next write writes them again). For
       the log: how much of what went to the card was of use. */
    uint64_t freed_ram, freed_both, freed_card, reopened;
    /* memory_pack_card_layout = log: a page's slot in the file + 1, 0 for none,
       and the file's slots; NULL: a page's copy is at its own offset. */
    uint32_t *slot;
    O2nCardLog *log;
    /* Pages read back whole whose chunks are not checked yet (or NULL). */
    uint8_t *unchecked;
    /* Pages with a warm blob in them (or NULL). */
    uint8_t *warm;
    /* log: the page the last blob of each kind (cold, warm) went to + 1, and
       the last chunk that does not compress; 0 for none. */
    uint64_t open[2], open_raw;
    /* A page of the store: 0 when done. */
    uint32_t (*map)(uint64_t page);
    uint32_t (*unmap)(uint64_t page);
    /* n pages from page on, all or none of them. */
    uint32_t (*unmap_run)(uint64_t page, uint32_t n);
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
    s->mapped[p] = O2N_PSTORE_RAM;
    s->pages++;
    s->spare++;
    if (p >= s->top) {
        s->top = p + 1;
    }
    return true;
}

/* Page p's copy on the card is no longer needed (log: its slot is free). */
static inline void o2n_pstore_unslot(O2nPackStore *s, uint64_t p)
{
    if (s->slot && s->slot[p]) {
        o2n_cardlog_free(s->log, s->slot[p] - 1, 1);
        s->slot[p] = 0;
    }
}

/* Where page p's copy is in the file, in pages (o2n_pstore_unslot). */
static inline uint64_t o2n_pstore_off(const O2nPackStore *s, uint64_t p)
{
    return s->slot ? (uint64_t)s->slot[p] - 1 : p;
}

/* The last blob of page p is gone. */
static inline void o2n_pstore_emptied(O2nPackStore *s, uint64_t p)
{
    const uint8_t m = s->mapped[p];
    if (m == O2N_PSTORE_WRITING) { /* o2n_pstore_write_end comes back to it */
        return;
    }
    if (s->unchecked) {
        s->unchecked[p] = 0;
    }
    if (s->warm) {
        s->warm[p] = 0;
    }
    if (m == O2N_PSTORE_CARD || m == O2N_PSTORE_BOTH) {
        o2n_pstore_unslot(s, p);
    }
    if (m == O2N_PSTORE_CARD) {
        s->mapped[p] = O2N_PSTORE_NONE;
        s->carded--;
        return;
    }
    s->both -= m == O2N_PSTORE_BOTH;
    if (s->spare >= s->keep && !s->unmap(p)) {
        s->mapped[p] = O2N_PSTORE_NONE;
        s->pages--;
    } else {
        s->mapped[p] = O2N_PSTORE_RAM;
        s->spare++;
    }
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
            if (s->at) {
                s->at[p] = s->now;
            }
        } else {
            const uint8_t st = s->mapped[p];
            s->freed_both += st == O2N_PSTORE_BOTH ? n : 0u;
            s->freed_card += st == O2N_PSTORE_CARD ? n : 0u;
            s->freed_ram += st != O2N_PSTORE_BOTH && st != O2N_PSTORE_CARD ? n : 0u;
            s->bits[p][0] &= ~(uint64_t)m;
            s->bits[p][1] &= ~(uint64_t)(m >> 64);
            s->used[p] = (uint8_t)(s->used[p] - n);
            s->units -= n;
            if (!s->used[p]) {
                o2n_pstore_emptied(s, p);
            } else if (s->mapped[p] == O2N_PSTORE_BOTH && s->used[p] < O2N_PSTORE_HALF &&
                       s->used[p] + n >= O2N_PSTORE_HALF && !(s->unchecked && s->unchecked[p])) {
                /* (An unchecked page keeps its copy: that is what a chunk of it
                   is read from if its bytes here do not check out.) */
                o2n_pstore_unslot(s, p);
                s->mapped[p] = O2N_PSTORE_RAM;
                s->both--;
                s->reopened++;
                if (s->at) {
                    s->at[p] = s->now; /* not written again at once */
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
   behind a page with a free end if there is one. Pages with a copy on the
   card take none. */
static inline uint32_t o2n_pstore_alloc_first(O2nPackStore *s, uint32_t k)
{
    const uint64_t none = ~0ull;
    uint64_t empty = none, hole = none, grow = none;
    uint32_t grow_tail = 0;
    if (!k || k > O2N_PSTORE_UPP) {
        return 0;
    }
    for (uint64_t p = 0; p < s->top; p++) {
        if (s->mapped[p] != O2N_PSTORE_RAM) {
            hole = hole == none && !s->mapped[p] ? p : hole;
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
        } else if (s->mapped[p + 1] == O2N_PSTORE_RAM &&
                   o2n_pstore_head(o2n_pstore_taken(s, p + 1)) >= k - t) {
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

/* Page q takes blobs from its start: it is mapped and empty, or can be mapped. */
static inline bool o2n_pstore_fresh(O2nPackStore *s, uint64_t q)
{
    return q < s->npages && ((s->mapped[q] == O2N_PSTORE_RAM && !s->used[q]) ||
                             (!s->mapped[q] && o2n_pstore_map_page(s, q)));
}

/* log: k units behind the last blob of the open page, also over its end into
   the next page; else in a hole of the open page; else from the start of the
   next page if that is empty. 0: none of those. */
static inline uint32_t o2n_pstore_alloc_open(O2nPackStore *s, uint32_t k, uint32_t warm)
{
    const uint64_t p = s->open[warm] - 1;
    if (p >= s->npages || s->mapped[p] != O2N_PSTORE_RAM) {
        return 0;
    }
    if (s->used[p] < O2N_PSTORE_UPP) {
        const O2nUnits taken = o2n_pstore_taken(s, p);
        const uint32_t t = o2n_pstore_tail(taken);
        if (t >= k) {
            return o2n_pstore_take(s, (p + 1) * O2N_PSTORE_UPP - t, k);
        }
        if (t && p + 1 < s->npages &&
            ((s->mapped[p + 1] == O2N_PSTORE_RAM &&
              o2n_pstore_head(o2n_pstore_taken(s, p + 1)) >= k - t) ||
             (!s->mapped[p + 1] && o2n_pstore_map_page(s, p + 1)))) {
            return o2n_pstore_take(s, (p + 1) * O2N_PSTORE_UPP - t, k);
        }
        const uint32_t at = O2N_PSTORE_UPP - s->used[p] >= k ? o2n_pstore_run(taken, k)
                                                              : O2N_PSTORE_UPP;
        if (at < O2N_PSTORE_UPP) {
            return o2n_pstore_take(s, p * O2N_PSTORE_UPP + at, k);
        }
    }
    return o2n_pstore_fresh(s, p + 1) ? o2n_pstore_take(s, (p + 1) * O2N_PSTORE_UPP, k) : 0;
}

/* warm (1): a warm blob, which goes with the others (log), and marks the
   pages it lies in. */
static inline uint32_t o2n_pstore_alloc_in(O2nPackStore *s, uint32_t k, uint32_t warm)
{
    if (!k || k > O2N_PSTORE_UPP) {
        return 0;
    }
    warm = warm && s->warm;
    uint32_t ref = s->log && s->open[warm] ? o2n_pstore_alloc_open(s, k, warm) : 0;
    ref = ref ? ref : o2n_pstore_alloc_first(s, k);
    if (ref && s->log) {
        s->open[warm] = (ref - 1 + k - 1) / O2N_PSTORE_UPP + 1;
    }
    if (ref && warm) {
        s->warm[(ref - 1) / O2N_PSTORE_UPP] = 1;
        s->warm[(ref - 1 + k - 1) / O2N_PSTORE_UPP] = 1;
    }
    return ref;
}

static inline uint32_t o2n_pstore_alloc(O2nPackStore *s, uint32_t k)
{
    return o2n_pstore_alloc_in(s, k, 0);
}

/* A whole page below limit, for a chunk that does not compress (EVT170): log,
   the page after the last such one if it is empty; an empty mapped one, else
   one mapped now. Its number * 128 + 1, or 0. */
static inline uint32_t o2n_pstore_alloc_page(O2nPackStore *s, uint64_t limit)
{
    const uint64_t none = ~0ull;
    uint64_t hole = none;
    if (s->log && s->open_raw && s->open_raw < limit && o2n_pstore_fresh(s, s->open_raw)) {
        s->open_raw++;
        return o2n_pstore_take(s, (s->open_raw - 1) * O2N_PSTORE_UPP, O2N_PSTORE_UPP);
    }
    for (uint64_t p = 0; p < s->top && p < limit; p++) {
        if (s->mapped[p] == O2N_PSTORE_RAM && !s->used[p]) {
            s->open_raw = p + 1;
            return o2n_pstore_take(s, p * O2N_PSTORE_UPP, O2N_PSTORE_UPP);
        }
        hole = hole == none && !s->mapped[p] ? p : hole;
    }
    const uint64_t p = hole != none ? hole : s->top;
    if (p < limit && o2n_pstore_map_page(s, p)) {
        s->open_raw = p + 1;
        return o2n_pstore_take(s, p * O2N_PSTORE_UPP, O2N_PSTORE_UPP);
    }
    return 0;
}

/* Mapped pages with data that is not on the card: what is still to be written. */
static inline uint64_t o2n_pstore_waiting(const O2nPackStore *s)
{
    const uint64_t n = (uint64_t)s->spare + s->both;
    return s->pages > n ? s->pages - n : 0;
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

/* ---- the card's copies */

/* True if none of the pages the k units at ref lie in is on the card only. */
static inline bool o2n_pstore_in_ram(const O2nPackStore *s, uint32_t ref, uint32_t k)
{
    const uint64_t a = (ref - 1) / O2N_PSTORE_UPP, b = ((uint64_t)ref - 1 + k - 1) / O2N_PSTORE_UPP;
    return s->mapped[a] != O2N_PSTORE_CARD && s->mapped[b] != O2N_PSTORE_CARD;
}

/* Which pages go to the card: those with at least `fill` units taken that
   took no blob for full_s seconds, and any that took none for any_s. */
typedef struct {
    uint32_t fill, full_s, any_s;
} O2nPackWriteRule;

static inline bool o2n_pstore_settled(const O2nPackStore *s, uint64_t p,
                                      const O2nPackWriteRule *r)
{
    if (s->mapped[p] != O2N_PSTORE_RAM || !s->used[p]) {
        return false;
    }
    const uint32_t idle = s->at ? s->now - s->at[p] : 0;
    return idle >= (s->used[p] >= r->fill ? r->full_s : r->any_s);
}

/* The longest run of at most max such pages below limit (the file's end; the
   first of max, if there is one): how many, from *first on. They take no blob
   until o2n_pstore_write_end, and stay mapped with the same bytes, so the
   caller may write them without the pack lock. */
static inline uint32_t o2n_pstore_write_begin(O2nPackStore *s, uint64_t limit, uint32_t max,
                                              const O2nPackWriteRule *r, uint64_t *first)
{
    const uint64_t end = s->top < limit ? s->top : limit;
    uint32_t best = 0;
    for (uint64_t p = 0; p < end && best < max; p++) {
        uint32_t n = 0;
        while (n < max && p + n < end && o2n_pstore_settled(s, p + n, r)) {
            n++;
        }
        if (n > best) {
            best = n;
            *first = p;
        }
        p += n;
    }
    for (uint32_t i = 0; i < best; i++) {
        s->mapped[*first + i] = O2N_PSTORE_WRITING;
    }
    return best;
}

/* ok: their bytes are on the card now. */
static inline void o2n_pstore_write_end(O2nPackStore *s, uint64_t first, uint32_t n, bool ok)
{
    for (uint64_t p = first; p < first + n; p++) {
        s->mapped[p] = O2N_PSTORE_RAM;
        if (!s->used[p]) {
            o2n_pstore_emptied(s, p);
        } else if (ok) {
            s->mapped[p] = O2N_PSTORE_BOTH;
            s->both++;
        } else if (s->at) {
            s->at[p] = s->now;
        }
    }
}

/* ---- memory_pack_card_layout = log: a write takes pages from anywhere in
   the store and puts them at the file's write head, one after the other. */

/* One write: n pages from page on, to the n slots from slot on. */
typedef struct {
    uint64_t page;
    uint32_t slot, n;
} O2nPackIo;

/* Settled pages that took no blob for this much more go first, in that order,
   and warm pages last: pages whose chunks went cold long ago are the least
   likely to be wanted back soon, and a write of a page that is about to be
   freed is a write in vain. */
#define O2N_PSTORE_COLD_PASSES 6u
static const uint32_t k_o2n_pstore_cold_s[O2N_PSTORE_COLD_PASSES / 2] = {30, 10, 0};

/* Whether pass takes page p: the first half cold pages, the second warm ones. */
static inline bool o2n_pstore_pass(const O2nPackStore *s, uint64_t p, uint32_t pass)
{
    const uint32_t half = O2N_PSTORE_COLD_PASSES / 2;
    if ((s->warm && s->warm[p]) != (pass >= half)) {
        return false;
    }
    return !s->at || s->now - s->at[p] >= k_o2n_pstore_cold_s[pass % half];
}

/* log: up to max settled pages, the coldest first, in runs of pages next to
   each other in the store, each run at the write head: the writes, in io[]
   (at most maxio, in the order of the file), and how many (*nio); the pages,
   how many. Pages next to each other in the store and in the file share one
   entry. As o2n_pstore_write_begin, they take no blob until
   o2n_pstore_write_done. */
static inline uint32_t o2n_pstore_write_plan(O2nPackStore *s, uint32_t max,
                                             const O2nPackWriteRule *r, O2nPackIo *io,
                                             uint32_t maxio, uint32_t *nio)
{
    uint32_t got = 0, k = 0;
    bool full = false;
    for (uint32_t pass = 0; pass < O2N_PSTORE_COLD_PASSES && got < max && !full; pass++) {
        for (uint64_t p = 0; p < s->top && got < max && !full; p++) {
            if (!o2n_pstore_settled(s, p, r) || !o2n_pstore_pass(s, p, pass)) {
                continue;
            }
            uint32_t slot = 0;
            if (!o2n_cardlog_take(s->log, 1, &slot)) {
                full = true;
                break;
            }
            if (k && io[k - 1].page + io[k - 1].n == p && io[k - 1].slot + io[k - 1].n == slot) {
                io[k - 1].n++;
            } else if (k < maxio) {
                io[k++] = (O2nPackIo){p, slot, 1};
            } else {
                o2n_cardlog_free(s->log, slot, 1);
                full = true;
                break;
            }
            s->slot[p] = slot + 1;
            s->mapped[p] = O2N_PSTORE_WRITING;
            got++;
        }
    }
    *nio = k;
    return got;
}

/* ok: the writes of io[] went through. */
static inline void o2n_pstore_write_done(O2nPackStore *s, const O2nPackIo *io, uint32_t nio,
                                         bool ok)
{
    for (uint32_t k = 0; k < nio; k++) {
        for (uint64_t p = io[k].page; p < io[k].page + io[k].n; p++) {
            s->mapped[p] = O2N_PSTORE_RAM;
            if (!s->used[p] || !ok) {
                o2n_pstore_unslot(s, p);
            }
            if (!s->used[p]) {
                o2n_pstore_emptied(s, p);
            } else if (ok) {
                s->mapped[p] = O2N_PSTORE_BOTH;
                s->both++;
            } else if (s->at) {
                s->at[p] = s->now;
            }
        }
    }
}

/* ---- pages back from the card whole */

/* The pages to read with page p, which is on the card only: those next to it
   in the store whose copies lie next to its copy in the file, up to `more`
   of them besides p (after it first, then before it). The first one, and how
   many in all into *n. */
static inline uint64_t o2n_pstore_read_run(const O2nPackStore *s, uint64_t p, uint32_t more,
                                           uint32_t *n)
{
    uint64_t lo = p, hi = p;
    while (hi - lo < more && hi + 1 < s->top && s->mapped[hi + 1] == O2N_PSTORE_CARD &&
           o2n_pstore_off(s, hi + 1) == o2n_pstore_off(s, hi) + 1) {
        hi++;
    }
    while (hi - lo < more && lo > 0 && s->mapped[lo - 1] == O2N_PSTORE_CARD &&
           o2n_pstore_off(s, lo - 1) + 1 == o2n_pstore_off(s, lo)) {
        lo--;
    }
    *n = (uint32_t)(hi - lo + 1);
    return lo;
}

/* Maps the n pages from lo on, all on the card only, to read them into: false
   if one could not be mapped (then none is). */
static inline bool o2n_pstore_read_begin(O2nPackStore *s, uint64_t lo, uint32_t n)
{
    for (uint32_t i = 0; i < n; i++) {
        if (s->map(lo + i)) {
            while (i--) {
                (void)s->unmap(lo + i);
            }
            return false;
        }
    }
    return true;
}

/* ok: their bytes came back; they are in memory and on the card now, and
   unchecked. Else they are unmapped again; one that cannot be is kept as if
   it had come back (unchecked: none of its chunks goes back unchecked, and
   the next try reads them from the card). */
static inline void o2n_pstore_read_end(O2nPackStore *s, uint64_t lo, uint32_t n, bool ok)
{
    if (!ok && !s->unmap_run(lo, n)) {
        return;
    }
    for (uint64_t p = lo; p < lo + n; p++) {
        if (!ok && !s->unmap(p)) {
            continue;
        }
        s->mapped[p] = O2N_PSTORE_BOTH;
        s->unchecked[p] = 1;
        if (s->at) {
            s->at[p] = s->now; /* not unmapped again at once */
        }
        s->both++;
        s->carded--;
        s->pages++;
    }
}

/* True if some of the k units at ref lie in an unchecked page. */
static inline bool o2n_pstore_unchecked(const O2nPackStore *s, uint32_t ref, uint32_t k)
{
    const uint64_t a = (ref - 1) / O2N_PSTORE_UPP, b = ((uint64_t)ref - 1 + k - 1) / O2N_PSTORE_UPP;
    return s->unchecked && (s->unchecked[a] || s->unchecked[b]);
}

/* A chunk of unchecked page p did not check out: the page goes back to the
   card only, where the next try reads from. False if it could not be
   unmapped. */
static inline bool o2n_pstore_unread(O2nPackStore *s, uint64_t p)
{
    if (s->mapped[p] != O2N_PSTORE_BOTH || !s->unchecked[p] || s->unmap(p)) {
        return false;
    }
    s->unchecked[p] = 0;
    s->mapped[p] = O2N_PSTORE_CARD;
    s->both--;
    s->carded++;
    s->pages--;
    return true;
}

#define O2N_PSTORE_DROP_RUN 32u /* pages an UnmapPhysicalMemory at most (2 MiB) */

/* Unmaps pages that are on the card and took no blob for idle seconds, cold
   ones (warm false) or warm ones, until want of them went: how many did. */
static inline uint64_t o2n_pstore_drop(O2nPackStore *s, uint64_t want, uint32_t idle, bool warm)
{
    uint64_t got = 0;
    for (uint64_t p = 0; p < s->top && got < want && s->both;) {
        uint32_t n = 0;
        while (n < O2N_PSTORE_DROP_RUN && p + n < s->top && got + n < want &&
               s->mapped[p + n] == O2N_PSTORE_BOTH && (!s->at || s->now - s->at[p + n] >= idle) &&
               (s->warm && s->warm[p + n]) == warm) {
            n++;
        }
        if (n && !s->unmap_run(p, n)) {
            for (uint32_t i = 0; i < n; i++) {
                s->mapped[p + i] = O2N_PSTORE_CARD;
                if (s->unchecked) {
                    s->unchecked[p + i] = 0; /* its next read checks it */
                }
            }
            s->both -= n;
            s->carded += n;
            s->pages -= n;
            got += n;
        }
        p += n ? n : 1;
    }
    return got;
}
