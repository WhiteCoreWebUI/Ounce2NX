/* tests/texbind.c: textures the game writes and never flushes (tex_bind_convert).
 *
 * nvn.c's raw_* code (texbind.inc, cut out of the source by the test) runs on
 * a small pool. A model keeps what the game wrote last in every byte, in the
 * Switch 2's order; after a bind the storage must hold exactly that in the
 * X1's order, however the game wrote it: in parts, again in place, over an
 * earlier texture, in a texture made again over the same data.
 */
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "o2n/rawgob.h"
#include "o2n/spin.h"

void o2n_spin_yield(void) {}
void o2n_spin_sleep(void) {}

#define NVN_POOL_MAGIC 0x4C4F4F50u
#define NVN_TEX_MAGIC 0x58455421u
#define NVN_TARGET_BUFFER 8
#define NVN_POOL_CPU_NO_ACCESS 1u
#define NVN_TEX_LINEAR 1u
#define NVN_TEX_LINEAR_RENDER_TARGET 2u
#define NVN_TEX_COMPRESSIBLE 8u
#define NVN_TEX_DISPLAY 16u
#define NVN_MAX_POOLS 4u
#define PKG_SAMPLE 4096u
#define NVN_RAW_NO 0u
#define NVN_RAW_WAITS 1u
#define NVN_RAW_INIT 2u
#define NVN_RAW_ALIAS 3u
#define O2N_INFO(...) ((void)0)
#define o2n_memset memset
#define o2n_memcpy memcpy

typedef struct {
    uint32_t magic, slot, flags;
    uint8_t *mem;
    uint64_t size;
} NvnPool;
typedef struct {
    uint32_t magic, slot;
    const NvnPool *pool;
    int64_t off;
    uint64_t storage_size, gpu;
    int target, format, width, height, levels;
    uint32_t flags;
} NvnTex;
typedef struct {
    uint32_t used, format, pool, width, height;
    uint8_t raw;
    uint32_t raw_i, raw_seen;
    int64_t poff;
} NvnTexHost;
typedef struct {
    uint32_t used;
    uint8_t *cpu;
    uint64_t size;
} NvnPoolHost;
static struct {
    NvnPoolHost pools[NVN_MAX_POOLS];
} g_nvn;

#define TEXES 9000u
static NvnTexHost g_host[TEXES + 1];
static NvnTexHost *nvn_tex_host(uint32_t slot)
{
    return slot && slot <= TEXES ? &g_host[slot] : NULL;
}
static uint64_t g_tick;
static uint64_t armGetSystemTick(void) { return g_tick += 100; }
static uint64_t armTicksToNs(uint64_t t) { return t; }
static void dcache_flush(void *p, uint64_t n) { (void)p; (void)n; }

#define POOL (4u << 20)
static _Alignas(4096) uint8_t g_mem[POOL];
static uint8_t g_page[POOL / 4096]; /* 1: not mapped */
static uint64_t pkg_sig(const uint8_t *p, uint64_t n)
{
    uint64_t lim = n < PKG_SAMPLE ? n : PKG_SAMPLE, h = 0, any = 0;
    for (uint64_t i = 0; i + 8 <= lim; i += 8) {
        uint64_t w = *(const uint64_t *)(p + i);
        any |= w;
        h = (h << 7 | h >> 57) ^ w;
        h *= 0x9E3779B97F4A7C15ull;
    }
    return any ? (h ? h : 1) : 0;
}

#include "texbind.inc"

static bool page_mapped(const void *p)
{
    return !g_page[((const uint8_t *)p - g_mem) / 4096];
}

