/* o2n/queuetimes.h on the host: a GPU that runs one queue at a time, with known
 * turns, and what the marks of the two queues make of it
 * (tests/test_queue_times.py). */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "o2n/queuetimes.h"

static int g_fail;
#define CHECK(c)                                                                                   \
    do {                                                                                           \
        if (!(c)) {                                                                                \
            printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #c);                                    \
            g_fail++;                                                                              \
        }                                                                                          \
    } while (0)

#define US(x) ((uint64_t)(x) * 3072u / 5u)

static O2nQt *s;

static void mark(uint32_t q, uint32_t kind, uint64_t t, uint32_t effect)
{
    const uint32_t m = s->n++;
    memset(&s->l[m], 0, sizeof(s->l[m]));
    s->l[m].q = (uint8_t)q;
    s->l[m].kind = (uint8_t)kind;
    s->l[m].effect = (uint8_t)effect;
    s->l[m].n = 1;
    s->t[m] = t;
}

static uint64_t own(uint32_t q, uint32_t effect)
{
    uint64_t v = 0;
    for (uint32_t k = s->first[q]; k < s->first[q + 1]; k++) {
        const uint32_t m = s->at[k];
        v += o2n_qt_busy(s->l[m].kind) && s->l[m].effect == effect ? s->own[m] : 0;
    }
    return v;
}

static bool near_us(uint64_t v, uint64_t us, uint64_t by)
{
    return v + US(by) >= US(us) && v <= US(us + by);
}

