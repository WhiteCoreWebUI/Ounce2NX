/* Which dispatches of the mist's velocity are left out (o2n/flowhalf.h,
 * tests/test_flow_half.py). */

#include "o2n/flowhalf.h"

#include <stdio.h>

static int g_bad;
#define CHECK(c)                                              \
    do {                                                      \
        if (!(c)) {                                           \
            printf("line %d: %s\n", __LINE__, #c);            \
            g_bad++;                                          \
        }                                                     \
    } while (0)

static const uint64_t k[O2N_FLOW_STEPS] = {0x1c2548f4c2ad048aull, 0x04942f42cae10d0full,
                                           0xf4a0f6e622caa08dull, 0x04dcc00044aadd02ull,
                                           0x69c96afef37c6010ull};
/* What makes the visible map, and another effect's shader. */
static const uint64_t k_always[] = {0x6a251c855f56acecull, 0xa5aec04a23b2a7f7ull,
                                    0x9e6b00b050e30801ull};

/* One frame's round; how many of the five were left out. */
static uint32_t frame(O2nFlowHalf *f, uint64_t present)
{
    uint32_t left = 0;
    for (uint32_t i = 0; i < O2N_FLOW_STEPS; i++) {
        left += o2n_flow_skip(f, k[i], 1, present);
    }
    for (uint32_t i = 0; i < 3; i++) {
        CHECK(!o2n_flow_skip(f, k_always[i], 1, present));
    }
    return left;
}

int main(void)
{
    O2nFlowHalf f = {0};
    /* The first one runs, then every other one, all five or none. */
    for (uint64_t p = 100; p < 140; p++) {
        CHECK(frame(&f, p) == ((p & 1) ? O2N_FLOW_STEPS : 0u));
    }
    CHECK(f.rounds == 40 && f.left == 20);

    /* Two rounds before one present (the service is ahead of the screen). */
    CHECK(frame(&f, 140) == 0);
    CHECK(frame(&f, 140) == O2N_FLOW_STEPS);
    CHECK(frame(&f, 140) == 0);

    /* After a pause (a scene's load) the first round runs, whatever the last
       one did. */
    CHECK(frame(&f, 140 + 2 + 1) == 0);
    CHECK(frame(&f, 144) == O2N_FLOW_STEPS);
    CHECK(frame(&f, 900) == 0);
    CHECK(frame(&f, 901) == O2N_FLOW_STEPS);

    /* A round left out never loses a step of another order or queue. */
    CHECK(frame(&f, 902) == 0);
    CHECK(o2n_flow_skip(&f, k[0], 1, 903));
    CHECK(!o2n_flow_skip(&f, k[2], 1, 903)); /* the second is missing */
    CHECK(!o2n_flow_skip(&f, k[1], 1, 903));
    CHECK(!o2n_flow_skip(&f, k[3], 1, 903));
    CHECK(frame(&f, 904) == 0);
    CHECK(o2n_flow_skip(&f, k[0], 1, 905));
    CHECK(!o2n_flow_skip(&f, k[1], 0, 905)); /* another queue */
    CHECK(!o2n_flow_skip(&f, k[4], 1, 905));

    /* One of four: three left out after each that runs. */
    O2nFlowHalf h = {.every = 4};
    for (uint64_t p = 0; p < 40; p++) {
        CHECK(frame(&h, 200 + p) == (p % 4 ? O2N_FLOW_STEPS : 0u));
    }
    CHECK(h.rounds == 40 && h.left == 30);
    /* Never one older than four presents. */
    CHECK(frame(&h, 240) == 0);
    CHECK(frame(&h, 244) == O2N_FLOW_STEPS);
    CHECK(frame(&h, 245) == 0);
    CHECK(frame(&h, 900) == 0);

    /* Steps without a first one run. */
    O2nFlowHalf g = {0};
    for (uint32_t i = 1; i < O2N_FLOW_STEPS; i++) {
        CHECK(!o2n_flow_skip(&g, k[i], 1, 5));
    }
    /* The present count never goes back; if it did, the round runs. */
    CHECK(frame(&g, 50) == 0);
    CHECK(frame(&g, 3) == 0);
    printf("%s\n", g_bad ? "FAILED" : "flow half passed");
    return g_bad != 0;
}
