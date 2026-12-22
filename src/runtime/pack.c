/* Packed memory: see o2n/pack.h.

   o2n_pack_fault and o2n_pack_own_fault run in the exception entry, on its
   own stack, while the faulting thread may hold any lock of the runtime's
   but this file's: so this file uses general registers only (the entry
   saves no SIMD state), copies by hand (no libc), and logs nothing from the
   restore paths. */
#pragma GCC target("general-regs-only")
#pragma GCC optimize("no-tree-loop-distribute-patterns")

#include <switch.h>

#include <stdio.h>
#include <stdlib.h>

#include "o2n/commit.h"
#include "o2n/commit_boot.h"
#include "o2n/gate.h"
#include "o2n/gfx.h"
#include "o2n/giveback.h"
#include "o2n/log.h"
#include "o2n/pack.h"
#include "o2n/swap.h"
#include "o2n/packcard.h"
#include "o2n/packpolicy.h"
#include "o2n/packstore.h"
#include "o2n/reclaim.h"

#define CHUNK 0x10000u
#define UNIT O2N_PSTORE_UNIT
#define MAX_PACKED (48u * 1024u) /* kept packed only below this */
#define BACKOFF_GIVE_UP 5
#define REJECT_SECONDS 300u
#define REJECTED 1u /* Slot.len with no blob: until is that of a chunk that does not compress */
#define RAW 0xffffu /* Slot.len of a blob that is the chunk itself, 64 KiB (over MAX_PACKED) */

uint64_t *g_o2n_pack_bits;
uint64_t *g_o2n_pack_own_bits;
/* The exception entry's stack for o2n_pack_fault (the kernel lets one
   thread at a time into a user exception). */
uint8_t g_o2n_pack_stack[16384] __attribute__((aligned(16)));

/* What a chunk's packing keeps: its store blob, how often it came back, when
   it may be packed again and what an earlier read found. */
typedef struct {
    uint32_t ref;    /* store unit + 1, or 0 */
    uint16_t len;    /* compressed bytes, or RAW; with no blob 0 or REJECTED */
    uint8_t backn;   /* times it came back */
    uint8_t packn : 7; /* times it was packed (crash notes), up to 127 */
    uint8_t hot : 1;   /* it came back hot last time (o2n_pack_hot_back) */
    uint32_t until;  /* not packed again before this (seconds) */
    uint32_t seen_s; /* since when seen holds (seconds), 0 never read */
    uint64_t seen;   /* the hash an earlier read found; of its bytes while it is packed */
    uint32_t packed_s; /* when it was last packed (seconds), 0 never */
    uint32_t back_s;   /* when it last came back or was dropped (seconds), 0 never */
} Slot;

static uint32_t g_lock;
static uint64_t g_nchunks;
static Slot *g_lslot; /* the lazy heap's chunks */
/* The game's own memory (o2n/giveback.h covered range): slots in segments
   of OSEG chunks, made by the supervisor as it first reads a segment.
   Keep segments small (32 KiB) so they still allocate cleanly out of a
   fragmented 80 MiB runtime heap late in a long session. */
#define OSEG_SHIFT 10u
#define OSEG (1u << OSEG_SHIFT)
#define OSEG_MAX 1024u
static Slot *g_oseg[OSEG_MAX];
static uint64_t g_obase, g_onchunks;
static uint32_t g_osegs;
static bool g_own;
static uint64_t g_store;
static O2nPackStore g_room; /* the store's pages and units (o2n/packstore.h) */
/* Empty store pages kept mapped: a batch (reclaim.c PACK_BATCH, 48 chunks of
   MAX_PACKED at most) fits in 36, whatever is free. */
#define STORE_SPARE 64u
static uint64_t g_tmp; /* a stack-region alias for restores */
static bool (*g_veto)(uint64_t chunk); /* o2n_pack_set_veto */
static bool g_on;

static struct {
    uint64_t packed_now, own_now, packs, faults, ranges, discards, cancels,
        rejects, changed, unmap_failed, restore_failed, alias_failed, page_failed, raw, comp,
        gave_up, unreadable, not_plain, noted, young, stages, own_packs, own_back, alias_moves,
        held_ticks, quiet, ran_on, held_set, kept, kept_full, oseg_failed,
        vetoed;
    /* memory_pack_card. */
    uint64_t card_writes, card_wrote, card_write_ticks, card_write_max, card_write_failed,
        card_drops, card_dropped, card_drop_failed, card_reads, card_read_bytes, card_read_ticks,
        card_read_max, card_bad, card_lost, no_room, card_fast_wrote, card_fast_ticks,
        card_ahead_wrote;
    /* Pages read back whole (memory_pack_card_read = page): runs read, pages,
       their ticks; chunks that came from such pages with no read of their own;
       chunks that did not check out there (their pages went back to the card
       only); pages left to a read of the chunk alone for want of memory or of
       a map; chunks packed warm; chunks that came back from the card, and of
       them within O2N_PACK_YOUNG_S of their packing; the seconds the chunks
       back within that time had been packed. */
    uint64_t card_runs, card_run_pages, card_run_ticks, card_hits, card_unread, card_run_skipped,
        warm_packs, card_backs, card_young_backs, young_packed_s;
    uint64_t raws, raw_now, raw_later; /* chunks that do not compress, kept whole */
    /* Restores by how long the chunk had been packed (o2n_pack_gap_bucket),
       of them from the card, of the game's own memory, and the first return
       of their chunk; hot ones (o2n_pack_hot_back); the times the hot guard
       kept a burst from a chunk (a chunk counts at each pass). */
    uint64_t gap[O2N_PACK_GAP_BUCKETS], gap_card[O2N_PACK_GAP_BUCKETS],
        gap_own[O2N_PACK_GAP_BUCKETS], gap_first[O2N_PACK_GAP_BUCKETS], hot_backs, guard_held;
    uint32_t card_write_rc, card_read_rc;
} g_st;

static uint8_t g_scratch[MAX_PACKED + 1024];
/* The chunk as prepare read it: a chunk marked mapped can still be out of
   reach (the source of the game's svcMapMemory, a thread stack: run 30 read
   one and crashed), so it is copied by the safe reader and packed from the
   copy. */
static uint8_t g_copy[CHUNK] __attribute__((aligned(64)));
static uint32_t g_ht[4096];

/* A waiter sleeps for real after a few yields: svcSleepThread(0) yields to
   threads of the same priority only, so a higher-priority waiter on the
   holder's core would never let it finish (runs 35 and 36 froze for good
   once restores took the alias and held the lock longer). */
static inline void lock(void)
{
    for (uint32_t i = 0; __atomic_exchange_n(&g_lock, 1, __ATOMIC_ACQUIRE); i++) {
        svcSleepThread(i < 4 ? 0 : 50000);
    }
}

static inline bool trylock(void)
{
    return !__atomic_exchange_n(&g_lock, 1, __ATOMIC_ACQUIRE);
}

static inline void unlock(void)
{
    __atomic_store_n(&g_lock, 0, __ATOMIC_RELEASE);
}

/* In the exception entry nobody waits for the lock (nor for the pause lock) who
   can wait aside: false then. Its holder may be outside the exception (a read
   from the card takes milliseconds), and may be kept from running until this
   thread leaves: a third one that faults inside a section on the holder's core
   is pinned there and waits for the exception, and the kernel runs no other
   thread of the process on a core whose pinned thread waits (mesosphere
   kern_k_scheduler.cpp UpdateHighestPriorityThreadsImpl). All three would stop
   for good. */
static inline bool lock_or_aside(bool aside)
{
    if (aside) {
        return trylock();
    }
    lock();
    return true;
}

/* A pack pause that holds the lock from before it pauses the game
   (o2n_pack_batch_begin). Written and read under g_busy (reclaim.c). */
static bool g_batch;

static inline uint32_t now_s(void)
{
    return (uint32_t)(armGetSystemTick() / 19200000ull);
}

static inline bool bit_get(const uint64_t *b, uint64_t i)
{
    return (__atomic_load_n(&b[i / 64], __ATOMIC_ACQUIRE) >> (i % 64)) & 1;
}

static inline void bit_set1(uint64_t *b, uint64_t i)
{
    __atomic_fetch_or(&b[i / 64], 1ull << (i % 64), __ATOMIC_ACQ_REL);
}

static inline void bit_clr(uint64_t *b, uint64_t i)
{
    __atomic_fetch_and(&b[i / 64], ~(1ull << (i % 64)), __ATOMIC_ACQ_REL);
}

static inline uint64_t chunk_idx(uint64_t chunk)
{
    return (chunk - g_o2n_commit.base) >> 16;
}

bool o2n_pack_on(void)
{
    return g_on;
}

static bool g_lazy_off;

void o2n_pack_lazy_off(void)
{
    g_lazy_off = true;
}

bool o2n_pack_lazy_on(void)
{
    return g_on && !g_lazy_off;
}

/* ---- the store (o2n/packstore.h) */

static uint32_t store_map(uint64_t page)
{
    return o2n_commit_svc_map(g_store + page * CHUNK, CHUNK);
}

static uint32_t store_unmap(uint64_t page)
{
    return o2n_commit_svc_unmap(g_store + page * CHUNK, CHUNK);
}

static uint32_t store_unmap_run(uint64_t page, uint32_t n)
{
    uint32_t rc = o2n_commit_svc_unmap(g_store + page * CHUNK, (uint64_t)n * CHUNK);
    g_st.card_drop_failed += rc != 0;
    return rc;
}

/* Locked. Returns a unit + 1, or 0. warm: the chunk came back soon after its
   last packing (o2n/packstore.h). */
static uint32_t units_alloc(uint32_t k, bool warm)
{
    g_room.now = now_s();
    uint32_t ref = o2n_pstore_alloc_in(&g_room, k, warm);
    g_st.page_failed += !ref;
    return ref;
}

/* Locked. */
static void units_free(uint32_t ref, uint32_t bytes)
{
    g_room.now = now_s();
    o2n_pstore_free(&g_room, ref, (bytes + UNIT - 1) / UNIT);
}

/* A paused thread may hold the lock: then not now. */
void o2n_pack_store_fill(void)
{
    if (g_on && (g_batch || trylock())) {
        o2n_pstore_fill(&g_room);
        if (!g_batch) {
            unlock();
        }
    }
}

static inline const uint8_t *blob(uint32_t ref)
{
    return (const uint8_t *)(uintptr_t)(g_store + (uint64_t)(ref - 1) * UNIT);
}

static uint64_t g_card_pages; /* store pages the card's file has room for; 0: no card */
/* memory_pack_card_layout, _read, _readahead (o2n/pack.h). */
static uint32_t g_card_layout = O2N_PACK_LAYOUT_LOG, g_card_read = O2N_PACK_READ_BLOB,
                g_card_ahead;
static bool g_card_warm = true;
static O2nCardLog g_log;
#define CARD_GIVE_UP 20u /* failed writes in a row: no more of them */
static uint32_t g_card_fails;

static inline uint32_t blob_bytes(const Slot *s)
{
    return s->len == RAW ? CHUNK : s->len;
}

/* A chunk of 64-bit words, by hand. */
static inline void copy_chunk(void *to, const void *from)
{
    uint64_t *d = (uint64_t *)to;
    const uint64_t *s = (const uint64_t *)from;
    for (uint32_t i = 0; i < CHUNK / 8; i++) {
        d[i] = s[i];
    }
}

/* The chunk of slot s from its packed bytes at from: true if it is whole. */
static inline bool unpack(const Slot *s, const uint8_t *from, uint8_t *to);

/* ---- LZ4 block format */

static inline uint32_t rd32(const uint8_t *p)
{
    return (uint32_t)p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24;
}

static uint32_t emit_len(uint8_t *d, uint32_t o, uint32_t cap, uint32_t v)
{
    while (v >= 255) {
        if (o >= cap) {
            return UINT32_MAX;
        }
        d[o++] = 255;
        v -= 255;
    }
    if (o >= cap) {
        return UINT32_MAX;
    }
    d[o++] = (uint8_t)v;
    return o;
}

/* Greedy LZ4: the packed size, or 0 if it does not fit cap. */
static uint32_t lz_enc(const uint8_t *s, uint32_t n, uint8_t *d, uint32_t cap)
{
    for (uint32_t i = 0; i < 4096; i++) {
        g_ht[i] = 0;
    }
    uint32_t i = 0, anchor = 0, o = 0;
    while (i + 12 <= n) {
        uint32_t v = rd32(s + i);
        uint32_t h = (v * 2654435761u) >> 20;
        uint32_t c = g_ht[h];
        g_ht[h] = i + 1;
        if (c && i - (c - 1) <= 65535 && rd32(s + c - 1) == v) {
            uint32_t m = c - 1, len = 4;
            while (i + len < n - 5 && s[m + len] == s[i + len]) {
                len++;
            }
            uint32_t lit = i - anchor, ml = len - 4;
            if (o + 1 + lit + 8 > cap) {
                return 0;
            }
            uint32_t tok = o++;
            d[tok] = (uint8_t)((lit >= 15 ? 15 : lit) << 4 | (ml >= 15 ? 15 : ml));
            if (lit >= 15 && (o = emit_len(d, o, cap, lit - 15)) == UINT32_MAX) {
                return 0;
            }
            if (o + lit + 2 > cap) {
                return 0;
            }
            for (uint32_t k = 0; k < lit; k++) {
                d[o++] = s[anchor + k];
            }
            uint32_t off = i - m;
            d[o++] = (uint8_t)off;
            d[o++] = (uint8_t)(off >> 8);
            if (ml >= 15 && (o = emit_len(d, o, cap, ml - 15)) == UINT32_MAX) {
                return 0;
            }
            i += len;
            anchor = i;
            continue;
        }
        i++;
    }
    uint32_t lit = n - anchor;
    if (o + 1 + lit + lit / 255 + 1 > cap) {
        return 0;
    }
    d[o++] = (uint8_t)((lit >= 15 ? 15 : lit) << 4);
    if (lit >= 15 && (o = emit_len(d, o, cap, lit - 15)) == UINT32_MAX) {
        return 0;
    }
    for (uint32_t k = 0; k < lit; k++) {
        d[o++] = s[anchor + k];
    }
    return o;
}

