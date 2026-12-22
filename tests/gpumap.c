/* gpu_map_quick's at-once rule and the tight floor (o2n/gpumap.h), with
 * the maps of Zelda's run 235. Built on the host by tests/test_gpumap.py. */
#include <stdio.h>

#include "o2n/gpumap.h"

static int g_fail;

#define CHECK(c)                                                                                   \
    do {                                                                                           \
        if (!(c)) {                                                                                \
            printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #c);                                    \
            g_fail++;                                                                              \
        }                                                                                          \
    } while (0)

#define KIB(n) ((uint64_t)(n) << 10)
#define MIB(n) ((uint64_t)(n) << 20)

/* A process of 3285 MiB with `free_kib` free: whether a block of `need_kib`
   is made at once against the 128 MiB headroom. */
static int now(int tight, uint64_t need_kib, uint64_t free_kib)
{
    const uint64_t total = MIB(3285);
    return o2n_gpu_map_now(total - KIB(free_kib), total, KIB(need_kib), MIB(128),
                           o2n_gpu_map_floor(tight, MIB(4)));
}

int main(void)
{
    CHECK(o2n_gpu_map_floor(0, MIB(4)) == MIB(4));
    CHECK(o2n_gpu_map_floor(1, MIB(4)) == KIB(512));
    CHECK(o2n_gpu_map_early_ns(0, 100000000ull) == 100000000ull);
    CHECK(o2n_gpu_map_early_ns(1, 100000000ull) == 0);

    /* Run 235's slow maps: "64 KiB needed with 856 KiB free" waited 1045 ms,
       "1984 KiB with 5092" 596 ms, "1792 KiB with 5296" 771 ms, "768 KiB
       with 2092" 1242 ms: each is made at once with the tight floor. */
    CHECK(!now(0, 64, 856) && now(1, 64, 856));
    CHECK(!now(0, 1984, 5092) && now(1, 1984, 5092));
    CHECK(!now(0, 1792, 5296) && now(1, 1792, 5296));
    CHECK(!now(0, 768, 2092) && now(1, 768, 2092));
    /* With less free than the block and the floor, both wait: "1984 KiB with
       1004 KiB free" (refused after 2 s), "1152 KiB with 76 KiB free". */
    CHECK(!now(0, 1984, 1004) && !now(1, 1984, 1004));
    CHECK(!now(0, 1152, 76) && !now(1, 1152, 76));
    /* Exactly the floor left: made; a KiB short: not. */
    CHECK(now(1, 1024, 1536) && !now(1, 1024, 1535));
    /* Plenty free: made either way. A block over a quarter of the headroom
       still waits (the pass and the waits), tight or not. */
    CHECK(now(0, 2048, 200 * 1024) && now(1, 2048, 200 * 1024));
    CHECK(!now(0, 33 * 1024, 40 * 1024) && !now(1, 33 * 1024, 40 * 1024));
    /* Nothing needed, or more than the process holds: never at once. */
    CHECK(!now(1, 0, 5000) && !now(1, 4096, 1024));

    if (g_fail) {
        printf("gpumap: %d failures\n", g_fail);
        return 1;
    }
    printf("gpumap passed\n");
    return 0;
}
