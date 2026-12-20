/* The pack store's room (o2n/packstore.h): blobs never share a unit and keep
   their bytes over page ends, pages are mapped exactly while they hold data or
   are kept, large blobs fill pages, and the kept pages take a whole batch
   when no page can be mapped. With the card's copies (memory_pack_card): a
   blob's bytes are where its page's state says. Built by tests/test_packstore.py. */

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
static uint8_t *g_card; /* the file */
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

static uint32_t unmap_run(uint64_t p, uint32_t n)
{
    if (g_refuse_unmap) {
        return 1;
    }
    for (uint32_t i = 0; i < n; i++) {
        g_bad += unmap_page(p + i);
    }
    return 0;
}

static O2nPackStore make(uint64_t npages, uint32_t keep)
{
    O2nPackStore s = {.npages = npages, .keep = keep, .map = map_page, .unmap = unmap_page,
                      .unmap_run = unmap_run};
    s.at = calloc(npages, sizeof(uint32_t));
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
    free(s->at);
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
    uint64_t units = 0, pages = 0, spare = 0, both = 0, carded = 0;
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
        const uint8_t m = s->mapped[p];
        CHECK((m != O2N_PSTORE_NONE && m != O2N_PSTORE_CARD) == g_is_mapped[p]);
        CHECK(!used || m);
        CHECK(used || m == O2N_PSTORE_NONE || m == O2N_PSTORE_RAM); /* no card copy of nothing */
        CHECK(p < s->top || !m);
        pages += g_is_mapped[p];
        spare += g_is_mapped[p] && !used;
        both += m == O2N_PSTORE_BOTH;
        carded += m == O2N_PSTORE_CARD;
    }
    CHECK(units == s->units && pages == s->pages && spare == s->spare);
    CHECK(both == s->both && carded == s->carded);
    CHECK(!g_bad);
    return 0;
}

/* k = WHOLE: a page of its own, below g_limit. */
#define WHOLE 0u
static uint64_t g_limit = PAGES;

static int put(O2nPackStore *s, uint32_t i, uint32_t k, uint8_t tag)
{
    const bool own = k == WHOLE;
    uint32_t ref = own ? o2n_pstore_alloc_page(s, g_limit) : o2n_pstore_alloc(s, k);
    if (own) {
        k = O2N_PSTORE_UPP;
        g_bad += ref && ((ref - 1) % O2N_PSTORE_UPP || (ref - 1) / O2N_PSTORE_UPP >= g_limit);
    }
    if (!ref) {
        return 0;
    }
    g_slot[i].ref = ref;
    g_slot[i].k = k;
    g_slot[i].tag = tag;
    memset(at(ref), tag, (size_t)k * O2N_PSTORE_UNIT);
    return 1;
}

static const O2nPackStore *g_s; /* with a card: where a page's bytes are */