static int32_t lz_dec(const uint8_t *s, uint32_t n, uint8_t *d, uint32_t cap)
{
    uint32_t i = 0, o = 0;
    while (i < n) {
        uint32_t t = s[i++];
        uint32_t lit = t >> 4;
        if (lit == 15) {
            uint32_t b;
            do {
                if (i >= n) {
                    return -1;
                }
                b = s[i++];
                lit += b;
            } while (b == 255);
        }
        if (i + lit > n || o + lit > cap) {
            return -1;
        }
        for (uint32_t k = 0; k < lit; k++) {
            d[o++] = s[i++];
        }
        if (i >= n) {
            break;
        }
        if (i + 2 > n) {
            return -1;
        }
        uint32_t off = (uint32_t)s[i] | (uint32_t)s[i + 1] << 8;
        i += 2;
        uint32_t ml = (t & 15) + 4;
        if ((t & 15) == 15) {
            uint32_t b;
            do {
                if (i >= n) {
                    return -1;
                }
                b = s[i++];
                ml += b;
            } while (b == 255);
        }
        if (!off || off > o || o + ml > cap) {
            return -1;
        }
        const uint8_t *m = d + o - off;
        if (off >= 8) {
            uint32_t k = 0;
            for (; k + 8 <= ml; k += 8) {
                uint64_t w;
                __builtin_memcpy(&w, m + k, 8);
                __builtin_memcpy(d + o + k, &w, 8);
            }
            for (; k < ml; k++) {
                d[o + k] = m[k];
            }
        } else {
            for (uint32_t k = 0; k < ml; k++) {
                d[o + k] = m[k];
            }
        }
        o += ml;
    }
    return (int32_t)o;
}

static inline bool unpack(const Slot *s, const uint8_t *from, uint8_t *to)
{
    if (s->len == RAW) {
        copy_chunk(to, from);
        return true;
    }
    return lz_dec(from, s->len, to, CHUNK) == (int32_t)CHUNK;
}

static uint64_t hash64k(const void *p)
{
    const uint64_t *w = (const uint64_t *)p;
    uint64_t h = 0x9e3779b97f4a7c15ull;
    for (uint32_t i = 0; i < CHUNK / 8; i++) {
        h = (h ^ w[i]) * 0x100000001b3ull;
        h ^= h >> 29;
    }
    return h;
}

/* ---- chunks and spaces */

/* The slot of the chunk at chunk (64 KiB aligned) and its packed bitmap and
   index; NULL if neither space covers it (or its own segment is not made
   and make is false). */
typedef struct {
    Slot *s;
    uint64_t *bits;
    uint64_t idx;
    bool own;
} Where;

static bool where(uint64_t chunk, bool make, Where *w)
{
    const O2nCommit *c = &g_o2n_commit;
    if (chunk >= c->base && ((chunk - c->base) >> 16) < g_nchunks) {
        w->idx = (chunk - c->base) >> 16;
        w->s = &g_lslot[w->idx];
        w->bits = g_o2n_pack_bits;
        w->own = false;
        return true;
    }
    if (!g_own || chunk < g_obase || ((chunk - g_obase) >> 16) >= g_onchunks) {
        return false;
    }
    uint64_t idx = (chunk - g_obase) >> 16;
    uint64_t seg = idx >> OSEG_SHIFT;
    Slot *s = __atomic_load_n(&g_oseg[seg], __ATOMIC_ACQUIRE);
    if (!s) {
        if (!make || seg >= OSEG_MAX || g_osegs >= OSEG_MAX) {
            if (make) {
                g_st.oseg_failed++;
            }
            return false;
        }
        s = calloc(OSEG, sizeof(Slot));
        if (!s) {
            g_st.oseg_failed++;
            return false;
        }
        g_osegs++;
        __atomic_store_n(&g_oseg[seg], s, __ATOMIC_RELEASE);
    }
    w->idx = idx;
    w->s = &s[idx & (OSEG - 1)];
    w->bits = g_o2n_pack_own_bits;
    w->own = true;
    return true;
}

/* The give-back's bit of an own chunk: set (given back now) or cleared,
   with its byte counts. True if it changed. */
static bool gb_mark(uint64_t idx, bool set)
{
    O2nGiveback *g = &g_o2n_gb;
    uint64_t bit = 1ull << (idx % 64);
    if (set) {
        uint64_t old = __atomic_fetch_or(&g->bits[idx / 64], bit, __ATOMIC_ACQ_REL);
        if (old & bit) {
            return false;
        }
        uint64_t out = __atomic_add_fetch(&g->out, CHUNK, __ATOMIC_RELAXED);
        __atomic_add_fetch(&g->given, CHUNK, __ATOMIC_RELAXED);
        uint64_t peak = __atomic_load_n(&g->peak, __ATOMIC_RELAXED);
        while (out > peak && !__atomic_compare_exchange_n(&g->peak, &peak, out, true,
                                                          __ATOMIC_RELAXED, __ATOMIC_RELAXED)) {
        }
        return true;
    }
    uint64_t old = __atomic_fetch_and(&g->bits[idx / 64], ~bit, __ATOMIC_ACQ_REL);
    if (!(old & bit)) {
        return false;
    }
    uint64_t out = __atomic_load_n(&g->out, __ATOMIC_RELAXED);
    while (!__atomic_compare_exchange_n(&g->out, &out, out >= CHUNK ? out - CHUNK : 0, true,
                                        __ATOMIC_RELAXED, __ATOMIC_RELAXED)) {
    }
    __atomic_add_fetch(&g->taken, CHUNK, __ATOMIC_RELAXED);
    return true;
}

/* ---- set-up */

bool o2n_pack_init(uint64_t store, uint64_t store_size)
{
    const O2nCommit *c = &g_o2n_commit;
    if (c->shift != 16 || !store || store_size < CHUNK) {
        O2N_INFO("memory packing: off (%s)",
                 c->shift != 16 ? "lazy chunks are not 64 KiB" : "no store range");
        return false;
    }
    g_nchunks = c->cap >> 16;
    const uint64_t npages = store_size / CHUNK;
    uint64_t words = (g_nchunks + 63) / 64;
    uint64_t *bits = calloc(words, 8);
    g_lslot = calloc(g_nchunks, sizeof(Slot));
    g_room.bits = calloc(npages, 16);
    g_room.used = calloc(npages, 1);
    g_room.mapped = calloc(npages, 1);
    g_room.at = calloc(npages, sizeof(uint32_t));
    if (!bits || !g_lslot || !g_room.bits || !g_room.used || !g_room.mapped || !g_room.at) {
        O2N_ERR("memory packing: off (no memory for its tables)");
        return false;
    }
    g_room.npages = npages;
    g_room.keep = STORE_SPARE;
    g_room.map = store_map;
    g_room.unmap = store_unmap;
    g_room.unmap_run = store_unmap_run;
    g_store = store;
    g_card_pages = o2n_packcard_start() / CHUNK;
    if (g_card_pages > npages) {
        g_card_pages = npages;
    }
    if (g_card_pages) {
        g_room.unchecked = calloc(npages, 1);
        g_room.warm = g_card_warm ? calloc(npages, 1) : NULL;
        g_card_read = g_room.unchecked ? g_card_read : O2N_PACK_READ_BLOB;
    }
    if (g_card_pages && g_card_layout == O2N_PACK_LAYOUT_LOG) {
        uint32_t *slots = calloc(npages, sizeof(uint32_t));
        uint64_t *lbits = calloc((g_card_pages + 63) / 64, 8);
        uint8_t *segs = calloc((g_card_pages + O2N_CARDLOG_SEG - 1) / O2N_CARDLOG_SEG, 1);
        if (slots && lbits && segs) {
            o2n_cardlog_init(&g_log, (uint32_t)g_card_pages, lbits, segs);
            g_room.slot = slots;
            g_room.log = &g_log;
        } else {
            free(slots);
            free(lbits);
            free(segs);
            g_card_layout = O2N_PACK_LAYOUT_SCATTER;
            O2N_ERR("memory pack card: no memory for the log's tables; layout scatter");
        }
    }
    if (g_card_pages) {
        O2N_INFO("memory pack card: layout %s (memory_pack_card_layout), chunks back from it %s "
                 "(memory_pack_card_read), %u more pages of a run read with them "
                 "(memory_pack_card_readahead), warm chunks %s (memory_pack_card_warm)",
                 g_card_layout == O2N_PACK_LAYOUT_LOG
                     ? "log (writes go one after the other at the file's write head)"
                     : "scatter (a page at its own offset of the file)",
                 g_card_read == O2N_PACK_READ_PAGE ? "with their whole pages, while memory allows"
                                                   : "alone",
                 g_card_read == O2N_PACK_READ_PAGE ? g_card_ahead : 0,
                 g_room.warm ? "in pages of their own, to the card last" : "with the others");
    }
    virtmemLock();
    void *t = virtmemFindStack(CHUNK, 0x4000);
    if (t && virtmemAddReservation(t, CHUNK)) {
        g_tmp = (uint64_t)(uintptr_t)t;
    }
    virtmemUnlock();
    __atomic_store_n(&g_o2n_pack_bits, bits, __ATOMIC_RELEASE);
    g_on = true;
    O2N_INFO("memory packing: on; store 0x%lx+%lu MiB, restore alias 0x%lx; mapped 64 KiB "
             "chunks of the lazy heap outside the NVN pools are kept LZ4-packed while unused, "
             "when the process runs short",
             (unsigned long)store, (unsigned long)(store_size >> 20), (unsigned long)g_tmp);
    if (g_lazy_off) {
        O2N_INFO("memory packing: the lazy heap is left out (memory_pack = own): only the "
                 "memory the game maps itself is packed");
    }
    return true;
}

bool o2n_pack_own_init(void)
{
    const O2nGiveback *g = &g_o2n_gb;
    if (!g_on || g_own || !g->bits || !g->size) {
        return g_own;
    }
    g_obase = g->base;
    g_onchunks = g->size >> 16;
    if (((g_onchunks + OSEG - 1) >> OSEG_SHIFT) > OSEG_MAX) {
        g_onchunks = (uint64_t)OSEG_MAX << OSEG_SHIFT;
    }
    /* Bits for the whole covered range: the exception entry indexes them
       by the give-back's chunk index. */
    uint64_t *bits = calloc(((g->size >> 16) + 63) / 64, 8);
    if (!bits) {
        O2N_ERR("memory packing: the game's own memory is not packed (no memory for its bits)");
        return false;
    }
    __atomic_store_n(&g_o2n_pack_own_bits, bits, __ATOMIC_RELEASE);
    g_own = true;
    O2N_INFO("memory packing: the memory the game maps itself is packed too (0x%lx+%lu MiB "
             "covered)",
             (unsigned long)g_obase, (unsigned long)((g_onchunks << 16) >> 20));
    return true;
}

/* ---- packing (supervisor) */

static bool g_testing;    /* o2n_pack_test_begin */
static bool g_pack_burst; /* o2n_pack_set_burst */
static uint32_t g_cold_s = O2N_PACK_COLD_SECONDS;
/* The cold age outside bursts (o2n_pack_set_steady_cold). */
static uint32_t g_steady_cold_s = O2N_PACK_COLD_SECONDS;
/* Chunks that came back within O2N_PACK_YOUNG_S of their packing (the churn
   of memory_pack_burst = auto, o2n/packpolicy.h). */
static uint64_t g_young_backs;

/* A chunk that came back while bursts run, or just after: packed too early, it
   says little about the chunk. It is not given up for good for that, and not
   packed again for O2N_PACK_BURST_BACK_S times as often as it came back. (Reads do not
   change a chunk, so one the game reads all the time looks cold to a burst:
   without the pause it would be packed and fetched five times in ten
   seconds, and then be left out for the rest of the run.) And a burst, the
   last thing between the game and a map that fails, takes those given up for
   good too once that time has passed; never one that came back inside a
   preemption-free section (LEFT_ALONE). */
#define LEFT_ALONE 255u
#define BURST_AFTER_S 60u
static uint32_t g_burst_s; /* when a burst last packed (seconds), 0 never */
/* The hot guard (o2n/packpolicy.h): a burst leaves chunks that came back hot. */
static bool g_hot_guard = true;

void o2n_pack_set_hot_guard(bool on)
{
    g_hot_guard = on;
}

void o2n_pack_set_burst(bool on)
{
    __atomic_store_n(&g_burst_s, now_s() | 1u, __ATOMIC_RELAXED);
    g_pack_burst = on;
    g_cold_s = on ? O2N_PACK_BURST_SECONDS : g_steady_cold_s;
}

