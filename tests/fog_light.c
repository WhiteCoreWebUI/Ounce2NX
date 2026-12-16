/* Which dispatches of the fog's light step are left out (o2n/foglight.h,
 * tests/test_fog_light.py). */

#include "o2n/foglight.h"

#include <stdio.h>

static int g_bad;
#define CHECK(c)                                              \
    do {                                                      \
        if (!(c)) {                                           \
            printf("line %d: %s\n", __LINE__, #c);            \
            g_bad++;                                          \
        }                                                     \
    } while (0)

static const uint64_t k_light[4] = {0x9e6b00b050e30801ull, 0x6ad776ca0a3d72b4ull,
                                    0x856424a0069b04f8ull, 0xbcb82bfa39eaca53ull};
/* The fog's other steps and the mist's velocity. */
static const uint64_t k_other[] = {0x739ed28066f58ca3ull, 0x9ed48d1011f1b48bull,
                                   0x5b2bb0924ecc403bull, 0x1c2548f4c2ad048aull};

/* One present with `n` light dispatches (shader i % 4); -1: mixed, else
   how many were left out. */
static int frame(O2nFogLight *f, uint64_t present, uint32_t n)
{
    uint32_t left = 0;
    for (uint32_t i = 0; i < n; i++) {
        left += o2n_fog_light_skip(f, k_light[i % 4], present);
        CHECK(!o2n_fog_light_skip(f, k_other[i % 4], present));
    }
    return left == 0 ? 0 : left == n ? (int)n : -1;
}

int main(void)
{
    O2nFogLight f = {.every = 2};
    /* The first runs, then every other present, all of a present or none. */
    for (uint64_t p = 10; p < 30; p++) {
        CHECK(frame(&f, p, 2) == ((p - 10) % 2 ? 2 : 0));
    }
    CHECK(f.due == 40 && f.left == 20);

    /* A gap: the grids are older than `every`, so it runs at once. */
    f = (O2nFogLight){.every = 2};
    CHECK(frame(&f, 100, 1) == 0);
    CHECK(frame(&f, 101, 1) == 1);
    CHECK(frame(&f, 105, 1) == 0); /* fog was gone for a while */
    CHECK(frame(&f, 106, 1) == 1);
    CHECK(frame(&f, 107, 1) == 0);

    /* One of four. */
    f = (O2nFogLight){.every = 4};
    int ran = 0;
    for (uint64_t p = 0; p < 40; p++) {
        ran += frame(&f, p, 1) == 0;
    }
    CHECK(ran == 10);
    /* After a run, a jump of three presents still may skip, four may not. */
    f = (O2nFogLight){.every = 4};
    CHECK(frame(&f, 0, 1) == 0);
    CHECK(frame(&f, 3, 1) == 1);
    CHECK(frame(&f, 4, 1) == 0);

    /* every 0 and 1 count as 2. */
    f = (O2nFogLight){0};
    CHECK(frame(&f, 0, 1) == 0 && frame(&f, 1, 1) == 1 && frame(&f, 2, 1) == 0);

    /* A present seen again before one it already saw (another queue's
       numbering) never skips without a run before it. */
    f = (O2nFogLight){.every = 2};
    CHECK(frame(&f, 50, 1) == 0);
    CHECK(frame(&f, 49, 1) == 0);

    if (g_bad) {
        printf("%d checks failed\n", g_bad);
        return 1;
    }
    printf("fog light passed\n");
    return 0;
}
