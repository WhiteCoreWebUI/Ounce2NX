/* The SD card's reads against the pack store's writes (o2n/cardq.h): a writer
 * that waits for reads in flight and for a quiet gap after them, within its
 * limits, and reads that tell whether a write was in flight. Built by tests/test_cardq.py. */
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

static uint64_t ns_of(uint64_t ticks)
{
    return ticks * 10u; /* the test's ticks are 10 ns */
}

static void pauses(void)
{
    const uint64_t Q = O2N_CARDQ_QUIET_NS, NEVER = ~0ull;
    /* No reader and quiet (or no read yet): write now. */
    CHECK(o2n_cardq_pause(0, NEVER, false, 0, 0) == 0);
    CHECK(o2n_cardq_pause(0, Q, false, 0, 0) == 0);
    /* A read in flight: wait, urgent too, until the hold's limit (urgent: a
       shorter one); the run's limit does not end that wait. */
    CHECK(o2n_cardq_pause(1, NEVER, false, 0, 0) == O2N_CARDQ_STEP_NS);
    CHECK(o2n_cardq_pause(3, NEVER, true, 0, 0) == O2N_CARDQ_STEP_NS);
    CHECK(o2n_cardq_pause(1, 0, false, 0, O2N_CARDQ_RUN_PAUSE_NS) == O2N_CARDQ_STEP_NS);
    CHECK(o2n_cardq_pause(1, 0, false, O2N_CARDQ_HOLD_NS - 1, 0) == O2N_CARDQ_STEP_NS);
    CHECK(o2n_cardq_pause(1, 0, false, O2N_CARDQ_HOLD_NS, 0) == 0);
    CHECK(o2n_cardq_pause(1, 0, true, O2N_CARDQ_URGENT_HOLD_NS - 1, 0) == O2N_CARDQ_STEP_NS);
    CHECK(o2n_cardq_pause(1, 0, true, O2N_CARDQ_URGENT_HOLD_NS, 0) == 0);
    CHECK(O2N_CARDQ_URGENT_HOLD_NS < O2N_CARDQ_HOLD_NS);
    /* No read in flight but one ended lately: the rest of the quiet gap, a
       step at most, within the pause's and the run's limits; not urgent. */
    CHECK(o2n_cardq_pause(0, 0, false, 0, 0) == (Q < O2N_CARDQ_STEP_NS ? Q : O2N_CARDQ_STEP_NS));
    CHECK(o2n_cardq_pause(0, Q - 1000, false, 0, 0) == 1000);
    CHECK(o2n_cardq_pause(0, 0, true, 0, 0) == 0);
    CHECK(o2n_cardq_pause(0, 0, false, O2N_CARDQ_PAUSE_NS, 0) == 0);
    CHECK(o2n_cardq_pause(0, 0, false, 0, O2N_CARDQ_RUN_PAUSE_NS) == 0);
    /* A burst of reads that never leaves the gap: each piece waits the pause's
       limit, the run at most its limit in all. */
    uint64_t run = 0;
    for (int p = 0; p < 16; p++) {
        uint64_t waited = 0, step;
        while ((step = o2n_cardq_pause(0, 0, false, waited, run + waited))) {
            waited += step;
        }
        CHECK(waited <= O2N_CARDQ_PAUSE_NS);
        run += waited;
    }
    CHECK(run == O2N_CARDQ_RUN_PAUSE_NS);
    /* read_last: begins and ends move it forward only; idle from it. */
    O2nCardQ q = {0};
    CHECK(o2n_cardq_idle_ns(&q, 500, ns_of) == NEVER);
    uint32_t b = o2n_cardq_begin(&q, 100);
    CHECK(q.read_last == 100 && q.readers == 1);
    uint32_t b2 = o2n_cardq_begin(&q, 300);
    o2n_cardq_end_at(&q, O2N_CARDQ_PACK, b2, 300, 400);
    o2n_cardq_end_at(&q, O2N_CARDQ_PACK, b, 100, 350); /* ended before the other: no step back */
    CHECK(q.read_last == 400 && !q.readers && q.reads[O2N_CARDQ_PACK] == 2);
    CHECK(q.read_ticks[O2N_CARDQ_PACK] == 100 + 250 && q.reads_ended == 2);
    CHECK(o2n_cardq_idle_ns(&q, 600, ns_of) == 2000 && o2n_cardq_idle_ns(&q, 399, ns_of) == 0);
}

