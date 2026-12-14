#include <stdio.h>
/* Packed memory: see o2n/pack.h.

   o2n_pack_fault and o2n_pack_own_fault run in the exception entry, on its
   own stack, while the faulting thread may hold any lock of the runtime's
   but this file's: so this file uses general registers only (the entry
   saves no SIMD state), copies by hand (no libc), and logs nothing from the
   restore paths. */
#pragma GCC target("general-regs-only")
#pragma GCC optimize("no-tree-loop-distribute-patterns")

#include <switch.h>

#include <stdlib.h>

#include "o2n/commit.h"
#include "o2n/commit_boot.h"
#include "o2n/gate.h"
#include "o2n/gfx.h"
#include "o2n/giveback.h"
#include "o2n/log.h"
#include "o2n/pack.h"
#include "o2n/packstore.h"
#include "o2n/reclaim.h"
#include "o2n/swap.h"

#define CHUNK 0x10000u
#define UNIT O2N_PSTORE_UNIT
#define MAX_PACKED (48u * 1024u) /* kept packed only below this */
#define BACKOFF_GIVE_UP 5
#define REJECT_SECONDS 300u

uint64_t *g_o2n_pack_bits;
uint64_t *g_o2n_pack_own_bits;
/* The exception entry's stack for o2n_pack_fault (the kernel lets one
   thread at a time into a user exception). */
uint8_t g_o2n_pack_stack[16384] __attribute__((aligned(16)));

/* What a chunk's packing keeps: its store blob, how often it came back, when
   it may be packed again and what an earlier read found. */
typedef struct {
    uint32_t ref;    /* store unit + 1, or 0 */
    uint16_t len;    /* compressed bytes */
    uint8_t backn;   /* times it came back */
    uint8_t packn;   /* times it was packed (crash notes) */
    uint32_t until;  /* not packed again before this (seconds) */
    uint32_t seen_s; /* since when seen holds (seconds), 0 never read */
    uint64_t seen;   /* the hash an earlier read found */
    uint32_t packed_s; /* when it was last packed (seconds), 0 never */
    uint32_t back_s;   /* when it last came back or was dropped (seconds), 0 never */
    uint32_t spill;    /* swap file slot + 1 its packed data is in (o2n/swap.h), or 0 */
    uint32_t gen;      /* counts its commits: a spill or a swap read of an older one is stale */
} Slot;

static uint32_t g_lock;
static uint64_t g_nchunks;
static Slot *g_lslot; /* the lazy heap's chunks */
/* The game's own memory (o2n/giveback.h covered range): slots in segments
   of OSEG chunks, made by the supervisor as it first reads a segment. */
#define OSEG_SHIFT 14u
#define OSEG (1u << OSEG_SHIFT)
#define OSEG_MAX 64u
static Slot *g_oseg[OSEG_MAX];
static uint64_t g_obase, g_onchunks;
static uint32_t g_osegs;
static bool g_own;
static uint64_t g_store;
static O2nPackStore g_room; /* the store's pages and units (o2n/packstore.h) */
/* Empty store pages kept mapped: a batch (reclaim.c PACK_BATCH, 48 chunks of
   MAX_PACKED at most) fits in 36, whatever is free. */
#define STORE_SPARE 64u
extern uint32_t g_section_aborts;
static uint32_t g_quiet_restores; /* restores without pausing the game (restore quiet) */
static uint64_t g_tmp; /* a stack-region alias for restores */
static bool g_on;

static struct {
    uint64_t packed_now, own_now, packs, faults, ranges, discards, cancels,
        rejects, changed, unmap_failed, restore_failed, alias_failed, page_failed, raw, comp,
        gave_up, unreadable, not_plain, noted, young, stages, own_packs, own_back, alias_moves,
        held_ticks, spilled_now, spills, swap_backs, swap_failed, spill_failed, ring_full, urgent,
        quiet, ran_on, held_set, kept, kept_full;
} g_st;

