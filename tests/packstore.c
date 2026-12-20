/* The pack store's room (o2n/packstore.h): blobs never share a unit and keep
   their bytes over page ends, pages are mapped exactly while they hold data or
   are kept, large blobs fill pages, and the kept pages take a whole batch
   when no page can be mapped. With the card's copies (memory_pack_card): a
   blob's bytes are where its page's state says, at the page's own offset of
   the file or, with memory_pack_card_layout = log, in the slot its last write
   gave it; pages that come back whole from the card hold the same bytes, and
   one that went back to the card only is read from there again. Built by
   tests/test_packstore.py. */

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

static O2nCardLog g_log;
static uint64_t g_log_bits[(PAGES + 63) / 64];
static uint8_t g_log_seg[(PAGES + O2N_CARDLOG_SEG - 1) / O2N_CARDLOG_SEG];
static uint32_t g_slots[PAGES];
static uint8_t g_unchecked[PAGES];
static uint8_t g_warm[PAGES];
static uint32_t g_warm_one_in; /* put: one blob in that many is warm (0: none) */

static O2nPackStore make(uint64_t npages, uint32_t keep)
{
    O2nPackStore s = {.npages = npages, .keep = keep, .map = map_page, .unmap = unmap_page,
                      .unmap_run = unmap_run};
    s.at = calloc(npages, sizeof(uint32_t));
    s.bits = calloc(npages, 16);
    s.used = calloc(npages, 1);
    s.mapped = calloc(npages, 1);
    s.unchecked = g_unchecked;
    memset(g_unchecked, 0, sizeof(g_unchecked));
    s.warm = g_warm;
    memset(g_warm, 0, sizeof(g_warm));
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
    uint64_t units = 0, pages = 0, spare = 0, both = 0, carded = 0, slots = 0;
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
        CHECK(!s->unchecked || !s->unchecked[p] || m == O2N_PSTORE_BOTH);
        CHECK(!s->warm || !s->warm[p] || used || m == O2N_PSTORE_WRITING);
        if (s->slot) { /* a slot exactly while there is a copy, each its own */
            const bool copy = m == O2N_PSTORE_BOTH || m == O2N_PSTORE_CARD ||
                              m == O2N_PSTORE_WRITING;
            CHECK(copy == (s->slot[p] != 0));
            if (s->slot[p]) {
                CHECK(s->slot[p] - 1 < s->log->nslots);
                CHECK(o2n_cardlog_is_taken(s->log, s->slot[p] - 1));
                for (uint64_t q = 0; q < p; q++) {
                    CHECK(s->slot[q] != s->slot[p]);
                }
                slots++;
            }
        }
        pages += g_is_mapped[p];
        spare += g_is_mapped[p] && !used;
        both += m == O2N_PSTORE_BOTH;
        carded += m == O2N_PSTORE_CARD;
    }
    CHECK(units == s->units && pages == s->pages && spare == s->spare);
    CHECK(both == s->both && carded == s->carded);
    CHECK(!s->slot || slots == s->log->taken);
    if (s->log) {
        uint32_t taken = 0;
        for (uint32_t g = 0; g < s->log->nsegs; g++) {
            uint32_t n = 0;
            for (uint32_t i = g * O2N_CARDLOG_SEG; i < (g + 1) * O2N_CARDLOG_SEG && i < s->log->nslots; i++) {
                n += o2n_cardlog_is_taken(s->log, i);
            }
            CHECK(n == s->log->seg_used[g]);
            taken += n;
        }
        CHECK(taken == s->log->taken);
    }
    CHECK(!g_bad);
    return 0;
}

/* k = WHOLE: a page of its own, below g_limit. */
#define WHOLE 0u
static uint64_t g_limit = PAGES;

static int put(O2nPackStore *s, uint32_t i, uint32_t k, uint8_t tag)
{
    const bool own = k == WHOLE;
    const bool warm = !own && g_warm_one_in && rand() % g_warm_one_in == 0;
    uint32_t ref = own ? o2n_pstore_alloc_page(s, g_limit) : o2n_pstore_alloc_in(s, k, warm);
    if (ref && warm) {
        g_bad += !s->warm[(ref - 1) / O2N_PSTORE_UPP] ||
                 !s->warm[(ref - 1 + k - 1) / O2N_PSTORE_UPP];
    }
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
        const uint64_t p = b / O2N_PSTORE_PAGE;
        const bool card = g_s && g_s->mapped[p] == O2N_PSTORE_CARD;
        const uint8_t v = card ? g_card[o2n_pstore_off(g_s, p) * O2N_PSTORE_PAGE + b % O2N_PSTORE_PAGE]
                               : g_mem[b];
        if (v != g_slot[i].tag) {
            return 0;
        }
    }
    return 1;
}

