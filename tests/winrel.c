/* memory_pack_windows (o2n/winrel.h): the released chunks, the spans packing
   passes over, the veto, and the window index's pin under threads. Built by
   tests/test_winrel.py. */

#include "o2n/winrel.h"

#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(c)                                                                                   \
    do {                                                                                           \
        if (!(c)) {                                                                                \
            printf("failed at line %d: %s\n", __LINE__, #c);                                       \
            return 1;                                                                              \
        }                                                                                          \
    } while (0)

#define BASE 0x80000000ull
#define SHIFT 16u
#define CH (1ull << SHIFT)
#define NCH 4096u /* 256 MiB of heap */

typedef struct {
    uint64_t v[64][2];
    unsigned n;
} SpanLog;

static void span_note(void *ctx, uint64_t addr, uint64_t size)
{
    SpanLog *l = ctx;
    if (l->n < 64) {
        l->v[l->n][0] = addr;
        l->v[l->n][1] = size;
    }
    l->n++;
}

/* The model: what packing may take of [lo, hi) is what the spans leave out,
   and that must be exactly the released chunks there. */
static int spans_match(const O2nWinRel *w, uint64_t lo, uint64_t hi)
{
    SpanLog l = {0};
    o2n_winrel_spans(w, lo, hi, span_note, &l);
    if (l.n > 64) {
        return 0;
    }
    uint64_t at = lo;
    for (unsigned k = 0; k < l.n; k++) {
        const uint64_t a = l.v[k][0], b = a + l.v[k][1];
        if (a < at || b <= a || b > hi) {
            return 0; /* out of order, empty or outside */
        }
        for (uint64_t c = at; c < a; c += CH) {
            if (!o2n_winrel_released(w, c)) {
                return 0; /* a gap that is not released */
            }
        }
        for (uint64_t c = a & ~(CH - 1); c < b; c += CH) {
            if (c >= a && c + CH <= b && o2n_winrel_released(w, c)) {
                return 0; /* a released chunk inside a span */
            }
        }
        at = b;
    }
    for (uint64_t c = at; c < hi; c += CH) {
        if (!o2n_winrel_released(w, c)) {
            return 0;
        }
    }
    return 1;
}

static int bitmaps(void)
{
    static uint64_t rel[NCH / 64], hist[NCH / 64];
    O2nWinRel w = {BASE, NCH, SHIFT, rel, hist};

    /* A pool of 64 MiB at chunk 64, windows of 2 MiB (32 chunks). */
    const uint64_t pool = BASE + 64 * CH, psize = 64ull << 20;
    SpanLog l = {0};
    CHECK(o2n_winrel_spans(&w, pool, pool + psize, span_note, &l) == 1);
    CHECK(l.v[0][0] == pool && l.v[0][1] == psize);

    /* Window 3 goes: 32 chunks released, wholly inside only. */
    const uint64_t w3 = pool + 3 * (2ull << 20);
    CHECK(o2n_winrel_mark(&w, w3, w3 + (2ull << 20)) == 32);
    CHECK(o2n_winrel_mark(&w, w3, w3 + (2ull << 20)) == 0); /* already */
    CHECK(o2n_winrel_released(&w, w3) && o2n_winrel_released(&w, w3 + (2ull << 20) - 1));
    CHECK(!o2n_winrel_released(&w, w3 - 1) && !o2n_winrel_released(&w, w3 + (2ull << 20)));
    /* Part chunks are never released. */
    CHECK(o2n_winrel_mark(&w, pool + CH / 2, pool + CH + CH / 2) == 0);
    CHECK(!o2n_winrel_released(&w, pool) && !o2n_winrel_released(&w, pool + CH));
    l.n = 0;
    CHECK(o2n_winrel_spans(&w, pool, pool + psize, span_note, &l) == 2);
    CHECK(l.v[0][0] == pool && l.v[0][1] == 3 * (2ull << 20));
    CHECK(l.v[1][0] == w3 + (2ull << 20) && l.v[1][0] + l.v[1][1] == pool + psize);
    CHECK(spans_match(&w, pool, pool + psize));

    /* Veto: only released before and not now. */
    CHECK(!o2n_winrel_veto(&w, w3));                 /* released now */
    CHECK(!o2n_winrel_veto(&w, pool));               /* never */
    CHECK(!o2n_winrel_veto(&w, BASE + NCH * CH));    /* outside the heap */
    /* A 64 KiB block in the middle of window 3 maps it again. */
    CHECK(o2n_winrel_clear(&w, w3 + 5 * CH + 100, w3 + 6 * CH) == 1);
    CHECK(o2n_winrel_veto(&w, w3 + 5 * CH) && !o2n_winrel_veto(&w, w3 + 4 * CH));
    CHECK(spans_match(&w, pool, pool + psize));
    l.n = 0;
    CHECK(o2n_winrel_spans(&w, pool, pool + psize, span_note, &l) == 3);
    /* A part of a chunk clears all of it. */
    CHECK(o2n_winrel_clear(&w, w3 + 7 * CH + CH - 1, w3 + 7 * CH + CH) == 1);
    CHECK(!o2n_winrel_released(&w, w3 + 7 * CH));

    /* Windows at the heap's ends and past them. */
    CHECK(o2n_winrel_mark(&w, BASE - (2ull << 20), BASE + 2 * CH) == 2);
    CHECK(o2n_winrel_mark(&w, BASE + (NCH - 1) * CH, BASE + (NCH + 8) * CH) == 1);
    CHECK(o2n_winrel_released(&w, BASE) && o2n_winrel_released(&w, BASE + (NCH - 1) * CH));
    CHECK(spans_match(&w, BASE, BASE + NCH * CH));
    /* A span that reaches past the heap: the part outside is passed on. */
    l.n = 0;
    o2n_winrel_spans(&w, BASE + (NCH - 4) * CH, BASE + (NCH + 4) * CH, span_note, &l);
    CHECK(l.n == 2 && l.v[0][0] == BASE + (NCH - 4) * CH && l.v[0][1] == 3 * CH);
    CHECK(l.v[1][0] == BASE + NCH * CH && l.v[1][1] == 4 * CH);

    /* Runs over word boundaries, against the model. */
    srand(7);
    for (int round = 0; round < 2000; round++) {
        uint64_t a = BASE + (uint64_t)(rand() % NCH) * CH + (uint64_t)(rand() % 3) * (CH / 2);
        uint64_t b = a + (uint64_t)(rand() % 300) * CH / 2;
        if (rand() & 1) {
            o2n_winrel_mark(&w, a, b);
        } else {
            o2n_winrel_clear(&w, a, b);
        }
        uint64_t lo = BASE + (uint64_t)(rand() % NCH) * CH, hi = lo + (uint64_t)(rand() % 700) * CH;
        hi = hi > BASE + NCH * CH ? BASE + NCH * CH : hi;
        if (hi > lo && !spans_match(&w, lo, hi)) {
            /* spans_match logs nothing; the model's span count can pass 64 */
            SpanLog l2 = {0};
            o2n_winrel_spans(&w, lo, hi, span_note, &l2);
            CHECK(l2.n > 64);
        }
    }

    /* The pool goes: released and history are gone, nothing is vetoed. */
    memset(rel, 0, sizeof(rel));
    memset(hist, 0, sizeof(hist));
    CHECK(o2n_winrel_mark(&w, w3, w3 + (2ull << 20)) == 32);
    CHECK(o2n_winrel_clear(&w, w3, w3 + CH) == 1);
    CHECK(o2n_winrel_forget(&w, pool, pool + psize) == 31);
    for (uint64_t c = pool; c < pool + psize; c += CH) {
        CHECK(!o2n_winrel_released(&w, c) && !o2n_winrel_veto(&w, c));
    }

    /* No bitmaps: nothing is released, spans are whole. */
    O2nWinRel none = {BASE, NCH, SHIFT, NULL, NULL};
    CHECK(o2n_winrel_mark(&none, pool, pool + psize) == 0 && !o2n_winrel_veto(&none, pool));
    l.n = 0;
    CHECK(o2n_winrel_spans(&none, pool, pool + psize, span_note, &l) == 1 && l.v[0][1] == psize);
    return 0;
}

/* The pin: game threads read the index and use a window only after it is
   pinned and still there; the reaper takes it out, then looks at pinned.
   A window both used and freed is the failure. */
#define WINDOWS 64
#define POOL (WINDOWS * 1024)
#define ROUNDS 200000

typedef struct {
    bool pinned;
    int used;  /* a reader handed its address out */
    int freed; /* the reaper let it go */
} Win;

static Win *g_slot[WINDOWS];
static Win g_pool[POOL];
static int g_next;
static volatile int g_stop;

static void *reader(void *arg)
{
    unsigned seed = (unsigned)(uintptr_t)arg;
    while (!__atomic_load_n(&g_stop, __ATOMIC_ACQUIRE)) {
        unsigned i = (seed = seed * 1103515245u + 12345u) >> 16;
        Win **slotp = &g_slot[i % WINDOWS];
        Win *e = __atomic_load_n(slotp, __ATOMIC_ACQUIRE);
        if (e && (seed & 0x700u) == 0 && o2n_win_pin(slotp, e, &e->pinned)) {
            __atomic_store_n(&e->used, 1, __ATOMIC_SEQ_CST);
        }
    }
    return NULL;
}

static int pin(void)
{
    for (int i = 0; i < WINDOWS; i++) {
        g_slot[i] = &g_pool[g_next++];
    }
    pthread_t t[3];
    for (int i = 0; i < 3; i++) {
        pthread_create(&t[i], NULL, reader, (void *)(uintptr_t)(i * 7919 + 1));
    }
    int kept = 0, went = 0;
    for (int r = 0; r < ROUNDS; r++) {
        int i = r % WINDOWS;
        Win *e = g_slot[i];
        if (!e) {
            if (g_next < POOL) {
                __atomic_store_n(&g_slot[i], &g_pool[g_next++], __ATOMIC_SEQ_CST);
            }
            continue;
        }
        __atomic_store_n(&g_slot[i], (Win *)NULL, __ATOMIC_SEQ_CST);
        if (!o2n_win_unpinned(&e->pinned)) {
            /* Kept (the runtime puts it back and never lets it go); the test
               moves on to a fresh window in that slot. */
            kept++;
            if (g_next < POOL) {
                __atomic_store_n(&g_slot[i], &g_pool[g_next++], __ATOMIC_SEQ_CST);
            }
            continue;
        }
        __atomic_store_n(&e->freed, 1, __ATOMIC_SEQ_CST);
        went++;
    }
    __atomic_store_n(&g_stop, 1, __ATOMIC_RELEASE);
    for (int i = 0; i < 3; i++) {
        pthread_join(t[i], NULL);
    }
    for (int i = 0; i < g_next; i++) {
        CHECK(!(g_pool[i].used && g_pool[i].freed));
        CHECK(!g_pool[i].used || g_pool[i].pinned);
    }
    printf("pin: %d windows went, %d kept pinned\n", went, kept);
    CHECK(went > 0);
    return 0;
}

int main(void)
{
    if (bitmaps() || pin()) {
        return 1;
    }
    printf("winrel passed\n");
    return 0;
}