/* Swap (o2n/swap.h): the file's slots, a bit each (under the pack lock), and the
   committed chunks the spill thread has yet to move. */
static uint64_t *g_swap_bits;
static uint32_t g_swap_slots, g_swap_cur;
#define RING 16384u
static uint64_t g_ring[RING];
static uint32_t g_ring_head, g_ring_tail;

/* Locked. A free slot + 1, or 0. */
static uint32_t swap_alloc(void)
{
    for (uint32_t k = 0; k < g_swap_slots; k++) {
        uint32_t i = g_swap_cur + k;
        if (i >= g_swap_slots) {
            i -= g_swap_slots;
        }
        if (!((g_swap_bits[i / 64] >> (i % 64)) & 1)) {
            g_swap_bits[i / 64] |= 1ull << (i % 64);
            g_swap_cur = i + 1 < g_swap_slots ? i + 1 : 0;
            return i + 1;
        }
    }
    return 0;
}

/* Locked. */
static void swap_free(uint32_t slot1)
{
    uint32_t i = slot1 - 1;
    g_swap_bits[i / 64] &= ~(1ull << (i % 64));
}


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

/* Locked. Returns a unit + 1, or 0. */
static uint32_t units_alloc(uint32_t k)
{
    uint32_t ref = o2n_pstore_alloc(&g_room, k);
    g_st.page_failed += !ref;
    return ref;
}

/* Locked. */
static void units_free(uint32_t ref, uint32_t bytes)
{
    o2n_pstore_free(&g_room, ref, (bytes + UNIT - 1) / UNIT);
}

/* A paused thread may hold the lock: then not now. */
void o2n_pack_store_fill(void)
{
    if (g_on && trylock()) {
        o2n_pstore_fill(&g_room);
        unlock();
    }
}