static int same(uint32_t i)
{
    const uint64_t from = (uint64_t)(g_slot[i].ref - 1) * O2N_PSTORE_UNIT;
    for (uint64_t b = from; b < from + (uint64_t)g_slot[i].k * O2N_PSTORE_UNIT; b++) {
        const bool card = g_s && g_s->mapped[b / O2N_PSTORE_PAGE] == O2N_PSTORE_CARD;
        if ((card ? g_card : g_mem)[b] != g_slot[i].tag) {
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

/* Blobs come and go while pages are written to the card, sometimes in vain,
   and unmapped: every blob's bytes are where the page's state says, no blob
   is put into a page on the card or being written, and the counts hold. */
static int card(void)
{
    g_card = malloc((size_t)PAGES * O2N_PSTORE_PAGE);
    memset(g_card, 0xCC, (size_t)PAGES * O2N_PSTORE_PAGE);
    O2nPackStore s = make(PAGES, 16);
    g_s = &s;
    memset(g_slot, 0, sizeof(g_slot));
    const uint64_t limit = PAGES - 100; /* the file is shorter than the store */
    g_limit = limit;
    uint64_t wfirst = 0, dropped = 0, from_card = 0, written = 0, opened = 0;
    uint64_t freed[5] = {0}; /* units freed, by their page's state */
    uint64_t reopened = 0;   /* pages that gave their copy up, each page of a blob */
    uint32_t wn = 0, refused = 0;
    for (uint32_t n = 0; n < 200000; n++) {
        s.now = n / 100;
        uint32_t i = (uint32_t)rand() % (n / 50000 % 2 ? 600 : 3000);
        g_refuse_map = rand() % 50 == 0;
        g_refuse_unmap = rand() % 50 == 0;
        if (g_slot[i].ref) {
            CHECK(same(i));
            from_card += !o2n_pstore_in_ram(&s, g_slot[i].ref, g_slot[i].k);
            const uint64_t both = s.both, p = (g_slot[i].ref - 1) / O2N_PSTORE_UPP;
            const uint8_t m = s.mapped[p];
            for (uint32_t u = 0; u < g_slot[i].k; u++) {
                freed[s.mapped[(g_slot[i].ref - 1 + u) / O2N_PSTORE_UPP]]++;
            }
            const uint64_t p1 = (g_slot[i].ref - 1 + g_slot[i].k - 1) / O2N_PSTORE_UPP;
            const uint8_t m1 = s.mapped[p1];
            take_out(&s, i);
            reopened += m1 == O2N_PSTORE_BOTH && s.mapped[p1] == O2N_PSTORE_RAM && s.used[p1];
            reopened += p1 != p && m == O2N_PSTORE_BOTH && s.mapped[p] == O2N_PSTORE_RAM &&
                        s.used[p];
            opened += m == O2N_PSTORE_BOTH && s.mapped[p] == O2N_PSTORE_RAM && s.both < both &&
                      s.used[p];
        } else {
            uint8_t before[PAGES];
            memcpy(before, s.mapped, PAGES);
            const uint32_t k = rand() % 8 ? 1 + (uint32_t)rand() % 96 : WHOLE;
            if (put(&s, i, k, (uint8_t)(1 + rand() % 200))) {
                for (uint32_t u = 0; u < g_slot[i].k; u += g_slot[i].k > 1 ? g_slot[i].k - 1 : 1) {
                    const uint64_t p = (g_slot[i].ref - 1 + u) / O2N_PSTORE_UPP;
                    CHECK(before[p] == O2N_PSTORE_NONE || before[p] == O2N_PSTORE_RAM);
                    CHECK(s.at[p] == s.now);
                }
            } else {
                refused++;
            }
        }
        if (wn && n % 7 == 0) { /* the write ends: those pages are as they were */
            const bool ok = rand() % 10 != 0;
            for (uint32_t k = 0; k < wn; k++) {
                CHECK(s.mapped[wfirst + k] == O2N_PSTORE_WRITING && g_is_mapped[wfirst + k]);
            }
            if (ok) {
                memcpy(g_card + wfirst * O2N_PSTORE_PAGE, g_mem + wfirst * O2N_PSTORE_PAGE,
                       (size_t)wn * O2N_PSTORE_PAGE);
                written += wn;
            }
            o2n_pstore_write_end(&s, wfirst, wn, ok);
            wn = 0;
        } else if (!wn && n % 5 == 0) {
            const O2nPackWriteRule r = {96, (uint32_t)rand() % 3, 1 + (uint32_t)rand() % 20};
            wn = o2n_pstore_write_begin(&s, limit, 8, &r, &wfirst);
            CHECK(wn <= 8 && (!wn || wfirst + wn <= limit));
            for (uint32_t k = 0; k < wn; k++) {
                const uint32_t idle = s.now - s.at[wfirst + k];
                CHECK(idle >= (s.used[wfirst + k] >= r.fill ? r.full_s : r.any_s));
            }
        }
        if (n % 3000 == 2999) {
            const uint64_t want = (uint64_t)rand() % 300, had = s.both, pages = s.pages;
            const uint64_t got = o2n_pstore_drop(&s, want, n % 2 ? 0 : 5);
            CHECK(got <= want && got <= had && s.pages + got == pages);
            CHECK(g_refuse_unmap || n % 2 == 0 || got == (want < had ? want : had));
            dropped += got;
        }
        if (n % 500 == 0) {
            o2n_pstore_fill(&s);
        }
        if (n % 10000 == 0) {
            if (whole(&s)) {
                return 1;
            }
            for (uint32_t k = 0; k < SLOTS; k++) {
                CHECK(!g_slot[k].ref || same(k));
            }
        }
    }
    CHECK(dropped > 2000 && from_card > 500 && written > 5000 && refused > 0 && opened > 100);
    CHECK(s.reopened == reopened && reopened >= opened);
    CHECK(s.freed_both == freed[O2N_PSTORE_BOTH] && s.freed_card == freed[O2N_PSTORE_CARD]);
    CHECK(s.freed_ram == freed[O2N_PSTORE_RAM] + freed[O2N_PSTORE_WRITING] && s.freed_both > 0 &&
          s.freed_card > 0 && !freed[O2N_PSTORE_NONE]);
    if (wn) {
        o2n_pstore_write_end(&s, wfirst, wn, false);
    }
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
    CHECK(!s.units && !s.both && !s.carded && s.pages == s.spare);
    printf("card: %lu pages written, %lu dropped, %lu blobs read from it, %lu pages opened again\n",
           (unsigned long)written, (unsigned long)dropped, (unsigned long)from_card,
           (unsigned long)opened);
    drop(&s);
    g_s = NULL;

    /* EVT167 before its warp: 376 MiB of store, nearly full, mostly written.
       All of it but the pages that take blobs now comes back at once. */
    s = make(PAGES, 0);
    memset(g_slot, 0, sizeof(g_slot));
    for (uint32_t i = 0; i < 2000; i++) {
        s.now = i / 10;
        CHECK(put(&s, i, 20 + (uint32_t)rand() % 45, 1));
    }
    s.now += 10;
    const O2nPackWriteRule steady = {96, 10, 60};
    const uint64_t pages = s.pages;
    while ((wn = o2n_pstore_write_begin(&s, PAGES, 8, &steady, &wfirst)) != 0) {
        o2n_pstore_write_end(&s, wfirst, wn, true);
    }
    const uint64_t got = o2n_pstore_drop(&s, PAGES, 0);
    CHECK(got + 2 >= pages && s.carded == got);
    if (whole(&s)) {
        return 1;
    }
    drop(&s);
    free(g_card);
    return 0;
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

    /* Chunks that do not compress take empty pages, then new ones up to the limit,
       and only those not on the card yet count as waiting. */
    {
        O2nPackStore s = make(16, 4);
        memset(g_slot, 0, sizeof(g_slot));
        o2n_pstore_fill(&s);
        CHECK(put(&s, 0, 10, 3) && s.spare == 3);
        g_limit = 12;
        uint32_t n = 1;
        while (put(&s, n, WHOLE, (uint8_t)(n + 10))) {
            n++;
        }
        CHECK(n == 12 && s.pages == 12 && !s.spare && o2n_pstore_waiting(&s) == 12);
        const O2nPackWriteRule all = {0, 0, 0};
        uint64_t first = 0;
        g_card = malloc((size_t)PAGES * O2N_PSTORE_PAGE);
        CHECK(o2n_pstore_write_begin(&s, 12, 8, &all, &first) == 8);
        memcpy(g_card + first * O2N_PSTORE_PAGE, g_mem + first * O2N_PSTORE_PAGE,
               8 * O2N_PSTORE_PAGE);
        o2n_pstore_write_end(&s, first, 8, true);
        CHECK(o2n_pstore_waiting(&s) == 4);
        CHECK(o2n_pstore_drop(&s, 8, 0) == 8 && o2n_pstore_waiting(&s) == 4 && s.pages == 4);
        g_s = &s;
        for (uint32_t i = 0; i < n; i++) {
            CHECK(same(i));
        }
        if (whole(&s)) {
            return 1;
        }
        for (uint32_t i = 0; i < n; i++) {
            take_out(&s, i);
        }
        CHECK(!s.units && !s.carded && !o2n_pstore_waiting(&s));
        g_s = NULL;
        g_limit = PAGES;
        free(g_card);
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
    if (card()) {
        return 1;
    }
    free(g_mem);
    printf("packstore passed\n");
    return 0;
}
