/* The span set past its own array (o2n/spanset.h): grows, keeps every span
   findable, drops by tag, removes one span, refuses an overlap and stops at
   O2N_SPANSET_MAX.
   Built by tests/test_spanset.py. */

#include "o2n/spanset.h"

#include <stdio.h>
#include <stdlib.h>

static O2nSpanSet g_a, g_b;

#define CHECK(c)                                                                                   \
    do {                                                                                           \
        if (!(c)) {                                                                                \
            printf("failed at line %d: %s\n", __LINE__, #c);                                       \
            return 1;                                                                              \
        }                                                                                          \
    } while (0)

int main(void)
{
    const uint32_t n = 20000;
    const uint64_t base = 0x100000000ull, step = 0x20000, size = 0x10000;
    /* In an order that is not sorted: i * 7919 mod n (7919 is prime, not a factor of n). */
    for (uint32_t i = 0; i < n; i++) {
        uint64_t k = ((uint64_t)i * 7919u) % n;
        CHECK(o2n_spanset_add(&g_a, base + k * step, base + k * step + size, (uint32_t)(k % 1000) + 1, 0));
    }
    CHECK(g_a.n == n);
    CHECK(o2n_spanset_cap(&g_a) >= n);
    CHECK(g_a.grown == 3); /* 4096 -> 8192 -> 16384 -> 32768 */
    for (uint64_t k = 0; k < n; k++) {
        uint32_t tag = 0;
        CHECK(o2n_spanset_find(&g_a, base + k * step + 0x1234, &tag) == 1);
        CHECK(tag == (uint32_t)(k % 1000) + 1);
        CHECK(o2n_spanset_find(&g_a, base + k * step + size, &tag) == 0);
    }
    CHECK(o2n_spanset_drop(&g_a, 5) == n / 1000);
    for (uint64_t k = 0; k < n; k++) {
        uint32_t tag = 0;
        CHECK(o2n_spanset_find(&g_a, base + k * step, &tag) == (k % 1000 == 4 ? 0 : 1));
    }
    /* One span out (a texture block that went, nvn_dk.c fine_free): the
       others stay findable, and its GPU range can be added again (a new
       block there) without the overlap that would make finds give up. */
    {
        const uint64_t k = 777, lo = base + k * step;
        uint32_t t = 0, n0 = g_a.n;
        CHECK(!o2n_spanset_remove(&g_a, lo, lo + size, (uint32_t)(k % 1000) + 2)); /* tag */
        CHECK(!o2n_spanset_remove(&g_a, lo, lo + size - 1, (uint32_t)(k % 1000) + 1)); /* end */
        CHECK(!o2n_spanset_remove(&g_a, lo + 1, lo + size, (uint32_t)(k % 1000) + 1)); /* start */
        CHECK(o2n_spanset_remove(&g_a, lo, lo + size, (uint32_t)(k % 1000) + 1));
        CHECK(g_a.n == n0 - 1);
        CHECK(o2n_spanset_find(&g_a, lo + 0x10, &t) == 0);
        CHECK(o2n_spanset_find(&g_a, lo - step + 0x10, &t) == 1 && t == (uint32_t)((k - 1) % 1000) + 1);
        CHECK(o2n_spanset_find(&g_a, lo + step + 0x10, &t) == 1 && t == (uint32_t)((k + 1) % 1000) + 1);
        CHECK(!o2n_spanset_remove(&g_a, lo, lo + size, (uint32_t)(k % 1000) + 1)); /* gone */
        CHECK(o2n_spanset_add(&g_a, lo, lo + 0x8000, 9999, 3));
        CHECK(o2n_spanset_find(&g_a, lo + 0x10, &t) == 1 && t == 9999);
        CHECK(o2n_spanset_remove(&g_a, lo, lo + 0x8000, 9999));
        /* The first and the last span. */
        O2nSpanSet *c = calloc(1, sizeof(*c));
        CHECK(c);
        for (uint64_t j = 0; j < 3; j++) {
            CHECK(o2n_spanset_add(c, base + j * step, base + j * step + size, 1, 0));
        }
        CHECK(o2n_spanset_remove(c, base, base + size, 1));
        CHECK(o2n_spanset_remove(c, base + 2 * step, base + 2 * step + size, 1));
        CHECK(c->n == 1 && o2n_spanset_find(c, base + step, &t) == 1);
        CHECK(o2n_spanset_find(c, base, &t) == 0 && o2n_spanset_find(c, base + 2 * step, &t) == 0);
        CHECK(o2n_spanset_remove(c, base + step, base + step + size, 1) && c->n == 0);
        CHECK(!o2n_spanset_remove(c, base + step, base + step + size, 1));
        free(c);
    }
    /* An overlap: refused, and finds give up from then on. */
    CHECK(!o2n_spanset_add(&g_a, base + 8, base + 16, 7, 0));
    uint32_t tag = 0;
    CHECK(o2n_spanset_find(&g_a, base + step, &tag) == -1);

    /* At O2N_SPANSET_MAX the set takes no more. */
    for (uint64_t k = 0; k < O2N_SPANSET_MAX; k++) {
        CHECK(o2n_spanset_add(&g_b, base + k * 0x1000, base + k * 0x1000 + 0x800, 1, 0));
    }
    CHECK(o2n_spanset_cap(&g_b) == O2N_SPANSET_MAX);
    CHECK(!o2n_spanset_add(&g_b, base + O2N_SPANSET_MAX * 0x1000ull,
                           base + O2N_SPANSET_MAX * 0x1000ull + 0x800, 1, 0));
    CHECK(o2n_spanset_find(&g_b, base, &tag) == -1);
    printf("spanset passed\n");
    fflush(stdout);
    return 0;
}