static inline const uint8_t *blob(uint32_t ref)
{
    return (const uint8_t *)(uintptr_t)(g_store + (uint64_t)(ref - 1) * UNIT);
}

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
        if (!make || g_osegs >= OSEG_MAX) {
            return false;
        }
        s = calloc(OSEG, sizeof(Slot));
        if (!s) {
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
    if (!bits || !g_lslot || !g_room.bits || !g_room.used || !g_room.mapped) {
        O2N_ERR("memory packing: off (no memory for its tables)");
        return false;
    }
    g_room.npages = npages;
    g_room.keep = STORE_SPARE;
    g_room.map = store_map;
    g_room.unmap = store_unmap;
    g_store = store;
    virtmemLock();
    void *t = virtmemFindStack(CHUNK, 0x4000);
    if (t && virtmemAddReservation(t, CHUNK)) {
        g_tmp = (uint64_t)(uintptr_t)t;
    }
    virtmemUnlock();
    __atomic_store_n(&g_o2n_pack_bits, bits, __ATOMIC_RELEASE);
    g_on = true;
    uint32_t slots = o2n_swap_start();
    if (slots) {
        uint64_t *sb = calloc((slots + 63) / 64, 8);
        if (sb) {
            g_swap_bits = sb;
            __atomic_store_n(&g_swap_slots, slots, __ATOMIC_RELEASE);
        } else {
            O2N_ERR("memory swap: off (no memory for its slot bits)");
        }
    }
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

static bool g_urgent; /* o2n-local: see o2n_pack_prepare */

void o2n_pack_set_urgent(bool on)
{
    __atomic_store_n(&g_urgent, on, __ATOMIC_RELAXED);
}

bool o2n_pack_candidate(uint64_t chunk)
{
    Where w;
    if (!g_on || !where(chunk, true, &w) || (!w.own && g_lazy_off) || bit_get(w.bits, w.idx) ||
        w.s->ref || w.s->spill) {
        return false;
    }
    return w.s->backn < BACKOFF_GIVE_UP && now_s() >= w.s->until;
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
       waiting there for memory holds (the exception entry). */
    if (!plain_chunk(chunk)) {
        s->until = now_s() + 30u;
        g_st.unreadable++;
        return 0;
    }
    /* The bytes may change while they are copied: the commit hashes the
       chunk again with the game paused, and packs it only if it matches
       the copy. */
    if (o2n_safe_copy(g_copy, (const void *)(uintptr_t)chunk, CHUNK)) {
        s->until = now_s() + REJECT_SECONDS;
        g_st.unreadable++;
        return 0;
    }
    uint64_t h = hash64k(g_copy);
    /* Cold: the same bytes as a read at least O2N_PACK_COLD_SECONDS ago
       (a chunk the game writes is left alone; one it restores starts over). */
    uint32_t t = now_s();
    /* o2n-local: memory nearly gone with the swap on (o2n_pack_set_urgent): a
       scene load writes everything fresh, so nothing is cold and the game runs
       out (Kokiri Forest, 4 GB). Young chunks are packed too; the commit still
       hashes the chunk with the game paused, and one that comes right back is
       backed off as usual. */
    if (__atomic_load_n(&g_urgent, __ATOMIC_RELAXED) &&
        (!s->seen_s || s->seen != h || t - s->seen_s < O2N_PACK_COLD_SECONDS_SWAP)) {
        s->seen = h;
        s->seen_s = t ? t : 1;
        g_st.urgent++;
    } else if (!s->seen_s || s->seen != h) {
        s->seen = h;
        s->seen_s = t ? t : 1;
        g_st.noted++;
        return 0;
    } else if (t - s->seen_s <
               (o2n_swap_on() ? O2N_PACK_COLD_SECONDS_SWAP : O2N_PACK_COLD_SECONDS)) {
        g_st.young++;
        return 0;
    }
    uint32_t n = lz_enc(g_copy, CHUNK, g_scratch, MAX_PACKED);
    if (!n) {
        s->until = t + REJECT_SECONDS;
        g_st.rejects++;
        return 0;
    }
    lock();
    uint32_t ref = units_alloc((n + UNIT - 1) / UNIT);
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
        units_free(w.s->ref, w.s->len);
        w.s->ref = 0;
        g_st.cancels++;
    }
    unlock();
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
    if (!trylock()) {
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
        unlock();
        return false;
    }
    if (hash64k((const void *)(uintptr_t)chunk) != hash) {
        svcSetMemoryPermission((void *)(uintptr_t)chunk, CHUNK, Perm_Rw);
        g_st.changed++;
        s->until = now_s() + 30u;
        unlock();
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
        unlock();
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
    s->gen++;
    if (g_swap_slots) {
        if (g_ring_head - g_ring_tail < RING) {
            g_ring[g_ring_head++ % RING] = chunk;
        } else {
            g_st.ring_full++;
        }
    }
    s->packn = (uint8_t)(s->packn < 255 ? s->packn + 1 : 255);
    s->packed_s = now_s() | 1;
    g_st.raw += CHUNK;
    g_st.comp += s->len;
    unlock();
    return true;
}

/* ---- restoring (any thread, the exception entry included) */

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


/* A paused thread inside an SDK preemption-free section (its TLS word at
   +0x100: disable count, interrupt flag). Kept paused there, it may hold a
   lock another thread spins for with preemption off; that thread cannot be
   descheduled, and pausing it waits for good (the menu froze, then the
   supervisor). Pausers let such a thread go at once and try again later. */
/* Each thread's TLS address, seen once it was paused: before pausing it
   again, its section word tells whether the kernel has it pinned. Pausing a
   pinned thread waits until it is let go, maybe for good. */
#define TLS_SLOTS 64
static Handle g_tls_h[TLS_SLOTS];
static uint64_t g_tls_a[TLS_SLOTS];

static void tls_note(Handle h, uint64_t tls)
{
    uint32_t free_i = TLS_SLOTS;
    for (uint32_t i = 0; i < TLS_SLOTS; i++) {
        Handle c = __atomic_load_n(&g_tls_h[i], __ATOMIC_ACQUIRE);
        if (c == h) {
            __atomic_store_n(&g_tls_a[i], tls, __ATOMIC_RELEASE);
            return;
        }
        if (!c && free_i == TLS_SLOTS) {
            free_i = i;
        }
    }
    if (free_i < TLS_SLOTS) {
        Handle z = 0;
        if (__atomic_compare_exchange_n(&g_tls_h[free_i], &z, h, false, __ATOMIC_ACQ_REL,
                                        __ATOMIC_RELAXED)) {
            __atomic_store_n(&g_tls_a[free_i], tls, __ATOMIC_RELEASE);
        }
    }
}

static uint32_t g_pinned_skips;

/* false: the thread is pinned now (section count 1..255, interrupt flag set);
   do not pause it. */
bool o2n_thread_may_pause(Handle h)
{
    /* Off: ThreadContext.tpidr is TPIDR_EL0, the SDK's thread pointer in the
       heap, not the kernel TLS region (TPIDRRO_EL0) that holds the disable
       count; the word read there was heap data (0xffffffff, 0x200 seen), and
       a read of a packed chunk faulted in the exception entry (SceneLowPriority
       crash). A pinned thread no longer stays pinned: o2n_unpin_tramp brings
       the memory in itself. */
    (void)h;
    return true;
}

__attribute__((unused)) static bool thread_may_pause_tls(Handle h)
{
    for (uint32_t i = 0; i < TLS_SLOTS; i++) {
        if (__atomic_load_n(&g_tls_h[i], __ATOMIC_ACQUIRE) == h) {
            uint64_t a = __atomic_load_n(&g_tls_a[i], __ATOMIC_ACQUIRE);
            if (!a) {
                return true;
            }
            uint32_t w = *(const volatile uint32_t *)(uintptr_t)(a + 0x100);
            uint32_t count = w & 0xffffu, flag = w >> 16;
            if (count && count <= 0xffu && flag) {
                __atomic_add_fetch(&g_pinned_skips, 1, __ATOMIC_RELAXED);
                return false;
            }
            return true;
        }
    }
    return true;
}

void o2n_thread_tls_note(Handle h, uint64_t tls)
{
    if (tls) {
        tls_note(h, tls);
    }
}

bool o2n_thread_in_section(Handle h)
{
    (void)h;
    return false; /* off: see o2n_thread_may_pause */
}

__attribute__((unused)) static bool thread_in_section_tls(Handle h)
{
    ThreadContext ctx;
    if (R_FAILED(svcGetThreadContext3(&ctx, h)) || !ctx.tpidr) {
        return false;
    }
    tls_note(h, ctx.tpidr);
    /* The low half is the disable count. Some threads keep 0xffffffff there
       for good (not the SDK use of the word): not a section. */
    uint32_t w = *(const volatile uint32_t *)(uintptr_t)(ctx.tpidr + 0x100);
    uint32_t count = w & 0xffffu;
    if (count == 0 || count > 0xffu) {
        return false; /* real counts are small; 0x200, 0xffff seen kept for good */
    }
    /* A real section lasts microseconds: a thread found in one at 3 pauses in a
       row uses the word otherwise, and is not waited for. */
    static Handle s_last;
    static uint32_t s_seen;
    if (h == s_last) {
        if (++s_seen >= 3) {
            return false;
        }
    } else {
        s_last = h;
        s_seen = 1;
    }
    return true;
}

static uint32_t g_section_backoffs;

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

/* ---- the swap file's reads (o2n/swap.h). The read lock is taken before
   the pack lock, never while holding it, and is held from the request to
   the unpack, so the reader's buffer stays the asker's. */
static uint32_t g_rlock;

static inline void rlock(void)
{
    for (uint32_t i = 0; __atomic_exchange_n(&g_rlock, 1, __ATOMIC_ACQUIRE); i++) {
        svcSleepThread(i < 4 ? 0 : 50000);
    }
}

static inline void runlock(void)
{
    __atomic_store_n(&g_rlock, 0, __ATOMIC_RELEASE);
}

/* Read locked: slot1's data into g_o2n_swap_rbuf. 0 when it is there. */
static int32_t swap_read(uint32_t slot1, uint32_t len)
{
    return o2n_swap_read_fp(slot1 - 1, (len + 511u) & ~511u);
}

/* ---- the spill's side (swap.c) */

bool o2n_pack_spill_take(uint8_t *buf, uint32_t *len, uint32_t *slot, uint64_t *chunk,
                         uint32_t *gen)
{
    if (!__atomic_load_n(&g_swap_slots, __ATOMIC_ACQUIRE)) {
        return false;
    }
    lock();
    while (g_ring_tail != g_ring_head) {
        uint64_t c = g_ring[g_ring_tail % RING];
        Where w;
        if (!where(c, false, &w) || !bit_get(w.bits, w.idx) || !w.s->ref || w.s->spill) {
            g_ring_tail++;
            continue;
        }
        uint32_t sl = swap_alloc();
        if (!sl) {
            break; /* the file is full: the chunk stays in the store, and in the ring */
        }
        g_ring_tail++;
        const uint8_t *src = blob(w.s->ref);
        uint32_t n = w.s->len;
        for (uint32_t k = 0; k < n; k++) {
            buf[k] = src[k];
        }
        for (uint32_t k = n; k < ((n + 511u) & ~511u); k++) {
            buf[k] = 0;
        }
        *len = n;
        *slot = sl - 1;
        *chunk = c;
        *gen = w.s->gen;
        unlock();
        return true;
    }
    unlock();
    return false;
}

void o2n_pack_spill_done(uint64_t chunk, uint32_t gen, uint32_t slot, bool written)
{
    Where w;
    lock();
    if (written && where(chunk, false, &w) && bit_get(w.bits, w.idx) && w.s->gen == gen &&
        w.s->ref && !w.s->spill) {
        units_free(w.s->ref, w.s->len);
        w.s->ref = 0;
        w.s->spill = slot + 1;
        g_st.spilled_now++;
        g_st.spills++;
    } else {
        swap_free(slot + 1);
        if (!written) {
            g_st.spill_failed++;
        }
    }
    unlock();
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
   held, so no pack pause stops this thread in the middle. */
static uint32_t restore(uint64_t chunk, bool fault, bool quiet)
{
    O2nCommit *c = &g_o2n_commit;
    Where w;
    if (!where(chunk, false, &w)) {
        return 0;
    }
    Slot *s = w.s;
    uint32_t rc = 0;
    bool paused = false, locked = false, runs = quiet;
    uint32_t have = 0, have_gen = 0; /* the slot + 1 in the read buffer, and its commit */
    for (uint32_t tries = 0;; tries++) {
        lock();
        if (!bit_get(w.bits, w.idx)) {
            unlock();
            if (have) {
                runlock();
            }
            return 0;
        }
        if (s->spill != have || (have && s->gen != have_gen)) {
            /* In the swap file (or moved there since): read it first, without the pack
               lock, so the reader may run while others restore from the store. */
            uint32_t sp = s->spill, len = s->len, gen = s->gen;
            unlock();
            if (have) {
                runlock();
                have = 0;
            }
            if (sp) {
                rlock();
                if (swap_read(sp, len)) {
                    runlock();
                    g_st.swap_failed++;
                    g_st.restore_failed++;
                    return 0xfffeu;
                }
                have = sp;
                have_gen = gen;
            }
            continue;
        }
        /* Not while a reclaim pass has the game paused (its resume would
           undo ours, ours its): the pass lock, then the game's threads. */
        locked = true;
        if (quiet) {
            locked = o2n_pause_trylock();
        } else {
            o2n_pause_lock();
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
        if (!o2n_commit_rc_waits(rc) || tries >= O2N_COMMIT_OOM_TRIES) {
            g_st.restore_failed++;
            if (have) {
                runlock();
            }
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
    int32_t got = lz_dec(have ? g_o2n_swap_rbuf : blob(s->ref), s->len, dst, CHUNK);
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
    if (got != (int32_t)CHUNK) {
        g_st.restore_failed++;
    }
    if (s->spill) {
        swap_free(s->spill);
        s->spill = 0;
        g_st.spilled_now--;
        g_st.swap_backs++;
    } else {
        units_free(s->ref, s->len);
    }
    s->ref = 0;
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
    uint32_t n = s->backn < 255 ? ++s->backn : 255;
    if (n >= BACKOFF_GIVE_UP) {
        g_st.gave_up++;
    }
    s->until = now_s() + (30u << (n < 4 ? n - 1 : 3));
    if (quiet) {
        s->backn = 255;
        g_st.quiet++;
    }
    unlock();
    if (have) {
        runlock();
    }
    return got == (int32_t)CHUNK ? 0 : 0xffffu;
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

/* Chunks a pinned thread faulted on, for the supervisor to restore
   (o2n_pack_pinned_tick). A thread in an SDK preemption-free section that
   touches a packed chunk is pinned at every try: it could never restore the
   chunk itself, and spun in the exception entry for good (the menu froze with
   the lazy heap packed: game logic stopped in o2n_unpin_tramp, sound and
   frames went on). */
#define PIN_REQS 16u
static uint64_t g_pin_req[PIN_REQS];
static uint32_t g_pin_reqs, g_pin_done, g_pin_full;

static void pin_request(uint64_t chunk)
{
    for (uint32_t i = 0; i < PIN_REQS; i++) {
        uint64_t v = __atomic_load_n(&g_pin_req[i], __ATOMIC_ACQUIRE);
        if (v == chunk) {
            return;
        }
    }
    for (uint32_t i = 0; i < PIN_REQS; i++) {
        uint64_t z = 0;
        if (__atomic_compare_exchange_n(&g_pin_req[i], &z, chunk, false, __ATOMIC_ACQ_REL,
                                        __ATOMIC_RELAXED)) {
            __atomic_fetch_add(&g_pin_reqs, 1, __ATOMIC_RELAXED);
            return;
        }
    }
    __atomic_fetch_add(&g_pin_full, 1, __ATOMIC_RELAXED);
}

static uint32_t restore_safe(uint64_t chunk, bool fault)
{
    volatile uint16_t *t = (volatile uint16_t *)((uint8_t *)armGetTls() + 0x100);
    uint16_t saved = t[0];
    t[0] = 0;
    if (t[1]) {
        t[0] = saved;
        g_pinned_retry++;
        pin_request(chunk & ~(uint64_t)(CHUNK - 1));
        return 0;
    }
    uint32_t rc = restore(chunk & ~(uint64_t)(CHUNK - 1), fault, saved != 0);
    t[0] = saved;
    return rc;
}

/* The supervisor's tick: the chunks pinned threads wait for. */
void o2n_pack_pinned_tick(void)
{
    for (uint32_t i = 0; i < PIN_REQS; i++) {
        uint64_t chunk = __atomic_load_n(&g_pin_req[i], __ATOMIC_ACQUIRE);
        if (!chunk) {
            continue;
        }
        (void)restore(chunk, false, false);
        __atomic_store_n(&g_pin_req[i], 0, __ATOMIC_RELEASE);
        g_pin_done++;
    }
}

void o2n_pack_pinned_counts(uint32_t *reqs, uint32_t *done, uint32_t *full)
{
    *reqs = __atomic_load_n(&g_pin_reqs, __ATOMIC_RELAXED);
    *done = g_pin_done;
    *full = __atomic_load_n(&g_pin_full, __ATOMIC_RELAXED);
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
   such a thread went round for good. */
#define SECTION_SLOTS 32u    /* commit_asm.s UNPIN_SLOTS */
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
static uint64_t g_sec_faults, g_sec_stuck;
static uint64_t g_sec_kept[SECTION_KEPT]; /* the first different chunks */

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

void o2n_pack_section_fault(uint64_t far, uint32_t slot)
{
    uint8_t *tls = armGetTls();
    volatile uint16_t *t = (volatile uint16_t *)(tls + 0x100);
    const uint16_t saved = t[0];
    t[0] = 0;
    if (t[1]) { /* pinned again since: it faults again, and comes back here */
        t[0] = saved;
        __atomic_add_fetch(&g_pinned_retry, 1, __ATOMIC_RELAXED);
        return;
    }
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
    if (!n) {
        __atomic_add_fetch(&g_sec_faults, 1, __ATOMIC_RELAXED);
        section_note(chunk);
    } else if (n > SECTION_FAST) {
        svcSleepThread(SECTION_WAIT_NS);
    }
    uint32_t rc = g_on ? restore(chunk, true, true) : 0;
    if (!rc) {
        rc = o2n_gate_commit(chunk, CHUNK);
    }
    if (rc || n > SECTION_TRIES) {
        __atomic_add_fetch(&g_sec_stuck, 1, __ATOMIC_RELAXED);
        return;
    }
    t[0] = saved;
}

uint32_t o2n_pack_fault(uint64_t chunk)
{
    return restore_safe(chunk, true);
}

static uint32_t g_section_faults; /* o2n-local: counted by the old handler; 0 now */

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
        if (w.s->spill) {
            swap_free(w.s->spill);
            w.s->spill = 0;
            g_st.spilled_now--;
        } else {
            units_free(w.s->ref, w.s->len);
        }
        w.s->ref = 0;
        w.s->seen_s = 0;
        w.s->back_s = now_s() | 1;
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
            (unsigned long)(addr & ~(uint64_t)(CHUNK - 1)),
            packed ? (s->spill ? "PACKED NOW, in the swap file" : "PACKED NOW") : "mapped",
            s->packn, s->packed_s ? (long)(now - s->packed_s) : -1L, s->backn,
            s->back_s ? (long)(now - s->back_s) : -1L, s->seen_s ? (long)(now - s->seen_s) : -1L,
            now);
}

static uint64_t g_drop_zf;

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

void o2n_pack_log(bool final)
{
    if (!g_on || (!g_st.packs && !final)) {
        return;
    }
    O2N_INFO_LONG("memory packing: %lu MiB packed now (%lu MiB of it the game's own memory) in %lu "
             "MiB of store (%lu packs in all, %lu of the game's own memory; packed to %lu%%); "
             "came back: %lu by touch, %lu for an SVC or a pool (%lu of the game's own); %lu "
             "dropped; %lu left for good; %u own segments",
             (unsigned long)((g_st.packed_now * CHUNK) >> 20),
             (unsigned long)((g_st.own_now * CHUNK) >> 20),
             (unsigned long)((g_room.pages * CHUNK) >> 20), (unsigned long)g_st.packs,
             (unsigned long)g_st.own_packs,
             (unsigned long)(g_st.raw ? g_st.comp * 100 / g_st.raw : 0),
             (unsigned long)g_st.faults, (unsigned long)g_st.ranges,
             (unsigned long)g_st.own_back, (unsigned long)g_st.discards,
             (unsigned long)g_st.gave_up, g_osegs);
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
    if (g_swap_slots) {
        uint64_t rd, rms, rmax, wr, wf;
        o2n_swap_counts(&rd, &rms, &rmax, &wr, &wf);
        O2N_INFO("memory swap: %lu MiB of packed chunks in the swap file now (%lu of %u slots); "
                 "%lu moved there in all, %lu came back from it (%lu reads, %lu ms in all, the "
                 "longest %lu us); %lu writes, %lu failed; %lu reads failed; %lu commits the "
                 "spill queue had no room for",
                 (unsigned long)((g_st.spilled_now * CHUNK) >> 20),
                 (unsigned long)g_st.spilled_now, g_swap_slots, (unsigned long)g_st.spills,
                 (unsigned long)g_st.swap_backs, (unsigned long)rd, (unsigned long)rms,
                 (unsigned long)rmax, (unsigned long)wr, (unsigned long)(wf + g_st.spill_failed),
                 (unsigned long)g_st.swap_failed, (unsigned long)g_st.ring_full);
    }
    if (g_st.urgent) {
        O2N_INFO("memory packing:   %lu young chunks taken while memory was nearly gone "
                 "(o2n-local urgent packing)",
                 (unsigned long)g_st.urgent);
    }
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
    O2N_INFO("memory packing:   restores kept the game paused %lu ms in all; %u restores put "
             "off for a pinned thread, %lu pinned threads let go at the entry; %lu dropped by "
             "zero fills, %lu by unmaps; the store's pages are %lu%% full, %u more empty",
             (unsigned long)(armTicksToNs(g_st.held_ticks) / 1000000ull), (unsigned)g_pinned_retry,
             (unsigned long)__atomic_load_n(&g_o2n_unpin_count, __ATOMIC_RELAXED),
             (unsigned long)g_drop_zf, (unsigned long)(g_st.discards - g_drop_zf),
             (unsigned long)(g_room.pages > g_room.spare
                                 ? g_room.units * 100 /
                                       ((g_room.pages - g_room.spare) * O2N_PSTORE_UPP)
                                 : 0),
             (unsigned)g_room.spare);
    O2N_INFO("memory packing:   pinned threads asked the supervisor for %u chunks, %u restored "
             "for them, %u asks with the queue full",
             __atomic_load_n(&g_pin_reqs, __ATOMIC_RELAXED), g_pin_done,
             __atomic_load_n(&g_pin_full, __ATOMIC_RELAXED));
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

/* The counters the stall snapshot writes (boot.c o2n_wd_snapshot), read
   without a lock: the log may be stuck when they are wanted. */
int o2n_pack_snap_counts(char *out, unsigned size)
{
    return snprintf(out, size,
                    "pack: faults %lu, restore failed %lu, packs %lu, packed now %lu MiB; swap backs "
                    "%lu, swap failed %lu, spilled now %lu; unpins %lu, restores put off for a "
                    "pinned thread %u, pinned asks %u, done %u, full %u, quiet restores %u, section backoffs %u, pass aborts %u, pinned skips %u, section faults %u; pack lock %u, read lock %u\n",
                    (unsigned long)g_st.faults, (unsigned long)g_st.restore_failed,
                    (unsigned long)g_st.packs, (unsigned long)(g_st.packed_now >> 20),
                    (unsigned long)g_st.swap_backs, (unsigned long)g_st.swap_failed,
                    (unsigned long)g_st.spilled_now,
                    (unsigned long)__atomic_load_n(&g_o2n_unpin_count, __ATOMIC_RELAXED),
                    g_pinned_retry, __atomic_load_n(&g_pin_reqs, __ATOMIC_RELAXED), g_pin_done,
                    __atomic_load_n(&g_pin_full, __ATOMIC_RELAXED), g_quiet_restores, g_section_backoffs, __atomic_load_n(&g_section_aborts, __ATOMIC_RELAXED), __atomic_load_n(&g_pinned_skips, __ATOMIC_RELAXED), __atomic_load_n(&g_section_faults, __ATOMIC_RELAXED),
                    __atomic_load_n(&g_lock, __ATOMIC_RELAXED),
                    __atomic_load_n(&g_rlock, __ATOMIC_RELAXED));
}
