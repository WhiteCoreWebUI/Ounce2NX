/* The draw timing table (o2n/passtime.h o2n_dt_*): pieces charged to the right
 * entries, mesh draws kept apart from ordinary ones with the same keys, draws
 * behind a wait counted, and the sums by pass. Built on the host with
 * src/common/passtime.c (tests/test_draw_table.py). */
#include <stdio.h>
#include <string.h>

#include "o2n/passtime.h"

static int g_fail;

#define CHECK(c)                                                                                   \
    do {                                                                                           \
        if (!(c)) {                                                                                \
            printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #c);                                    \
            g_fail++;                                                                              \
        }                                                                                          \
    } while (0)

int main(void)
{
    static O2nDrawTable t;
    static O2nDrawPassSum ps[256];
    o2n_dt_init(&t);
    /* Same keys in the same pass, one drawn through the mesh steps. */
    uint16_t a = o2n_dt_find(&t, 5, false, 0x11, 0x22, 1);
    uint16_t m = o2n_dt_find(&t, 5, true, 0x11, 0x22, 1);
    uint16_t b = o2n_dt_find(&t, 6, false, 0x33, 0, 1);
    CHECK(a != m && a != b && m != b);
    CHECK(o2n_dt_find(&t, 5, false, 0x11, 0x22, 2) == a && o2n_dt_find(&t, 5, true, 0x11, 0x22, 2) == m);

    /* Two submits: start, a, m, a (waited), end; start, b, a clear, end. */
    const uint16_t N = O2N_DT_NONE;
    const uint64_t ts[] = {100, 110, 130, 230, 260, 1000, 1005, 1045, 1050};
    const uint16_t ent[] = {N, a, m, a, N, N, b, N, N};
    const bool start[] = {true, false, false, false, false, true, false, false, false};
    const bool wait[] = {false, false, true, true, false, false, false, false, false};
    const uint64_t vs[] = {0, 0, 6, 106, 118, 118, 118, 148, 148};
    const uint64_t fs[] = {0, 0, 50, 60, 260, 260, 260, 260, 260};
    const uint64_t *ctr[O2N_DT_CTRS] = {vs, fs};
    uint64_t busy = 0, all = 0;
    CHECK(o2n_dt_charge(&t, ts, ent, start, wait, 9, ctr, &busy));
    CHECK(busy == 160 + 50 && t.frames == 1 && t.lost == 0);
    CHECK(t.e[a].ticks == 20 + 30 && t.e[a].draws == 2 && t.e[a].waited == 1 && t.e[a].wait_ticks == 30);
    CHECK(t.e[a].ctr[O2N_DT_CTR_VS] == 6 + 12 && t.e[a].ctr[O2N_DT_CTR_FS] == 50 + 200);
    CHECK(t.e[m].ticks == 100 && t.e[m].draws == 1 && t.e[m].waited == 1 && t.e[m].mesh);
    CHECK(t.e[b].ticks == 40 && t.e[b].waited == 0);

    uint32_t n = o2n_dt_by_pass(&t, ps, &all);
    CHECK(n == 2 && all == 190 && ps[0].pass == 5 && ps[0].entries == 2 && ps[0].draws == 3);
    CHECK(ps[0].ticks == 150 && ps[0].mesh_ticks == 100 && ps[0].mesh_draws == 1);
    CHECK(ps[0].waited == 1 && ps[0].wait_ticks == 30); /* the mesh draw's wait is not in it */
    CHECK(ps[1].mesh_draws == 0 && ps[1].waited == 0);

    /* A frame the GPU is not past: nothing charged. No wait flags at all. */
    const uint64_t late[] = {100, 110, 0};
    const uint16_t le[] = {N, a, N};
    const bool ls[] = {true, false, false};
    CHECK(!o2n_dt_charge(&t, late, le, ls, NULL, 3, NULL, &busy) && t.frames == 1);
    const uint64_t ok[] = {100, 110, 115};
    CHECK(o2n_dt_charge(&t, ok, le, ls, NULL, 3, NULL, &busy) && t.e[a].ticks == 55 && t.e[a].waited == 1);

    o2n_dt_reset(&t, 2);
    CHECK(!t.e[a].ticks && !t.e[a].waited && !t.e[a].wait_ticks && !t.frames);
    CHECK(t.e[a].used && t.e[m].used && !t.e[b].used); /* b was last drawn in frame 1 */
    if (!g_fail) {
        printf("draw table passed\n");
    }
    return g_fail != 0;
}