void o2n_pack_set_steady_cold(uint32_t s)
{
    g_steady_cold_s = s;
    if (!g_pack_burst && !g_testing) {
        g_cold_s = s;
    }
}

bool o2n_pack_seen(uint64_t chunk)
{
    Where w;
    return where(chunk, false, &w) && w.s->seen_s && now_s() - w.s->seen_s >= g_cold_s;
}

bool o2n_pack_candidate(uint64_t chunk)
{
    Where w;
    if (!g_on || !where(chunk, true, &w) || (!w.own && g_lazy_off) || bit_get(w.bits, w.idx) ||
        w.s->ref) {
        return false;
    }
    const uint32_t t = now_s(), n = w.s->backn;
    if (n < BACKOFF_GIVE_UP && t >= w.s->until) {
        return true;
    }
    if (!g_pack_burst || n == LEFT_ALONE || w.s->len == REJECTED) {
        return false;
    }
    const uint32_t since = (int32_t)(t - w.s->back_s) > 0 ? t - w.s->back_s : 0;
    if (o2n_pack_burst_takes(since, n, w.s->hot, g_hot_guard)) {
        return true;
    }
    g_st.guard_held += g_hot_guard && o2n_pack_burst_takes(since, n, w.s->hot, false);
    return false;
}

O2nPackWhy o2n_pack_why(uint64_t chunk)
{
    Where w;
    if (!g_on || !where(chunk, false, &w)) {
        return O2N_PACK_WHY_NEW;
    }
    const Slot *s = w.s;
    const uint32_t n = s->backn;
    if (n == LEFT_ALONE) {
        return O2N_PACK_WHY_SECTION;
    }
    if (n >= BACKOFF_GIVE_UP) {
        return O2N_PACK_WHY_GIVEN_UP;
    }
    if (now_s() < s->until) {
        return !s->ref && s->len == REJECTED ? O2N_PACK_WHY_REJECTED
               : n                           ? O2N_PACK_WHY_BACKOFF
                                             : O2N_PACK_WHY_OTHER;
    }
    return s->seen_s ? O2N_PACK_WHY_WARM : O2N_PACK_WHY_NEW;
}

bool o2n_pack_is_raw(uint64_t chunk)
{
    Where w;
    return where(chunk, false, &w) && w.s->ref && w.s->len == RAW;
}

/* A chunk that does not compress, as it is (EVT170). EVT169's warp ended with 0
   MiB free and some thousand such chunks in memory, refused again every five
   minutes. One wins nothing before its page is on the card, so only with room
   for it in the file, an eighth of which stays for the others, and while no
   more than RAW_WAITING pages wait to be written: some seconds of writes. */
#define WARM_S 120u /* a chunk that came back young this long ago is still warm */
#define RAW_WAITING 1024u
#define RAW_LATER_S 5u
#define CARD_STEADY_MOST (6ull << 30)
typedef enum { RAW_NEVER, RAW_LATER, RAW_NOW } RawRoom;
static bool g_card_rest; /* o2n_pack_card_rest */

static RawRoom raw_room(void)
{
    if (!g_card_pages || g_card_fails >= CARD_GIVE_UP ||
        g_room.pages + g_room.carded + g_card_pages / 8 > g_card_pages) {
        return RAW_NEVER;
    }
    return o2n_pstore_waiting(&g_room) >= RAW_WAITING ||
                   (!g_pack_burst && ((g_card_rest && !g_testing) || g_st.card_wrote >= CARD_STEADY_MOST))
               ? RAW_LATER
               : RAW_NOW;
}

static bool plain_chunk(uint64_t chunk)
{
    MemoryInfo mi;
    u32 pi;
    return R_SUCCEEDED(svcQueryMemory(&mi, &pi, chunk)) && mi.type == 0x05 &&
           mi.perm == Perm_Rw && mi.attr == 0 && mi.addr <= chunk &&
           chunk + CHUNK <= mi.addr + mi.size;
}

int o2n_pack_prepare(uint64_t chunk, uint64_t *hash)
{
    Where w;
    if (!where(chunk, true, &w)) {
        return 0;
    }
    Slot *s = w.s;
    /* Plain read-write memory only, checked first: a fault in the safe
       reader would wait for the user exception slot, which a game thread
       waiting there for memory holds (the exception entry). The check and
       the copy at the supervisor's own priority: from a packing stage below
       the game's threads the query's answer could stay unused for a long
       time, and a game thread can lock the chunk for an IPC request after it
       all the same; the copy's fault then waits for a holder of the slot
       that runs at this thread's priority (run 233, o2n_reclaim_read_up). */
    const int up = o2n_reclaim_read_up();
    if (!plain_chunk(chunk)) {
        o2n_reclaim_read_down(up);
        s->until = now_s() + 30u;
        g_st.unreadable++;
        return 0;
    }
    /* The bytes may change while they are copied: the commit hashes the
       chunk again with the game paused, and packs it only if it matches
       the copy. */
    const int cr = o2n_safe_copy(g_copy, (const void *)(uintptr_t)chunk, CHUNK);
    o2n_reclaim_read_down(up);
    if (cr) {
        s->until = now_s() + REJECT_SECONDS;
        s->len = REJECTED;
        g_st.unreadable++;
        return 0;
    }
    uint64_t h = hash64k(g_copy);
    /* Cold: the same bytes as a read at least O2N_PACK_COLD_SECONDS ago
       (a chunk the game writes is left alone; one it restores starts over). */
    uint32_t t = now_s();
    if (!s->seen_s || s->seen != h) {
        s->seen = h;
        s->seen_s = t ? t : 1;
        s->len = 0; /* other bytes may compress */
        g_st.noted++;
        return 0;
    }
    if (t - s->seen_s < g_cold_s) {
        g_st.young++;
        return 0;
    }
    /* Not tried again on bytes that did not compress (one that waits for the
       card comes by every RAW_LATER_S). */
    uint32_t n = s->len == REJECTED ? 0 : lz_enc(g_copy, CHUNK, g_scratch, MAX_PACKED);
    lock();
    if (!n) {
        const RawRoom room = raw_room();
        g_room.now = now_s();
        const uint32_t page =
            room == RAW_NOW
                ? o2n_pstore_alloc_page(&g_room, g_room.slot ? g_room.npages : g_card_pages)
                : 0;
        if (page) {
            copy_chunk((void *)(uintptr_t)(g_store + (uint64_t)(page - 1) * UNIT), g_copy);
            s->ref = page;
            s->len = RAW;
        } else {
            s->until = t + (room == RAW_NEVER ? REJECT_SECONDS : RAW_LATER_S);
            s->len = REJECTED;
            g_st.rejects += room == RAW_NEVER;
            g_st.raw_later += room != RAW_NEVER;
        }
        unlock();
        *hash = h;
        return page != 0;
    }
    /* Warm: it came back within O2N_PACK_YOUNG_S of its last packing, and not
       long ago (o2n/packstore.h): its page goes to the card last. */
    const bool warm = s->packed_s && s->back_s && (int32_t)(s->back_s - s->packed_s) >= 0 &&
                      s->back_s - s->packed_s < O2N_PACK_YOUNG_S &&
                      (int32_t)(t - s->back_s) < (int32_t)WARM_S;
    uint32_t ref = units_alloc((n + UNIT - 1) / UNIT, warm);
    g_st.warm_packs += ref && warm;
    if (ref) {
        uint8_t *dst = (uint8_t *)(uintptr_t)(g_store + (uint64_t)(ref - 1) * UNIT);
        for (uint32_t k = 0; k < n; k++) {
            dst[k] = g_scratch[k];
        }
        s->ref = ref;
        s->len = (uint16_t)n;
    }
    unlock();
    *hash = h;
    return ref ? 1 : -1;
}

void o2n_pack_cancel(uint64_t chunk)
{
    Where w;
    if (!where(chunk, false, &w)) {
        return;
    }
    lock();
    if (w.s->ref && !bit_get(w.bits, w.idx)) {
        units_free(w.s->ref, blob_bytes(w.s));
        w.s->ref = 0;
        w.s->len = 0;
        g_st.cancels++;
    }
    unlock();
}

/* Locked before the game is paused, in the order of a restore (this lock, then
   the pause lock): a thread paused while it reads a chunk from the card would
   hold the lock through the whole pause, and every chunk of it would stay.
   Only with a card; without one the lock is held for microseconds. */
bool o2n_pack_batch_begin(void)
{
    if (!g_on || !g_card_pages) {
        return false;
    }
    lock();
    g_batch = true;
    return true;
}

void o2n_pack_batch_end(void)
{
    g_batch = false;
    unlock();
}

static inline void unlock_unless(bool batch)
{
    if (!batch) {
        unlock();
    }
}

void o2n_pack_set_veto(bool (*veto)(uint64_t chunk))
{
    __atomic_store_n(&g_veto, veto, __ATOMIC_RELEASE);
}

uint64_t o2n_pack_vetoed(void)
{
    return __atomic_load_n(&g_st.vetoed, __ATOMIC_RELAXED);
}

void o2n_pack_fence(void)
{
    if (g_on) {
        lock();
        unlock();
    }
}

bool o2n_pack_commit(uint64_t chunk, uint64_t hash)
{
    O2nCommit *c = &g_o2n_commit;
    Where w;
    if (!where(chunk, false, &w) || !w.s->ref) {
        return false;
    }
    Slot *s = w.s;
    if (w.own ? o2n_gb_is_out(&g_o2n_gb, chunk)
              : !o2n_commit_mapped(c, chunk) || o2n_commit_has_holes(c, chunk)) {
        return false;
    }
    /* Read with the game paused: a fault now would wait for the user
       exception slot a paused game thread may hold, so the chunk must be
       plain read-write memory (the svcMapMemory source of a thread stack is
       not). */
    if (!plain_chunk(chunk)) {
        g_st.not_plain++;
        s->until = now_s() + REJECT_SECONDS;
        return false;
    }
    const bool batch = g_batch;
    if (!batch && !trylock()) {
        return false;
    }
    bool (*veto)(uint64_t) = __atomic_load_n(&g_veto, __ATOMIC_ACQUIRE);
    if (veto && veto(chunk)) {
        g_st.vetoed++;
        unlock_unless(batch);
        return false;
    }
    /* Only the game's threads are paused: the graphics service writes what
       the game's NVN objects hold, and those lie in this memory. A write of
       its between the check and the unmap was lost up to EVT166, so the chunk
       is read-only first, as in a reclaim (o2n_commit_reclaim): the write then
       takes a permission fault, which the exception entry retries, and after
       the unmap a fault on a packed chunk, which brings it back. */
    if (R_FAILED(svcSetMemoryPermission((void *)(uintptr_t)chunk, CHUNK, Perm_R))) {
        g_st.not_plain++;
        s->until = now_s() + REJECT_SECONDS;
        unlock_unless(batch);
        return false;
    }
    if (hash64k((const void *)(uintptr_t)chunk) != hash) {
        svcSetMemoryPermission((void *)(uintptr_t)chunk, CHUNK, Perm_Rw);
        g_st.changed++;
        s->until = now_s() + 30u;
        unlock_unless(batch);
        return false;
    }
    /* Marked before the unmap: a touch after it finds the packed bit. */
    bit_set1(w.bits, w.idx);
    if (w.own) {
        gb_mark(w.idx, true);
    } else {
        bit_clr(c->bitmap, w.idx);
    }
    if (o2n_commit_svc_unmap(chunk, CHUNK)) {
        if (w.own) {
            gb_mark(w.idx, false);
        } else {
            bit_set1(c->bitmap, w.idx);
        }
        bit_clr(w.bits, w.idx);
        svcSetMemoryPermission((void *)(uintptr_t)chunk, CHUNK, Perm_Rw);
        g_st.unmap_failed++;
        s->until = now_s() + REJECT_SECONDS;
        unlock_unless(batch);
        return false;
    }
    if (w.own) {
        g_st.own_now++;
        g_st.own_packs++;
    } else {
        __atomic_fetch_sub(&c->chunks, 1, __ATOMIC_RELAXED);
    }
    g_st.packed_now++;
    g_st.packs++;
    s->packn = s->packn < 127 ? s->packn + 1 : 127;
    s->packed_s = now_s() | 1;
    g_st.raw += CHUNK;
    g_st.comp += blob_bytes(s);
    g_st.raws += s->len == RAW;
    g_st.raw_now += s->len == RAW;
    unlock_unless(batch);
    return true;
}

/* ---- the store's copy on the SD card (o2n/packcard.h) */

/* What the card gives of a blob, and the chunk it makes: a chunk is whole, and
   checked, before any of it goes back to the game. Under the pack lock. */
static uint8_t g_card_in[CHUNK] __attribute__((aligned(0x1000)));
static uint8_t g_card_out[CHUNK] __attribute__((aligned(0x1000)));
static uint64_t g_card_have; /* the chunk g_card_out holds, or 0 */
/* The longest card read since the frame pacing last took it (ticks). */
static uint64_t g_card_read_frame_max;

/* A read that failed or did not check out is tried again: at once this often,
   then CARD_WAIT_NS apart, some ten seconds in all. */
#define CARD_AT_ONCE 3u
#define CARD_TRIES 100u
#define CARD_WAIT_NS 100000000ll

bool o2n_pack_card_on(void)
{
    return g_on && g_card_pages;
}

