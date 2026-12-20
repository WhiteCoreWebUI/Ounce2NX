#pragma once
/*
 * memory_pack_windows (src/runtime/nvn_dk.c win_reap): the GPU window blocks
 * of an NVN pool that no live texture's image is in, and that no buffer or
 * game address was ever handed out in, go some presents after their last
 * texture; the 64 KiB chunks no other block maps are then released: packing
 * (o2n/pack.h) may take them like any lazy memory outside the pools, until
 * the GPU needs them again.
 *
 * Why: the kernel keeps what a device maps, so a chunk under a GPU block
 * cannot be unmapped, and packing passes over every pool whole. Zelda's
 * texture heap (pool 129, 1056 MiB) ends a long run with 100 to 140 MiB of
 * windows that hold only textures the game has freed (EVT224's "GPU window
 * blocks" lines from present 3600 on), memory nothing will read before the
 * game puts a new texture there.
 *
 * Here:
 *  - the released chunks: a bitmap over the lazy heap (rel), and those that
 *    were released since their pool was made (hist). The graphics service
 *    sets both when a block goes, clears rel where it is about to map memory
 *    for a block again (before the map, nvn_dk.c gpu_commit_as) and both when
 *    the pool goes. Packing reads them: the pools' spans it passes over leave
 *    out released chunks (o2n_winrel_spans), and a chunk that was released
 *    but is not any more is never packed (o2n_winrel_veto, checked under the
 *    pack lock right before the unmap; the service takes and drops that lock
 *    after clearing rel and before it maps, so a pack either saw the bit
 *    cleared or finished its unmap first, and the map then brings the chunk
 *    back);
 *  - the window index's pin: game threads read a pool's window index without
 *    a lock (nvn.c slot_range_addr) and hand the window's GPU address to the
 *    game; such a window must never go. The reader marks the window pinned
 *    and reads the index again; the reaper takes the window out of the index
 *    and then reads pinned. With sequentially consistent accesses on both
 *    sides one of them sees the other (store, then load, on each side), so
 *    either the reader goes the slow way (the service thread, which pins it)
 *    or the reaper keeps the window.
 *
 * Portable: tested on the host (tests/winrel.c).
 */
#include <stdbool.h>
#include <stdint.h>

typedef struct {
    uint64_t base;    /* the lazy heap's first byte */
    uint64_t nchunks; /* chunks it has */
    uint32_t shift;   /* log2 of the chunk size */
    uint64_t *rel;    /* released now */
    uint64_t *hist;   /* released at some time since the pool was made */
} O2nWinRel;

static inline uint64_t o2n_winrel_words(uint64_t nchunks)
{
    return (nchunks + 63u) / 64u;
}

/* Chunk index range [*i0, *i1) of the chunks wholly inside [lo, hi) (whole:
   true) or touched by it (false). False if there is none. */
static inline bool o2n_winrel_idx(const O2nWinRel *w, uint64_t lo, uint64_t hi, bool whole,
                                  uint64_t *i0, uint64_t *i1)
{
    if (!w->rel || hi <= lo) {
        return false;
    }
    const uint64_t end = w->base + (w->nchunks << w->shift);
    lo = lo > w->base ? lo : w->base;
    hi = hi < end ? hi : end;
    if (hi <= lo) {
        return false;
    }
    const uint64_t m = (1ull << w->shift) - 1u;
    uint64_t a = lo - w->base, b = hi - w->base;
    if (whole) {
        a = (a + m) >> w->shift;
        b >>= w->shift;
    } else {
        a >>= w->shift;
        b = (b + m) >> w->shift;
    }
    if (b <= a) {
        return false;
    }
    *i0 = a;
    *i1 = b;
    return true;
}

static inline bool o2n_winrel_bit(const uint64_t *m, uint64_t i)
{
    return (__atomic_load_n(&m[i / 64u], __ATOMIC_ACQUIRE) >> (i % 64u)) & 1u;
}

/* Releases the chunks wholly inside [lo, hi). Returns how many were not
   released before. One writer (the graphics service). */
static inline uint64_t o2n_winrel_mark(O2nWinRel *w, uint64_t lo, uint64_t hi)
{
    uint64_t i0, i1, n = 0;
    if (!o2n_winrel_idx(w, lo, hi, true, &i0, &i1)) {
        return 0;
    }
    for (uint64_t i = i0; i < i1; i++) {
        const uint64_t b = 1ull << (i % 64u);
        __atomic_fetch_or(&w->hist[i / 64u], b, __ATOMIC_SEQ_CST); /* hist first */
        if (!(__atomic_fetch_or(&w->rel[i / 64u], b, __ATOMIC_SEQ_CST) & b)) {
            n++;
        }
    }
    return n;
}

/* Every chunk [lo, hi) touches is no longer released (a block maps it
   again). Returns how many were. hist stays: until the pool goes, a pack
   must not take those chunks. */
