/* Which game barriers flush the L2 cache and wait for it under
 * gpu_barrier_l2 = compute or waits (o2n/barrierl2.h, tests/test_barrier_l2.py). */

#include "o2n/barrierl2.h"

#include <stdio.h>

static int g_bad;
#define CHECK(c)                                              \
    do {                                                      \
        if (!(c)) {                                           \
            printf("line %d: %s\n", __LINE__, #c);            \
            g_bad++;                                          \
        }                                                     \
    } while (0)

static const uint64_t k_lists = 0xc109d8aafce9a7f3ull; /* Zelda's light lists */
static const uint64_t k_other = 0x9bdbca01d3ee6022ull;

int main(void)
{
    O2nBarrierL2 b;

    /* Off, on and alternate: nothing here, whatever comes. */
    const uint32_t others[] = {O2N_BARRIER_L2_OFF, O2N_BARRIER_L2_ON, O2N_BARRIER_L2_ALTERNATE};
    for (uint32_t m = 0; m < 3; m++) {
        o2n_bl2_init(&b, others[m], &k_lists, 1);
        CHECK(b.mode == 0 && b.nkeys == 0);
        o2n_bl2_dispatch(&b, 1, k_lists);
        o2n_bl2_wait(&b, 0);
        CHECK(!b.due);
        CHECK(!o2n_bl2_barrier(&b, 1, true) && !o2n_bl2_barrier(&b, 0, true));
    }

    /* compute, every shader: the first flushing barrier after a dispatch on
       the same queue, once; other queues and other barriers untouched. */
    o2n_bl2_init(&b, O2N_BARRIER_L2_COMPUTE, NULL, 0);
    CHECK(b.mode == O2N_BARRIER_L2_COMPUTE && !b.nkeys);
    CHECK(!o2n_bl2_barrier(&b, 0, true)); /* no dispatch yet */
    o2n_bl2_dispatch(&b, 1, k_other);
    o2n_bl2_dispatch(&b, 1, k_lists);
    CHECK(b.due == 2u && b.key[1] == k_lists);
    CHECK(!o2n_bl2_barrier(&b, 0, true));  /* another queue */
    CHECK(!o2n_bl2_barrier(&b, 1, false)); /* no texture or shader invalidation: still due */
    CHECK(b.due == 2u);
    CHECK(o2n_bl2_barrier(&b, 1, true));
    CHECK(!b.due && b.flushes[1] == 1 && !b.flushes[0]);
    CHECK(!o2n_bl2_barrier(&b, 1, true)); /* no dispatch since */
    o2n_bl2_wait(&b, 1);                  /* waits do not count in compute */
    CHECK(!b.due);
    o2n_bl2_dispatch(&b, 0, k_other);
    o2n_bl2_dispatch(&b, 7, k_other);
    o2n_bl2_dispatch(&b, 8, k_other); /* past the queues: ignored */
    CHECK(b.due == 0x81u);
    CHECK(o2n_bl2_barrier(&b, 7, true) && o2n_bl2_barrier(&b, 0, true));
    CHECK(!o2n_bl2_barrier(&b, 8, true));
    CHECK(b.flushes[0] == 1 && b.flushes[7] == 1 && !b.due);

    /* compute with shaders named: only their dispatches make a queue due. */
    const uint64_t keys[O2N_BARRIER_L2_KEYS_MAX + 2] = {k_lists, 1, 2, 3, 4, 5, 6, 7, 8, 9};
    o2n_bl2_init(&b, O2N_BARRIER_L2_COMPUTE, keys, O2N_BARRIER_L2_KEYS_MAX + 2);
    CHECK(b.nkeys == O2N_BARRIER_L2_KEYS_MAX && b.keys[0] == k_lists && b.keys[7] == 7);
    o2n_bl2_dispatch(&b, 1, k_other);
    o2n_bl2_dispatch(&b, 1, 8); /* past the list's room */
    CHECK(!b.due && !o2n_bl2_barrier(&b, 1, true));
    o2n_bl2_dispatch(&b, 1, k_lists);
    o2n_bl2_dispatch(&b, 1, k_other); /* a later other dispatch keeps it due */
    CHECK(b.due == 2u && b.key[1] == k_lists);
    CHECK(o2n_bl2_barrier(&b, 1, true) && !b.due);

    /* waits: the first flushing barrier after an event or sync wait. */
    o2n_bl2_init(&b, O2N_BARRIER_L2_WAITS, &k_lists, 1);
    CHECK(b.mode == O2N_BARRIER_L2_WAITS && !b.nkeys);
    o2n_bl2_dispatch(&b, 0, k_lists); /* dispatches do not count in waits */
    CHECK(!b.due);
    o2n_bl2_wait(&b, 0);
    o2n_bl2_wait(&b, 0);
    CHECK(b.due == 1u && b.key[0] == 0);
    CHECK(!o2n_bl2_barrier(&b, 0, false) && b.due == 1u);
    CHECK(o2n_bl2_barrier(&b, 0, true) && !o2n_bl2_barrier(&b, 0, true));
    CHECK(b.flushes[0] == 1);

    if (g_bad) {
        printf("%d check(s) failed\n", g_bad);
        return 1;
    }
    printf("barrier l2 passed\n");
    return 0;
}
