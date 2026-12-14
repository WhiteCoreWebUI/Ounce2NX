/* gpu_readback_cached (nvn.c, the readbacks) against pools, queues and pages
   that keep count. */
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

typedef uint32_t u32;
typedef uint64_t u64;
typedef int32_t s32;
typedef uint32_t Result;
#define R_FAILED(r) ((r) != 0)
#define CUR_THREAD_HANDLE 0xFFFF8000u
#define InfoType_ThreadTickCount 25
#define MemAttr_IsUncached 8
#define NVN_POOL_CPU_CACHED 0x4u
#define NVN_POOL_VIRTUAL 0x200u
#define NVN_POOL_SHADER_CODE 0x40u
#define POOLS 32u
typedef struct {
    uint32_t used, flags;
    uint8_t *cpu;
    uint64_t size;
    uint32_t serial, alias;
} NvnPoolHost;
static struct {
    NvnPoolHost pools[POOLS];
} g_nvn;
static char said[400];
static uint32_t lines, errors;
#define O2N_INFO(...) (lines++, (void)snprintf(said, sizeof(said), __VA_ARGS__))
#define O2N_ERR(...) (errors++, (void)snprintf(said, sizeof(said), __VA_ARGS__))
#define o2n_snprintf snprintf

static uint8_t mem[POOLS][4 << 20];
static bool uncached[POOLS]; /* the pool's pages */
static uint32_t flushes[POOLS], flushed_uncached[POOLS], refuse;
static u64 self = 1, now, cpu;
static uint32_t page_of(const void *a)
{
    return (uint32_t)(((const uint8_t *)a - mem[0]) / sizeof(mem[0]));
}
static void dcache_flush(void *a, size_t n)
{
    (void)n;
    flushes[page_of(a)]++;
    flushed_uncached[page_of(a)] += uncached[page_of(a)];
}
static void (*on_attr)(void); /* another thread, while the pages change */
static Result svcSetMemoryAttribute(void *a, u64 n, u32 mask, u32 v)
{
    if (on_attr) {
        void (*f)(void) = on_attr;
        on_attr = NULL;
        f();
    }
    (void)n;
    if (refuse || mask != MemAttr_IsUncached) {
        return 0xD401;
    }
    uncached[page_of(a)] = v != 0;
    return 0;
}
static Result svcGetThreadId(u64 *t, u32 h)
{
    (void)h;
    *t = self;
    return 0;
}
static Result svcGetThreadPriority(s32 *p, u32 h)
{
    (void)h;
    *p = 56;
    return 0;
}
static Result svcGetInfo(u64 *v, u32 type, u32 h, u64 sub)
{
    (void)type;
    (void)h;
    (void)sub;
    *v = cpu;
    return 0;
}
static u64 armGetSystemTick(void)
{
    return now;
}
static u64 armTicksToNs(u64 t)
{
    return t * 625 / 12;
}
static int32_t o2n_gate_own_priority(uint64_t *t)
{
    (void)t;
    return 56;
}
static uint32_t nvn_pools_top(void)
{
    return POOLS;
}
static bool o2n_nvn_pool_cpu_cached(uint32_t flags)
{
    (void)flags;
    return false;
}
static uint32_t held;
static void post_lock(uint32_t *l)
{
    held += ++*l;
}
static void post_unlock(uint32_t *l)
{
    --*l;
}
/* GPU address: pool << 32 | offset. */
static const uint8_t *o2n_nvn_gpu_to_cpu_any(uint64_t gpu, uint64_t size)
{
    const uint32_t i = (uint32_t)(gpu >> 32);
    return i < POOLS && (uint32_t)gpu + size <= g_nvn.pools[i].size
               ? g_nvn.pools[i].cpu + (uint32_t)gpu
               : NULL;
}
#include "readback.inc"