/* The card's bytes of a page in the store's (a read of it). */
static void card_to_mem(const O2nPackStore *s, uint64_t p)
{
    memcpy(g_mem + p * O2N_PSTORE_PAGE, g_card + o2n_pstore_off(s, p) * O2N_PSTORE_PAGE,
           O2N_PSTORE_PAGE);
}

static void take_out(O2nPackStore *s, uint32_t i)
{
    o2n_pstore_free(s, g_slot[i].ref, g_slot[i].k);
    g_slot[i].ref = 0;
}

/* Blobs come and go while pages are written to the card, sometimes in vain,
   and unmapped: every blob's bytes are where the page's state says, no blob
   is put into a page on the card or being written, and the counts hold. log:
   the same with the file as a log (o2n/cardlog.h), smaller than the store so
   that it fills; pages also come back whole from it, a run at a time, and a
   page whose bytes did not read back right goes back to the card only. */
static int card(bool log)
{
    g_card = malloc((size_t)PAGES * O2N_PSTORE_PAGE);
    memset(g_card, 0xCC, (size_t)PAGES * O2N_PSTORE_PAGE);
    O2nPackStore s = make(PAGES, 16);
    g_s = &s;
    memset(g_slot, 0, sizeof(g_slot));
    const uint64_t limit = PAGES - 100; /* the file is shorter than the store */
    g_limit = limit;
    if (log) {
        o2n_cardlog_init(&g_log, (uint32_t)limit, g_log_bits, g_log_seg);
        memset(g_slots, 0, sizeof(g_slots));
        s.log = &g_log;
        s.slot = g_slots;
        g_limit = PAGES;
    }
    O2nPackIo io[16];
    uint32_t nio = 0;
    g_warm_one_in = log ? 4 : 0;
    uint64_t wfirst = 0, dropped = 0, from_card = 0, written = 0, opened = 0;
    uint64_t freed[5] = {0}; /* units freed, by their page's state */
    uint64_t reopened = 0;   /* pages that gave their copy up, each page of a blob */
    uint64_t read_in = 0, runs_in = 0, unread = 0, full = 0;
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
        if (log && wn && n % 7 == 0) {
            const bool ok = rand() % 10 != 0;
            uint32_t pages = 0;
            for (uint32_t k = 0; k < nio; k++) {
                for (uint32_t j = 0; j < io[k].n; j++) {
                    CHECK(s.mapped[io[k].page + j] == O2N_PSTORE_WRITING &&
                          g_is_mapped[io[k].page + j]);
                    CHECK(s.slot[io[k].page + j] == io[k].slot + j + 1);
                }
                if (ok) {
                    memcpy(g_card + (uint64_t)io[k].slot * O2N_PSTORE_PAGE,
                           g_mem + io[k].page * O2N_PSTORE_PAGE, (size_t)io[k].n * O2N_PSTORE_PAGE);
                }
                pages += io[k].n;
            }
            CHECK(pages == wn);
            written += ok ? wn : 0;
            o2n_pstore_write_done(&s, io, nio, ok);
            wn = 0;
        } else if (log && !wn && n % 5 == 0) {
            const O2nPackWriteRule r = {96, (uint32_t)rand() % 3, 1 + (uint32_t)rand() % 20};
            const uint32_t max = 1 + (uint32_t)rand() % 32, room = g_log.nslots - g_log.taken;
            wn = o2n_pstore_write_plan(&s, max, &r, io, 1 + (uint32_t)rand() % 16, &nio);
            CHECK(wn <= max && wn <= room);
            full += wn < max && wn == room;
            for (uint32_t k = 0; k < nio; k++) {
                for (uint32_t j = 0; j < io[k].n; j++) {
                    const uint64_t q = io[k].page + j;
                    const uint32_t idle = s.now - s.at[q];
                    CHECK(idle >= (s.used[q] >= r.fill ? r.full_s : r.any_s));
                }
                /* Entries go on where the one before ended only in one of them. */
                CHECK(!k || io[k - 1].page + io[k - 1].n != io[k].page ||
                      io[k - 1].slot + io[k - 1].n != io[k].slot);
            }
        } else if (wn && n % 7 == 0) { /* the write ends: those pages are as they were */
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
        /* A blob on the card only: its page comes back whole, with some next
           to it in the file. A read that did not come back right leaves them
           on the card only; one that came back wrong (no check out) puts them
           back there. */
        const uint32_t r = (uint32_t)rand() % SLOTS;
        if (n % 3 == 0 && g_slot[r].ref) {
            const uint64_t p = (g_slot[r].ref - 1) / O2N_PSTORE_UPP;
            if (s.mapped[p] == O2N_PSTORE_CARD) {
                uint32_t k = 0;
                const uint64_t lo = o2n_pstore_read_run(&s, p, (uint32_t)rand() % 4, &k);
                CHECK(lo <= p && p < lo + k && k <= 4);
                for (uint32_t j = 0; j < k; j++) {
                    CHECK(s.mapped[lo + j] == O2N_PSTORE_CARD);
                    CHECK(!j || o2n_pstore_off(&s, lo + j) == o2n_pstore_off(&s, lo + j - 1) + 1);
                }
                const uint64_t carded = s.carded;
                if (o2n_pstore_read_begin(&s, lo, k)) {
                    for (uint32_t j = 0; j < k; j++) {
                        CHECK(g_is_mapped[lo + j]);
                        card_to_mem(&s, lo + j);
                    }
                    const bool ok = rand() % 8 != 0;
                    o2n_pstore_read_end(&s, lo, k, ok);
                    CHECK(s.carded == carded - (ok ? k : 0) || (!ok && g_refuse_unmap));
                    read_in += ok ? k : 0;
                    runs_in += ok;
                    if (ok && rand() % 4 == 0) { /* it came back wrong */
                        memset(g_mem + p * O2N_PSTORE_PAGE, 0x5A, O2N_PSTORE_PAGE);
                        CHECK(o2n_pstore_unchecked(&s, g_slot[r].ref, g_slot[r].k));
                        g_refuse_unmap = false;
                        CHECK(o2n_pstore_unread(&s, p) && s.mapped[p] == O2N_PSTORE_CARD);
                        unread++;
                    }
                } else {
                    for (uint32_t j = 0; j < k; j++) {
                        CHECK(!g_is_mapped[lo + j] && s.mapped[lo + j] == O2N_PSTORE_CARD);
                    }
                }
                CHECK(same(r));
            }
        }
        if (n % 3000 == 2999) {
            const uint64_t want = (uint64_t)rand() % 300, had = s.both, pages = s.pages;
            const uint64_t cold = o2n_pstore_drop(&s, want, n % 2 ? 0 : 5, false);
            const uint64_t got = cold + o2n_pstore_drop(&s, want - cold, n % 2 ? 0 : 5, true);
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
    CHECK(!log || (read_in > 1000 && runs_in < read_in && unread > 100 && full > 10));
    CHECK(s.reopened == reopened && reopened >= opened);
    CHECK(s.freed_both == freed[O2N_PSTORE_BOTH] && s.freed_card == freed[O2N_PSTORE_CARD]);
    CHECK(s.freed_ram == freed[O2N_PSTORE_RAM] + freed[O2N_PSTORE_WRITING] && s.freed_both > 0 &&
          s.freed_card > 0 && !freed[O2N_PSTORE_NONE]);
    if (wn && log) {
        o2n_pstore_write_done(&s, io, nio, false);
    } else if (wn) {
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
    CHECK(!log || !g_log.taken);
    printf("card%s: %lu pages written, %lu dropped, %lu blobs read from it, %lu pages opened again; "
           "%lu pages read back whole in %lu runs, %lu read wrong and back to the card, the file full "
           "%lu times; slots: %lu runs, %lu of them where the one before ended, %lu in empty "
           "segments, %lu in holes, %lu wraps\n",
           log ? " (log)" : "", (unsigned long)written, (unsigned long)dropped,
           (unsigned long)from_card, (unsigned long)opened, (unsigned long)read_in,
           (unsigned long)runs_in, (unsigned long)unread, (unsigned long)full,
           (unsigned long)g_log.runs, (unsigned long)g_log.seq, (unsigned long)g_log.fresh,
           (unsigned long)g_log.holes, (unsigned long)g_log.wraps);
    drop(&s);
    g_s = NULL;
    g_limit = PAGES;
    g_warm_one_in = 0;
    if (log) {
        free(g_card);
        return 0;
    }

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
    const uint64_t got = o2n_pstore_drop(&s, PAGES, 0, false);
    CHECK(got + 2 >= pages && s.carded == got);
    if (whole(&s)) {
        return 1;
    }
    drop(&s);
    free(g_card);
    return 0;
}

/* log: cold blobs and warm ones go to pages of their own; the cold pages, the
   coldest first, go to the card before any warm one, and are unmapped before
   any warm one. */
static int warm_last(void)
{
    g_card = malloc((size_t)PAGES * O2N_PSTORE_PAGE);
    O2nPackStore s = make(64, 0);
    o2n_cardlog_init(&g_log, 64, g_log_bits, g_log_seg);
    memset(g_slots, 0, sizeof(g_slots));
    s.log = &g_log;
    s.slot = g_slots;
    memset(g_slot, 0, sizeof(g_slot));
    /* 8 cold pages packed at 0 s, 4 warm ones at 50 s, 4 cold ones at 90 s. */
    for (uint32_t i = 0; i < 64; i++) {
        s.now = i < 32 ? 0 : i < 48 ? 50 : 90;
        g_slot[i].ref = o2n_pstore_alloc_in(&s, 32, i >= 32 && i < 48);
        g_slot[i].k = 32;
        CHECK(g_slot[i].ref);
    }
    CHECK(s.pages == 16);
    uint32_t warm = 0;
    for (uint64_t p = 0; p < 16; p++) {
        warm += s.warm[p];
        CHECK(s.used[p] == O2N_PSTORE_UPP);
    }
    CHECK(warm == 4);
    s.now = 100;
    const O2nPackWriteRule any = {0, 0, 0};
    O2nPackIo io[8];
    uint32_t nio = 0;
    /* 6 pages: the 6 coldest, all cold, in one write at the head. */
    CHECK(o2n_pstore_write_plan(&s, 6, &any, io, 8, &nio) == 6 && nio == 1);
    CHECK(io[0].page == 0 && io[0].slot == 0 && io[0].n == 6);
    o2n_pstore_write_done(&s, io, nio, true);
    /* 6 more: the 2 cold of 0 s, the 4 cold of 90 s; then the warm ones. */
    CHECK(o2n_pstore_write_plan(&s, 6, &any, io, 8, &nio) == 6 && nio == 2);
    CHECK(io[0].page == 6 && io[0].n == 2 && io[0].slot == 6);
    CHECK(io[1].page == 12 && io[1].n == 4 && io[1].slot == 8);
    o2n_pstore_write_done(&s, io, nio, true);
    CHECK(o2n_pstore_write_plan(&s, 6, &any, io, 8, &nio) == 4 && nio == 1);
    CHECK(io[0].page == 8 && io[0].n == 4 && io[0].slot == 12);
    o2n_pstore_write_done(&s, io, nio, true);
    CHECK(s.both == 16);
    CHECK(o2n_pstore_drop(&s, 16, 0, false) == 12);
    for (uint64_t p = 0; p < 16; p++) {
        CHECK(s.mapped[p] == (s.warm[p] ? O2N_PSTORE_BOTH : O2N_PSTORE_CARD));
    }
    CHECK(o2n_pstore_drop(&s, 16, 0, true) == 4 && s.carded == 16);
    if (whole(&s)) {
        return 1;
    }
    drop(&s);
    free(g_card);
    printf("warm pages last: passed\n");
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
        CHECK(o2n_pstore_drop(&s, 8, 0, false) == 8 && o2n_pstore_waiting(&s) == 4 && s.pages == 4);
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
    if (card(false) || card(true) || warm_last()) {
        return 1;
    }
    free(g_mem);
    printf("packstore passed\n");
    return 0;
}