/* Locked. True if some of the chunk's packed bytes are on the card only. */
static bool on_card(const Slot *s)
{
    return g_card_pages && !o2n_pstore_in_ram(&g_room, s->ref, (blob_bytes(s) + UNIT - 1u) / UNIT);
}

/* Locked. True if some of the chunk's packed bytes lie in a page read back
   whole that is not checked yet: it goes back through card_fetch too. */
static bool unchecked(const Slot *s)
{
    return g_card_pages &&
           o2n_pstore_unchecked(&g_room, s->ref, (blob_bytes(s) + UNIT - 1u) / UNIT);
}

void o2n_pack_card_layout(uint32_t layout, uint32_t read, uint32_t ahead, bool warm)
{
    g_card_warm = warm;
    g_card_layout = layout;
    g_card_read = read;
    g_card_ahead = ahead > O2N_PACK_READAHEAD_MAX ? O2N_PACK_READAHEAD_MAX : ahead;
}

/* A page read back whole takes memory until its chunks are back or it is
   unmapped again: not with less than this free besides it and the chunk, nor
   while a thread waits for memory. */
#define CARD_RUN_ROOM (16ull << 20)

static bool room_for_run(uint32_t pages)
{
    u64 total = 0, used = 0;
    if (__atomic_load_n(&g_o2n_commit.oom_want, __ATOMIC_ACQUIRE) ||
        R_FAILED(svcGetInfo(&total, InfoType_TotalMemorySize, CUR_PROCESS_HANDLE, 0)) ||
        R_FAILED(svcGetInfo(&used, InfoType_UsedMemorySize, CUR_PROCESS_HANDLE, 0))) {
        return false;
    }
    return total >= used + (uint64_t)(pages + 1) * CHUNK + CARD_RUN_ROOM;
}

static void count_read(uint64_t got, u64 took)
{
    g_st.card_reads++;
    g_st.card_read_bytes += got;
    g_st.card_read_ticks += took;
    g_st.card_read_max = took > g_st.card_read_max ? took : g_st.card_read_max;
    if (took > __atomic_load_n(&g_card_read_frame_max, __ATOMIC_RELAXED)) {
        __atomic_store_n(&g_card_read_frame_max, took, __ATOMIC_RELAXED);
    }
}

/* Locked. Page p, on the card only, comes back whole into the store, with
   the pages of its run (o2n_pstore_read_run): 0, or the read's failure. With
   too little memory, or no map, it stays on the card only (0). */
static uint32_t card_run_in(uint64_t p)
{
    uint32_t n = 0;
    const uint64_t lo = o2n_pstore_read_run(&g_room, p, g_card_ahead, &n);
    if (!room_for_run(n) || !o2n_pstore_read_begin(&g_room, lo, n)) {
        g_st.card_run_skipped++;
        return 0;
    }
    uint64_t got = 0;
    const u64 t0 = armGetSystemTick();
    uint32_t rc = o2n_packcard_read(o2n_pstore_off(&g_room, lo) * CHUNK,
                                    (void *)(uintptr_t)(g_store + lo * CHUNK), n * CHUNK, &got);
    const u64 took = armGetSystemTick() - t0;
    count_read(got, took);
    rc = !rc && got != (uint64_t)n * CHUNK ? 0xffffu : rc;
    g_room.now = now_s();
    o2n_pstore_read_end(&g_room, lo, n, !rc);
    if (!rc) {
        g_st.card_runs++;
        g_st.card_run_pages += n;
        g_st.card_run_ticks += took;
    }
    return rc;
}

/* Locked. The chunk of slot s into g_card_out, page by page of the store from
   the card or from memory, and checked: for a chunk on the card only, and for
   one in a page read back whole and not checked yet. With
   memory_pack_card_read = page its pages on the card only come back whole
   first (card_run_in); what is still there is read alone, one read for pages
   whose copies lie one after the other. again: a try before did not check
   out; the bytes of unchecked pages are read from the card then. The request
   is built in the thread's message buffer, and the thread may stand between
   filling that and sending it: its bytes are put back. False if a read failed
   or the bytes are not those packed. */
static bool card_fetch(uint64_t chunk, const Slot *s, bool again)
{
    if (g_card_have == chunk && hash64k(g_card_out) == s->seen) {
        return true; /* from a try before, which then found no memory */
    }
    g_card_have = 0;
    uint64_t kept[0x100 / 8];
    volatile uint64_t *msg = (volatile uint64_t *)armGetTls();
    for (uint32_t i = 0; i < 0x100 / 8; i++) {
        kept[i] = msg[i];
    }
    const uint64_t from = (uint64_t)(s->ref - 1) * UNIT;
    const uint32_t size = (blob_bytes(s) + UNIT - 1u) / UNIT * UNIT;
    const uint64_t pa = from / CHUNK, pb = (from + size - 1) / CHUNK;
    uint32_t rc = 0;
    bool read_alone = false;
    const uint64_t runs = g_st.card_runs;
    if (g_card_read == O2N_PACK_READ_PAGE && !again) {
        for (uint64_t p = pa; p <= pb && !rc; p++) {
            rc = g_room.mapped[p] == O2N_PSTORE_CARD ? card_run_in(p) : 0;
        }
    }
    for (uint32_t done = 0; done < size && !rc;) {
        const uint64_t at = from + done;
        const uint64_t p = at / CHUNK;
        const uint32_t in = CHUNK - (uint32_t)(at % CHUNK);
        uint32_t n = size - done < in ? size - done : in;
        const bool card = g_room.mapped[p] == O2N_PSTORE_CARD ||
                          (again && g_room.unchecked && g_room.unchecked[p]);
        if (!card) {
            const uint8_t *q = (const uint8_t *)(uintptr_t)(g_store + at);
            for (uint32_t i = 0; i < n; i++) {
                g_card_in[done + i] = q[i];
            }
        } else {
            /* The next page too if its copy follows this one's in the file. */
            const uint64_t p1 = p + 1;
            if (done + n < size && (g_room.mapped[p1] == O2N_PSTORE_CARD ||
                                    (again && g_room.unchecked && g_room.unchecked[p1])) &&
                o2n_pstore_off(&g_room, p1) == o2n_pstore_off(&g_room, p) + 1) {
                n = size - done;
            }
            uint64_t got = 0;
            const u64 t0 = armGetSystemTick();
            rc = o2n_packcard_read(o2n_pstore_off(&g_room, p) * CHUNK + at % CHUNK,
                                   g_card_in + done, n, &got);
            count_read(got, armGetSystemTick() - t0);
            rc = !rc && got != n ? 0xffffu : rc;
            read_alone = true;
        }
        done += n;
    }
    for (uint32_t i = 0; i < 0x100 / 8; i++) {
        msg[i] = kept[i];
    }
    if (!rc && unpack(s, g_card_in, g_card_out) && hash64k(g_card_out) == s->seen) {
        g_card_have = chunk;
        g_st.card_hits += !read_alone && !again && g_st.card_runs == runs;
        return true;
    }
    /* Pages read back whole that hold it are not to be trusted: back to the
       card only, where the next try reads from. */
    for (uint64_t p = pa; p <= pb; p++) {
        if (g_room.unchecked && g_room.unchecked[p]) {
            g_st.card_unread += o2n_pstore_unread(&g_room, p);
        }
    }
    g_st.card_bad++;
    g_st.card_read_rc = rc ? rc : g_st.card_read_rc;
    return false;
}

/* Full pages that took nothing for CARD_FULL_S: the chunks in them stayed
   packed that long. Others later. With memory short, what is there. */
static const O2nPackWriteRule k_card_steady = {O2N_PSTORE_UPP * 3 / 4, 10, 60};
static const O2nPackWriteRule k_card_urgent = {O2N_PSTORE_UPP * 3 / 4, 0, 5};
static const O2nPackWriteRule k_card_test = {0, 0, 0}; /* whatever is there */
/* A card takes some hundred TiB over its life; a run should still not write
   without end to pack the same chunks again and again. After CARD_STEADY_MOST
   only when memory is short. */

static bool g_card_hurry;

void o2n_pack_card_hurry(bool on)
{
    g_card_hurry = on;
}

void o2n_pack_card_rest(bool on)
{
    g_card_rest = on;
}

uint64_t o2n_pack_card_write(bool urgent)
{
    if (!o2n_pack_card_on() || g_card_fails >= CARD_GIVE_UP ||
        (!urgent && g_st.card_wrote >= CARD_STEADY_MOST)) {
        return 0;
    }
    uint64_t first = 0;
    const uint32_t most = (g_card_hurry ? O2N_PACK_CARD_RUN_HURRY : O2N_PACK_CARD_RUN) / CHUNK;
    const O2nPackWriteRule *rule = g_testing ? &k_card_test
                                   : urgent  ? &k_card_urgent
                                             : &k_card_steady;
    /* log: up to most pages from anywhere in the store, at the write head. */
    static O2nPackIo io[O2N_PACK_CARD_RUN_HURRY / CHUNK];
    static O2nPackcardIo v[O2N_PACK_CARD_RUN_HURRY / CHUNK];
    uint32_t nio = 0;
    lock();
    g_room.now = now_s();
    const uint32_t n =
        g_room.slot
            ? o2n_pstore_write_plan(&g_room, most, rule, io, O2N_PACK_CARD_RUN_HURRY / CHUNK, &nio)
            : o2n_pstore_write_begin(&g_room, g_card_pages, most, rule, &first);
    unlock();
    if (!n) {
        return 0;
    }
    /* Those pages stay mapped and as they are until write_end. */
    o2n_packcard_hurry(g_card_hurry);
    const u64 t0 = armGetSystemTick();
    uint32_t rc;
    if (g_room.slot) {
        for (uint32_t k = 0; k < nio; k++) {
            v[k] = (O2nPackcardIo){(uint64_t)io[k].slot * CHUNK,
                                   (const void *)(uintptr_t)(g_store + io[k].page * CHUNK),
                                   io[k].n * CHUNK};
        }
        rc = o2n_packcard_writev(v, nio);
    } else {
        rc = o2n_packcard_write(first * CHUNK, (const void *)(uintptr_t)(g_store + first * CHUNK),
                                n * CHUNK);
    }
    const u64 took = armGetSystemTick() - t0;
    lock();
    g_room.now = now_s();
    if (g_room.slot) {
        o2n_pstore_write_done(&g_room, io, nio, !rc);
    } else {
        o2n_pstore_write_end(&g_room, first, n, !rc);
    }
    unlock();
    g_st.card_writes++;
    g_st.card_write_ticks += took;
    g_st.card_write_max = took > g_st.card_write_max ? took : g_st.card_write_max;
    if (rc) {
        g_st.card_write_failed++;
        g_st.card_write_rc = rc;
        if (++g_card_fails == CARD_GIVE_UP) {
            O2N_ERR("memory pack card: %u writes in a row failed (last 0x%x); nothing more is "
                    "written, what is there is still read",
                    CARD_GIVE_UP, rc);
        }
        return 0;
    }
    g_card_fails = 0;
    g_st.card_wrote += (uint64_t)n * CHUNK;
    g_st.card_fast_wrote += g_card_hurry ? (uint64_t)n * CHUNK : 0;
    g_st.card_ahead_wrote += urgent ? 0 : (uint64_t)n * CHUNK;
    g_st.card_fast_ticks += g_card_hurry ? took : 0;
    return (uint64_t)n * CHUNK;
}

uint64_t o2n_pack_card_drop(uint64_t want)
{
    if (!o2n_pack_card_on() || !want) {
        return 0;
    }
    /* Pages that took a blob lately go last: their chunks went cold last; and
       warm pages after all others (o2n/packstore.h). */
    static const uint32_t k_idle[4] = {60, 0, 60, 0};
    const uint64_t pages = (want + CHUNK - 1) / CHUNK;
    uint64_t got = 0;
    for (uint32_t k = 0; k < 4; k++) {
        while (got < pages) {
            const uint64_t ask = pages - got < 256 ? pages - got : 256; /* 16 MiB a lock */
            lock();
            g_room.now = now_s();
            const uint64_t n = o2n_pstore_drop(&g_room, ask, k_idle[k], k >= 2);
            unlock();
            got += n;
            if (n < ask) {
                break;
            }
        }
    }
    __atomic_add_fetch(&g_st.card_drops, got != 0, __ATOMIC_RELAXED);
    __atomic_add_fetch(&g_st.card_dropped, got * CHUNK, __ATOMIC_RELAXED);
    return got * CHUNK;
}

/* ---- restoring (any thread, the exception entry included) */

extern uint32_t g_o2n_aside_here; /* commit_asm.s: this exception found no slot to wait aside */

uint32_t o2n_oom_tries(void)
{
    const O2nCommit *c = &g_o2n_commit;
    const uint32_t n = __atomic_load_n(&c->oom_tries, __ATOMIC_RELAXED);
    return n && (uint64_t)(uintptr_t)armGetTls() != c->sup_tls ? n : O2N_COMMIT_OOM_TRIES;
}

void o2n_oom_over(void)
{
    O2nCommit *c = &g_o2n_commit;
    __atomic_store_n(&c->oom_aside, c->oom_tries != 0 || g_card_pages != 0, __ATOMIC_RELEASE);
}

/* Whether a chunk's map can find memory, as the kernel counts the process's.
   Up to EVT167 one thread at a time waited for memory, in the exception. Now
   dozens may, and each try of a packed chunk reads the card and pauses every
   thread of the game: with nothing free those tries would take the time, and
   the locks, of the packing they wait for. Every BLIND_NS one tries all the
   same, should the count be wrong. Under the pack lock. */