static uint32_t failed;
#define CHECK(c)                                                                                   \
    do {                                                                                           \
        if (!(c)) {                                                                                \
            failed++;                                                                              \
            printf("line %d: %s\n", __LINE__, #c);                                                 \
        }                                                                                          \
    } while (0)

static uint64_t pool(uint32_t i, uint64_t size, uint32_t flags)
{
    NvnPoolHost *h = &g_nvn.pools[i];
    h->used = 1;
    h->flags = flags;
    h->cpu = mem[i];
    h->size = size;
    h->serial++;
    uncached[i] = true; /* its GPU memory block */
    flushes[i] = flushed_uncached[i] = 0;
    return (uint64_t)i << 32;
}
static void gone(uint32_t i)
{
    rb_pool_gone(i + 1, g_nvn.pools[i].serial);
    uncached[i] = false; /* libnx nvMapClose */
    g_nvn.pools[i].used = 0;
}

static void other_records(void)
{
    const u64 me = self;
    self = 77;
    rb_recorded(23ull << 32, 0x360000);
    self = me;
}
static void other_ends(void)
{
    gone(24);
}

int main(void)
{
    const uint32_t fl = 0x24;            /* Zelda's: cached for the CPU and the GPU */
    const uint64_t sz = 0x390000, n = 0x360000;
    uint64_t a;

    /* Zelda's way, with the switch on. */
    o2n_nvn_set_readback_cached(true);
    a = pool(3, sz, fl);
    rb_recorded(a, n);
    CHECK(uncached[3] && g_rb_live == 1);
    rb_finished(1); /* not submitted yet */
    CHECK(uncached[3]);
    rb_submitted(1);
    rb_finished(2); /* another queue */
    CHECK(uncached[3]);
    self = 2;
    rb_finished(1); /* another thread */
    CHECK(uncached[3]);
    self = 1;
    now = 1000000;
    cpu = 500000;
    rb_finished(1);
    CHECK(!uncached[3] && flushes[3] == 1 && !flushed_uncached[3]);
    now += 19200000;
    cpu += 9600000;
    gone(3);
    CHECK(g_rb_live == 0 && lines == 1 && strstr(said, "stood 1000 ms") &&
          strstr(said, "500 ms of CPU time") && strstr(said, " cached for the CPU"));
    puts(said);

    /* Used again: uncached again when the next copy is recorded, and for good. */
    a = pool(4, sz, fl);
    for (int i = 0; i < 3; i++) {
        rb_recorded(a, n);
        CHECK(uncached[4]);
        rb_submitted(1);
        rb_finished(1);
        CHECK(uncached[4] == (i > 0));
    }
    gone(4);
    CHECK(g_rb_live == 0);

    /* A second copy before the wait: its submit may come after it. */
    a = pool(20, sz, fl);
    rb_recorded(a, n);
    rb_submitted(1);
    rb_recorded(a, n);
    rb_finished(1);
    CHECK(uncached[20]);
    rb_submitted(1);
    rb_finished(1);
    CHECK(uncached[20]);
    gone(20);
    /* Two copies in one submit are one picture. */
    a = pool(21, sz, fl);
    rb_recorded(a, n);
    rb_recorded(a, n);
    rb_submitted(1);
    rb_finished(1);
    CHECK(!uncached[21]);
    gone(21);
    /* The second one from another thread: the first one's wait is not its. */
    a = pool(22, sz, fl);
    rb_recorded(a, n);
    self = 2;
    rb_recorded(a, n);
    self = 1;
    rb_submitted(1);
    rb_finished(1);
    CHECK(uncached[22]);
    gone(22);
    /* The same while the pages change, and the pool's end then. */
    a = pool(23, sz, fl);
    rb_recorded(a, n);
    rb_submitted(1);
    on_attr = other_records;
    rb_finished(1);
    CHECK(uncached[23]);
    gone(23);
    a = pool(24, sz, fl);
    rb_recorded(a, n);
    rb_submitted(1);
    on_attr = other_ends;
    rb_finished(1);
    CHECK(!uncached[24] && g_rb_live == 0);

    /* Off: followed and told, not cached. */
    o2n_nvn_set_readback_cached(false);
    a = pool(5, sz, fl);
    rb_recorded(a, n);
    rb_submitted(1);
    rb_finished(1);
    CHECK(uncached[5] && !flushes[5]);
    gone(5);
    CHECK(strstr(said, " uncached for the CPU"));
    o2n_nvn_set_readback_cached(true);

    /* Not such a copy: small, a part of the pool, not CPU cached, past its end. */
    rb_recorded(pool(6, sz, fl), 0x10000);
    rb_recorded(pool(6, sz, fl), sz / 2);
    rb_recorded(pool(6, sz, 0x22), n);
    rb_recorded(pool(6, sz, fl | NVN_POOL_VIRTUAL), n);
    rb_recorded(pool(6, sz, fl) + 0x100000, n);
    rb_recorded(0x7700000000ull, n);
    CHECK(g_rb_live == 0);

    /* The kernel refuses: told once, the pool stays as it is. */
    refuse = 1;
    a = pool(7, sz, fl);
    rb_recorded(a, n);
    rb_submitted(1);
    rb_finished(1);
    CHECK(uncached[7] && errors == 1 && !g_rb[0].cached);
    gone(7);
    refuse = 0;

    /* A pool that ends before the wait, its slot taken by the next one. */
    a = pool(8, sz, fl);
    rb_recorded(a, n);
    rb_submitted(1);
    gone(8);
    a = pool(8, sz, fl);
    rb_finished(1);
    CHECK(uncached[8] && g_rb_live == 0);

    /* More at once than the table holds; every one leaves it. */
    for (uint32_t i = 10; i < 22; i++) {
        rb_recorded(pool(i, sz, fl), n);
    }
    CHECK(g_rb_live == RB_MAX);
    rb_submitted(1);
    rb_finished(1);
    for (uint32_t i = 10; i < 22; i++) {
        CHECK(uncached[i] == (i >= 10 + RB_MAX));
        gone(i);
    }
    CHECK(g_rb_live == 0);
    for (uint32_t i = 0; i < 1000; i++) {
        rb_recorded(pool(9, sz, fl), n);
        rb_submitted(1);
        rb_finished(1);
        CHECK(!uncached[9]);
        gone(9);
    }
    CHECK(g_rb_live == 0 && g_rb_lock == 0 && lines == RB_LINES);
    if (failed) {
        return 1;
    }
    puts("readback passed");
    return 0;
}
