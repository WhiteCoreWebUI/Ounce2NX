/* The SD card's reads against the pack store's writes (o2n/cardq.h): a writer
 * that waits only for reads in flight and within its limits, and reads that tell
 * whether a write was in flight. Built by tests/test_cardq.py. */
#include <stdio.h>
#include <stdlib.h>

#include "o2n/cardq.h"

#define CHECK(x)                                                                                   \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            printf("%s:%d: %s\n", __FILE__, __LINE__, #x);                                         \
            exit(1);                                                                               \
        }                                                                                          \
    } while (0)

O2nCardQ g_o2n_cardq;

static void pieces(void)
{
    CHECK(o2n_cardq_piece(0x200000, 0x80000) == 0x80000);
    CHECK(o2n_cardq_piece(0x80000, 0x80000) == 0x80000);
    CHECK(o2n_cardq_piece(0x10000, 0x80000) == 0x10000);
    CHECK(o2n_cardq_piece(0x200000, 0) == 0x200000); /* off: the whole run */
}

static void pauses(void)
{
    /* No reader, or urgent: write now. */
    CHECK(o2n_cardq_pause(0, false, 0, 0) == 0);
    CHECK(o2n_cardq_pause(3, true, 0, 0) == 0);
    /* Readers: look again a step later, up to the pause's and the run's limits. */
    CHECK(o2n_cardq_pause(1, false, 0, 0) == O2N_CARDQ_STEP_NS);
    CHECK(o2n_cardq_pause(1, false, O2N_CARDQ_PAUSE_NS - 1, 0) == O2N_CARDQ_STEP_NS);
    CHECK(o2n_cardq_pause(1, false, O2N_CARDQ_PAUSE_NS, 0) == 0);
    CHECK(o2n_cardq_pause(1, false, 0, O2N_CARDQ_RUN_PAUSE_NS) == 0);
    /* A run of 2 MiB in pieces of 512 KiB pauses three times: at most the run's limit. */
    uint64_t run = 0;
    for (int p = 0; p < 3; p++) {
        uint64_t waited = 0;
        while (o2n_cardq_pause(1, false, waited, run + waited)) {
            waited += O2N_CARDQ_STEP_NS;
        }
        run += waited;
    }
    CHECK(run == O2N_CARDQ_RUN_PAUSE_NS);
}

static void reads(void)
{
    O2nCardQ q = {0};
    uint32_t b = o2n_cardq_begin(&q);
    CHECK(!b && q.readers == 1);
    q.writing = 1;
    uint32_t b2 = o2n_cardq_begin(&q);
    CHECK(b2 && q.readers == 2);
    o2n_cardq_end(&q, O2N_CARDQ_SHADER, b, 100);
    o2n_cardq_end(&q, O2N_CARDQ_PACK, b2, 700);
    CHECK(!q.readers);
    CHECK(q.reads[O2N_CARDQ_SHADER] == 1 && q.read_ticks[O2N_CARDQ_SHADER] == 100);
    CHECK(!q.behind[O2N_CARDQ_SHADER] && !q.behind_ticks[O2N_CARDQ_SHADER]);
    CHECK(q.behind[O2N_CARDQ_PACK] == 1 && q.behind_ticks[O2N_CARDQ_PACK] == 700);
    CHECK(q.behind_max == 700);
    b = o2n_cardq_begin(&q);
    o2n_cardq_end(&q, O2N_CARDQ_ROMFS, b, 300);
    CHECK(q.behind_max == 700 && q.behind[O2N_CARDQ_ROMFS] == 1);
    b = o2n_cardq_begin(&q);
    o2n_cardq_end(&q, O2N_CARDQ_KINDS, b, 9); /* an unknown kind: counted out only */
    CHECK(!q.readers && q.behind_max == 700);
}

int main(void)
{
    pieces();
    pauses();
    reads();
    printf("cardq: ok\n");
    return 0;
}