#define BLIND_NS 50000000ull
static bool room_for_chunk(void)
{
    static u64 blind;
    u64 total = 0, used = 0;
    if (R_FAILED(svcGetInfo(&total, InfoType_TotalMemorySize, CUR_PROCESS_HANDLE, 0)) ||
        R_FAILED(svcGetInfo(&used, InfoType_UsedMemorySize, CUR_PROCESS_HANDLE, 0)) ||
        total >= used + CHUNK) {
        return true;
    }
    const u64 now = armGetSystemTick();
    if (armTicksToNs(now - blind) < BLIND_NS) {
        g_st.no_room++;
        return false;
    }
    blind = now;
    return true;
}

/* The game's other threads are paused from the map of a chunk to its alias:
   between those two SVCs the chunk is mapped with zeros, and a thread that
   reads or writes it then (no fault: it is mapped) would see zeros or lose
   its write under the restored data (runs 34 and 37 crashed on null
   pointers soon after own memory came back). The graphics service's thread
   too: it reads and writes the game's NVN objects. Under the pack lock: one
   restore at a time. A thread that stays in a preemption-free section for
   OTHERS_WAIT_NS runs on: it may be waiting for this one (o2n/reclaim.h
   o2n_pause_thread). */
#define OTHERS_WAIT_NS 20000ull
static uint32_t g_ph[O2N_GATE_MAX_THREADS + 1];
static uint8_t g_pat[O2N_GATE_MAX_THREADS + 1];
static bool g_pp[O2N_GATE_MAX_THREADS + 1];
static uint32_t g_npp;

/* A count that stays set on a thread that does not run (o2n/reclaim.h): since
   when, and how often it was found so. Under the pause lock. */
#define HELD_NS 2000000000ull
#define HELD_TRIES 16u
static struct {
    u64 since;
    uint32_t n;
} g_held_sec[O2N_GATE_MAX_THREADS];

uint32_t o2n_pause_thread(uint32_t handle, uint8_t at, uint64_t wait_ns)
{
    const u64 t0 = armGetSystemTick();
    uint32_t v;
    while ((v = o2n_gate_in_section(at)) != 0) {
        const u64 now = armGetSystemTick();
        if (armTicksToNs(now - t0) < wait_ns) {
            continue;
        }
        if (at >= O2N_GATE_MAX_THREADS) {
            return O2N_PAUSE_SECTION;
        }
        if (v >> 16) { /* pinned: the kernel would make this thread wait for it */
            g_held_sec[at].n = 0;
            return O2N_PAUSE_SECTION;
        }
        if (!g_held_sec[at].n++) {
            g_held_sec[at].since = now;
        }
        if (g_held_sec[at].n < HELD_TRIES ||
            armTicksToNs(now - g_held_sec[at].since) < HELD_NS) {
            return O2N_PAUSE_SECTION;
        }
        g_st.held_set++;
        return svcSetThreadActivity(handle, ThreadActivity_Paused);
    }
    if (at < O2N_GATE_MAX_THREADS) {
        g_held_sec[at].n = 0;
    }
    return svcSetThreadActivity(handle, ThreadActivity_Paused);
}

/* True if a thread runs on. */
static bool others_pause(void)
{
    bool runs = false;
    u64 self = 0;
    const uint64_t self_tls = (uint64_t)(uintptr_t)armGetTls();
    svcGetThreadId(&self, CUR_THREAD_HANDLE);
    g_npp = o2n_gate_threads_at(g_ph, g_pat, O2N_GATE_MAX_THREADS);
    const uint32_t service = o2n_gfx_service_handle();
    if (service) {
        g_pat[g_npp] = O2N_GATE_NO_PLACE;
        g_ph[g_npp++] = service;
    }
    for (uint32_t i = 0; i < g_npp; i++) {
        const uint64_t tls = o2n_gate_thread_tls(g_pat[i]);
        u64 tid = 0;
        const bool is_self = tls ? tls == self_tls
                                 : R_SUCCEEDED(svcGetThreadId(&tid, g_ph[i])) && tid == self;
        uint32_t rc = is_self ? 1 : o2n_pause_thread(g_ph[i], g_pat[i], OTHERS_WAIT_NS);
        g_pp[i] = !rc;
        g_st.ran_on += rc == O2N_PAUSE_SECTION;
        runs |= rc == O2N_PAUSE_SECTION;
    }
    return runs;
}

static void others_resume(void)
{
    for (uint32_t i = 0; i < g_npp; i++) {
        if (g_pp[i]) {
            svcSetThreadActivity(g_ph[i], ThreadActivity_Runnable);
        }
    }
    g_npp = 0;
}

/* A free 64 KiB in the stack region for the restore alias, as the kernel
   sees it now (QueryMemory only: safe in the exception entry). The game
   places its own stack aliases there without the runtime's reservations
   (run 34: every restore found the first spot taken), so a taken spot moves
   the alias. 0 if none. */
static uint64_t alias_find(void)
{
    u64 base = 0, size = 0;
    if (R_FAILED(svcGetInfo(&base, InfoType_StackRegionAddress, CUR_PROCESS_HANDLE, 0)) ||
        R_FAILED(svcGetInfo(&size, InfoType_StackRegionSize, CUR_PROCESS_HANDLE, 0)) ||
        size < 2 * CHUNK) {
        return 0;
    }
    uint64_t end = base + size;
    /* From the top down in steps, so the game's allocations (from wherever
       it starts) and this one rarely meet. */
    for (uint64_t probe = end; probe > base;) {
        MemoryInfo mi;
        u32 pi;
        if (R_FAILED(svcQueryMemory(&mi, &pi, probe - 1))) {
            return 0;
        }
        uint64_t lo = mi.addr > base ? mi.addr : base;
        uint64_t hi = mi.addr + mi.size < end ? mi.addr + mi.size : end;
        if (mi.type == 0 /* Free */ && hi - lo >= 2 * CHUNK) {
            return (hi - CHUNK) & ~(uint64_t)(CHUNK - 1);
        }
        if (mi.addr <= base) {
            break;
        }
        probe = mi.addr;
    }
    return 0;
}

/* What the threads that ran on wrote to a chunk between its map and its alias,
   when it read as zeros: the words that are not zero then (the chunk is out of
   their reach by now), put over the data once that is back, byte by byte.
   Above all the SDK's busy mutexes: a free one is 0 in the packed data too, so
   a thread that took one in that moment took it rightly, and the data put back
   over it would let a second thread in (a test of five threads that come to
   one lock together, with such chunks packed again and again: one take in 800
   lost). Under the pack lock. */
#define KEPT_WORDS 64u
static struct {
    uint32_t at;
    uint64_t v;
} g_kept[KEPT_WORDS];

static uint32_t kept_take(const uint8_t *from)
{
    const uint64_t *w = (const uint64_t *)(const void *)from;
    uint32_t n = 0;
    for (uint32_t i = 0; i < CHUNK / 8; i++) {
        if (!w[i]) {
            continue;
        }
        if (n == KEPT_WORDS) { /* not a few microseconds' writes: fresh memory not zeroed */
            g_st.kept_full++;
            return 0;
        }
        g_kept[n].at = i;
        g_kept[n++].v = w[i];
    }
    return n;
}

static void kept_put(uint8_t *to, uint32_t n)
{
    for (uint32_t k = 0; k < n; k++) {
        const uint64_t v = g_kept[k].v;
        uint64_t mask = 0;
        for (uint32_t b = 0; b < 64; b += 8) {
            mask |= (v >> b) & 0xff ? 0xffull << b : 0;
        }
        uint64_t *w = (uint64_t *)(void *)to + g_kept[k].at;
        *w = (*w & ~mask) | v;
    }
    g_st.kept += n;
}

/* quiet: from a thread that stands in a preemption-free section of the SDK
   (o2n_pack_section_fault), whose lock others may spin for inside sections of
   their own, pinned: the kernel pauses a pinned thread only once it lets go,
   so pausing them here would wait for threads that wait for this one. The
   chunk is mapped and aliased with nobody paused (two SVCs, some
   microseconds; what others write to it then is kept, kept_take), and it is
   never packed again. Nor does it wait for the pause lock: if it is free it is
   held, so no pack pause stops this thread in the middle.
   entry: from the exception entry itself, which then sends the thread to
   o2n_pack_section_fault for anything that waits (O2N_COMMIT_ASIDE). */
/* Restores on the graphics service thread, and their ticks (frame pacing). */
static uint64_t g_svc_restores, g_svc_restore_ticks;
/* The graphics service thread's TLS address (o2n/gfx.h), set by that thread
   (gfx_service.c); defined here so the host tests of pack.c link without it. */
uint64_t g_o2n_gfx_service_tls;

static uint32_t restore_chunk(uint64_t chunk, bool fault, bool quiet, bool entry);

static uint32_t restore(uint64_t chunk, bool fault, bool quiet, bool entry)
{
    const uint64_t svc = __atomic_load_n(&g_o2n_gfx_service_tls, __ATOMIC_RELAXED);
    if (!svc || (uint64_t)(uintptr_t)armGetTls() != svc) {
        return restore_chunk(chunk, fault, quiet, entry);
    }
    const u64 t0 = armGetSystemTick();
    const uint32_t rc = restore_chunk(chunk, fault, quiet, entry);
    __atomic_add_fetch(&g_svc_restores, 1, __ATOMIC_RELAXED);
    __atomic_add_fetch(&g_svc_restore_ticks, armGetSystemTick() - t0, __ATOMIC_RELAXED);
    return rc;
}

static uint32_t restore_chunk(uint64_t chunk, bool fault, bool quiet, bool entry)
{
    O2nCommit *c = &g_o2n_commit;
    Where w;
    if (!where(chunk, false, &w)) {
        return 0;
    }
    Slot *s = w.s;
    uint32_t rc = 0;
    bool paused = false, locked = false, runs = quiet, card = false;
    const bool aside = entry && __atomic_load_n(&c->oom_aside, __ATOMIC_ACQUIRE) &&
                       !g_o2n_aside_here;
    const bool counts = c->oom_tries || g_card_pages; /* not without those switches */
    for (uint32_t tries = 0, bad = 0;; tries++) {
        if (!lock_or_aside(aside)) {
            return O2N_COMMIT_ASIDE;
        }
        if (!bit_get(w.bits, w.idx)) {
            unlock();
            return 0;
        }
        if (counts && !room_for_chunk()) {
            unlock();
            if (aside) {
                return O2N_COMMIT_ASIDE;
            }
            rc = O2N_COMMIT_RC_LIMIT;
            if (tries >= o2n_oom_tries()) {
                g_st.restore_failed++;
                return rc;
            }
            __atomic_store_n(&c->oom_want, 1, __ATOMIC_RELEASE);
            __atomic_fetch_add(&c->oom_waits, 1, __ATOMIC_RELAXED);
            svcSleepThread(O2N_COMMIT_OOM_WAIT_NS);
            continue;
        }
        /* On the card only: read and checked first, with nobody paused. So is
           one in a page read back whole and not checked yet. */
        card = on_card(s);
        if (card && aside) {
            unlock();
            return O2N_COMMIT_ASIDE;
        }
        card = card || unchecked(s);
        /* (The boot self-test wants the chunk back after a few tries all the
           same: it finds it wrong and says so.) */
        if (card && !card_fetch(chunk, s, bad != 0) && !(g_testing && bad >= CARD_AT_ONCE)) {
            unlock();
            if (++bad >= CARD_TRIES) {
                g_st.card_lost++;
                g_st.restore_failed++;
                return 0xffffu;
            }
            svcSleepThread(bad < CARD_AT_ONCE ? 0 : CARD_WAIT_NS);
            continue;
        }
        /* Not while a reclaim pass has the game paused (its resume would
           undo ours, ours its): the pass lock, then the game's threads. */
        locked = true;
        if (quiet) {
            locked = o2n_pause_trylock();
        } else if (!aside) {
            o2n_pause_lock();
        } else if (!o2n_pause_trylock()) { /* as for the lock above */
            unlock();
            return O2N_COMMIT_ASIDE;
        }
        u64 t0 = armGetSystemTick();
        if (!quiet) {
            runs = others_pause();
        }
        rc = o2n_commit_svc_map(chunk, CHUNK);
        if (!rc) {
            paused = true;
            g_st.held_ticks += quiet ? 0 : armGetSystemTick() - t0;
            break;
        }
        others_resume();
        if (locked) {
            o2n_pause_unlock();
        }
        unlock();
        if (aside && o2n_commit_rc_waits(rc)) {
            return O2N_COMMIT_ASIDE;
        }
        if (!o2n_commit_rc_waits(rc) || tries >= o2n_oom_tries()) {
            g_st.restore_failed++;
            return rc;
        }
        __atomic_store_n(&c->oom_want, 1, __ATOMIC_RELEASE);
        __atomic_fetch_add(&c->oom_waits, 1, __ATOMIC_RELAXED);
        svcSleepThread(O2N_COMMIT_OOM_WAIT_NS);
    }
    uint8_t *dst = (uint8_t *)(uintptr_t)chunk;
    bool alias = false;
    for (int t = 0; t < 2 && !alias; t++) {
        if (t) {
            uint64_t n = alias_find();
            if (!n) {
                break;
            }
            g_tmp = n;
            g_st.alias_moves++;
        }
        if (g_tmp && R_SUCCEEDED(svcMapMemory((void *)(uintptr_t)g_tmp,
                                              (void *)(uintptr_t)chunk, CHUNK))) {
            dst = (uint8_t *)(uintptr_t)g_tmp;
            alias = true;
        }
    }
    const uint32_t kept = alias && runs ? kept_take(dst) : 0;
    /* With the alias the chunk is out of reach (a touch faults and waits
       for this restore): the game runs on. Without it, it stays paused
       until the data is in. */
    if (alias && paused && !quiet) {
        others_resume();
        o2n_pause_unlock();
        paused = false;
    }
    if (!alias) {
        g_st.alias_failed++;
    }
    bool whole = true;
    if (card) {
        copy_chunk(dst, g_card_out);
        g_card_have = 0;
    } else {
        whole = unpack(s, blob(s->ref), dst);
    }
    kept_put(dst, kept);
    if (alias) {
        svcUnmapMemory((void *)(uintptr_t)g_tmp, (void *)(uintptr_t)chunk, CHUNK);
    }
    if (paused) {
        others_resume();
        if (locked) {
            o2n_pause_unlock();
        }
    }
    if (!whole) {
        g_st.restore_failed++;
    }
    g_st.raw_now -= s->len == RAW;
    units_free(s->ref, blob_bytes(s));
    s->ref = 0;
    s->len = 0;
    s->seen_s = 0;
    s->back_s = now_s() | 1;
    /* Mapped before no longer packed: a zero fill (o2n_commit_zero_fill)
       that reads neither bit would skip a chunk that is about to hold data. */
    if (w.own) {
        gb_mark(w.idx, false);
        g_st.own_now--;
        g_st.own_back++;
    } else {
        o2n_commit_mark(c, w.idx);
    }
    bit_clr(w.bits, w.idx);
    g_st.packed_now--;
    if (fault) {
        g_st.faults++;
    } else {
        g_st.ranges++;
    }
    const uint32_t packed_for =
        s->packed_s && (int32_t)(now_s() - s->packed_s) > 0 ? now_s() - s->packed_s : 0;
    const bool young = s->packed_s && packed_for < O2N_PACK_YOUNG_S;
    if (young) {
        g_young_backs++;
        g_st.young_packed_s += packed_for;
    }
    s->hot = s->packed_s && o2n_pack_hot_back(packed_for);
    g_st.hot_backs += s->hot;
    if (s->packed_s) {
        const uint32_t b = o2n_pack_gap_bucket(packed_for);
        g_st.gap[b]++;
        g_st.gap_card[b] += card;
        g_st.gap_own[b] += w.own;
        g_st.gap_first[b] += !s->backn;
    }
    g_st.card_backs += card;
    g_st.card_young_backs += card && young;
    const uint32_t burst = __atomic_load_n(&g_burst_s, __ATOMIC_RELAXED);
    const bool calm = !burst || (int32_t)(now_s() - burst) >= (int32_t)BURST_AFTER_S;
    if (s->backn < LEFT_ALONE && (s->backn + 1u != BACKOFF_GIVE_UP || calm)) {
        s->backn++;
    }
    uint32_t n = s->backn;
    if (n >= BACKOFF_GIVE_UP) {
        g_st.gave_up++;
    }
    s->until = now_s() + (30u << (n < 4 ? n - 1 : 3));
    if (quiet) {
        s->backn = LEFT_ALONE;
        g_st.quiet++;
    }
    unlock();
    return whole ? 0 : 0xffffu;
}