static void reads(void)
{
    O2nCardQ q = {0};
    uint32_t b = o2n_cardq_begin(&q, 1000);
    CHECK(!b && q.readers == 1);
    q.writing = 1;
    uint32_t b2 = o2n_cardq_begin(&q, 1000);
    CHECK(b2 == O2N_CARDQ_IN_STORE && q.readers == 2);
    o2n_cardq_end(&q, O2N_CARDQ_SHADER, b, 100);
    o2n_cardq_end(&q, O2N_CARDQ_PACK, b2, 700);
    CHECK(!q.readers);
    CHECK(q.reads[O2N_CARDQ_SHADER] == 1 && q.read_ticks[O2N_CARDQ_SHADER] == 100);
    CHECK(!q.behind[O2N_CARDQ_SHADER] && !q.behind_ticks[O2N_CARDQ_SHADER]);
    CHECK(q.behind[O2N_CARDQ_PACK] == 1 && q.behind_ticks[O2N_CARDQ_PACK] == 700);
    CHECK(q.behind_max == 700);
    b = o2n_cardq_begin(&q, 1000);
    o2n_cardq_end(&q, O2N_CARDQ_ROMFS, b, 300);
    CHECK(q.behind_max == 700 && q.behind[O2N_CARDQ_ROMFS] == 1);
    b = o2n_cardq_begin(&q, 1000);
    o2n_cardq_end(&q, O2N_CARDQ_KINDS, b, 9); /* an unknown kind: counted out only */
    CHECK(!q.readers && q.behind_max == 700);
    /* By class: the store piece in flight, then the reads not behind one. */
    CHECK(q.near_reads[O2N_CARDQ_NEAR_STORE] == 2 && q.near_max[O2N_CARDQ_NEAR_STORE] == 700);
    CHECK(q.near_reads[O2N_CARDQ_NEAR_CLEAR] == 1 && q.near_ticks[O2N_CARDQ_NEAR_CLEAR] == 100);
}

/* Reads against the log's writes and against the writes that ended just before. */
static void nears(void)
{
    O2nCardQ q = {0};
    const uint64_t t = 50 * O2N_CARDQ_TICK_HZ;
    o2n_cardq_file_begin(&q, t);
    uint32_t b = o2n_cardq_begin(&q, t);
    CHECK(b == O2N_CARDQ_IN_FILE && o2n_cardq_near(b) == O2N_CARDQ_NEAR_FILE);
    o2n_cardq_end(&q, O2N_CARDQ_SHADER, b, 900);
    CHECK(!q.behind[O2N_CARDQ_SHADER] && !q.behind_max); /* not behind a store write */
    o2n_cardq_file_end(&q, t + 10);
    CHECK(!q.file_writing && q.file_end == t + 10);
    /* Within the second after it, then later. */
    b = o2n_cardq_begin(&q, t + 10 + O2N_CARDQ_AFTER_TICKS - 1);
    CHECK(b == O2N_CARDQ_AFTER_FILE);
    o2n_cardq_end(&q, O2N_CARDQ_PACK, b, 400);
    b = o2n_cardq_begin(&q, t + 10 + O2N_CARDQ_AFTER_TICKS);
    CHECK(!b);
    o2n_cardq_end(&q, O2N_CARDQ_PACK, b, 5);
    /* A store piece that ended just before goes first, a piece in flight before all. */
    q.store_end = t + 20;
    q.file_end = t + 30;
    b = o2n_cardq_begin(&q, t + 40);
    CHECK(b == (O2N_CARDQ_AFTER_STORE | O2N_CARDQ_AFTER_FILE));
    CHECK(o2n_cardq_near(b) == O2N_CARDQ_NEAR_AFTER_STORE);
    o2n_cardq_end(&q, O2N_CARDQ_ROMFS, b, 30);
    q.writing = 1;
    o2n_cardq_file_begin(&q, t);
    b = o2n_cardq_begin(&q, t + 40);
    CHECK(o2n_cardq_near(b) == O2N_CARDQ_NEAR_STORE);
    o2n_cardq_end(&q, O2N_CARDQ_ROMFS, b, 60);
    /* A clock behind the last write's end (another core's tick): not "after". */
    q.writing = 0;
    q.file_writing = 0;
    b = o2n_cardq_begin(&q, t);
    CHECK(!b);
    o2n_cardq_end(&q, O2N_CARDQ_ROMFS, b, 1);
    CHECK(!q.readers);
    CHECK(q.near_reads[O2N_CARDQ_NEAR_FILE] == 1 && q.near_max[O2N_CARDQ_NEAR_FILE] == 900);
    CHECK(q.near_reads[O2N_CARDQ_NEAR_AFTER_FILE] == 1 &&
          q.near_max[O2N_CARDQ_NEAR_AFTER_FILE] == 400);
    CHECK(q.near_reads[O2N_CARDQ_NEAR_AFTER_STORE] == 1 &&
          q.near_ticks[O2N_CARDQ_NEAR_AFTER_STORE] == 30);
    CHECK(q.near_reads[O2N_CARDQ_NEAR_STORE] == 1 && q.near_max[O2N_CARDQ_NEAR_STORE] == 60);
    CHECK(q.near_reads[O2N_CARDQ_NEAR_CLEAR] == 2 && q.near_max[O2N_CARDQ_NEAR_CLEAR] == 5);
    CHECK(q.behind[O2N_CARDQ_ROMFS] == 1 && q.behind_max == 60);
}

int main(void)
{
    pieces();
    pauses();
    reads();
    nears();
    printf("cardq: ok\n");
    return 0;
}