int main(void)
{
    s = calloc(1, sizeof(*s));
    if (!s) {
        return 2;
    }
    /* Queue 1 draws for 4 ms in stretches of 100 us, waits at a copy fence
       while queue 2 has a turn of 3 ms, draws 2 ms more. Queue 2 has one
       dispatch (effect 5) that takes its turn of 3 ms and 1 ms more after
       queue 1 has ended. */
    const uint64_t b = 1000000u;
    mark(0, O2N_QT_SUBMIT, b, 0);
    for (uint32_t i = 1; i <= 40; i++) {
        mark(0, O2N_QT_DRAW, b + US(100u * i), 0);
    }
    mark(1, O2N_QT_SUBMIT, b + US(1000), 0); /* recorded later: the order in the list is free */
    mark(0, O2N_QT_COPY_FENCE, b + US(7000), 0);
    for (uint32_t i = 1; i <= 20; i++) {
        mark(0, O2N_QT_DRAW, b + US(7000u + 100u * i), 0);
    }
    mark(1, O2N_QT_COMPUTE, b + US(10000), 5);
    o2n_qt_split(s, US(400));
    CHECK(s->missed == 0 && s->first[1] == 62 && s->first[4] == 64);
    CHECK(near_us(own(0, 0), 6000, 10)); /* the draws; the fence was queue 2's turn */
    CHECK(near_us(own(1, 5), 4000, 10));
    uint64_t eff[8] = {0};
    CHECK(o2n_qt_others(s, b + US(4000), b + US(7000), eff) == US(3000) && eff[5] == US(3000));

    /* The same fence while queue 2 has nothing to do: queue 1's own time. */
    s->n = 0;
    mark(0, O2N_QT_SUBMIT, b, 0);
    mark(0, O2N_QT_DRAW, b + US(100), 0);
    mark(0, O2N_QT_COPY_FENCE, b + US(2100), 0);
    mark(1, O2N_QT_SUBMIT, b, 0);
    mark(1, O2N_QT_REST, b + US(50), 0);
    mark(1, O2N_QT_HELD, b + US(2100), 0); /* held at a wait all along */
    mark(1, O2N_QT_COMPUTE, b + US(2600), 3);
    o2n_qt_split(s, US(400));
    CHECK(near_us(own(0, 0), 2050, 1)); /* less the 50 us queue 2 worked for before it was held */
    CHECK(near_us(own(1, 0), 50, 1));
    CHECK(near_us(own(1, 3), 500, 1));

    /* Queue 2 has one long dispatch pending all the time. A mesh draw of
       queue 1's of 1.5 ms with no mark of queue 2 in it is queue 1's own; a
       stretch as long as a whole turn (2.6 ms) is taken for queue 2's. */
    s->n = 0;
    mark(0, O2N_QT_SUBMIT, b, 0);
    mark(0, O2N_QT_MESH, b + US(1500), 0);
    mark(0, O2N_QT_DRAW, b + US(1600), 0);
    mark(0, O2N_QT_CLEAR, b + US(4200), 1);
    mark(0, O2N_QT_DRAW, b + US(4300), 0);
    mark(1, O2N_QT_SUBMIT, b - US(10), 0);
    mark(1, O2N_QT_COMPUTE, b + US(6900), 5);
    o2n_qt_split(s, US(2000));
    CHECK(near_us(own(0, 0), 1700, 1) && own(0, 1) == 0);
    CHECK(!o2n_qt_ran(s, b, b + US(1500)) && !o2n_qt_ran(s, b + US(1600), b + US(4200)));
    CHECK(near_us(own(1, 5), 5210, 1)); /* 6910 less the 1700 that were queue 1's */

    /* A short turn with marks in it (queue 2 starts a submit, ends two small
       dispatches and waits again) is found however short the stretch is, for as
       long as queue 2 had work in it; what it was held for stays queue 1's. */
    s->n = 0;
    mark(1, O2N_QT_REST, b + US(10), 0);
    mark(1, O2N_QT_HELD, b + US(1000), 0);
    mark(1, O2N_QT_COMPUTE, b + US(1100), 6);
    mark(1, O2N_QT_COMPUTE, b + US(1200), 6);
    mark(1, O2N_QT_REST, b + US(1210), 0);
    mark(1, O2N_QT_HELD, b + US(9000), 0);
    mark(0, O2N_QT_SUBMIT, b, 0);
    mark(0, O2N_QT_DRAW, b + US(900), 0);
    mark(0, O2N_QT_DRAW, b + US(1300), 0);
    mark(0, O2N_QT_DRAW, b + US(8000), 0);
    o2n_qt_split(s, US(2000));
    CHECK(o2n_qt_ran(s, b + US(900), b + US(1300)) && !o2n_qt_ran(s, b + US(1300), b + US(8000)));
    CHECK(near_us(own(0, 0), 900 + 190 + 6700, 1));
    CHECK(near_us(own(1, 6), 200, 1));
    /* Marks at the ends of a stretch are not inside it. */
    CHECK(!o2n_qt_ran(s, b + US(1000), b + US(1100)) && !o2n_qt_ran(s, b + US(9000), b + US(9500)));

    /* A pass with two queues' turns in it, and the sum of it all: no stretch
       gives away more than it has. */
    s->n = 0;
    mark(0, O2N_QT_PASS, b, 0);
    mark(0, O2N_QT_PASS_END, b + US(5000), 0);
    mark(1, O2N_QT_SUBMIT, b, 0);
    mark(1, O2N_QT_COMPUTE, b + US(4000), 2);
    mark(2, O2N_QT_SUBMIT, b, 0);
    mark(2, O2N_QT_COMPUTE, b + US(4500), 3);
    o2n_qt_split(s, US(2000));
    CHECK(own(0, 0) == 0);

    /* Marks the GPU did not reach are left out, and a queue with none. */
    s->n = 0;
    mark(0, O2N_QT_SUBMIT, b, 0);
    mark(0, O2N_QT_DRAW, 0, 0);
    mark(0, O2N_QT_DRAW, b + US(300), 0);
    mark(2, O2N_QT_COMPUTE, 0, 1);
    o2n_qt_split(s, US(400));
    CHECK(s->missed == 2 && s->first[1] == 2 && s->first[2] == 2 && s->first[4] == 2);
    CHECK(near_us(own(0, 0), 300, 1));

    /* Nothing at all, and a full table. */
    s->n = 0;
    o2n_qt_split(s, US(400));
    CHECK(!s->first[4]);
    for (uint32_t i = 0; i < O2N_QT_MARKS; i++) {
        mark(i % 5u == 4u, i % 5u == 4u ? O2N_QT_COMPUTE : O2N_QT_DRAW, b + US(10u * i), 1);
    }
    o2n_qt_split(s, US(400));
    CHECK(s->first[4] == O2N_QT_MARKS);
    free(s);
    printf(g_fail ? "queue times: %d checks failed\n" : "queue times passed\n", g_fail);
    return g_fail != 0;
}