/* The SDK's preemption-free sections: a thread with a nonzero disable count
   (svc::ThreadLocalRegion at TLS + 0x100) that an interrupt reaches is
   pinned, and a pinned thread may call almost no SVC (the kernel takes any
   other as an undefined one and the process dies: runs 39 and 40, at
   GetThreadId in a restore from a fault in such a section). Around a
   restore the count is 0, so no interrupt pins the thread; the game's count
   comes back after. A thread pinned already (the entry sends those through
   o2n_unpin_tramp first, so only one pinned since) is resumed without the
   restore: it faults again and is let go there. Letting it go here would
   take its ReturnFromException away (run 43). In fact the kernel pins at
   every fault taken with the count set, so such a thread reaches
   o2n_pack_section_fault below, not this. */
extern uint64_t g_o2n_unpin_count;
static uint32_t g_pinned_retry;

static uint32_t restore_safe(uint64_t chunk, bool entry)
{
    volatile uint16_t *t = (volatile uint16_t *)((uint8_t *)armGetTls() + 0x100);
    uint16_t saved = t[0];
    t[0] = 0;
    if (t[1]) {
        t[0] = saved;
        g_pinned_retry++;
        return 0;
    }
    uint32_t rc = restore(chunk & ~(uint64_t)(CHUNK - 1), entry, saved != 0, entry);
    t[0] = saved;
    return rc;
}

/* From o2n_unpin_tramp (commit_asm.s): the thread faulted at far inside a
   preemption-free section, was pinned by that, and has now let itself go,
   outside the exception and on a stack of slot's. With its count at 0
   meanwhile it may call any SVC: a packed chunk comes back, what was never
   mapped or given back is mapped (as before an SVC), and the access goes
   through when it is tried again. After WhiteCoreWebUI's o2n_pack_section_fault
   (commit 2e96055 of WhiteCoreWebUI/Ounce2NX), which found the freeze this
   ends: the same fault pinning the thread for good, with a lock of the
   game's held.

   A fault this cannot help (an address of nobody's, a map that failed) comes
   right back: then the count stays at 0, so the next fault pins nobody and
   the entry's own path takes it, to its retries or the crash report. Before,
   such a thread went round for good.

   EVT168: also for a thread in no such section whose fault needs a wait (no
   memory, or packed bytes that are on the card only; commit_asm.s at 80): here
   it keeps no other fault out meanwhile, and may wait longer
   (memory_oom_wait). If that was in vain, oom_aside goes to 0, so the same
   fault ends in the entry's own path; once maps find memory again it is set
   again (o2n_oom_over). */
#define SECTION_SLOTS 64u    /* commit_asm.s UNPIN_SLOTS */
#define SECTION_FAST 8u      /* the same fault again: tried at once this often, */
#define SECTION_TRIES 2000u  /* then 100 us apart up to here */
#define SECTION_WAIT_NS 100000ll
#define SECTION_KEPT 6u
#define SECTION_AGAIN_NS 50000000ull /* "right back": within this */
static struct {
    uint64_t tls, far;
    u64 at;
    uint32_t n;
} g_sec_last[SECTION_SLOTS];
static uint64_t g_sec_faults, g_sec_stuck, g_aside_failed;
extern uint64_t g_o2n_aside_count; /* commit_asm.s */
static uint64_t g_sec_kept[SECTION_KEPT]; /* the first different chunks */
static uint64_t g_drop_zf; /* chunks dropped by zero fills */

/* Outside the exception a thread holds the pack lock, and the SDK's lock of the
   section it stands in, with no waiter's priority to carry it: the exception's
   owner inherits its waiters' (KProcess::EnterUserException), and a pinned
   thread stands above all others of the process (KThread::Pin). One of the
   game's that computes on this core would hold up every fault that needs the
   pack lock; one that comes to the SDK's lock spins for it without ever
   yielding (a busy mutex waits with WFE), for good if it is not below this
   thread, for the kernel has no time slices. So the thread runs above the
   game's while it is here. A thread that runs at another priority than its own
   (raised for a call to the graphics service, or inherited) is left as it is. */
#define ASIDE_PRIO 25 /* above the graphics service (26), below the supervisor (24) */
#define RAISED_MAX 32u
static uint64_t g_raised[RAISED_MAX]; /* TLS of threads that went back into their section so */
static uint32_t g_raised_n;

/* Its own priority, to be put back, or -1: nothing changed. */
static int32_t prio_up(void)
{
    const int32_t own = o2n_gate_own_priority(NULL);
    s32 now = -1;
    if (own <= ASIDE_PRIO || R_FAILED(svcGetThreadPriority(&now, CUR_THREAD_HANDLE)) ||
        now != own || R_FAILED(svcSetThreadPriority(CUR_THREAD_HANDLE, ASIDE_PRIO))) {
        return -1;
    }
    return own;
}

static void prio_back(int32_t own)
{
    for (uint32_t i = 0; own >= 0 && i < 4; i++) { /* again if the game changed it meanwhile */
        svcSetThreadPriority(CUR_THREAD_HANDLE, (u32)own);
        const int32_t again = o2n_gate_own_priority(NULL);
        if (again == own) {
            break;
        }
        own = again;
    }
}

/* Back into the section, whose lock the thread still holds: its priority goes
   back when the section ends (o2n_pack_section_over), for between the lower
   priority and the count another thread could take the core and spin. */
static bool prio_later(uint64_t tls)
{
    for (uint32_t i = 0; i < RAISED_MAX; i++) {
        uint64_t none = 0;
        if (__atomic_compare_exchange_n(&g_raised[i], &none, tls, false, __ATOMIC_ACQ_REL,
                                        __ATOMIC_RELAXED)) {
            __atomic_add_fetch(&g_raised_n, 1, __ATOMIC_RELEASE);
            return true;
        }
    }
    return false;
}

void o2n_pack_section_over(void)
{
    if (!__atomic_load_n(&g_raised_n, __ATOMIC_ACQUIRE)) {
        return;
    }
    const uint64_t tls = (uint64_t)(uintptr_t)armGetTls();
    for (uint32_t i = 0; i < RAISED_MAX; i++) {
        if (__atomic_load_n(&g_raised[i], __ATOMIC_RELAXED) == tls) {
            prio_back(o2n_gate_own_priority(NULL));
            __atomic_store_n(&g_raised[i], 0, __ATOMIC_RELEASE);
            __atomic_sub_fetch(&g_raised_n, 1, __ATOMIC_RELEASE);
        }
    }
}

static void section_note(uint64_t chunk)
{
    for (uint32_t i = 0; i < SECTION_KEPT; i++) {
        uint64_t v = __atomic_load_n(&g_sec_kept[i], __ATOMIC_RELAXED);
        if (v == chunk || (!v && __atomic_compare_exchange_n(&g_sec_kept[i], &v, chunk, false,
                                                             __ATOMIC_RELAXED, __ATOMIC_RELAXED))) {
            return;
        }
    }
}

void o2n_pack_section_fault(uint64_t far, uint32_t slot, uint32_t count)
{
    uint8_t *tls = armGetTls();
    volatile uint16_t *t = (volatile uint16_t *)(tls + 0x100);
    const uint16_t saved = (uint16_t)count; /* the entry took it out: t[0] is 0 */
    if (t[1]) { /* pinned all the same: it faults again, and comes back here */
        t[0] = saved;
        __atomic_add_fetch(&g_pinned_retry, 1, __ATOMIC_RELAXED);
        return;
    }
    const int32_t prio = prio_up();
    const uint64_t chunk = far & ~(uint64_t)(CHUNK - 1);
    uint32_t n = 0;
    if (slot < SECTION_SLOTS) { /* the slot is this thread's until the trap */
        const u64 now = armGetSystemTick();
        const bool same = g_sec_last[slot].tls == (uint64_t)(uintptr_t)tls &&
                          g_sec_last[slot].far == far &&
                          armTicksToNs(now - g_sec_last[slot].at) < SECTION_AGAIN_NS;
        n = same ? g_sec_last[slot].n + 1 : 0;
        g_sec_last[slot].at = now;
        g_sec_last[slot].tls = (uint64_t)(uintptr_t)tls;
        g_sec_last[slot].far = far;
        g_sec_last[slot].n = n;
    }
    if (!n && saved) {
        __atomic_add_fetch(&g_sec_faults, 1, __ATOMIC_RELAXED);
        section_note(chunk);
    } else if (n > SECTION_FAST) {
        svcSleepThread(SECTION_WAIT_NS);
    }
    uint32_t rc = g_on ? restore(chunk, true, saved != 0, false) : 0;
    if (!rc) {
        rc = o2n_gate_commit(chunk, CHUNK);
    }
    if (rc) {
        __atomic_add_fetch(&g_aside_failed, 1, __ATOMIC_RELAXED);
        __atomic_store_n(&g_o2n_commit.oom_aside, 0, __ATOMIC_RELEASE);
    }
    if (rc || n > SECTION_TRIES) {
        __atomic_add_fetch(&g_sec_stuck, 1, __ATOMIC_RELAXED);
        prio_back(prio);
        return;
    }
    if (prio >= 0 && !(saved && prio_later((uint64_t)(uintptr_t)tls))) {
        prio_back(prio);
    }
    t[0] = saved;
}

/* ---- for the boot self-test (packtest.c), before the game runs */

void o2n_pack_test_begin(void)
{
    g_testing = true;
    g_cold_s = 0;    /* a chunk's second read may pack it, however soon */
    g_room.keep = 0; /* a store page that runs empty is unmapped */
}

bool o2n_pack_test_on_card(uint64_t chunk)
{
    Where w;
    return where(chunk, false, &w) && bit_get(w.bits, w.idx) && on_card(w.s);
}