static inline uint64_t o2n_winrel_clear(O2nWinRel *w, uint64_t lo, uint64_t hi)
{
    uint64_t i0, i1, n = 0;
    if (!o2n_winrel_idx(w, lo, hi, false, &i0, &i1)) {
        return 0;
    }
    for (uint64_t i = i0; i < i1; i++) {
        const uint64_t b = 1ull << (i % 64u);
        if (__atomic_fetch_and(&w->rel[i / 64u], ~b, __ATOMIC_SEQ_CST) & b) {
            n++;
        }
    }
    return n;
}

/* The pool over [lo, hi) went: its chunks (wholly inside: only those were
   released) are plain lazy memory again. Returns how many were released. */
static inline uint64_t o2n_winrel_forget(O2nWinRel *w, uint64_t lo, uint64_t hi)
{
    uint64_t i0, i1, n = 0;
    if (!o2n_winrel_idx(w, lo, hi, true, &i0, &i1)) {
        return 0;
    }
    for (uint64_t i = i0; i < i1; i++) {
        const uint64_t b = 1ull << (i % 64u);
        if (__atomic_fetch_and(&w->rel[i / 64u], ~b, __ATOMIC_SEQ_CST) & b) {
            n++;
        }
        __atomic_fetch_and(&w->hist[i / 64u], ~b, __ATOMIC_SEQ_CST); /* rel first */
    }
    return n;
}

static inline bool o2n_winrel_released(const O2nWinRel *w, uint64_t addr)
{
    uint64_t i0, i1;
    return o2n_winrel_idx(w, addr, addr + 1u, false, &i0, &i1) && o2n_winrel_bit(w->rel, i0);
}

/* True if packing must leave the chunk at chunk alone: released once since
   its pool was made, and not now. (A chunk never released is either outside
   every pool, or inside one and left out by the spans.) */
static inline bool o2n_winrel_veto(const O2nWinRel *w, uint64_t chunk)
{
    uint64_t i0, i1;
    if (!o2n_winrel_idx(w, chunk, chunk + 1u, false, &i0, &i1)) {
        return false;
    }
    return !o2n_winrel_bit(w->rel, i0) && o2n_winrel_bit(w->hist, i0);
}

/* fn(ctx, addr, size) for the parts of [lo, hi) outside the released chunks,
   in order (all of it when none is released). Returns how many parts. */
static inline uint32_t o2n_winrel_spans(const O2nWinRel *w, uint64_t lo, uint64_t hi,
                                        void (*fn)(void *ctx, uint64_t addr, uint64_t size),
                                        void *ctx)
{
    uint64_t i0, i1;
    if (hi <= lo) {
        return 0;
    }
    if (!o2n_winrel_idx(w, lo, hi, true, &i0, &i1)) {
        fn(ctx, lo, hi - lo);
        return 1;
    }
    uint32_t parts = 0;
    uint64_t at = lo; /* the start of the part not yet passed on */
    uint64_t i = i0;
    while (i < i1) {
        const uint64_t word = __atomic_load_n(&w->rel[i / 64u], __ATOMIC_ACQUIRE) >> (i % 64u);
        if (!word) {
            i = (i / 64u + 1u) * 64u; /* none released in the rest of this word */
            continue;
        }
        i += (uint64_t)__builtin_ctzll(word);
        if (i >= i1) {
            break;
        }
        uint64_t j = i + 1u;
        while (j < i1 && o2n_winrel_bit(w->rel, j)) {
            j++;
        }
        const uint64_t a = w->base + (i << w->shift), b = w->base + (j << w->shift);
        if (a > at) {
            fn(ctx, at, a - at);
            parts++;
        }
        at = b;
        i = j;
    }
    if (hi > at) {
        fn(ctx, at, hi - at);
        parts++;
    }
    return parts;
}

/* The window index's pin (see above). slotp: the index entry e was read
   from; pinnedp: e's pinned flag. Game thread: true if e may be used (it is
   pinned now and was still in the index after that), false to take the slow
   way.

   The index is read again even when e is pinned already: a reader whose pin
   failed (the reaper had taken e out and read pinned before the store) leaves
   pinned true on a window that goes, and a second reader that loaded e from
   the index before it went would otherwise trust that flag and hand out a
   freed window's address (tests/winrel.c caught it about 1 run in 5). The
   flag is read sequentially consistent too: a pinned flag seen, then e still
   in the index, means the reaper's read of pinned comes after the pin's
   store, so it keeps e. */
#define o2n_win_pin(slotp, e, pinnedp)                                                             \
    __extension__({                                                                                \
        if (!__atomic_load_n((pinnedp), __ATOMIC_SEQ_CST)) {                                       \
            __atomic_store_n((pinnedp), true, __ATOMIC_SEQ_CST);                                   \
        }                                                                                          \
        __atomic_load_n((slotp), __ATOMIC_SEQ_CST) == (e);                                         \
    })

/* The reaper, after it took e out of every index entry (sequentially
   consistent stores): true if e may go, false if a reader pinned it (the
   reaper then puts it back). */
static inline bool o2n_win_unpinned(const bool *pinned)
{
    return !__atomic_load_n(pinned, __ATOMIC_SEQ_CST);
}