#define CHECK(c)                                                                                  \
    do {                                                                                          \
        if (!(c)) {                                                                               \
            printf("line %d: %s\n", __LINE__, #c);                                                \
            exit(1);                                                                              \
        }                                                                                         \
    } while (0)

static uint8_t g_want[POOL]; /* what the game wrote last, in the Switch 2's order */
static NvnPool g_pool = {NVN_POOL_MAGIC, 1, 0, g_mem, POOL};
static uint64_t g_present = 10;
static uint32_t g_slot;

static uint32_t rnd(void)
{
    static uint64_t s = 88172645463325252ull;
    s ^= s << 13;
    s ^= s >> 7;
    s ^= s << 17;
    return (uint32_t)(s >> 16);
}

static void put(uint64_t at, uint64_t n) /* the game writes new data */
{
    for (uint64_t i = 0; i < n; i++) {
        g_mem[at + i] = g_want[at + i] = (uint8_t)(rnd() | 1);
    }
    memset(g_page + at / 4096, 0, (at + n + 4095) / 4096 - at / 4096);
}

/* o2n-local: the service thread grows the candidates' list (nvn_dk.c
   raw_tick): here before every new texture, the list full or not. */
static uint32_t g_grown;
static void tick(void)
{
    uint32_t cap = o2n_nvn_raw_want();
    if (cap) {
        void *block = malloc((size_t)cap * o2n_nvn_raw_entry_size());
        void *old = o2n_nvn_raw_take(block, cap);
        g_grown += old != block;
        free(old);
    }
}

static NvnTex make(uint64_t off, uint64_t size, bool asset)
{
    tick();
    NvnTex t = {.magic = NVN_TEX_MAGIC, .slot = ++g_slot, .pool = &g_pool, .off = (int64_t)off,
                .storage_size = size, .width = 4, .height = 4, .levels = 1};
    g_host[t.slot] = (NvnTexHost){.used = 1, .pool = 1, .poff = (int64_t)off};
    if (raw_add(&t, asset, 0) && asset) {
        raw_init(&t, 0);
    }
    return t;
}

static bool bind(const NvnTex *t)
{
    return g_host[t->slot].raw == NVN_RAW_WAITS &&
           o2n_nvn_raw_bound(t->slot, &g_host[t->slot], g_present);
}

static bool right(uint64_t at, uint64_t n) /* the storage is in the X1's order */
{
    for (uint64_t i = 0; i < n; i++) {
        uint64_t c = i >> 5 & 3, from = c == 1 ? i + 32 : c == 2 ? i - 32 : i;
        if (g_mem[at + i] != g_want[at + from]) {
            return false;
        }
    }
    return true;
}

static void gone(NvnTex *t)
{
    raw_drop(t, false);
    t->magic = 0;
}

int main(void)
{
    g_nvn.pools[0] = (NvnPoolHost){1, g_mem, POOL};
    o2n_nvn_raw_on(true);

    /* Written after the init, never flushed. */
    NvnTex a = make(0x1000, 0x44000, false);
    CHECK(!bind(&a));
    put(0x1000, 0x44000);
    CHECK(!bind(&a)); /* once a present */
    g_present++;
    CHECK(bind(&a) && right(0x1000, 0x44000));
    for (int i = 0; i < 40; i++) {
        g_present++;
        CHECK(!bind(&a) && right(0x1000, 0x44000));
    }
    /* Again in place, all of it: the samples see it. */
    put(0x1000, 0x44000);
    g_present++;
    CHECK(bind(&a) && right(0x1000, 0x44000));
    /* In place, a part, while all of it is still looked at. */
    put(0x1000 + 0x8200, 0x3400);
    g_present++;
    CHECK(bind(&a) && right(0x1000, 0x44000));

    /* Filled in parts, with a bind after each. */
    NvnTex b = make(0x80000, 0x20000, false);
    memset(g_page + 0x80, 1, 0x20);
    for (uint32_t k = 0; k < 4; k++) {
        put(0x80000 + k * 0x8000, 0x8000);
        g_present++;
        CHECK(bind(&b) && right(0x80000, (k + 1) * 0x8000));
    }

    /* Made again over the same data: left as it is. Then over new data. */
    gone(&b);
    b = make(0x80000, 0x20000, false);
    g_present++;
    CHECK(!bind(&b) && right(0x80000, 0x20000));
    gone(&b);
    b = make(0x80000, 0x20000, true); /* and as an asset, converted at its init */
    CHECK(g_host[b.slot].raw == NVN_RAW_INIT && right(0x80000, 0x20000));
    gone(&b);
    put(0x80000, 0x20000);
    b = make(0x80000, 0x20000, false);
    g_present++;
    CHECK(bind(&b) && right(0x80000, 0x20000));
    gone(&b);

    /* A flush after a bind converts nothing twice; one before it neither. */
    put(0x1000, 0x44000);
    raw_flush(&g_pool, 0, POOL);
    CHECK(right(0x1000, 0x44000));
    g_present++;
    CHECK(!bind(&a) && right(0x1000, 0x44000));
    NvnTex c = make(0xC0000, 0x10000, false);
    put(0xC0000, 0x10000);
    raw_flush(&g_pool, 0xC0000, 0x6000);
    g_present++;
    CHECK(bind(&c) && right(0xC0000, 0x10000));
    gone(&c);

    /* What the GPU writes stays: as a target or an image, and through a
       second texture over the storage. */
    for (int how = 0; how < 3; how++) {
        NvnTex d = make(0x100000, 0x10000, false);
        NvnTex e = make(0x100000, 0x10000, false);
        CHECK(g_host[d.slot].raw == NVN_RAW_WAITS && g_host[e.slot].raw == NVN_RAW_ALIAS);
        if (how == 0) {
            raw_drop(&d, true);
        } else if (how == 1) {
            o2n_nvn_raw_image(d.slot, &g_host[d.slot]);
        } else {
            o2n_nvn_raw_image(e.slot, &g_host[e.slot]);
        }
        put(0x100000, 0x10000);
        static uint8_t was[0x10000];
        memcpy(was, g_mem + 0x100000, sizeof(was));
        g_present++;
        CHECK(!bind(&d) && !bind(&e) && !memcmp(was, g_mem + 0x100000, sizeof(was)));
        gone(&d);
        gone(&e);
    }

    /* The pool goes: nothing of it is looked at again. */
    raw_pool_gone(1);
    put(0x1000, 0x44000);
    g_present++;
    CHECK(!bind(&a) && g_raw_n == 0);
    gone(&a);
    for (uint32_t i = 0; i < sizeof(g_raw_gob_used) / 8; i++) {
        CHECK(!g_raw_gob_used[i]);
    }

    /* At random: 24 places, textures made, written, bound, flushed, gone. */
    enum { N = 24, SIZE = 0x9000, EACH = 0x20000 };
    NvnTex t[N] = {{0}};
    bool dirty[N] = {0};
    memset(g_mem, 0, POOL);
    memset(g_want, 0, POOL);
    for (uint32_t step = 0; step < 60000; step++) {
        uint32_t k = rnd() % N;
        uint64_t at = 0x40000 + (uint64_t)k * EACH;
        if (g_slot >= TEXES - 2) {
            break;
        }
        switch (rnd() % 8) {
        case 0:
            if (t[k].magic) {
                /* Data not bound yet goes with its texture. */
                gone(&t[k]);
                if (dirty[k]) {
                    put(at, SIZE);
                }
            } else {
                t[k] = make(at, SIZE, false);
            }
            break;
        case 1:
        case 2:
            if (t[k].magic) {
                /* A piece only while all of it is looked at; whole GOBs, as a
                   loader writes them. */
                const RawTex *e = &g_raw[g_host[t[k].slot].raw_i];
                if (e->gob < 0 || e->whole < 2) {
                    put(at, SIZE);
                } else {
                    uint32_t g0 = rnd() % (SIZE / 512), n = 1 + rnd() % (SIZE / 512 - g0);
                    put(at + g0 * 512ull, n * 512ull);
                }
                dirty[k] = true;
            }
            break;
        case 3:
            raw_flush(&g_pool, (int64_t)at, SIZE);
            if (t[k].magic && g_host[t[k].slot].raw == NVN_RAW_NO) {
                CHECK(right(at, SIZE)); /* converted whole: no candidate now */
                gone(&t[k]);
                put(at, SIZE);
            }
            break;
        default:
            if (t[k].magic) {
                g_present++;
                bind(&t[k]);
                CHECK(right(at, SIZE));
                dirty[k] = false;
            }
        }
    }
    /* A full list lets go of what its init converted before anything else. */
    for (uint32_t k = 0; k < N; k++) {
        gone(&t[k]);
    }
    CHECK(g_raw_bind_gobs > 1000 && !g_raw_bind_full && !g_raw_bind_busy);
    CHECK(g_raw_cap >= RAW_MIN && g_raw_n <= g_raw_cap);
    printf("texbind passed: %u textures, %lu KiB converted, %lu found converted before; "
           "list of %u (grown %u times, at most %u)\n", g_slot,
           (unsigned long)(g_raw_bind_gobs / 2), (unsigned long)g_raw_bind_again, g_raw_cap,
           g_grown, g_raw_peak);
    return 0;
}