bool o2n_pack_test_end(uint64_t chunk, uint32_t n, O2nPackTest *t)
{
    *t = (O2nPackTest){.wrote = g_st.card_wrote,
                       .reads = g_st.card_reads,
                       .read_max_us = armTicksToNs(g_st.card_read_max) / 1000u,
                       .aside = g_o2n_aside_count,
                       .unpinned = g_o2n_unpin_count,
                       .bad_reads = (uint32_t)g_st.card_bad,
                       .write_rc = g_st.card_write_rc,
                       .read_rc = g_st.card_read_rc,
                       .no_alias = (uint32_t)g_st.alias_failed};
    for (uint32_t i = 0; i < n; i++) {
        Where w;
        if (where(chunk + (uint64_t)i * CHUNK, false, &w)) {
            *w.s = (Slot){0};
        }
    }
    const bool empty = !g_room.pages && !g_room.units;
    for (uint64_t p = 0; p < g_room.top; p++) {
        g_room.at[p] = 0;
    }
    g_room.top = empty ? 0 : g_room.top;
    g_room.keep = STORE_SPARE;
    g_room.open[0] = g_room.open[1] = g_room.open_raw = 0;
    g_cold_s = g_steady_cold_s;
    g_testing = false;
    /* From here on the counts are the game's (also without the fault of
       reclaim.c's section self-test, which EVT167's status lines took for one of
       the game's). */
    g_st = (__typeof__(g_st)){0};
    g_log.runs = g_log.seq = g_log.fresh = g_log.holes = g_log.wraps = 0;
    for (uint32_t i = 0; i < SECTION_SLOTS; i++) {
        g_sec_last[i] = (__typeof__(g_sec_last[0])){0};
    }
    for (uint32_t i = 0; i < SECTION_KEPT; i++) {
        g_sec_kept[i] = 0;
    }
    g_sec_faults = g_sec_stuck = g_aside_failed = g_drop_zf = g_card_have = 0;
    g_o2n_aside_count = g_o2n_unpin_count = 0;
    g_pinned_retry = g_card_fails = 0;
    g_young_backs = 0;
    return empty;
}

void o2n_pack_aside_off(void)
{
    O2nCommit *c = &g_o2n_commit;
    g_card_pages = 0;
    c->oom_tries = 0;
    __atomic_store_n(&c->oom_aside, 0, __ATOMIC_RELEASE);
}

uint32_t o2n_pack_fault(uint64_t chunk)
{
    return restore_safe(chunk, true);
}

uint32_t o2n_pack_own_fault(uint64_t chunk)
{
    return restore_safe(chunk, true);
}

uint32_t o2n_pack_restore_one(uint64_t chunk)
{
    return restore_safe(chunk, false);
}

/* Calls fn for every packed chunk [addr, addr + size) touches (whole: the
   chunks it covers whole only), in either space. */
static uint32_t each_packed(uint64_t addr, uint64_t size, bool whole,
                            uint32_t (*fn)(uint64_t chunk))
{
    if (!g_on || !size) {
        return 0;
    }
    uint64_t end = addr + size < addr ? UINT64_MAX : addr + size;
    uint64_t lo = whole ? (addr + CHUNK - 1) & ~(uint64_t)(CHUNK - 1)
                        : addr & ~(uint64_t)(CHUNK - 1);
    uint64_t hi = whole ? end & ~(uint64_t)(CHUNK - 1) : end;
    const O2nCommit *c = &g_o2n_commit;
    /* The two spaces' bounds, so a large range costs no slot lookups outside
       them. */
    uint64_t sp[2][2] = {{c->base, c->base + (g_nchunks << 16)},
                         {g_obase, g_own ? g_obase + (g_onchunks << 16) : g_obase}};
    for (int k = 0; k < 2; k++) {
        uint64_t a = lo > sp[k][0] ? lo : sp[k][0];
        uint64_t b = hi < sp[k][1] ? hi : sp[k][1];
        uint64_t *bits = k ? g_o2n_pack_own_bits : g_o2n_pack_bits;
        if (!bits) {
            continue;
        }
        for (; a < b; a += CHUNK) {
            uint64_t idx = (a - sp[k][0]) >> 16;
            if (bit_get(bits, idx)) {
                uint32_t rc = fn(a);
                if (rc) {
                    return rc;
                }
            }
        }
    }
    return 0;
}

uint32_t o2n_pack_restore_range(uint64_t addr, uint64_t size)
{
    return each_packed(addr, size, false, o2n_pack_restore_one);
}

static uint32_t discard_one(uint64_t chunk)
{
    Where w;
    if (!where(chunk, false, &w)) {
        return 0;
    }
    lock();
    if (bit_get(w.bits, w.idx)) {
        g_st.raw_now -= w.s->len == RAW;
        units_free(w.s->ref, blob_bytes(w.s));
        w.s->ref = 0;
        w.s->len = 0;
        w.s->seen_s = 0;
        w.s->back_s = now_s() | 1;
        w.s->hot = 0; /* the game let its bytes go: no sign of use */
        bit_clr(w.bits, w.idx);
        g_st.packed_now--;
        if (w.own) {
            g_st.own_now--;
        }
        g_st.discards++;
    }
    unlock();
    return 0;
}

/* The crash log's note on a register that points into a packable space:
   what packing did to its chunk. No lock (the crashed thread may hold it):
   the fields are read as they are. */
void o2n_pack_crash_note(const char *name, uint64_t addr)
{
    Where w;
    if (!g_on || !where(addr & ~(uint64_t)(CHUNK - 1), false, &w)) {
        return;
    }
    const Slot *s = w.s;
    uint32_t now = now_s();
    bool packed = bit_get(w.bits, w.idx);
    if (!packed && !s->packn) {
        O2N_ERR("  pack: %s 0x%lx (%s chunk) was never packed", name, (unsigned long)addr,
                w.own ? "own" : "lazy");
        return;
    }
    O2N_ERR("  pack: %s 0x%lx (%s chunk 0x%lx): %s; packed %u times, last %ld s ago; came back "
            "%u times, last %ld s ago; read for packing %ld s ago (now %u s)",
            name, (unsigned long)addr, w.own ? "own" : "lazy",
            (unsigned long)(addr & ~(uint64_t)(CHUNK - 1)), packed ? "PACKED NOW" : "mapped",
            s->packn, s->packed_s ? (long)(now - s->packed_s) : -1L, s->backn,
            s->back_s ? (long)(now - s->back_s) : -1L, s->seen_s ? (long)(now - s->seen_s) : -1L,
            now);
}

void o2n_pack_discard(uint64_t chunk)
{
    if (g_on) {
        g_drop_zf++;
        (void)discard_one(chunk & ~(uint64_t)(CHUNK - 1));
    }
}

uint32_t o2n_pack_unmap_ahead(uint64_t addr, uint64_t size)
{
    if (!g_own || !size) {
        return 0;
    }
    /* The chunks it covers whole lose their data with the unmap; the edges
       it covers in part keep the rest, so they come back first. */
    (void)each_packed(addr, size, true, discard_one);
    uint64_t end = addr + size;
    uint32_t rc = 0;
    if (addr & (CHUNK - 1)) {
        rc = o2n_pack_restore_range(addr, 1);
    }
    if (!rc && (end & (CHUNK - 1))) {
        rc = o2n_pack_restore_range(end - 1, 1);
    }
    return rc;
}

void o2n_pack_bytes(uint64_t *lazy, uint64_t *own, uint64_t *store)
{
    const uint64_t all = g_st.packed_now, o = g_st.own_now;
    *own = o * CHUNK;
    *lazy = (all > o ? all - o : 0) * CHUNK;
    *store = g_room.pages * CHUNK;
}

/* Units taken in mapped pages. No lock: a count for the log. */
void o2n_pack_frame_totals(O2nPackFrameTotals *t)
{
    t->restores = __atomic_load_n(&g_st.faults, __ATOMIC_RELAXED) +
                  __atomic_load_n(&g_st.ranges, __ATOMIC_RELAXED);
    t->held_ticks = __atomic_load_n(&g_st.held_ticks, __ATOMIC_RELAXED);
    t->card_reads = __atomic_load_n(&g_st.card_reads, __ATOMIC_RELAXED);
    t->card_read_ticks = __atomic_load_n(&g_st.card_read_ticks, __ATOMIC_RELAXED);
    t->card_write_ticks = __atomic_load_n(&g_st.card_write_ticks, __ATOMIC_RELAXED);
    t->svc_restores = __atomic_load_n(&g_svc_restores, __ATOMIC_RELAXED);
    t->svc_restore_ticks = __atomic_load_n(&g_svc_restore_ticks, __ATOMIC_RELAXED);
    t->packs = __atomic_load_n(&g_st.packs, __ATOMIC_RELAXED);
    t->young_backs = __atomic_load_n(&g_young_backs, __ATOMIC_RELAXED);
    t->card_runs = __atomic_load_n(&g_st.card_runs, __ATOMIC_RELAXED);
    t->card_hits = __atomic_load_n(&g_st.card_hits, __ATOMIC_RELAXED);
    t->card_backs = __atomic_load_n(&g_st.card_backs, __ATOMIC_RELAXED);
    t->card_young_backs = __atomic_load_n(&g_st.card_young_backs, __ATOMIC_RELAXED);
    t->young_packed_s = __atomic_load_n(&g_st.young_packed_s, __ATOMIC_RELAXED);
    t->warm_packs = __atomic_load_n(&g_st.warm_packs, __ATOMIC_RELAXED);
}

void o2n_pack_gap_totals(O2nPackGapTotals *t)
{
    for (uint32_t i = 0; i < O2N_PACK_GAP_BUCKETS; i++) {
        t->gap[i] = __atomic_load_n(&g_st.gap[i], __ATOMIC_RELAXED);
        t->card[i] = __atomic_load_n(&g_st.gap_card[i], __ATOMIC_RELAXED);
        t->own[i] = __atomic_load_n(&g_st.gap_own[i], __ATOMIC_RELAXED);
        t->first[i] = __atomic_load_n(&g_st.gap_first[i], __ATOMIC_RELAXED);
    }
    t->hot_backs = __atomic_load_n(&g_st.hot_backs, __ATOMIC_RELAXED);
    t->guard_held = __atomic_load_n(&g_st.guard_held, __ATOMIC_RELAXED);
}

void o2n_pack_card_stats(O2nPackCardStats *t)
{
    t->wrote = g_st.card_wrote;
    t->wrote_ahead = g_st.card_ahead_wrote;
    t->writes = g_st.card_writes;
    t->write_ticks = g_st.card_write_ticks;
    t->write_max = g_st.card_write_max;
    t->read_bytes = __atomic_load_n(&g_st.card_read_bytes, __ATOMIC_RELAXED);
    t->reads = __atomic_load_n(&g_st.card_reads, __ATOMIC_RELAXED);
    t->read_ticks = __atomic_load_n(&g_st.card_read_ticks, __ATOMIC_RELAXED);
    t->freed_ram = __atomic_load_n(&g_room.freed_ram, __ATOMIC_RELAXED) * UNIT;
    t->freed_both = __atomic_load_n(&g_room.freed_both, __ATOMIC_RELAXED) * UNIT;
    t->freed_card = __atomic_load_n(&g_room.freed_card, __ATOMIC_RELAXED) * UNIT;
    t->reopened = __atomic_load_n(&g_room.reopened, __ATOMIC_RELAXED);
}

uint64_t o2n_pack_take_card_read_max(void)
{
    return __atomic_exchange_n(&g_card_read_frame_max, 0, __ATOMIC_RELAXED);
}

static uint64_t units_in_ram(void)
{
    uint64_t n = 0;
    for (uint64_t p = 0; p < g_room.top; p++) {
        n += g_room.mapped[p] != O2N_PSTORE_CARD ? g_room.used[p] : 0;
    }
    return n;
}

static unsigned long ms_of(u64 ticks)
{
    return (unsigned long)(armTicksToNs(ticks) / 1000000ull);
}

