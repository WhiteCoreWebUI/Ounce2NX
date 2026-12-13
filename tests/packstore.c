/* The pack store's room (o2n/packstore.h): blobs never share a unit and keep
   their bytes over page ends, pages are mapped exactly while they hold data or
   are kept, large blobs fill pages, and the kept pages take a whole batch
   when no page can be mapped. Built by tests/test_packstore.py. */

#include "o2n/packstore.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define PAGES 1024u
#define SLOTS 4096u
#define KEEP 64u

static uint8_t *g_mem;
static bool g_is_mapped[PAGES];
static bool g_refuse_map, g_refuse_unmap;
static uint32_t g_bad;

static uint32_t map_page(uint64_t p)
{
    if (g_refuse_map) {
        return 1;
    }
    g_bad += p >= PAGES || g_is_mapped[p];
    g_is_mapped[p] = true;
    memset(g_mem + p * O2N_PSTORE_PAGE, 0, O2N_PSTORE_PAGE);
    return 0;
}

static uint32_t unmap_page(uint64_t p)
{
    if (g_refuse_unmap) {
        return 1;
    }
    g_bad += p >= PAGES || !g_is_mapped[p];
    g_is_mapped[p] = false;
    memset(g_mem + p * O2N_PSTORE_PAGE, 0xEE, O2N_PSTORE_PAGE);
    return 0;
}

static O2nPackStore make(uint64_t npages, uint32_t keep)
{
    O2nPackStore s = {.npages = npages, .keep = keep, .map = map_page, .unmap = unmap_page};
    s.bits = calloc(npages, 16);
    s.used = calloc(npages, 1);
    s.mapped = calloc(npages, 1);
    memset(g_is_mapped, 0, sizeof(g_is_mapped));
    g_refuse_map = g_refuse_unmap = false;
    return s;
}

static void drop(O2nPackStore *s)
{
    free(s->bits);
    free(s->used);
    free(s->mapped);
}

static struct {
    uint32_t ref, k;
    uint8_t tag;
} g_slot[SLOTS];

