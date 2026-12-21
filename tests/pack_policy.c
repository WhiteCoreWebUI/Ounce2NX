/* memory_pack_burst = auto's decisions (o2n/packpolicy.h) on made-up windows. */
#include <stdio.h>
#include <stdlib.h>

#include "o2n/packpolicy.h"

#define CHECK(c)                                                         \
    do {                                                                 \
        if (!(c)) {                                                      \
            printf("%s:%d: check failed: %s\n", __FILE__, __LINE__, #c); \
            exit(1);                                                     \
        }                                                                \
    } while (0)

#define M (1ull << 20)
#define S 1000000000ull

static void window(O2nPackPolicy *p, uint64_t packs, uint64_t young, uint64_t card_ms)
{
    const O2nChurnSample s = {packs, young, card_ms * 1000000ull, 10 * S};
    o2n_pack_policy_window(p, &s);
}

int main(void)
{
    const uint32_t AUTO = O2N_PACK_BURST_AUTO, ON = O2N_PACK_BURST_ON;
    const uint32_t URGENT = O2N_PACK_BURST_URGENT, OFF = O2N_PACK_BURST_OFF;
    O2nPackPolicy p = {0};

    /* No windows yet: auto is gentle for low free memory alone, full for the rest. */
    CHECK(o2n_pack_burst_plan(AUTO, &p, false, false, true, false) == O2N_BURST_BAND);
    CHECK(o2n_pack_burst_plan(AUTO, &p, true, false, true, false) == O2N_BURST_FULL);
    CHECK(o2n_pack_burst_plan(AUTO, &p, true, false, false, false) == O2N_BURST_FULL);
    CHECK(o2n_pack_burst_plan(AUTO, &p, false, true, false, false) == O2N_BURST_FULL);
    CHECK(o2n_pack_burst_plan(AUTO, &p, false, false, false, false) == O2N_BURST_NO);
    CHECK(o2n_pack_burst_plan(AUTO, &p, false, false, true, true) == O2N_BURST_FULL);
    /* The overrides are as before. */
    CHECK(o2n_pack_burst_plan(ON, &p, false, false, true, false) == O2N_BURST_FULL);
    CHECK(o2n_pack_burst_plan(URGENT, &p, false, false, true, false) == O2N_BURST_URGENT_ONLY);
    CHECK(o2n_pack_burst_plan(URGENT, &p, false, true, true, false) == O2N_BURST_FULL);
    CHECK(o2n_pack_burst_plan(URGENT, &p, true, false, true, false) == O2N_BURST_FULL);
    CHECK(o2n_pack_burst_plan(OFF, &p, true, true, true, true) == O2N_BURST_NO);
    CHECK(o2n_pack_calm_cold(AUTO, &p, 5) == 5);
    /* 150 chunks back young a second, 9.5 s packed each (whole seconds 9):
       about 1425 chunks out at any time, 89 MiB. */
    CHECK(o2n_pack_cycling_bytes(1500, 13500, 10000000000ull) == 1425ull * 0x10000ull);
    CHECK(o2n_pack_cycling_bytes(0, 0, 10000000000ull) == 0);
    CHECK(o2n_pack_cycling_bytes(5, 5, 0) == 0);

    /* Few chunks packed: their churn says nothing. */
    window(&p, 20, 20, 0);
    CHECK(p.churn_pct == 0 && !p.thrash);

    /* EVT210c-like: 3500 packed in 10 s, 57% back, card reads 4.6 s of 10. */
    p = (O2nPackPolicy){0};
    window(&p, 3500, 2000, 4600);
    CHECK(p.thrash && p.thrashes == 1 && p.churn_pct == 57 && p.card_pct == 46);
    CHECK(o2n_pack_burst_plan(AUTO, &p, false, false, true, false) == O2N_BURST_HELD);
    /* A thrash never holds back a failed map, a fast fall or the minute after a failed map. */
    CHECK(o2n_pack_burst_plan(AUTO, &p, true, false, true, false) == O2N_BURST_FULL);
    CHECK(o2n_pack_burst_plan(AUTO, &p, false, true, true, false) == O2N_BURST_FULL);
    CHECK(o2n_pack_burst_plan(AUTO, &p, false, false, true, true) == O2N_BURST_FULL);
    /* Nor does it change on, urgent and off. */
    CHECK(o2n_pack_burst_plan(ON, &p, false, false, true, false) == O2N_BURST_FULL);
    CHECK(o2n_pack_calm_cold(ON, &p, 5) == 5);
    CHECK(o2n_pack_calm_cold(URGENT, &p, 5) == 5);
    CHECK(o2n_pack_calm_cold(AUTO, &p, 5) == O2N_PACK_THRASH_COLD_S);
    CHECK(o2n_pack_calm_cold(AUTO, &p, 30) == 30);

    /* It ends after two calm windows in a row; a middling one starts the count again. */
    window(&p, 0, 0, 0); /* weighted: 1750 packed, 1000 back */
    CHECK(p.thrash && p.churn_pct == 57 && p.calm == 0);
    window(&p, 2000, 100, 0); /* 2875 packed, 600 back: 20% */
    CHECK(p.thrash && p.churn_pct == 20 && p.calm == 0);
    window(&p, 2000, 50, 100); /* 3437, 350: 10%, card 1% */
    CHECK(p.thrash && p.churn_pct == 10 && p.calm == 1);
    window(&p, 2000, 100, 600); /* card 6%: not calm */
    CHECK(p.thrash && p.calm == 0);
    window(&p, 2000, 50, 0);
    CHECK(p.thrash && p.calm == 1);
    window(&p, 2000, 50, 0);
    CHECK(!p.thrash && p.calm == 0 && p.thrashes == 1);
    CHECK(o2n_pack_burst_plan(AUTO, &p, false, false, true, false) == O2N_BURST_BAND);
    CHECK(o2n_pack_calm_cold(AUTO, &p, 5) == 5);

    /* Card reads alone start one: 1.5 s of 10 without churn. */
    p = (O2nPackPolicy){0};
    window(&p, 0, 0, 1499);
    CHECK(!p.thrash);
    window(&p, 0, 0, 1500);
    CHECK(p.thrash && p.card_pct == 15);
    /* More chunks back than packed in the window, card time past the window: kept in bounds. */
    p = (O2nPackPolicy){0};
    const O2nChurnSample odd = {100, 400, 30 * S, 10 * S};
    o2n_pack_policy_window(&p, &odd);
    CHECK(p.churn_pct == 100 && p.card_pct == 100 && p.thrash);
    const O2nChurnSample none = {0, 0, 0, 0};
    o2n_pack_policy_window(&p, &none);
    CHECK(p.card_pct == 0);

    /* Churn just under the edge does not start one. */
    p = (O2nPackPolicy){0};
    window(&p, 1000, 399, 0);
    CHECK(!p.thrash && p.churn_pct == 39);
    window(&p, 0, 2, 0); /* 500 packed, 201 back: 40% */
    CHECK(p.thrash && p.churn_pct == 40);

    /* The card: auto keeps the in-play limits for low free memory alone. */
    CHECK(!o2n_pack_card_fast(AUTO, false, true, false));
    CHECK(o2n_pack_card_fast(AUTO, false, true, true));
    CHECK(o2n_pack_card_fast(AUTO, true, false, false));
    CHECK(!o2n_pack_card_fast(AUTO, false, false, true));
    CHECK(o2n_pack_card_fast(ON, false, true, false));
    CHECK(o2n_pack_card_fast(URGENT, false, true, false));
    CHECK(o2n_pack_card_fast(OFF, false, true, false));
    CHECK(!o2n_pack_card_fast(OFF, false, false, false));

    /* A gentle burst reads at a low priority down to 64 MiB free. */
    CHECK(o2n_pack_band_hurry(64 * M - 1) && !o2n_pack_band_hurry(64 * M));
    CHECK(O2N_PACK_BAND_TO > (96ull << 20));

    /* The hot guard of bursts. Run 234: chunks back after 4 to 8 s packed. */
    CHECK(o2n_pack_hot_back(0) && o2n_pack_hot_back(O2N_PACK_HOT_GAP_S - 1));
    CHECK(!o2n_pack_hot_back(O2N_PACK_HOT_GAP_S) && !o2n_pack_hot_back(40));
    /* Unguarded, as before: n times O2N_PACK_BURST_BACK_S after the n-th return. */
    CHECK(o2n_pack_burst_takes(6, 1, true, false) && !o2n_pack_burst_takes(5, 1, true, false));
    CHECK(o2n_pack_burst_takes(24, 4, true, false) && !o2n_pack_burst_takes(23, 4, true, false));
    /* Never back, and back after a long time packed: the guard changes nothing. */
    CHECK(o2n_pack_burst_takes(0xffffffffu, 0, false, true));
    CHECK(o2n_pack_burst_takes(0xffffffffu, 0, true, true)); /* backn 0: no return to judge */
    CHECK(o2n_pack_burst_takes(6, 1, false, true) && !o2n_pack_burst_takes(5, 1, false, true));
    /* A hot one is left for O2N_PACK_HOT_HOLD_S, then taken as before. */
    CHECK(!o2n_pack_burst_takes(6, 1, true, true));
    CHECK(!o2n_pack_burst_takes(O2N_PACK_HOT_HOLD_S - 1, 4, true, true));
    CHECK(o2n_pack_burst_takes(O2N_PACK_HOT_HOLD_S, 1, true, true));
    CHECK(o2n_pack_burst_takes(O2N_PACK_HOT_HOLD_S, 4, true, true));
    /* The hold never shortens the old back-off. */
    CHECK(!o2n_pack_burst_takes(O2N_PACK_HOT_HOLD_S, 11, true, true));
    CHECK(!o2n_pack_burst_takes(O2N_PACK_HOT_HOLD_S, 11, false, true));

    /* The guard goes off when a guarded stage finds too little with memory pressed. */
    O2nHotGuard g = {0};
    const uint64_t SHORT = O2N_PACK_GUARD_SHORT, PRESS = O2N_PACK_GUARD_PRESSED_BELOW;
    CHECK(o2n_pack_guard_on(&g, 0) && o2n_pack_guard_on(&g, 100 * S));
    /* Enough found, or little found with memory not pressed: it stays on. */
    o2n_pack_guard_stage(&g, true, SHORT, true, 0, 1 * S);
    CHECK(o2n_pack_guard_on(&g, 1 * S) && g.offs == 0 && g.stages == 1);
    o2n_pack_guard_stage(&g, true, 0, false, PRESS, 2 * S);
    CHECK(o2n_pack_guard_on(&g, 2 * S) && g.offs == 0);
    /* A failed map, or little free: off for O2N_PACK_GUARD_OFF_NS. */
    o2n_pack_guard_stage(&g, true, SHORT - 1, true, 300 * M, 3 * S);
    CHECK(!o2n_pack_guard_on(&g, 3 * S) && g.offs == 1);
    CHECK(!o2n_pack_guard_on(&g, 3 * S + O2N_PACK_GUARD_OFF_NS - 1));
    /* Stages while it is off are open; they do not keep it off longer. */
    o2n_pack_guard_stage(&g, false, 0, true, 0, 4 * S);
    CHECK(g.open_stages == 1 && g.offs == 1);
    CHECK(o2n_pack_guard_on(&g, 3 * S + O2N_PACK_GUARD_OFF_NS));
    o2n_pack_guard_stage(&g, true, 0, false, PRESS - 1, 6 * S);
    CHECK(!o2n_pack_guard_on(&g, 6 * S) && g.offs == 2);
    /* A guarded stage that finds enough turns it on again at once. */
    o2n_pack_guard_stage(&g, true, 96 * M, true, 0, 7 * S);
    CHECK(o2n_pack_guard_on(&g, 7 * S) && g.stages == 5);

    /* The restores' buckets by seconds packed. */
    CHECK(o2n_pack_gap_bucket(0) == 0 && o2n_pack_gap_bucket(1) == 1);
    CHECK(o2n_pack_gap_bucket(2) == 2 && o2n_pack_gap_bucket(3) == 2);
    CHECK(o2n_pack_gap_bucket(4) == 3 && o2n_pack_gap_bucket(7) == 3);
    CHECK(o2n_pack_gap_bucket(8) == 4 && o2n_pack_gap_bucket(15) == 4);
    CHECK(o2n_pack_gap_bucket(16) == 5 && o2n_pack_gap_bucket(29) == 5);
    CHECK(o2n_pack_gap_bucket(30) == 6 && o2n_pack_gap_bucket(59) == 6);
    CHECK(o2n_pack_gap_bucket(60) == 7 && o2n_pack_gap_bucket(0xffffffffu) == 7);
    /* The hot edge is a bucket edge: the log's 0 to 4-7 s buckets are the hot returns. */
    CHECK(O2N_PACK_HOT_GAP_S == 8u);

    printf("pack policy passed\n");
    return 0;
}