static void card_log(bool final)
{
    if (!g_card_pages || (!g_st.card_writes && !final)) {
        return;
    }
    O2N_INFO_LONG("memory pack card: %lu MiB of the store in memory are on the card too, %lu MiB "
                  "only there (of %lu MiB of file); written %lu MiB in %lu writes, %lu ms, the "
                  "longest %lu ms (%lu failed, last 0x%x); dropped from memory %lu MiB in %lu "
                  "times (%lu unmaps refused); read back %lu KiB in %lu reads, %lu ms, the longest "
                  "%lu ms (%lu bad and read again, last 0x%x; %lu chunks lost)",
                  (unsigned long)((g_room.both * CHUNK) >> 20),
                  (unsigned long)((g_room.carded * CHUNK) >> 20),
                  (unsigned long)((g_card_pages * CHUNK) >> 20),
                  (unsigned long)(g_st.card_wrote >> 20), (unsigned long)g_st.card_writes,
                  ms_of(g_st.card_write_ticks), ms_of(g_st.card_write_max),
                  (unsigned long)g_st.card_write_failed, g_st.card_write_rc,
                  (unsigned long)(g_st.card_dropped >> 20), (unsigned long)g_st.card_drops,
                  (unsigned long)g_st.card_drop_failed,
                  (unsigned long)(g_st.card_read_bytes >> 10), (unsigned long)g_st.card_reads,
                  ms_of(g_st.card_read_ticks), ms_of(g_st.card_read_max),
                  (unsigned long)g_st.card_bad, g_st.card_read_rc, (unsigned long)g_st.card_lost);
    O2N_INFO_LONG("memory pack card: %lu MiB of that written in long writes while a scene loaded, "
                  "in %lu ms; %lu MiB wait to be written; %lu MiB packed now do not compress and "
                  "lie there whole (%lu such chunks in all, %lu times one waited for the card)",
             (unsigned long)(g_st.card_fast_wrote >> 20), ms_of(g_st.card_fast_ticks),
             (unsigned long)((o2n_pstore_waiting(&g_room) * CHUNK) >> 20),
             (unsigned long)((g_st.raw_now * CHUNK) >> 20), (unsigned long)g_st.raws,
             (unsigned long)g_st.raw_later);
    /* What one run needs to show the layout's and the reads' effect. */
    O2nPackcardIoStats io;
    o2n_packcard_io_stats(&io);
    O2N_INFO_LONG("memory pack card: layout %s: %lu MiB written in %lu I/Os of %lu KiB on average "
                  "(%lu under 128 KiB, %lu under 512 KiB, %lu of 512 KiB or more; %lu ms, the "
                  "longest %lu ms), %lu MiB of them (%lu I/Os) where the one before ended; "
                  "slots: %lu runs, %lu at the head, %lu in empty segments, %lu in holes, %lu "
                  "wraps, %lu of %lu segments empty, %lu MiB taken",
                  g_room.slot ? "log" : "scatter", (unsigned long)(io.bytes >> 20),
                  (unsigned long)io.ios, (unsigned long)(io.ios ? (io.bytes >> 10) / io.ios : 0),
                  (unsigned long)io.small, (unsigned long)io.mid, (unsigned long)io.big,
                  ms_of(io.ticks), ms_of(io.max_ticks), (unsigned long)(io.seq_bytes >> 20),
                  (unsigned long)io.seq_ios, (unsigned long)g_log.runs, (unsigned long)g_log.seq,
                  (unsigned long)g_log.fresh, (unsigned long)g_log.holes,
                  (unsigned long)g_log.wraps,
                  (unsigned long)(g_room.slot ? o2n_cardlog_empty_segs(&g_log) : 0),
                  (unsigned long)(g_room.slot ? g_log.nsegs : 0),
                  (unsigned long)(((uint64_t)g_log.taken * CHUNK) >> 20));
    O2N_INFO_LONG("memory pack card: read back %s: %lu runs of pages whole (%lu pages, %lu ms), "
                  "%lu chunks came from them with no read of their own, %lu did not check out "
                  "(their pages back to the card only), %lu pages read alone for want of memory "
                  "or a map; %lu chunks came back from the card, %lu of them within %u s of their "
                  "packing; %lu chunks packed warm (to the card last)",
                  g_card_read == O2N_PACK_READ_PAGE ? "with whole pages" : "chunk by chunk",
                  (unsigned long)g_st.card_runs, (unsigned long)g_st.card_run_pages,
                  ms_of(g_st.card_run_ticks), (unsigned long)g_st.card_hits,
                  (unsigned long)g_st.card_unread, (unsigned long)g_st.card_run_skipped,
                  (unsigned long)g_st.card_backs, (unsigned long)g_st.card_young_backs,
                  O2N_PACK_YOUNG_S, (unsigned long)g_st.warm_packs);
    if (io.commits) {
        O2N_INFO("memory pack card: cache commits: %lu (%lu forced), %lu ms total, longest %lu ms, "
                 "longest read during commit %lu ms",
                 (unsigned long)io.commits, (unsigned long)io.commit_forced,
                 ms_of(io.commit_ticks), ms_of(io.commit_max_ticks),
                 ms_of(io.commit_read_max_ticks));
    }
}

void o2n_pack_log(bool final)
{
    if (!g_on || (!g_st.packs && !final)) {
        return;
    }
    O2N_INFO_LONG("memory packing: %lu MiB packed now (%lu MiB of it the game's own memory) in %lu "
             "MiB of store (%lu packs in all, %lu of the game's own memory; packed to %lu%%); "
             "came back: %lu by touch, %lu for an SVC or a pool (%lu of the game's own); %lu "
             "dropped; %lu left for good; %u own segments (%lu failed)",
             (unsigned long)((g_st.packed_now * CHUNK) >> 20),
             (unsigned long)((g_st.own_now * CHUNK) >> 20),
             (unsigned long)((g_room.pages * CHUNK) >> 20), (unsigned long)g_st.packs,
             (unsigned long)g_st.own_packs,
             (unsigned long)(g_st.raw ? g_st.comp * 100 / g_st.raw : 0),
             (unsigned long)g_st.faults, (unsigned long)g_st.ranges,
             (unsigned long)g_st.own_back, (unsigned long)g_st.discards,
             (unsigned long)g_st.gave_up, g_osegs, (unsigned long)g_st.oseg_failed);
    O2N_INFO("memory packing:   %lu not worth it or changing, %lu changed before the pause, %lu "
             "cancelled, %lu unmaps refused, %lu restores failed, %lu without the alias (moved "
             "%lu times, now 0x%lx), %lu store pages refused; %lu unreadable, %lu no plain "
             "memory at the pause",
             (unsigned long)g_st.rejects, (unsigned long)g_st.changed,
             (unsigned long)g_st.cancels, (unsigned long)g_st.unmap_failed,
             (unsigned long)g_st.restore_failed, (unsigned long)g_st.alias_failed,
             (unsigned long)g_st.alias_moves, (unsigned long)g_tmp,
             (unsigned long)g_st.page_failed, (unsigned long)g_st.unreadable,
             (unsigned long)g_st.not_plain);
    const uint64_t raw = g_st.packed_now * CHUNK, store = g_room.pages * CHUNK;
    const uint64_t lazy = (g_st.packed_now - g_st.own_now) * CHUNK;
    O2N_INFO("memory packing:   %lu MiB won now (packed less its store); %lu MiB packed of the "
             "lazy heap, %lu MiB of it still mapped (%s)",
             (unsigned long)((raw > store ? raw - store : 0) >> 20), (unsigned long)(lazy >> 20),
             (unsigned long)(o2n_commit_bytes(&g_o2n_commit) >> 20),
             o2n_pack_lazy_on() ? "packed too" : "left out: memory_pack = own");
    if (g_sec_faults || g_sec_stuck || g_st.ran_on) {
        O2N_INFO_LONG("memory packing:   %lu faults inside the SDK's preemption-free sections "
                 "served (%lu of them packed chunks, never packed again; %lu left to the crash "
                 "path); %lu times a thread in one ran on while a chunk came back; %lu words "
                 "written meanwhile kept (%lu times too many); first chunks 0x%lx, 0x%lx, 0x%lx, "
                 "0x%lx",
                 (unsigned long)g_sec_faults, (unsigned long)g_st.quiet,
                 (unsigned long)g_sec_stuck, (unsigned long)g_st.ran_on,
                 (unsigned long)g_st.kept, (unsigned long)g_st.kept_full,
                 (unsigned long)g_sec_kept[0],
                 (unsigned long)g_sec_kept[1], (unsigned long)g_sec_kept[2],
                 (unsigned long)g_sec_kept[3]);
    }
    if (g_st.held_set) {
        O2N_INFO("memory packing:   %lu pauses of a thread whose preemption count stays set "
                 "while it does not run",
                 (unsigned long)g_st.held_set);
    }
    card_log(final);
    if (g_o2n_aside_count || g_aside_failed) {
        O2N_INFO("memory packing:   %lu faults waited for memory or the card outside the exception, "
                 "%lu of them in vain; %lu tries left out with nothing free",
                 (unsigned long)__atomic_load_n(&g_o2n_aside_count, __ATOMIC_RELAXED),
                 (unsigned long)__atomic_load_n(&g_aside_failed, __ATOMIC_RELAXED),
                 (unsigned long)g_st.no_room);
    }
    const uint64_t in_ram = units_in_ram();
    O2N_INFO("memory packing:   restores kept the game paused %lu ms in all; %u restores put "
             "off for a pinned thread, %lu pinned threads let go at the entry; %lu dropped by "
             "zero fills, %lu by unmaps; the store's pages are %lu%% full, %u more empty",
             (unsigned long)(armTicksToNs(g_st.held_ticks) / 1000000ull), (unsigned)g_pinned_retry,
             (unsigned long)__atomic_load_n(&g_o2n_unpin_count, __ATOMIC_RELAXED),
             (unsigned long)g_drop_zf, (unsigned long)(g_st.discards - g_drop_zf),
             (unsigned long)(g_room.pages > g_room.spare
                                 ? in_ram * 100 /
                                       ((g_room.pages - g_room.spare) * O2N_PSTORE_UPP)
                                 : 0),
             (unsigned)g_room.spare);
}

void o2n_pack_log_stage(uint64_t ns, uint64_t scanned, uint64_t read, uint32_t ready,
                        uint64_t packed_bytes, uint32_t pauses, bool store_full)
{
    uint64_t k = ++g_st.stages;
    if (k > 40 && k % 25) {
        return;
    }
    O2N_INFO_LONG("memory packing: stage %lu: %lu ms, %lu chunks passed, %lu read, %u ready, %lu MiB "
             "packed in %u pauses%s; now %lu MiB packed (%lu own) in %lu MiB of store; in all "
             "%lu first reads or changed, %lu not cold yet, %lu not worth it, %lu changed "
             "before the pause, %lu unreadable, %lu came back (%lu by touch)",
             (unsigned long)k, (unsigned long)(ns / 1000000ull), (unsigned long)scanned,
             (unsigned long)read, ready, (unsigned long)(packed_bytes >> 20), pauses,
             store_full ? " (the store refused room)" : "",
             (unsigned long)((g_st.packed_now * CHUNK) >> 20),
             (unsigned long)((g_st.own_now * CHUNK) >> 20),
             (unsigned long)((g_room.pages * CHUNK) >> 20), (unsigned long)g_st.noted,
             (unsigned long)g_st.young, (unsigned long)g_st.rejects,
             (unsigned long)g_st.changed, (unsigned long)g_st.unreadable,
             (unsigned long)(g_st.faults + g_st.ranges), (unsigned long)g_st.faults);
}

/* ---- drops against pack pauses (seq_cst: each side sets its flag, then
   reads the other's) */

static uint32_t g_pausing, g_droppers;

bool o2n_pack_drop_enter(void)
{
    __atomic_add_fetch(&g_droppers, 1, __ATOMIC_SEQ_CST);
    if (__atomic_load_n(&g_pausing, __ATOMIC_SEQ_CST)) {
        __atomic_sub_fetch(&g_droppers, 1, __ATOMIC_SEQ_CST);
        return false;
    }
    return true;
}

void o2n_pack_drop_leave(void)
{
    __atomic_sub_fetch(&g_droppers, 1, __ATOMIC_SEQ_CST);
}

bool o2n_pack_pause_begin(void)
{
    __atomic_store_n(&g_pausing, 1, __ATOMIC_SEQ_CST);
    for (uint32_t i = 0; __atomic_load_n(&g_droppers, __ATOMIC_SEQ_CST); i++) {
        if (i >= 200) { /* 20 ms */
            __atomic_store_n(&g_pausing, 0, __ATOMIC_SEQ_CST);
            return false;
        }
        svcSleepThread(100000);
    }
    return true;
}

void o2n_pack_locks(uint32_t *lock, uint32_t *pausing, uint32_t *droppers)
{
    *lock = __atomic_load_n(&g_lock, __ATOMIC_ACQUIRE);
    *pausing = __atomic_load_n(&g_pausing, __ATOMIC_ACQUIRE);
    *droppers = __atomic_load_n(&g_droppers, __ATOMIC_ACQUIRE);
}

void o2n_pack_pause_end(void)
{
    __atomic_store_n(&g_pausing, 0, __ATOMIC_SEQ_CST);
}

/* ---- o2n-local: what other files of this fork still call -------------------- */

/* The swap file is off since EVT168 (swap.c o2n_swap_set): nothing to spill. */
bool o2n_pack_spill_take(uint8_t *buf, uint32_t *len, uint32_t *slot, uint64_t *chunk,
                         uint32_t *gen)
{
    (void)buf, (void)len, (void)slot, (void)chunk, (void)gen;
    return false;
}

void o2n_pack_spill_done(uint64_t chunk, uint32_t gen, uint32_t slot, bool written)
{
    (void)chunk, (void)gen, (void)slot, (void)written;
}

/* The pinned-thread checks were off already (the word read was not the
   kernel's); EVT169 brings a pinned thread's memory in on its own. */
bool o2n_thread_may_pause(Handle h)
{
    (void)h;
    return true;
}

void o2n_thread_tls_note(Handle h, uint64_t tls)
{
    (void)h, (void)tls;
}

bool o2n_thread_in_section(Handle h)
{
    (void)h;
    return false;
}

/* The counters the stall snapshot writes (boot.c o2n_wd_snapshot), read
   without the lock. */
int o2n_pack_snap_counts(char *out, unsigned size)
{
    return snprintf(out, size,
                    "pack: faults %lu, restore failed %lu, packs %lu, packed now %lu MiB; card "
                    "reads %lu, card lost %lu, card writes %lu; unpins %lu; pack lock %u\n",
                    (unsigned long)g_st.faults, (unsigned long)g_st.restore_failed,
                    (unsigned long)g_st.packs, (unsigned long)(g_st.packed_now >> 20),
                    (unsigned long)g_st.card_reads, (unsigned long)g_st.card_lost,
                    (unsigned long)g_st.card_writes,
                    (unsigned long)__atomic_load_n(&g_o2n_unpin_count, __ATOMIC_RELAXED),
                    __atomic_load_n(&g_lock, __ATOMIC_RELAXED));
}