#define CHECK(c)                                                                                   \
    do {                                                                                           \
        if (!(c)) {                                                                                \
            printf("failed at line %d: %s\n", __LINE__, #c);                                       \
            return 1;                                                                              \
        }                                                                                          \
    } while (0)

static uint8_t *at(uint32_t ref)
{
    return g_mem + (uint64_t)(ref - 1) * O2N_PSTORE_UNIT;
}

/* The counts against the slots, unit by unit. */
static int whole(const O2nPackStore *s)
{
    static uint8_t want[PAGES][O2N_PSTORE_UPP];
    memset(want, 0, sizeof(want));
    uint64_t units = 0, pages = 0, spare = 0;
    for (uint32_t i = 0; i < SLOTS; i++) {
        for (uint32_t u = 0; g_slot[i].ref && u < g_slot[i].k; u++) {
            uint64_t n = (uint64_t)g_slot[i].ref - 1 + u;
            CHECK(n / O2N_PSTORE_UPP < s->npages);
            CHECK(!want[n / O2N_PSTORE_UPP][n % O2N_PSTORE_UPP]);
            want[n / O2N_PSTORE_UPP][n % O2N_PSTORE_UPP] = 1;
            units++;
        }
    }
    for (uint64_t p = 0; p < s->npages; p++) {
        uint32_t used = 0;
        for (uint32_t u = 0; u < O2N_PSTORE_UPP; u++) {
            CHECK(want[p][u] == ((s->bits[p][u / 64] >> (u % 64)) & 1));
            used += want[p][u];
        }
        CHECK(used == s->used[p]);
        CHECK((s->mapped[p] != 0) == g_is_mapped[p]);
        CHECK(!used || s->mapped[p]);
        CHECK(p < s->top || !s->mapped[p]);
        pages += s->mapped[p];
        spare += s->mapped[p] && !used;
    }
    CHECK(units == s->units && pages == s->pages && spare == s->spare);
    CHECK(!g_bad);
    return 0;
}

static int put(O2nPackStore *s, uint32_t i, uint32_t k, uint8_t tag)
{
    uint32_t ref = o2n_pstore_alloc(s, k);
    if (!ref) {
        return 0;
    }
    g_slot[i].ref = ref;
    g_slot[i].k = k;
    g_slot[i].tag = tag;
    memset(at(ref), tag, (size_t)k * O2N_PSTORE_UNIT);
    return 1;
}

static int same(uint32_t i)
{
    const uint8_t *p = at(g_slot[i].ref);
    for (uint64_t b = 0; b < (uint64_t)g_slot[i].k * O2N_PSTORE_UNIT; b++) {
        if (p[b] != g_slot[i].tag) {
            return 0;
        }
    }
    return 1;
}

static void take_out(O2nPackStore *s, uint32_t i)
{
    o2n_pstore_free(s, g_slot[i].ref, g_slot[i].k);
    g_slot[i].ref = 0;
}

int main(void)
{
    g_mem = malloc((size_t)PAGES * O2N_PSTORE_PAGE);
    srand(163);

    /* Runs in one page, against a loop over the units. */
    for (uint32_t n = 0; n < 200000; n++) {
        O2nUnits t = 0;
        uint32_t flips = (uint32_t)rand() % 12;
        for (uint32_t f = 0, v = 0, u = 0; u < O2N_PSTORE_UPP; u++) {
            if (f < flips && rand() % 11 == 0) {
                v ^= 1;
                f++;
            }
            t |= (O2nUnits)v << u;
        }
        uint32_t k = 1 + (uint32_t)rand() % O2N_PSTORE_UPP, run = 0, first = O2N_PSTORE_UPP;
        uint32_t head = 0, tail = 0;
        for (uint32_t u = 0; u < O2N_PSTORE_UPP; u++) {
            bool taken = (t >> u) & 1;
            run = taken ? 0 : run + 1;
            if (run == k && first == O2N_PSTORE_UPP) {
                first = u + 1 - k;
            }
            head += head == u && !taken;
        }
        tail = run;
        CHECK(o2n_pstore_run(t, k) == first);
        CHECK(o2n_pstore_head(t) == head);
        CHECK(o2n_pstore_tail(t) == tail);
    }

    /* Blobs of every size come and go; pages are sometimes refused. */
    for (uint32_t keep = 0; keep <= KEEP; keep += KEEP) {
        O2nPackStore s = make(PAGES, keep);
        memset(g_slot, 0, sizeof(g_slot));
        uint32_t crossed = 0, refused = 0;
        for (uint32_t n = 0; n < 100000; n++) {
            uint32_t i = (uint32_t)rand() % (n / 25000 % 2 ? 500 : SLOTS);
            g_refuse_map = rand() % 50 == 0;
            g_refuse_unmap = rand() % 50 == 0;
            if (g_slot[i].ref) {
                CHECK(same(i));
                take_out(&s, i);
            } else if (put(&s, i, 1 + (uint32_t)rand() % 96, (uint8_t)(1 + rand() % 255))) {
                crossed += (g_slot[i].ref - 1) / O2N_PSTORE_UPP !=
                           (g_slot[i].ref - 2 + g_slot[i].k) / O2N_PSTORE_UPP;
            } else {
                refused++;
            }
            if (n % 500 == 0) {
                o2n_pstore_fill(&s);
            }
            if (n % 20000 == 0 && whole(&s)) {
                return 1;
            }
        }
        CHECK(crossed > 1000 && refused > 0);
        g_refuse_map = g_refuse_unmap = false;
        for (uint32_t i = 0; i < SLOTS; i++) {
            if (g_slot[i].ref) {
                CHECK(same(i));
                take_out(&s, i);
            }
        }
        if (whole(&s)) {
            return 1;
        }
        CHECK(s.units == 0 && s.pages == s.spare);
        drop(&s);
    }

    /* Blobs of 45 KiB (90 units) fill the pages: 1000 of them in 704, not 1000. */
    {
        O2nPackStore s = make(PAGES, 0);
        memset(g_slot, 0, sizeof(g_slot));
        for (uint32_t i = 0; i < 1000; i++) {
            CHECK(put(&s, i, 90, (uint8_t)(i % 251 + 1)));
        }
        CHECK(s.pages == (1000 * 90 + 127) / 128);
        for (uint32_t i = 0; i < 1000; i++) {
            CHECK(same(i));
        }
        if (whole(&s)) {
            return 1;
        }
        drop(&s);
    }

    /* A full store refuses, and is whole afterwards. */
    {
        O2nPackStore s = make(8, 0);
        memset(g_slot, 0, sizeof(g_slot));
        uint32_t n = 0;
        while (put(&s, n, 96, 7)) {
            n++;
        }
        CHECK(n == 8 * 128 / 96);
        if (whole(&s)) {
            return 1;
        }
        drop(&s);
    }

    /* No page can be had: the kept ones take a batch of the 48 largest
       blobs, and come back once pages can be had again. */
    {
        O2nPackStore s = make(PAGES, KEEP);
        memset(g_slot, 0, sizeof(g_slot));
        o2n_pstore_fill(&s);
        CHECK(s.spare == KEEP && s.pages == KEEP);
        g_refuse_map = true;
        for (uint32_t i = 0; i < 48; i++) {
            CHECK(put(&s, i, 96, 9));
        }
        CHECK(s.spare == KEEP - 48 * 96 / 128);
        g_refuse_map = false;
        o2n_pstore_fill(&s);
        CHECK(s.spare == KEEP);
        for (uint32_t i = 0; i < 48; i++) {
            take_out(&s, i);
        }
        CHECK(s.spare == KEEP && s.pages == KEEP);
        if (whole(&s)) {
            return 1;
        }
        drop(&s);
    }
    free(g_mem);
    printf("packstore passed\n");
    return 0;
}
