/* Memory reclaim: gives back all-zero pages of the game's heap when the
   process runs short. See o2n/reclaim.h. Runtime threads only. */

#include <switch.h>

#include <malloc.h>

#include <stdlib.h>
#include <string.h>

#include "o2n/cardwhen.h"
#include "o2n/commit.h"
#include "o2n/commit_boot.h"
#include "o2n/gate.h"
#include "o2n/log.h"
#include "o2n/boot.h"
#include "o2n/gfx.h"
#include "o2n/giveback.h"
#include "o2n/loader.h"
#include "o2n/pack.h"
#include "o2n/reclaim.h"
#include "o2n/swap.h"
extern uint32_t g_section_aborts;

extern uint64_t g_o2n_unpin_count; /* commit_asm.s: pinned threads let go at the entry */

/* A pass runs when less than this is free in the process. The NVN service
   keeps 128 MiB free for the game's own heap when it maps GPU memory
   (GPU_MAP_HEADROOM), so this leaves room for GPU memory on top. */
/* With swap (o2n/swap.h) more is kept free: the GPU pools cannot wait for a pass (a mesh draw over
   pages a pool found no room for faulted the GPU with 200 MiB free). */
#define RECLAIM_BELOW (o2n_swap_on() ? (768ull << 20) : (512ull << 20))
/* At most this much per pass, and passes at least this far apart (ns). */
#define RECLAIM_MAX_PASS (512ull << 20)
#define RECLAIM_EVERY_NS (2000ull * 1000000ull)
#define RECLAIM_NOW_EVERY_NS (250ull * 1000000ull)
/* Runs shorter than this many pages are left: each run the kernel unmaps
   splits its memory blocks, which come from the title's system resource. */
#define RECLAIM_MIN_PAGES 4
/* Stop when the system resource has less than this left. */
#define RECLAIM_RESOURCE_SPARE (8ull << 20)
/* The game is paused at most this long at a time (ns), and runs at least
   this long between two pauses of a pass. A background pass (the supervisor's,
   with more than RECLAIM_URGENT free) uses the short pause and the long gap,
   so a frame sees at most one pause: with 8 ms pauses 2 ms apart a pass of
   four to six pauses fell into one frame, which then took 104-190 ms
   (a pass every ~60 frames). */
#define RECLAIM_PAUSE_NS (8ull * 1000000ull)
#define RECLAIM_GAP_NS (2ull * 1000000ull)
#define RECLAIM_BG_PAUSE_NS (4ull * 1000000ull)
/* A pause waits this long for a thread to leave a preemption-free section of
   the SDK (microseconds long), then gives up (o2n/reclaim.h o2n_pause_thread). */
#define PAUSE_SECTION_NS (500ull * 1000ull)
#define RECLAIM_BG_GAP_NS (25ull * 1000000ull)
/* Below this free, the supervisor's pass runs as before: at the supervisor's
   priority and with the long pauses. */
#define RECLAIM_URGENT (o2n_swap_on() ? (384ull << 20) : (256ull << 20))
/* A pass for a failed map wants at least this much on top. */
#define RECLAIM_OOM_WANT (128ull << 20)
/* The short spacing below RECLAIM_URGENT only after a pass that gave back
   at least this much. */
#define RECLAIM_NOW_WORTH (32ull << 20)
/* A background pass prescans at this priority, below the game's threads
   (its main thread runs at 44), on any of the application's cores: the
   supervisor (priority 24, core 0, the core the game pins its main thread
   to) read up to 1 GiB while the game waited for that core. */
#define RECLAIM_SCAN_PRIORITY 0x3B
#define RECLAIM_SCAN_CORES 0x7
/* Packing in a hurry (PACK_HURRY) reads above the game's threads, but just
   below the graphics service (26, gfx_service.c) and off core 0, or the
   game's main thread would stand still for a whole stage. */
#define RECLAIM_HURRY_PRIORITY 27
#define RECLAIM_HURRY_CORE 1
#define RECLAIM_HURRY_CORES 0x6
#define RECLAIM_MAX_RUNS 16384
/* A prescan reads at most this many chunks (1 GiB at 64 KiB); the next one
   goes on from there. */
#define RECLAIM_SCAN_CHUNKS 16384

typedef struct {
    uint64_t addr, size;
} Run;

static Run g_runs[RECLAIM_MAX_RUNS];
static uint32_t g_nruns;
static uint64_t g_run_bytes;
static uint64_t *g_skip;    /* one bit per chunk: in a pool or named by an SVC in flight */
static size_t g_skip_words;
static uint64_t g_cursor; /* chunk index the next prescan starts at */
static uint32_t g_busy;
static uint32_t g_pause_lock;
static bool g_ready;
static u64 g_last_pass, g_last_now;
static uint64_t g_last_got; /* given back by the supervisor's last pass */
static uint32_t g_refused_told; /* O2N_GATE_REFUSED_* reasons logged */
/* The least free memory seen at a tick (every supervisor tick: 100 ms, 5 ms
   while a freeze profile samples), since the last status line and in the
   run, and the frames presented by then. The reclaim lines only showed it
   at a pass (at most every 2 s). */
static uint64_t g_low_win = UINT64_MAX, g_low_run = UINT64_MAX;
static uint32_t g_low_win_frame, g_low_run_frame;
/* The runtime heap (O2N_LAUNCHER_HEAP): the most malloc took from it at a
   tick (newlib keeps no peak), at most every 100 ms; logged when it grew. */
#define HEAP_SAMPLE_NS 100000000ull
static uint64_t g_heap_most, g_heap_logged;
static u64 g_heap_sampled;

static struct {
    uint64_t passes, bytes, runs, busy, not_zero, failed, skipped, refused, pauses;
    uint64_t oom_passes; /* passes for a game thread waiting after a failed map */
    uint64_t pause_ns_max;
    uint64_t pause_ns_total;
    uint64_t last_bytes;
    uint32_t last_rc;
    bool bg_noted;
    /* The game's own memory (own-memory reclaims): runs given back, kept by the
       kernel, written meanwhile, failed unmaps, left out (a pool or an SVC
       names them), batches that left them all out (too many pools or SVC
       ranges), bytes given back. */
    uint64_t own_runs, own_busy, own_not_zero, own_failed, own_skipped, own_refused, own_bytes;
    /* The data finalized pools left (o2n/giveback.h O2nGbKeep): runs given
       back, bytes, runs forgotten because their bytes changed or they are no
       plain memory any more, failed unmaps, runs left (a live pool or an SVC
       names them), batches that could not check them (too many pools or SVC
       ranges) or found the list busy. */
    uint64_t kept_runs, kept_bytes, kept_changed, kept_busy, kept_failed, kept_skipped,
        kept_refused, kept_locked;
    /* Of those given back, runs the game had made a pool over again (only
       for a map that failed), and runs left because of that. */
    uint64_t kept_reused_runs, kept_reused_left;
    uint64_t pack_bytes; /* packed by passes, in all */
    uint64_t sections;   /* pauses given up for a thread that stayed in a section */
} g_stat;

/* memory_backoff_ms (o2n/config.h). Near the limit (EVT121, EVT124, EVT127)
   the graphics service's own passes, run before it refuses GPU memory
   (o2n_reclaim_now), scanned and then packed for up to PACK_STAGE_NS every
   RECLAIM_NOW_EVERY_NS; the stages packed 0-4 MiB in 254-305 ms each, and
   game threads waited 178-348 ms a frame on the service ("service thread 359
   ms, most in pool range"). With a backoff, what found under BACKOFF_WORTH
   is not run again for that long: a packing stage (in any pass but the
   supervisor's for a game thread waiting after a failed map, or packing
   ahead), and a service pass (the GPU map is then refused at once, as after
   a pass that found too little; the supervisor's passes go on). */
#define BACKOFF_WORTH (1ull << 20)
static uint64_t g_backoff_ns;
static u64 g_pack_quiet_until, g_now_quiet_until; /* system ticks; 0: none */
static uint64_t g_pack_quiets, g_pack_skips, g_now_quiets, g_now_skips;
static bool g_service_ran; /* the service's last o2n_reclaim_now ran a pass (service thread) */

/* EVT162: a graphics service pass (o2n_reclaim_now) runs no packing stage
   itself. EVT161: each ran one of up to PACK_STAGE_NS at the service's
   priority, and every game thread calling the service waited for it (pool 73
   buffer blocks: 343-358 ms a call; frames of 350-880 ms, "pool range" 44 ms
   a frame on average). EVT159-160 ran no service pass for buffer windows, and
   without those stages packing fell behind and the game ran out of memory.
   So the pass leaves what it still wants in g_pack_ask, and the supervisor's
   next tick (pack_asked) packs it, at most every RECLAIM_NOW_EVERY_NS like the
   service's passes, reading at the low priority of its own stages. */
static uint64_t g_pack_ask;
static u64 g_pack_ask_last;
static uint64_t g_pack_asks, g_pack_ask_stages, g_pack_ask_bytes, g_pack_ask_ns;
static uint64_t g_pack_asks_busy;   /* left while the supervisor was in a pass or stage */
static uint64_t g_pack_ask_hurried; /* stages that read in a hurry (PACK_HURRY) */

static void pack_ask(uint64_t want)
{
    if (want > __atomic_load_n(&g_pack_ask, __ATOMIC_RELAXED)) {
        __atomic_store_n(&g_pack_ask, want, __ATOMIC_RELEASE);
    }
    g_pack_asks++;
}

/* memory_pack_steady (o2n/config.h, EVT167): below this much free the
   supervisor goes on packing between its passes while the stages pay
   (pack_steady). Bytes; 0: off. */
static uint64_t g_steady_below;

void o2n_reclaim_set_steady(uint32_t mib)
{
    g_steady_below = (uint64_t)mib << 20;
}

/* memory_pack_burst (o2n/config.h, EVT168; pack_burst). */
static bool g_burst_pack;

void o2n_reclaim_set_burst(bool on)
{
    g_burst_pack = on;
}

void o2n_reclaim_set_backoff(uint32_t ms)
{
    g_backoff_ns = (uint64_t)ms * 1000000ull;
}

static bool quiet_now(const u64 *until)
{
    u64 u = __atomic_load_n(until, __ATOMIC_RELAXED);
    return g_backoff_ns && u && (int64_t)(armGetSystemTick() - u) < 0;
}

/* After something asked for `asked` bytes gave back got: quiet for the
   backoff if it found too little. Logs the first time for each kind. */
static void quiet_after(u64 *until, uint64_t *count, uint64_t got, uint64_t asked,
                        const char *what)
{
    if (!g_backoff_ns || got >= BACKOFF_WORTH || got >= asked) {
        return;
    }
    __atomic_store_n(until, armGetSystemTick() + armNsToTicks(g_backoff_ns), __ATOMIC_RELAXED);
    if ((*count)++ == 0) {
        O2N_INFO("memory reclaim: %s found %lu KiB; off for %lu ms (memory_backoff_ms)", what,
                 (unsigned long)(got >> 10), (unsigned long)(g_backoff_ns / 1000000ull));
    }
}

void o2n_pause_lock(void)
{
    while (__atomic_exchange_n(&g_pause_lock, 1, __ATOMIC_ACQUIRE)) {
        svcSleepThread(1000000);
    }
}

bool o2n_pause_trylock(void)
{
    return !__atomic_exchange_n(&g_pause_lock, 1, __ATOMIC_ACQUIRE);
}

void o2n_pause_unlock(void)
{
    __atomic_store_n(&g_pause_lock, 0, __ATOMIC_RELEASE);
}

bool o2n_pause_lock_taken(void)
{
    return __atomic_load_n(&g_pause_lock, __ATOMIC_ACQUIRE) != 0;
}

static uint64_t free_bytes(void)
{
    u64 used = 0, total = 0;
    svcGetInfo(&used, InfoType_UsedMemorySize, CUR_PROCESS_HANDLE, 0);
    svcGetInfo(&total, InfoType_TotalMemorySize, CUR_PROCESS_HANDLE, 0);
    return total > used ? total - used : 0;
}

static uint64_t resource_left(void)
{
    u64 size = 0, used = 0;
    svcGetInfo(&size, InfoType_SystemResourceSizeTotal, CUR_PROCESS_HANDLE, 0);
    svcGetInfo(&used, InfoType_SystemResourceSizeUsed, CUR_PROCESS_HANDLE, 0);
    return size > used ? size - used : 0;
}

static void skip_range(void *ctx, uint64_t addr, uint64_t size)
{
    (void)ctx;
    const O2nCommit *c = &g_o2n_commit;
    uint64_t limit = c->limit;
    if (!size || addr >= c->base + limit || addr + size <= c->base || addr + size < addr) {
        return;
    }
    uint64_t lo = addr > c->base ? addr - c->base : 0;
    uint64_t hi = addr + size - c->base;
    if (hi > limit) {
        hi = limit;
    }
    for (uint64_t idx = lo >> c->shift; idx <= (hi - 1) >> c->shift; idx++) {
        g_skip[idx / 64] |= 1ull << (idx % 64);
    }
}

static bool skipped(uint64_t addr)
{
    uint64_t idx = (addr - g_o2n_commit.base) >> g_o2n_commit.shift;
    return (g_skip[idx / 64] >> (idx % 64)) & 1;
}

static void add_run(void *ctx, uint64_t addr, uint64_t size)
{
    (void)ctx;
    if (g_nruns < RECLAIM_MAX_RUNS) {
        g_runs[g_nruns].addr = addr;
        g_runs[g_nruns].size = size;
        g_nruns++;
        g_run_bytes += size;
    }
}

/* What the last prescan saw (logged with the pass). */
static struct {
    uint64_t want, chunks, pooled, zero_pages, unread, queries;
} g_scan;

/* The memory block the last QueryMemory of the prescan returned, and
   whether its pages may be read. */
static uint64_t g_block_lo, g_block_hi;
static bool g_block_readable;

/* The prescan reads only pages that QueryMemory shows mapped (Normal),
   readable and with no attribute (not locked by an IPC request), one call
   per memory block. A page of a chunk with holes used to be read and fault,
   resolved by the exception entry's fix-up: one exception round trip per
   unmapped page, and a wait for the user exception slot, which a game
   thread waiting for memory after a failed map holds for up to 2 s
   (commit_asm.s), while it waits for this very pass. The reads still go
   through o2n_safe_all_zero for a page locked after the query. */
static int scan_all_zero(const void *p, size_t n)
{
    uint64_t a = (uint64_t)(uintptr_t)p;
    if (a < g_block_lo || a + n > g_block_hi) {
        MemoryInfo mi;
        u32 pi;
        g_scan.queries++;
        if (R_FAILED(svcQueryMemory(&mi, &pi, a))) {
            g_block_lo = g_block_hi = 0;
            g_scan.unread++;
            return 0;
        }
        g_block_lo = mi.addr;
        g_block_hi = mi.addr + mi.size;
        g_block_readable = mi.type == 0x05 /* Normal */ && (mi.perm & Perm_R) && mi.attr == 0;
        if (a < g_block_lo || a + n > g_block_hi) {
            g_block_lo = g_block_hi = 0;
            g_scan.unread++;
            return 0;
        }
    }
    if (!g_block_readable) {
        g_scan.unread++;
        return 0;
    }
    return o2n_safe_all_zero(p, n);
}

static bool scan_chunk(void *ctx, uint64_t addr)
{
    (void)ctx;
    if (skipped(addr)) {
        g_scan.pooled++;
        return true;
    }
    g_scan.chunks++;
    int32_t z = o2n_commit_zero_runs(&g_o2n_commit, addr, RECLAIM_MIN_PAGES, scan_all_zero,
                                     add_run, NULL);
    if (z > 0) {
        g_scan.zero_pages += (uint64_t)z;
    }
    return g_nruns < RECLAIM_MAX_RUNS && g_run_bytes < g_scan.want &&
           g_scan.chunks < RECLAIM_SCAN_CHUNKS;
}

/* The game's own memory: what it maps itself with MapPhysicalMemory, in the
   alias region below the runtime's side range (o2n/gate.h lazy_side). A
   title that maps all of its memory this way has no lazy heap, so the scan
   above reads nothing (one title: 0 MiB in 37 passes, with 3.2 GiB mapped
   by the game). Each prescan also counts the all-zero 64 KiB chunks of that
   memory outside the NVN pools and outside what the pools gave back
   (o2n/giveback.h), as far as RECLAIM_SCAN_CHUNKS allows, going on from
   where the last one stopped. They are counted only, not given back: the
   count says what giving them back would gain. */
#define OWN_CHUNK O2N_GB_CHUNK
#define OWN_PAGE 0x1000ull
#define OWN_MAX_SPANS O2N_NVN_MAX_POOLS

/* Runs given back at once are at most this long (the pass reads a run again
   while the game is paused). */
#define OWN_RUN_MAX (16 * OWN_CHUNK)

static Run g_spans[OWN_MAX_SPANS];
static uint32_t g_nspans;
static bool g_spans_full;
static bool g_own_on; /* own-memory reclaims, after their self-test */
static uint64_t g_own_lo, g_own_hi, g_own_cursor;
static struct {
    uint64_t read, pooled, out, unread, zero, queries;
    bool too_many_pools;
} g_own;

static void own_range(void)
{
    u64 alias = 0, size = 0;
    if (R_FAILED(svcGetInfo(&alias, InfoType_AliasRegionAddress, CUR_PROCESS_HANDLE, 0)) ||
        R_FAILED(svcGetInfo(&size, InfoType_AliasRegionSize, CUR_PROCESS_HANDLE, 0)) || !size) {
        return;
    }
    uint64_t hi = alias + size;
    if (g_o2n_gate.lazy) {
        hi = g_o2n_gate.pack_store ? g_o2n_gate.pack_store
             : g_o2n_gate.lazy_side ? g_o2n_gate.lazy_side
                                    : g_o2n_gate.lazy_base;
    }
    g_own_lo = (alias + OWN_CHUNK - 1) & ~(OWN_CHUNK - 1);
    g_own_hi = hi & ~(OWN_CHUNK - 1);
    if (g_own_hi <= g_own_lo) {
        g_own_lo = g_own_hi = 0;
    }
}

static void add_span(void *ctx, uint64_t addr, uint64_t size)
{
    (void)ctx;
    if (g_nspans < OWN_MAX_SPANS) {
        g_spans[g_nspans].addr = addr;
        g_spans[g_nspans].size = size;
        g_nspans++;
    } else {
        g_spans_full = true;
    }
}

static int span_cmp(const void *a, const void *b)
{
    uint64_t x = ((const Run *)a)->addr, y = ((const Run *)b)->addr;
    return x < y ? -1 : x > y;
}

/* The pools' spans, sorted and merged. False if there are too many. */
static bool g_spans_for_pack; /* own_spans lists what packing leaves out */

static bool own_spans(void)
{
    g_nspans = 0;
    g_spans_full = false;
    if (g_spans_for_pack) {
        o2n_nvn_pool_spans_pack(add_span, NULL);
    } else {
        o2n_nvn_pool_spans(add_span, NULL);
    }
    if (g_spans_full) {
        return false;
    }
    qsort(g_spans, g_nspans, sizeof(Run), span_cmp);
    uint32_t n = 0;
    for (uint32_t i = 0; i < g_nspans; i++) {
        uint64_t end = g_spans[i].addr + g_spans[i].size;
        if (n && g_spans[i].addr <= g_spans[n - 1].addr + g_spans[n - 1].size) {
            if (end > g_spans[n - 1].addr + g_spans[n - 1].size) {
                g_spans[n - 1].size = end - g_spans[n - 1].addr;
            }
        } else {
            g_spans[n++] = g_spans[i];
        }
    }
    g_nspans = n;
    return true;
}

/* True if [addr, addr + size) overlaps a pool. */
static bool in_spans(uint64_t addr, uint64_t size)
{
    uint32_t lo = 0, hi = g_nspans;
    while (lo < hi) { /* the first span that ends after addr */
        uint32_t mid = (lo + hi) / 2;
        if (g_spans[mid].addr + g_spans[mid].size <= addr) {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    return lo < g_nspans && g_spans[lo].addr < addr + size;
}

/* 1 if the chunk reads all zero, 0 if not, -1 if a page could not be read. */
static int own_chunk_zero(uint64_t addr)
{
    for (uint64_t off = 0; off < OWN_CHUNK; off += OWN_PAGE) {
        int z = o2n_safe_all_zero((const void *)(uintptr_t)(addr + off), OWN_PAGE);
        if (z != 1) {
            return z;
        }
    }
    return 1;
}

/* With own-memory reclaims: consecutive all-zero chunks become runs of at most
   OWN_RUN_MAX for the pass, while there is room and the pass wants more. */
static uint64_t g_own_run, g_own_run_size;

static void own_run_end(void)
{
    if (g_own_run_size && g_nruns < RECLAIM_MAX_RUNS && g_run_bytes < g_scan.want) {
        add_run(NULL, g_own_run, g_own_run_size);
    }
    g_own_run_size = 0;
}

static void own_run_add(uint64_t c)
{
    if (!g_own_on) {
        return;
    }
    if (g_own_run_size && (g_own_run + g_own_run_size != c || g_own_run_size >= OWN_RUN_MAX)) {
        own_run_end();
    }
    if (!g_own_run_size) {
        g_own_run = c;
    }
    g_own_run_size += OWN_CHUNK;
}

/* Reads [from, to) of the game's own memory, at most *budget chunks. Returns
   where it stopped (to if it got there). */
static uint64_t own_scan_part(uint64_t from, uint64_t to, uint32_t *budget)
{
    uint64_t at = from;
    while (at < to && *budget) {
        MemoryInfo mi;
        u32 pi;
        g_own.queries++;
        if (R_FAILED(svcQueryMemory(&mi, &pi, at)) || mi.addr + mi.size <= at) {
            return to;
        }
        uint64_t bend = mi.addr + mi.size < to ? mi.addr + mi.size : to;
        if (mi.type == 0x05 /* Normal: MapPhysicalMemory's */ && mi.perm == Perm_Rw &&
            mi.attr == 0) {
            uint64_t c = (at + OWN_CHUNK - 1) & ~(OWN_CHUNK - 1);
            for (; c + OWN_CHUNK <= bend; c += OWN_CHUNK) {
                if (!*budget) {
                    return c;
                }
                (*budget)--;
                if (in_spans(c, OWN_CHUNK)) {
                    g_own.pooled += OWN_CHUNK;
                    own_run_end();
                    continue;
                }
                if (o2n_gb_is_out(&g_o2n_gb, c)) {
                    g_own.out += OWN_CHUNK;
                    own_run_end();
                    continue;
                }
                g_own.read += OWN_CHUNK;
                int z = own_chunk_zero(c);
                if (z < 0) {
                    g_own.unread += OWN_CHUNK;
                } else if (z) {
                    g_own.zero += OWN_CHUNK;
                    own_run_add(c);
                    continue;
                }
                own_run_end();
            }
        }
        own_run_end();
        at = mi.addr + mi.size;
    }
    return at < to ? at : to;
}

static void own_scan(void)
{
    memset(&g_own, 0, sizeof(g_own));
    if (!g_own_hi) {
        return;
    }
    if (!own_spans()) {
        g_own.too_many_pools = true;
        return;
    }
    uint32_t budget = RECLAIM_SCAN_CHUNKS;
    uint64_t start = g_own_cursor >= g_own_lo && g_own_cursor < g_own_hi ? g_own_cursor : g_own_lo;
    g_own_run_size = 0;
    uint64_t at = own_scan_part(start, g_own_hi, &budget);
    if (at >= g_own_hi && budget && start > g_own_lo) {
        at = own_scan_part(g_own_lo, start, &budget);
    }
    own_run_end();
    g_own_cursor = at >= g_own_hi ? g_own_lo : at;
}

/* While the game is paused (batch): the ranges SVCs in flight name, for the
   own runs (the lazy heap's go into g_skip). */
#define OWN_MAX_HELD 512
static Run g_held_own[OWN_MAX_HELD];
static uint32_t g_nheld_own;
static bool g_held_full;

static void held_range(void *ctx, uint64_t addr, uint64_t size)
{
    skip_range(ctx, addr, size);
    if (!g_own_on || !size) {
        return;
    }
    if (g_nheld_own < OWN_MAX_HELD) {
        g_held_own[g_nheld_own].addr = addr;
        g_held_own[g_nheld_own].size = size;
        g_nheld_own++;
    } else {
        g_held_full = true;
    }
}

static bool held_by_svc(uint64_t addr, uint64_t size)
{
    for (uint32_t i = 0; i < g_nheld_own; i++) {
        const Run *h = &g_held_own[i];
        if (h->addr < addr + size && addr < h->addr + h->size) {
            return true;
        }
    }
    return false;
}

/* Runs of zero pages outside the pools, while the game runs (a page may be
   written after this; the pass checks again with the page read-only). Goes
   on from where the last one stopped. */
static void prescan(uint64_t want)
{
    g_nruns = 0;
    g_run_bytes = 0;
    memset(&g_scan, 0, sizeof(g_scan));
    g_scan.want = want;
    g_block_lo = g_block_hi = 0; /* the memory map changed since the last prescan */
    memset(g_skip, 0, g_skip_words * sizeof(uint64_t));
    o2n_nvn_pool_spans(skip_range, NULL);
    o2n_commit_scan(&g_o2n_commit, &g_cursor, scan_chunk, NULL);
    own_scan();
}

static void log_scan(void)
{
    O2N_INFO("memory reclaim: last scan read %lu chunks (%lu in NVN pools passed over; %lu pages "
             "not mapped or not readable, %lu memory queries): %lu MiB in all-zero pages, %lu "
             "MiB of them in %u runs of %u pages or more (wanted %lu MiB)",
             (unsigned long)g_scan.chunks, (unsigned long)g_scan.pooled,
             (unsigned long)g_scan.unread, (unsigned long)g_scan.queries,
             (unsigned long)((g_scan.zero_pages * O2N_COMMIT_PAGE) >> 20),
             (unsigned long)(g_run_bytes >> 20), g_nruns, RECLAIM_MIN_PAGES,
             (unsigned long)(g_scan.want >> 20));
    if (g_own.too_many_pools) {
        O2N_INFO("memory reclaim: the game's own memory was not read (more than %u NVN pools)",
                 OWN_MAX_SPANS);
    } else if (g_own.read || g_own.pooled || g_own.out) {
        O2N_INFO_LONG("memory reclaim: the game's own memory (MapPhysicalMemory): the last scan read "
                 "%lu MiB outside the NVN pools (%lu MiB in pools passed over, %lu MiB given "
                 "back already, %lu MiB not readable, %lu memory queries): %lu MiB in all-zero "
                 "64 KiB chunks (%s)",
                 (unsigned long)(g_own.read >> 20), (unsigned long)(g_own.pooled >> 20),
                 (unsigned long)(g_own.out >> 20), (unsigned long)(g_own.unread >> 20),
                 (unsigned long)g_own.queries, (unsigned long)(g_own.zero >> 20),
                 g_own_on ? "own-memory reclaims: given back" : "counted, not given back");
    }
    if (g_own_on) {
        O2N_INFO_LONG("memory reclaim: own memory: %lu MiB of the game's own memory given back in all "
                 "(%lu runs; %lu kept by the kernel, %lu written meanwhile, %lu failed unmaps, "
                 "%lu in a pool or named by an SVC, %lu left out by a batch that could not list "
                 "them); %lu chunks touched and mapped again so far (all give-backs)",
                 (unsigned long)(g_stat.own_bytes >> 20), (unsigned long)g_stat.own_runs,
                 (unsigned long)g_stat.own_busy, (unsigned long)g_stat.own_not_zero,
                 (unsigned long)g_stat.own_failed, (unsigned long)g_stat.own_skipped,
                 (unsigned long)g_stat.own_refused,
                 (unsigned long)__atomic_load_n(&g_o2n_gb.faults, __ATOMIC_RELAXED));
        if (g_stat.kept_runs || g_stat.kept_changed || g_stat.kept_busy || g_stat.kept_failed ||
            g_stat.kept_refused || g_stat.kept_locked || g_stat.kept_reused_left) {
            O2N_INFO_LONG("memory reclaim: data finalized pools left: %lu MiB given back in all "
                          "(%lu runs, %lu of them made over again before, for a map that "
                          "failed; %lu passed over because a pool was made over them again; "
                          "%lu forgotten because their bytes changed, %lu because "
                          "they are no plain memory now, %lu failed unmaps, %lu passed over in "
                          "a live pool or named by an SVC, %lu batches that could not check "
                          "them, %lu that found the list busy)",
                          (unsigned long)(g_stat.kept_bytes >> 20),
                          (unsigned long)g_stat.kept_runs, (unsigned long)g_stat.kept_reused_runs,
                          (unsigned long)g_stat.kept_reused_left,
                          (unsigned long)g_stat.kept_changed,
                          (unsigned long)g_stat.kept_busy, (unsigned long)g_stat.kept_failed,
                          (unsigned long)g_stat.kept_skipped, (unsigned long)g_stat.kept_refused,
                          (unsigned long)g_stat.kept_locked);
        }
    }
}

static bool plain(uint64_t addr, uint64_t size)
{
    MemoryInfo mi;
    u32 pi;
    if (R_FAILED(svcQueryMemory(&mi, &pi, addr))) {
        return false;
    }
    return mi.type == 0x05 /* Normal: MapPhysicalMemory's (self-test) */ &&
           mi.perm == Perm_Rw && mi.attr == 0 && mi.addr <= addr &&
           addr + size <= mi.addr + mi.size;
}

static uint32_t protect(uint64_t addr, uint64_t size, bool writable)
{
    return svcSetMemoryPermission((void *)(uintptr_t)addr, size, writable ? Perm_Rw : Perm_R);
}

/* Plain reads: the range was checked mapped and readable, and nothing can
   unmap it meanwhile. A fault here would wait for the user exception slot,
   which a paused game thread may hold. */
static int plain_all_zero(const void *p, size_t n)
{
    const volatile uint64_t *w = p;
    for (size_t i = 0; i < n / 8; i++) {
        if (w[i]) {
            return 0;
        }
    }
    return 1;
}

static const O2nReclaimOps k_ops = {plain, protect, o2n_commit_svc_unmap, plain_all_zero};

/* With the game paused (batch): gives back the data finalized pools left
   (o2n/giveback.h O2nGbKeep), oldest first from run *next, until want is met
   or the time is up. A run a live pool covers or an SVC names stays noted;
   one whose bytes changed, or that is no plain memory any more, is forgotten
   (the game uses that memory again); a failed unmap leaves it noted. A run
   the game made a pool over again before (o2n/giveback.h reused) goes only
   with reused (a map failed): the game makes its pools again over what it
   left, and such a pool would read zero. Returns 1 if runs are left to try,
   2 if the list was busy (the service thread notes a pool), 0 if not. */
static int kept_batch(uint32_t *next, uint64_t want, uint64_t *got, u64 t0, uint64_t pause_ns,
                      bool reused)
{
    if (!o2n_nvn_kept_trylock()) {
        g_stat.kept_locked++;
        return 2;
    }
    O2nGbKeep *k = &g_o2n_gb_keep;
    uint32_t i = *next;
    int more = 0;
    while (i < k->n && *got < want) {
        const O2nGbKept e = k->e[i];
        if (in_spans(e.addr, e.size) || held_by_svc(e.addr, e.size)) {
            g_stat.kept_skipped++;
            i++;
            continue;
        }
        bool was_reused = o2n_gb_kept_reused(k, &g_o2n_gb, e.addr, e.size);
        if (was_reused && !reused) {
            g_stat.kept_reused_left++;
            i++;
            continue;
        }
        switch (o2n_gb_reclaim_kept(k, &g_o2n_gb, &e, &k_ops, o2n_gb_hash)) {
        case O2N_RECLAIM_DONE:
            *got += e.size;
            g_stat.kept_runs++;
            g_stat.kept_reused_runs += was_reused;
            g_stat.kept_bytes += e.size;
            o2n_nvn_kept_given(e.size);
            o2n_gb_keep_remove(k, &g_o2n_gb, i);
            break;
        case O2N_RECLAIM_NOT_ZERO:
            g_stat.kept_changed++;
            o2n_gb_keep_remove(k, &g_o2n_gb, i);
            break;
        case O2N_RECLAIM_BUSY:
            g_stat.kept_busy++;
            o2n_gb_keep_remove(k, &g_o2n_gb, i);
            break;
        case O2N_RECLAIM_FAILED:
            g_stat.kept_failed++;
            i++;
            break;
        }
        if (armTicksToNs(armGetSystemTick() - t0) >= pause_ns) {
            more = i < k->n && *got < want;
            break;
        }
    }
    o2n_nvn_kept_unlock();
    *next = i;
    return more;
}

/* One pause: the game's threads stopped, the runs from *next on reclaimed
   until the time is up or want is met (kept: the data finalized pools left
   instead, 1 without the reused runs and 2 with them, *more as kept_batch
   returns). Returns false if the game could not be paused safely (the pass
   stops). */
static bool batch(uint32_t *next, uint64_t want, uint64_t *got, uint64_t pause_ns, int kept,
                  int *more)
{
    uint32_t handles[O2N_GATE_MAX_THREADS];
    uint8_t at[O2N_GATE_MAX_THREADS];
    bool paused[O2N_GATE_MAX_THREADS];
    uint32_t n = o2n_gate_threads_at(handles, at, O2N_GATE_MAX_THREADS);
    bool ok = true;
    u64 self = 0;
    svcGetThreadId(&self, CUR_THREAD_HANDLE);
    o2n_pause_lock();
    u64 t0 = armGetSystemTick();
    bool sect = false;
    for (uint32_t i = 0; i < n; i++) {
        u64 tid = 0;
        paused[i] = false;
        if (sect) {
            continue;
        }
        if (R_SUCCEEDED(svcGetThreadId(&tid, handles[i])) && tid == self) {
            g_stat.last_rc = 0xffffffff; /* a game thread cannot pause the game */
            ok = false;
            continue;
        }
        Result rc = o2n_pause_thread(handles[i], at[i], PAUSE_SECTION_NS);
        if (rc == O2N_PAUSE_SECTION) { /* the pass stops, and the game goes on */
            g_stat.last_rc = rc;
            g_stat.sections++;
            n = i;
            ok = false;
            break;
        }
        paused[i] = R_SUCCEEDED(rc);
        if (paused[i] && o2n_thread_in_section(handles[i])) {
            /* In an SDK preemption-free section (pack.c o2n_thread_in_section): let it
               go, pause no more, and leave this pass for later. */
            svcSetThreadActivity(handles[i], ThreadActivity_Runnable);
            paused[i] = false;
            g_section_aborts++;
            ok = false;
            sect = true;
            continue;
        }
        if (paused[i] || rc == KERNELRESULT(InvalidHandle)) {
            continue; /* a closed handle: the thread exited */
        }
        /* A thread that has exited (its handle is signalled) cannot be
           paused, and does not run; anything else (a thread not started yet,
           or paused by someone else) stops the pass. */
        s32 idx = -1;
        if (R_FAILED(svcWaitSynchronization(&idx, &handles[i], 1, 0))) {
            g_stat.last_rc = rc;
            ok = false;
        }
    }
    bool own_ok = false;
    if (ok) {
        memset(g_skip, 0, g_skip_words * sizeof(uint64_t));
        o2n_nvn_pool_spans(skip_range, NULL);
        g_nheld_own = 0;
        g_held_full = false;
        if (!o2n_gate_inflight(held_range, NULL)) {
            g_stat.refused++;
            ok = false;
        }
        /* The pools as they are now, for the own runs (sorted, no lock). */
        own_ok = ok && g_own_on && !g_held_full && own_spans();
    }
    if (ok && kept) {
        g_stat.pauses++;
        if (own_ok) {
            *more = kept_batch(next, want, got, t0, pause_ns, kept == 2);
        } else {
            g_stat.kept_refused++;
            *more = 0;
        }
    } else if (ok) {
        g_stat.pauses++;
        while (*next < g_nruns && *got < want) {
            const Run *r = &g_runs[(*next)++];
            if (!o2n_commit_inside(&g_o2n_commit, r->addr)) {
                /* The game's own memory (own-memory reclaims). */
                if (!own_ok) {
                    g_stat.own_refused++;
                    continue;
                }
                if (in_spans(r->addr, r->size) || held_by_svc(r->addr, r->size)) {
                    g_stat.own_skipped++;
                    continue;
                }
                switch (o2n_gb_reclaim(&g_o2n_gb, r->addr, r->size, &k_ops)) {
                case O2N_RECLAIM_DONE:
                    *got += r->size;
                    g_stat.own_runs++;
                    g_stat.own_bytes += r->size;
                    break;
                case O2N_RECLAIM_BUSY:
                    g_stat.own_busy++;
                    break;
                case O2N_RECLAIM_NOT_ZERO:
                    g_stat.own_not_zero++;
                    break;
                case O2N_RECLAIM_FAILED:
                    g_stat.own_failed++;
                    break;
                }
                if (armTicksToNs(armGetSystemTick() - t0) >= pause_ns) {
                    break;
                }
                continue;
            }
            if (skipped(r->addr)) {
                g_stat.skipped++;
                continue;
            }
            switch (o2n_commit_reclaim(&g_o2n_commit, r->addr, r->size, &k_ops)) {
            case O2N_RECLAIM_DONE:
                *got += r->size;
                g_stat.runs++;
                break;
            case O2N_RECLAIM_BUSY:
                g_stat.busy++;
                break;
            case O2N_RECLAIM_NOT_ZERO:
                g_stat.not_zero++;
                break;
            case O2N_RECLAIM_FAILED:
                g_stat.failed++;
                break;
            }
            if (armTicksToNs(armGetSystemTick() - t0) >= pause_ns) {
                break;
            }
        }
    }
    for (uint32_t i = 0; i < n; i++) {
        if (paused[i]) {
            svcSetThreadActivity(handles[i], ThreadActivity_Runnable);
        }
    }
    uint64_t ns = armTicksToNs(armGetSystemTick() - t0);
    o2n_pause_unlock();
    __atomic_add_fetch(&g_stat.pause_ns_total, ns, __ATOMIC_RELAXED);
    if (ns > g_stat.pause_ns_max) {
        g_stat.pause_ns_max = ns;
    }
    return ok;
}

/* Packing (o2n/pack.h): chunks are read (and the cold ones compressed) while
   the game runs, at a low priority, then packed in one pause (each checked
   unchanged, outside every pool and every SVC in flight). PACK_BATCH chunks
   at most a pause, PACK_PREP_NS of reading before it; a stage packs at most
   PACK_MAX_PASS and stops after PACK_STAGE_NS (run 31: a stage with no
   bound ran 25 s, the game slowed down and the status lines stopped).
   A stage that reads at a low priority takes PACK_PREP_LOW_NS before each
   pause: in EVT162 the 6 ms gave some 7 chunks a pause and 165-180 in the
   27 pauses of a stage, each pause 2.3-2.5 ms whatever it packed. A longer
   window only lets more chunks change before the pause, which checks each
   one's hash again. At the service's or the supervisor's priority it was 6
   ms too, some 12 chunks a pause. */
uint32_t g_section_aborts; /* o2n-local: pauses left: a thread was in a preemption-free section */
#define PACK_BATCH 48
#define PACK_PREP_NS (16ull * 1000000ull)
#define PACK_PREP_LOW_NS (25ull * 1000000ull)
#define PACK_STAGE_NS (300ull * 1000000ull)
/* Below PACK_HURRY free (or after a failed map), packing reads above the
   game's threads (RECLAIM_HURRY_PRIORITY), as the service's stages did up to
   EVT161. EVT162 packed 7-11 MiB a stage at the low priority while the game
   loaded: 17911 buffers got no memory below the headroom, and a second run
   went from 66 MiB free to none in 4 s and ended there. A tester's run in
   another scene packed 4 MiB of 156 asked (issue #1 of
   arthur-moebios/Ounce2NX, WhiteCoreWebUI, who reads at the supervisor's
   priority when little is free). Only while it pays: after a stage that gave
   less than PACK_WORTH the next one reads at the low priority, for in a
   settled scene with little free nothing cold is left to find. Below
   PACK_SELF the supervisor packs without being asked: while stages give
   PACK_WORTH or more, else every RECLAIM_EVERY_NS. */
#define PACK_HURRY (96ull << 20)
#define PACK_SELF (64ull << 20)
#define PACK_WORTH (4ull << 20)
#define PACK_MAX_PASS (96ull << 20)
static uint64_t g_pack_cursor;
static uint64_t g_pack_own_cursor;
static uint64_t g_pack_read;
static bool g_pack_full;
static bool g_pack_own; /* the game's own memory is packed too */
static uint32_t g_pack_turn; /* lazy and own batches take turns */
static uint64_t g_pack_last_got = UINT64_MAX; /* what the last stage packed */
static bool g_pack_paid;     /* PACK_WORTH or more, or all it was asked for */
static u64 g_pack_stage_end; /* when it ended */
static bool g_pack_yields;   /* a stage that ends once a map has failed (pack_steady) */
static bool g_pack_seen_only; /* a stage over the chunks read before (pack_burst) */
static bool g_pack_bursting;  /* pack_burst's stages */
static struct {
    uint64_t addr, hash;
} g_pack_cand[PACK_BATCH];

static uint32_t pack_pick(uint64_t *scanned, uint64_t total, uint64_t prep_ns)
{
    const O2nCommit *c = &g_o2n_commit;
    uint32_t n = 0;
    u64 t0 = armGetSystemTick();
    while (n < PACK_BATCH && *scanned < total) {
        uint64_t idx = g_pack_cursor < total ? g_pack_cursor : 0;
        g_pack_cursor = idx + 1;
        (*scanned)++;
        uint64_t a = c->base + (idx << c->shift);
        if (!o2n_commit_mapped(c, a) || o2n_commit_has_holes(c, a) || skipped(a) ||
            !o2n_pack_candidate(a) || (g_pack_seen_only && !o2n_pack_seen(a))) {
            continue;
        }
        uint64_t h;
        g_pack_read++;
        int r = o2n_pack_prepare(a, &h);
        if (r > 0) {
            g_pack_cand[n].addr = a;
            g_pack_cand[n].hash = h;
            n++;
        } else if (r < 0) {
            g_pack_full = true;
            break;
        }
        if (armTicksToNs(armGetSystemTick() - t0) >= prep_ns) {
            break;
        }
    }
    return n;
}

/* The same over the memory the game maps itself: plain blocks found by
   QueryMemory, outside every NVN pool (own_spans, made by the stage), not
   given back, not data a finalized pool left (O2nGbKeep). */
static uint32_t pack_pick_own(uint64_t *scanned, uint64_t total, uint64_t prep_ns)
{
    uint32_t n = 0;
    u64 t0 = armGetSystemTick();
    uint64_t at = g_pack_own_cursor >= g_own_lo && g_pack_own_cursor < g_own_hi
                      ? g_pack_own_cursor
                      : g_own_lo;
    uint64_t wraps = 0;
    while (n < PACK_BATCH && *scanned < total && wraps < 2 && !g_pack_full) {
        if (at >= g_own_hi) {
            at = g_own_lo;
            wraps++;
            continue;
        }
        MemoryInfo mi;
        u32 pi;
        if (R_FAILED(svcQueryMemory(&mi, &pi, at)) || mi.addr + mi.size <= at) {
            at = g_own_hi;
            continue;
        }
        uint64_t bend = mi.addr + mi.size < g_own_hi ? mi.addr + mi.size : g_own_hi;
        if (mi.type != 0x05 || mi.perm != Perm_Rw || mi.attr != 0) {
            at = bend;
            continue;
        }
        uint64_t c = (at + OWN_CHUNK - 1) & ~(OWN_CHUNK - 1);
        bool early = false;
        for (; c + OWN_CHUNK <= bend; c += OWN_CHUNK) {
            if (n >= PACK_BATCH || g_pack_full) {
                early = true;
                break;
            }
            (*scanned)++;
            if (in_spans(c, OWN_CHUNK) || o2n_gb_is_out(&g_o2n_gb, c) ||
                o2n_gb_kept_check(&g_o2n_gb_keep, &g_o2n_gb, c, OWN_CHUNK) ||
                !o2n_pack_candidate(c) || (g_pack_seen_only && !o2n_pack_seen(c))) {
                continue;
            }
            uint64_t h;
            g_pack_read++;
            int r = o2n_pack_prepare(c, &h);
            if (r > 0) {
                g_pack_cand[n].addr = c;
                g_pack_cand[n].hash = h;
                n++;
            } else if (r < 0) {
                g_pack_full = true;
                break;
            }
            if (armTicksToNs(armGetSystemTick() - t0) >= prep_ns) {
                c += OWN_CHUNK;
                early = true;
                break;
            }
        }
        at = early && c < bend ? c : bend;
        if (armTicksToNs(armGetSystemTick() - t0) >= prep_ns) {
            break;
        }
    }
    g_pack_own_cursor = at;
    return n;
}

/* One pause: packs the prepared chunks. False if the game could not be
   paused safely. */
static bool pack_batch(uint32_t n, uint64_t *got)
{
    uint32_t handles[O2N_GATE_MAX_THREADS];
    uint8_t at[O2N_GATE_MAX_THREADS];
    bool paused[O2N_GATE_MAX_THREADS];
    bool section = false;
    /* No shader code drop may unmap a chunk this pause reads (o2n/pack.h). */
    if (!o2n_pack_pause_begin()) {
        for (uint32_t i = 0; i < n; i++) {
            o2n_pack_cancel(g_pack_cand[i].addr);
        }
        return true;
    }
    uint32_t nt = o2n_gate_threads_at(handles, at, O2N_GATE_MAX_THREADS);
    bool ok = true;
    u64 self = 0;
    svcGetThreadId(&self, CUR_THREAD_HANDLE);
    const bool batch = o2n_pack_batch_begin(); /* the pack lock before the pause lock */
    o2n_pause_lock();
    u64 t0 = armGetSystemTick();
    bool sect = false;
    for (uint32_t i = 0; i < nt; i++) {
        u64 tid = 0;
        paused[i] = false;
        if (sect) {
            continue;
        }
        if (R_SUCCEEDED(svcGetThreadId(&tid, handles[i])) && tid == self) {
            ok = false;
            continue;
        }
        Result rc = o2n_pause_thread(handles[i], at[i], PAUSE_SECTION_NS);
        if (rc == O2N_PAUSE_SECTION) { /* this pause is off: the next one tries again */
            g_stat.sections++;
            nt = i;
            section = true;
            ok = false;
            break;
        }
        paused[i] = R_SUCCEEDED(rc);
        if (paused[i] && o2n_thread_in_section(handles[i])) {
            /* In an SDK preemption-free section (pack.c o2n_thread_in_section): let it
               go, pause no more, and leave this pass for later. */
            svcSetThreadActivity(handles[i], ThreadActivity_Runnable);
            paused[i] = false;
            g_section_aborts++;
            ok = false;
            sect = true;
            continue;
        }
        if (paused[i] || rc == KERNELRESULT(InvalidHandle)) {
            continue;
        }
        s32 idx = -1;
        if (R_FAILED(svcWaitSynchronization(&idx, &handles[i], 1, 0))) {
            ok = false;
        }
    }
    bool done[PACK_BATCH] = {0};
    if (ok) {
        memset(g_skip, 0, g_skip_words * sizeof(uint64_t));
        o2n_nvn_pool_spans_pack(skip_range, NULL);
        g_nheld_own = 0;
        g_held_full = false;
        if (!o2n_gate_inflight(held_range, NULL)) {
            g_stat.refused++;
            ok = false;
        }
    }
    if (ok) {
        g_stat.pauses++;
        g_spans_for_pack = true;
        bool own_ok = g_pack_own && own_spans() && !g_held_full;
        g_spans_for_pack = false;
        for (uint32_t i = 0; i < n; i++) {
            uint64_t a = g_pack_cand[i].addr;
            if (o2n_commit_inside(&g_o2n_commit, a) ? skipped(a)
                                                    : !own_ok || in_spans(a, OWN_CHUNK) ||
                                                          held_by_svc(a, OWN_CHUNK)) {
                continue;
            }
            done[i] = o2n_pack_commit(a, g_pack_cand[i].hash);
            /* In a burst what a map can have now counts: a chunk that does not
               compress is worth its 64 KiB once it is on the card. */
            if (done[i] && !(g_pack_bursting && o2n_pack_is_raw(a))) {
                *got += 1ull << g_o2n_commit.shift;
            }
        }
        o2n_pack_store_fill();
    }
    for (uint32_t i = 0; i < nt; i++) {
        if (paused[i]) {
            svcSetThreadActivity(handles[i], ThreadActivity_Runnable);
        }
    }
    o2n_pack_pause_end();
    uint64_t ns = armTicksToNs(armGetSystemTick() - t0);
    o2n_pause_unlock();
    if (batch) {
        o2n_pack_batch_end();
    }
    __atomic_add_fetch(&g_stat.pause_ns_total, ns, __ATOMIC_RELAXED);
    if (ns > g_stat.pause_ns_max) {
        g_stat.pause_ns_max = ns;
    }
    for (uint32_t i = 0; i < n; i++) {
        if (!done[i]) {
            o2n_pack_cancel(g_pack_cand[i].addr);
        }
    }
    return ok || section;
}

#define PACK_OWN_BELOW (1024ull << 20)
#define PACK_OWN_BELOW_SWAP (1536ull << 20)

/* What stays in memory, and why (EVT170): after EVT169's warp, with 0 MiB free,
   the log said how much was packed but not what the rest was. While little is
   free, after a stage (its spans are fresh), every CENSUS_EVERY_NS. Counts only:
   nothing is read but the runtime's tables and QueryMemory. Under g_busy. */
#define CENSUS_BELOW (256ull << 20)
#define CENSUS_EVERY_NS (20000ull * 1000000ull)
static u64 g_census_last;

static void census_line(const char *what, const uint32_t *why, uint32_t pools, uint32_t other)
{
    O2N_INFO_LONG("memory census: %s, MiB in memory: %u in NVN pools; not packed: %u not read yet, "
                  "%u warm, %u came back (later again), %u came back five times, %u inside a "
                  "preemption-free section, %u do not compress, %u for another reason; %u no "
                  "plain chunk",
                  what, pools / 16, why[O2N_PACK_WHY_NEW] / 16, why[O2N_PACK_WHY_WARM] / 16,
                  why[O2N_PACK_WHY_BACKOFF] / 16, why[O2N_PACK_WHY_GIVEN_UP] / 16,
                  why[O2N_PACK_WHY_SECTION] / 16, why[O2N_PACK_WHY_REJECTED] / 16,
                  why[O2N_PACK_WHY_OTHER] / 16, other / 16);
}

static void census(uint64_t total, bool own)
{
    const u64 t0 = armGetSystemTick();
    if ((g_census_last && armTicksToNs(t0 - g_census_last) < CENSUS_EVERY_NS) ||
        free_bytes() >= CENSUS_BELOW) {
        return;
    }
    g_census_last = t0;
    const O2nCommit *c = &g_o2n_commit;
    uint32_t why[O2N_PACK_WHY_N] = {0}, pools = 0, other = 0;
    for (uint64_t i = 0; i < total; i++) {
        const uint64_t a = c->base + (i << c->shift);
        if (!o2n_commit_mapped(c, a)) {
            continue;
        }
        if (skipped(a)) {
            pools++;
        } else if (o2n_commit_has_holes(c, a)) {
            other++;
        } else {
            why[o2n_pack_why(a)]++;
        }
    }
    census_line("lazy heap", why, pools, other);
    if (!own) {
        return;
    }
    memset(why, 0, sizeof(why));
    pools = other = 0;
    for (uint64_t at = g_own_lo; at < g_own_hi;) {
        MemoryInfo mi;
        u32 pi;
        if (R_FAILED(svcQueryMemory(&mi, &pi, at)) || mi.addr + mi.size <= at) {
            break;
        }
        const uint64_t end = mi.addr + mi.size < g_own_hi ? mi.addr + mi.size : g_own_hi;
        if (mi.type == 0x05) {
            const bool plain = mi.perm == Perm_Rw && mi.attr == 0;
            for (uint64_t a = (at + OWN_CHUNK - 1) & ~(OWN_CHUNK - 1); a + OWN_CHUNK <= end;
                 a += OWN_CHUNK) {
                if (in_spans(a, OWN_CHUNK)) {
                    pools++;
                } else if (!plain) {
                    other++;
                } else {
                    why[o2n_pack_why(a)]++;
                }
            }
        }
        at = end;
    }
    census_line("the game's own memory", why, pools, other);
    O2N_INFO("memory census: %lu MiB free; counted in %lu us", (unsigned long)(free_bytes() >> 20),
             (unsigned long)(armTicksToNs(armGetSystemTick() - t0) / 1000ull));
}

static uint64_t pack_stage(uint64_t want, uint64_t gap_ns, bool low_prio, bool *stopped)
{
    const O2nCommit *c = &g_o2n_commit;
    uint64_t total = c->limit >> c->shift, scanned = 0, got = 0;
    uint32_t ready = 0, pauses = 0;
    if (want > PACK_MAX_PASS) {
        want = PACK_MAX_PASS;
    }
    g_pack_read = 0;
    g_pack_full = false;
    o2n_pack_store_fill();
    /* What packing leaves out: the pools (but shader code pools without a
       GPU block), lazy and own. Own chunks only with the pools' spans known
       (not too many pools). */
    memset(g_skip, 0, g_skip_words * sizeof(uint64_t));
    o2n_nvn_pool_spans_pack(skip_range, NULL);
    g_spans_for_pack = true;
    /* The game's own memory only below PACK_OWN_BELOW free (run 49 test:
       with both packed from 2 GiB free the game's logic froze in the menu;
       run 44, own memory only below 1 GiB, did not). */
    /* With swap the packed chunks leave the process: from more free on. */
    bool own_stage = g_pack_own &&
                     free_bytes() < (o2n_swap_on() ? PACK_OWN_BELOW_SWAP : PACK_OWN_BELOW) &&
                     own_spans();
    g_spans_for_pack = false;
    /* memory_pack = own: no lazy turns, and no stage without own memory. */
    bool lazy_stage = o2n_pack_lazy_on();
    if (!lazy_stage && !own_stage) {
        return 0;
    }
    /* Reading and compressing at a low priority on any application core
       (prescan_low), or in a hurry off core 0; the pauses at the
       supervisor's priority and core. */
    s32 prio = -1, ideal = 0;
    u64 mask = 0;
    bool have_prio = R_SUCCEEDED(svcGetThreadPriority(&prio, CUR_THREAD_HANDLE));
    bool have_mask = R_SUCCEEDED(svcGetThreadCoreMask(&ideal, &mask, CUR_THREAD_HANDLE));
    const u32 read_prio = low_prio ? RECLAIM_SCAN_PRIORITY : RECLAIM_HURRY_PRIORITY;
    const s32 read_core = low_prio ? -3 : RECLAIM_HURRY_CORE; /* -3: the ideal core stays */
    const u32 read_cores = low_prio ? RECLAIM_SCAN_CORES : RECLAIM_HURRY_CORES;
    u64 t0 = armGetSystemTick();
    while (got < want && scanned < total && !g_pack_full &&
           resource_left() > RECLAIM_RESOURCE_SPARE &&
           armTicksToNs(armGetSystemTick() - t0) < PACK_STAGE_NS &&
           !(g_pack_yields && __atomic_load_n(&g_o2n_commit.oom_want, __ATOMIC_ACQUIRE))) {
        bool prio_set = have_prio &&
                        R_SUCCEEDED(svcSetThreadPriority(CUR_THREAD_HANDLE, read_prio));
        bool core_set = have_mask && R_SUCCEEDED(svcSetThreadCoreMask(CUR_THREAD_HANDLE,
                                                                      read_core, read_cores));
        bool own = own_stage && (!lazy_stage || (g_pack_turn++ & 1));
        const uint64_t prep_ns = low_prio && prio_set ? PACK_PREP_LOW_NS : PACK_PREP_NS;
        uint32_t n = own ? pack_pick_own(&scanned, total, prep_ns)
                         : pack_pick(&scanned, total, prep_ns);
        if (core_set) {
            svcSetThreadCoreMask(CUR_THREAD_HANDLE, ideal, (u32)mask);
        }
        if (prio_set) {
            svcSetThreadPriority(CUR_THREAD_HANDLE, (u32)prio);
        }
        if (!n) {
            svcSleepThread((s64)gap_ns); /* nothing found: the game runs all the same */
            continue;
        }
        ready += n;
        pauses++;
        if (!pack_batch(n, &got)) {
            *stopped = true;
            break;
        }
        svcSleepThread(gap_ns);
    }
    o2n_pack_log_stage(armTicksToNs(armGetSystemTick() - t0), scanned, g_pack_read, ready, got,
                       pauses, g_pack_full);
    census(total, own_stage);
    g_pack_last_got = got;
    g_pack_paid = got >= PACK_WORTH || got >= want;
    g_pack_stage_end = armGetSystemTick();
    return got;
}

/* Whether the next stage reads in a hurry (PACK_HURRY). */
static bool pack_hurry(uint64_t left)
{
    return left < PACK_HURRY && g_pack_last_got >= PACK_WORTH;
}

/* The prescan of a background pass: at a low priority on any application
   core, then the thread's priority and cores as they were. */
static void prescan_low(uint64_t want)
{
    s32 prio = -1, ideal = 0;
    u64 mask = 0;
    bool have_prio = R_SUCCEEDED(svcGetThreadPriority(&prio, CUR_THREAD_HANDLE));
    bool have_mask = R_SUCCEEDED(svcGetThreadCoreMask(&ideal, &mask, CUR_THREAD_HANDLE));
    bool low = have_prio &&
               R_SUCCEEDED(svcSetThreadPriority(CUR_THREAD_HANDLE, RECLAIM_SCAN_PRIORITY));
    /* -3: keep the ideal core, widen the mask. */
    bool wide = have_mask && R_SUCCEEDED(svcSetThreadCoreMask(CUR_THREAD_HANDLE, -3,
                                                              RECLAIM_SCAN_CORES));
    prescan(want);
    if (wide) {
        svcSetThreadCoreMask(CUR_THREAD_HANDLE, -3, mask);
    }
    if (low) {
        svcSetThreadPriority(CUR_THREAD_HANDLE, (u32)prio);
    }
    if (!g_stat.bg_noted) {
        g_stat.bg_noted = true;
        O2N_INFO("memory reclaim: background passes prescan at priority 0x%x on cores 0x%lx "
                 "(%s, %s) and pause the game %lu ms at a time, %lu ms apart; below %lu MiB "
                 "free they run as before",
                 RECLAIM_SCAN_PRIORITY, (unsigned long)RECLAIM_SCAN_CORES,
                 low ? "priority set" : "priority unchanged",
                 wide ? "cores set" : "cores unchanged",
                 (unsigned long)(RECLAIM_BG_PAUSE_NS / 1000000ull),
                 (unsigned long)(RECLAIM_BG_GAP_NS / 1000000ull),
                 (unsigned long)(RECLAIM_URGENT >> 20));
    }
}

/* failed: a map has failed (the game's, or the runtime's own of given-back
   memory): the reused runs of the kept data may go too, last. service: the
   graphics service's pass (o2n_reclaim_now), else the supervisor's. */
static uint64_t pass(uint64_t want, bool background, bool failed, bool service)
{
    if (!g_ready || !g_o2n_commit.enabled || !want) {
        return 0;
    }
    if (__atomic_exchange_n(&g_busy, 1, __ATOMIC_ACQUIRE)) {
        /* The supervisor is in a pass or a stage. Up to EVT162 a service pass
           that came then was lost, its packing with it, though it had used
           its turn (RECLAIM_NOW_EVERY_NS). */
        if (service && o2n_pack_on()) {
            pack_ask(want);
            g_pack_asks_busy++;
        }
        return 0;
    }
    if (service) {
        g_service_ran = true;
    }
    if (want > RECLAIM_MAX_PASS) {
        want = RECLAIM_MAX_PASS;
    }
    uint64_t got = 0;
    if (background) {
        prescan_low(want + want / 4);
    } else {
        prescan(want + want / 4);
    }
    uint64_t pause_ns = background ? RECLAIM_BG_PAUSE_NS : RECLAIM_PAUSE_NS;
    uint64_t gap_ns = background ? RECLAIM_BG_GAP_NS : RECLAIM_GAP_NS;
    uint32_t next = 0;
    bool stopped = false;
    int more = 0;
    while (next < g_nruns && got < want && resource_left() > RECLAIM_RESOURCE_SPARE) {
        if (!batch(&next, want, &got, pause_ns, 0, &more)) {
            stopped = true;
            break;
        }
        svcSleepThread(gap_ns); /* let the game run between pauses */
    }
    /* Then packing: unused chunks kept compressed (o2n/pack.h). */
    if (!stopped && got < want && o2n_pack_on()) {
        /* o2n-local: EVT162 off (again after the EVT164 merge). On 4 GB with swap the
           supervisor's stages packed 0-10 MiB of 50-90 asked in Kokiri (350-400 MiB packed in
           all, about 1 GiB with the service packing) and memory stayed at 0. */
#if 0
        if (service) {
            pack_ask(want - got); /* the supervisor packs it */
        } else if (!failed && quiet_now(&g_pack_quiet_until)) {
#else
        if ((service || !failed) && quiet_now(&g_pack_quiet_until)) {
#endif
            g_pack_skips++;
        } else {
            uint64_t asked = want - got;
            uint64_t packed = pack_stage(asked, gap_ns, !failed && !pack_hurry(free_bytes()),
                                         &stopped);
            got += packed;
            g_stat.pack_bytes += packed;
            if (!stopped) {
                quiet_after(&g_pack_quiet_until, &g_pack_quiets, packed, asked, "a packing stage");
            }
        }
    }
    /* Then the data finalized pools left (o2n/giveback.h O2nGbKeep): only
       when memory must be found (below RECLAIM_URGENT, a failed map, the
       runtime's own map), never in a background pass. A game may make a pool
       over that data again and use it, so it goes last: first the runs it
       never made a pool over again, then, only for a map that failed, the
       others. No pause when nothing is noted. */
    for (int kind = 1; kind <= (failed ? 2 : 1); kind++) {
        if (background || !g_own_on || stopped ||
            !__atomic_load_n(&g_o2n_gb_keep.n, __ATOMIC_RELAXED)) {
            break;
        }
        uint32_t knext = 0, locked = 0;
        more = 1;
        while (more && got < want && resource_left() > RECLAIM_RESOURCE_SPARE) {
            if (!batch(&knext, want, &got, pause_ns, kind, &more)) {
                stopped = true;
                break;
            }
            if (more == 2 && ++locked > 8) {
                break;
            }
            if (more) {
                svcSleepThread(gap_ns);
            }
        }
    }
    g_stat.passes++;
    g_stat.bytes += got;
    g_stat.last_bytes = got;
    __atomic_store_n(&g_busy, 0, __ATOMIC_RELEASE);
    return got;
}

/* Packing ahead of need: below PACK_EARLY free, a packing-only stage every
   PACK_EARLY_EVERY_NS, in the background, so the cold chunks are packed
   before a burst of maps (run 32: 840 MiB free for half a minute, then
   900 MiB mapped in a few seconds, faster than passes could find it).
   Runs 45 to 50 packed from 2 GiB free, every second: the menu froze in
   ways that changed with what got packed (lazy and own memory alike), so
   packing stays an emergency brake near the limit, as in run 44, the last
   that reached the scene stable. The log of one such run counted 860694
   pinned threads let go in ten seconds: a chunk touched inside a
   preemption-free section of the SDK, whose fault came back for good. Since
   EVT167 such a touch is served (o2n_pack_section_fault, pack.c). */
#define PACK_EARLY (1024ull << 20)
/* o2n-local: below this with the swap on, young chunks are packed too (pack.c). */
#define PACK_URGENT_BELOW (160ull << 20)
#define PACK_EARLY_EVERY_NS (2000ull * 1000000ull)
/* With swap (o2n/swap.h): from 1.5 GiB free, every 500 ms, with memory_pack = own (with the
   lazy heap included these passes froze the menu; from 512 MiB the store found no room left
   for what it packed once a save loaded). */
#define PACK_EARLY_SWAP (1536ull << 20)
#define PACK_EARLY_EVERY_SWAP_NS (500ull * 1000000ull)
static u64 g_pack_early_last;

static void pack_early(uint64_t left)
{
    if (!g_ready || !g_o2n_commit.enabled || !o2n_pack_on() ||
        left >= (o2n_swap_on() ? PACK_EARLY_SWAP : PACK_EARLY)) {
        return;
    }
    u64 now = armGetSystemTick();
    if (g_pack_early_last && armTicksToNs(now - g_pack_early_last) <
                                 (o2n_swap_on() ? PACK_EARLY_EVERY_SWAP_NS : PACK_EARLY_EVERY_NS)) {
        return;
    }
    if (quiet_now(&g_pack_quiet_until)) {
        return;
    }
    if (__atomic_exchange_n(&g_busy, 1, __ATOMIC_ACQUIRE)) {
        return;
    }
    g_pack_early_last = now;
    bool stopped = false;
    uint64_t got = pack_stage(PACK_MAX_PASS, RECLAIM_BG_GAP_NS, true, &stopped);
    g_stat.pack_bytes += got;
    g_stat.bytes += got;
    if (!stopped) {
        quiet_after(&g_pack_quiet_until, &g_pack_quiets, got, PACK_MAX_PASS,
                    "a packing stage ahead of need");
    }
    __atomic_store_n(&g_busy, 0, __ATOMIC_RELEASE);
}

/* Steady packing (memory_pack_steady, EVT167). Below 512 MiB free a stage came
   with each pass, every 2 s, and packed 8 to 9 MiB in its 300 ms: not for
   want of cold chunks (EVT166: all 129 chunks a stage read were ready), but
   of time. One of EVT166's runs stood still for minutes and still had 500 MiB
   of the game's own memory unpacked when the next scene came; that scene
   needed some 250 to 300 MiB, 158 were free, and the map failed. So while the
   stages pay (PACK_WORTH), the next one starts PACK_STEADY_REST_NS after the
   last one's end: at the low priority, with the 25 ms gap of a background
   pass, so a frame sees one pause of some 2.5 ms at most. A stage that finds
   little leaves the rest to the passes, until one of theirs pays again. It
   ends early when a map fails: the pass for that must not wait for it. */
#define PACK_STEADY_REST_NS (500ull * 1000000ull)
static uint64_t g_steady_stages, g_steady_bytes, g_steady_ns;

static void pack_steady(uint64_t left)
{
    if (left >= g_steady_below || !g_pack_paid || !g_ready || !g_o2n_commit.enabled ||
        !o2n_pack_on() || quiet_now(&g_pack_quiet_until)) {
        return;
    }
    u64 now = armGetSystemTick();
    if (armTicksToNs(now - g_pack_stage_end) < PACK_STEADY_REST_NS) {
        return;
    }
    if (__atomic_exchange_n(&g_busy, 1, __ATOMIC_ACQUIRE)) {
        return;
    }
    g_pack_early_last = now; /* a packing stage too: pack_early waits from here */
    bool stopped = false;
    g_pack_yields = true;
    uint64_t got = pack_stage(PACK_MAX_PASS, RECLAIM_BG_GAP_NS, !pack_hurry(left), &stopped);
    g_pack_yields = false;
    g_stat.pack_bytes += got;
    g_stat.bytes += got;
    g_steady_stages++;
    g_steady_bytes += got;
    g_steady_ns += armTicksToNs(armGetSystemTick() - now);
    __atomic_store_n(&g_busy, 0, __ATOMIC_RELEASE);
}

/* The memory bursts of a run (a scene that loads): when the free memory
   falls by BURST_DROP within BURST_WINDOW samples (2 s), a line says what took
   it, and one more, once it made no new low for BURST_CALM_NS, how far it went
   and what the scene needed in all. The next run's log so shows what packing
   had won before each, and what was still missing. */
#define BURST_DROP (128ull << 20)
#define BURST_WINDOW 20u
#define BURST_SAMPLE_NS (100ull * 1000000ull)
#define BURST_CALM_NS (5000ull * 1000000ull)
typedef struct {
    u64 at;
    uint64_t left, own, out, lazy, lazy_packed, own_packed, store;
    uint32_t frame;
} MemNow;
static MemNow g_mem_ring[BURST_WINDOW];
static uint32_t g_mem_n;
static bool g_burst;
static MemNow g_burst_from, g_burst_low;
static uint32_t g_bursts;

static int64_t mib_from(uint64_t now, uint64_t then)
{
    return ((int64_t)now - (int64_t)then) / (1 << 20);
}

static void burst_tick(u64 now, uint64_t left, uint32_t frame)
{
    const MemNow *last = &g_mem_ring[(g_mem_n + BURST_WINDOW - 1) % BURST_WINDOW];
    if (g_mem_n && armTicksToNs(now - last->at) < BURST_SAMPLE_NS) {
        return;
    }
    MemNow m = {now, left, __atomic_load_n(&g_o2n_gate_phys.mapped, __ATOMIC_RELAXED),
                __atomic_load_n(&g_o2n_gb.out, __ATOMIC_RELAXED), o2n_commit_bytes(&g_o2n_commit),
                0, 0, 0, frame};
    o2n_pack_bytes(&m.lazy_packed, &m.own_packed, &m.store);
    const MemNow *top = NULL;
    for (uint32_t i = 0; i < BURST_WINDOW && i < g_mem_n; i++) {
        const MemNow *s = &g_mem_ring[i];
        if (armTicksToNs(now - s->at) <= BURST_WINDOW * BURST_SAMPLE_NS &&
            (!top || s->left > top->left)) {
            top = s;
        }
    }
    if (!g_burst && top && top->left >= left + BURST_DROP) {
        g_burst = true;
        g_bursts++;
        g_burst_from = *top;
        g_burst_low = m;
        const uint64_t packed = top->lazy_packed + top->own_packed;
        O2N_INFO_LONG("memory burst %u: %lu MiB free fell to %lu in %lu ms (present %u); the game "
                      "mapped %ld MiB itself and lazy memory grew by %ld MiB; packed before it: "
                      "%lu MiB (%lu lazy, %lu own) in %lu MiB of store, %ld MiB won",
                      g_bursts, (unsigned long)(top->left >> 20), (unsigned long)(left >> 20),
                      (unsigned long)(armTicksToNs(now - top->at) / 1000000ull), frame,
                      (long)mib_from(m.own, top->own), (long)mib_from(m.lazy, top->lazy),
                      (unsigned long)(packed >> 20), (unsigned long)(top->lazy_packed >> 20),
                      (unsigned long)(top->own_packed >> 20), (unsigned long)(top->store >> 20),
                      (long)mib_from(packed, top->store));
    } else if (g_burst) {
        if (left < g_burst_low.left) {
            g_burst_low = m;
        }
        if (armTicksToNs(now - g_burst_low.at) >= BURST_CALM_NS) {
            const MemNow *f = &g_burst_from, *l = &g_burst_low;
            g_burst = false;
            O2N_INFO_LONG("memory burst %u over: least free %lu MiB after %lu ms (present %u); by "
                          "then the game had mapped %ld MiB more itself (%ld MiB of it given back "
                          "as zeros or packed), lazy memory had grown by %ld MiB and the store by "
                          "%ld MiB; packed %ld MiB more meanwhile; now %lu MiB free, %lu MiB packed",
                          g_bursts, (unsigned long)(l->left >> 20),
                          (unsigned long)(armTicksToNs(l->at - f->at) / 1000000ull), l->frame,
                          (long)mib_from(l->own, f->own), (long)mib_from(l->out, f->out),
                          (long)mib_from(l->lazy, f->lazy), (long)mib_from(l->store, f->store),
                          (long)mib_from(l->lazy_packed + l->own_packed,
                                         f->lazy_packed + f->own_packed),
                          (unsigned long)(left >> 20),
                          (unsigned long)((m.lazy_packed + m.own_packed) >> 20));
        }
    }
    g_mem_ring[g_mem_n % BURST_WINDOW] = m;
    g_mem_n = g_mem_n + 1 < 2 * BURST_WINDOW ? g_mem_n + 1 : BURST_WINDOW + (g_mem_n + 1) % BURST_WINDOW;
}

/* The store's copy on the SD card (memory_pack_card, o2n/packcard.h). Before
   EVT167's warp the store took 376 MiB, 98% full, for 959 MiB packed: once its
   pages are on the card too, that memory is had back in milliseconds.
   With enough free, one run of pages is written at a time, and then the card
   rests CARD_REST times as long as the write took: the game reads its own
   files from it. Below RECLAIM_BELOW two runs, and a rest as long as they
   took: this runs every 100 ms or so, and EVT167's warp came 185 s after its
   save had loaded, with 376 MiB of store. Below O2N_CARD_DROP_BELOW (or after a
   failed map) pages that are on the card are unmapped, up to O2N_CARD_DROP_TO; if
   there are too few of them, more are written at once, for CARD_SHORT_NS a
   tick. With memory_pack_card_below the card is left alone in play while that
   much is free (o2n/cardwhen.h has the limits, and why). */
#define CARD_DROP_OOM (64ull << 20)
#define CARD_SHORT_WRITES 16u
#define CARD_SHORT_NS (200ull * 1000000ull) /* and none starts after this */
#define CARD_REST 3u
#define CARD_REST_SHORT 1u /* below RECLAIM_BELOW free */
#define CARD_IDLE_NS (1000ull * 1000000ull) /* nothing to write: looked again after this */
static u64 g_card_next;
static uint64_t g_card_drops;
static uint64_t g_card_below; /* memory_pack_card_below, bytes; 0: none */
static uint64_t g_card_rests, g_card_shorts; /* ticks, with that limit */

void o2n_reclaim_set_card_below(uint32_t mib)
{
    g_card_below = (uint64_t)mib << 20;
}

static uint64_t card_tick(bool oom, uint64_t left)
{
    if (!o2n_pack_card_on()) {
        return 0;
    }
    const u64 t0 = armGetSystemTick();
    const bool fast = g_burst || left < PACK_HURRY;
    uint64_t to;
    const O2nCardDo what = o2n_card_when(left, g_card_below, oom, fast, &to);
    o2n_pack_card_hurry(oom || fast);
    o2n_pack_card_rest(what == O2N_CARD_REST);
    if (what == O2N_CARD_REST) {
        g_card_rests++;
        return 0;
    }
    g_card_shorts += g_card_below && what == O2N_CARD_SHORT;
    if (what == O2N_CARD_AHEAD) {
        if (g_card_next && (int64_t)(t0 - g_card_next) < 0) {
            return 0;
        }
        const bool wrote = o2n_pack_card_write(false) != 0;
        if (wrote && left < RECLAIM_BELOW) {
            (void)o2n_pack_card_write(false);
        }
        const u64 t1 = armGetSystemTick();
        g_card_next = t1 + (wrote ? (t1 - t0) * (left < RECLAIM_BELOW ? CARD_REST_SHORT : CARD_REST)
                                  : armNsToTicks(CARD_IDLE_NS));
        return 0;
    }
    uint64_t want = left < to ? to - left : 0;
    want = oom && want < CARD_DROP_OOM ? CARD_DROP_OOM : want;
    uint64_t got = o2n_pack_card_drop(want), wrote = 0;
    for (uint32_t i = 0; i < CARD_SHORT_WRITES && got < want &&
                         armTicksToNs(armGetSystemTick() - t0) < CARD_SHORT_NS;
         i++) {
        const uint64_t n = o2n_pack_card_write(true);
        if (!n) {
            break;
        }
        wrote += n;
        got += o2n_pack_card_drop(want - got);
    }
    if (got && (++g_card_drops <= 24 || !(g_card_drops & (g_card_drops - 1)))) {
        O2N_INFO("memory pack card: %lu MiB free%s: %lu KiB of the store given back in %lu ms (its "
                 "bytes are on the card), %lu KiB of them written just now; %lu MiB free now",
                 (unsigned long)(left >> 20), oom ? " and a map failed" : "",
                 (unsigned long)(got >> 10),
                 (unsigned long)(armTicksToNs(armGetSystemTick() - t0) / 1000000ull),
                 (unsigned long)(wrote >> 10), (unsigned long)(free_bytes() >> 20));
    }
    return got;
}

/* Packing in a burst (memory_pack_burst, EVT168). When EVT167's warp began, the
   old scene's chunks had been in use until then, so a stage read them for the
   first time, or found them changed since, and left them for five seconds
   more; chunks that had come back once were left out for 30 s or longer; and a
   stage that packed little was followed by a rest of 2 s. Two of them are in
   the log: 1811 chunks read and 5 ready in 303 ms, and 1237 read, 138 ready.
   So while the free memory falls fast (burst_tick), or is nearly gone, stages
   follow each other at the priority of PACK_HURRY, two a tick: first over the
   chunks read before, which need only be read again to be packed, passing
   over all others, then over the rest; a chunk is cold after 1 to 2 s, and one
   that came back may go again. Once a round of four stages found less than
   PACK_WORTH it rests PACK_BURST_REST_NS, for the ages to pass. */
#define PACK_BURST_BELOW (256ull << 20)
#define PACK_BURST_TO (384ull << 20)
#define PACK_BURST_REST_NS (1000ull * 1000000ull)
#define PACK_BURST_STAGES 2u /* a tick */
#define PACK_BURST_ROUND 4u
static u64 g_burst_rest;
static uint32_t g_burst_phase;
static uint64_t g_burst_round, g_burst_stages, g_burst_bytes, g_burst_seen_bytes, g_burst_ns;

static uint64_t pack_burst(bool oom, uint64_t left)
{
    if (!g_burst_pack || left >= PACK_BURST_BELOW || !(oom || g_burst || left < PACK_HURRY) ||
        !g_ready || !g_o2n_commit.enabled || !o2n_pack_on()) {
        return 0;
    }
    const u64 now = armGetSystemTick();
    if (g_burst_rest && (int64_t)(now - g_burst_rest) < 0) {
        return 0;
    }
    if (__atomic_exchange_n(&g_busy, 1, __ATOMIC_ACQUIRE)) {
        return 0;
    }
    __atomic_store_n(&g_pack_ask, 0, __ATOMIC_RELEASE); /* this is the packing it asked for */
    g_pack_early_last = now;
    o2n_pack_set_burst(true);
    g_pack_bursting = true;
    uint64_t got = 0;
    const uint64_t want = PACK_BURST_TO - left;
    bool stopped = false;
    for (uint32_t k = 0; k < PACK_BURST_STAGES && got < want && !stopped; k++) {
        g_pack_seen_only = g_burst_phase < PACK_BURST_ROUND / 2;
        const uint64_t n = pack_stage(want - got, RECLAIM_GAP_NS, false, &stopped);
        got += n;
        g_burst_round += n;
        g_burst_seen_bytes += g_pack_seen_only ? n : 0;
        g_burst_stages++;
        if (++g_burst_phase == PACK_BURST_ROUND) {
            g_burst_phase = 0;
            g_burst_rest = g_burst_round < PACK_WORTH
                               ? armGetSystemTick() + armNsToTicks(PACK_BURST_REST_NS)
                               : 0;
            g_burst_round = 0;
        }
    }
    g_pack_seen_only = false;
    g_pack_bursting = false;
    o2n_pack_set_burst(false);
    g_stat.pack_bytes += got;
    g_stat.bytes += got;
    g_burst_bytes += got;
    g_burst_ns += armTicksToNs(armGetSystemTick() - now);
    __atomic_store_n(&g_busy, 0, __ATOMIC_RELEASE);
    return got;
}

/* What a thread that waits for memory was given (memory_oom_wait): a line when
   such a time begins and one when no map has failed for OOM_OVER_NS. */
#define OOM_OVER_NS (2000ull * 1000000ull)
#define OOM_ENOUGH (4ull << 20) /* with that much given back, no pass for a failed map */
static struct {
    u64 from, last;
    uint64_t waits, card, pack, passes;
    uint32_t n, frame;
} g_oom;

static void oom_note(bool oom, uint64_t left, uint32_t frame)
{
    const u64 now = armGetSystemTick();
    const O2nCommit *c = &g_o2n_commit;
    if (oom) {
        if (!g_oom.last) {
            memset(&g_oom, 0, offsetof(__typeof__(g_oom), n));
            g_oom.from = now;
            g_oom.waits = __atomic_load_n(&c->oom_waits, __ATOMIC_RELAXED);
            g_oom.frame = frame;
            if (++g_oom.n <= 24 || !(g_oom.n & (g_oom.n - 1))) {
                O2N_INFO("memory: a map found no memory at present %u (%lu MiB free): the thread "
                         "waits while the runtime gives memory back, %u s at most%s (%u)",
                         frame, (unsigned long)(left >> 20),
                         (unsigned)((c->oom_tries ? c->oom_tries : O2N_COMMIT_OOM_TRIES) *
                                    (O2N_COMMIT_OOM_WAIT_NS / 1000000u) / 1000u),
                         __atomic_load_n(&c->oom_aside, __ATOMIC_RELAXED)
                             ? ", outside the exception"
                             : "",
                         g_oom.n);
            }
        }
        g_oom.last = now;
        return;
    }
    if (!g_oom.last || armTicksToNs(now - g_oom.last) < OOM_OVER_NS) {
        return;
    }
    if (g_oom.n <= 24 || !(g_oom.n & (g_oom.n - 1))) {
        O2N_INFO("memory: no map failed any more since %lu ms after that (present %u to %u, %lu "
                 "tries): given back meanwhile %lu KiB of the store (on the card), %lu KiB by burst "
                 "packing, %lu KiB by passes; %lu MiB free now",
                 (unsigned long)(armTicksToNs(g_oom.last - g_oom.from) / 1000000ull), g_oom.frame,
                 frame,
                 (unsigned long)(__atomic_load_n(&c->oom_waits, __ATOMIC_RELAXED) - g_oom.waits),
                 (unsigned long)(g_oom.card >> 10), (unsigned long)(g_oom.pack >> 10),
                 (unsigned long)(g_oom.passes >> 10), (unsigned long)(left >> 20));
    }
    g_oom.last = 0;
    o2n_oom_over();
}

/* The packing stage a graphics service pass left (g_pack_ask), on the
   supervisor, whatever the free memory reads (the GPU's headroom is what
   was short): at the low priority of the stages ahead of need, or in a hurry
   below PACK_HURRY. Below PACK_SELF also with nothing asked: a pass of the
   supervisor's own comes only every 2 s when the last one gave less than
   RECLAIM_NOW_WORTH. */
__attribute__((unused)) static void pack_asked(void) /* o2n-local: EVT162 off */
{
    const uint64_t left = free_bytes();
    const bool due = g_pack_last_got >= PACK_WORTH ||
                     armTicksToNs(armGetSystemTick() - g_pack_ask_last) >= RECLAIM_EVERY_NS;
    const uint64_t self = left < PACK_SELF && due ? 2 * PACK_SELF - left : 0;
    if ((!self && !__atomic_load_n(&g_pack_ask, __ATOMIC_ACQUIRE)) || !g_ready ||
        !g_o2n_commit.enabled || !o2n_pack_on()) {
        return;
    }
    u64 now = armGetSystemTick();
    if (g_pack_ask_last && armTicksToNs(now - g_pack_ask_last) < RECLAIM_NOW_EVERY_NS) {
        return;
    }
    if (quiet_now(&g_pack_quiet_until)) {
        return;
    }
    if (__atomic_exchange_n(&g_busy, 1, __ATOMIC_ACQUIRE)) {
        return;
    }
    uint64_t ask = __atomic_exchange_n(&g_pack_ask, 0, __ATOMIC_ACQ_REL);
    ask = ask > self ? ask : self;
    if (!ask) {
        __atomic_store_n(&g_busy, 0, __ATOMIC_RELEASE);
        return;
    }
    g_pack_early_last = now; /* a packing stage too: pack_early waits from here */
    bool stopped = false;
    const bool hurry = pack_hurry(left);
    g_pack_ask_hurried += hurry;
    uint64_t got = pack_stage(ask, RECLAIM_GAP_NS, !hurry, &stopped);
    g_pack_ask_last = armGetSystemTick(); /* its end: the game runs between two stages */
    uint64_t ns = armTicksToNs(g_pack_ask_last - now);
    g_stat.pack_bytes += got;
    g_stat.bytes += got;
    g_pack_ask_stages++;
    g_pack_ask_bytes += got;
    g_pack_ask_ns += ns;
    if (!stopped) {
        quiet_after(&g_pack_quiet_until, &g_pack_quiets, got, ask,
                    "a packing stage for the graphics service");
    }
    __atomic_store_n(&g_busy, 0, __ATOMIC_RELEASE);
    if (g_pack_ask_stages <= 4 || !(g_pack_ask_stages & (g_pack_ask_stages - 1))) {
        O2N_INFO("memory packing: stage %lu for the graphics service's passes, on the supervisor: "
                 "%lu MiB packed of %lu asked in %lu ms; %lu MiB free",
                 (unsigned long)g_pack_ask_stages, (unsigned long)(got >> 20),
                 (unsigned long)(ask >> 20), (unsigned long)(ns / 1000000ull),
                 (unsigned long)(free_bytes() >> 20));
    }
}

/* memory_reserve_mib (o2n/gfx.h o2n_nvn_reserve_*). A thread waits after a
   map that found no memory (oom: a lazy chunk, a packed chunk coming back, a
   game map), or less than RESERVE_CRITICAL is free: RESERVE_GIVE of the
   reserve goes back at once, before the pass (the thread tries again every 5
   ms for 2 s). It is taken again, from the game's first frame, once
   RESERVE_TAKE_FLOOR is left free above it (over RECLAIM_BELOW: taking it
   starts no reclaim pass) and no part went back for RESERVE_CALM_NS. The
   graphics service's own failed maps (o2n_reclaim_now) take a part before
   their pass too, and skip the pass when it covers what they want. */
#define RESERVE_GIVE (16ull << 20)
#define RESERVE_CRITICAL (32ull << 20)
#define RESERVE_TAKE_FLOOR (RECLAIM_BELOW + (64ull << 20))
#define RESERVE_CALM_NS (10000ull * 1000000ull)
static u64 g_res_gave_at;

/* Gives back up to `want` (at least RESERVE_GIVE) of the reserve: the bytes. */
static uint64_t reserve_give(uint64_t want)
{
    if (!o2n_nvn_reserve_held()) {
        return 0;
    }
    uint64_t got = o2n_nvn_reserve_give(want > RESERVE_GIVE ? want : RESERVE_GIVE);
    if (got) {
        __atomic_store_n(&g_res_gave_at, armGetSystemTick(), __ATOMIC_RELAXED);
    }
    return got;
}

static void reserve_tick(bool oom, uint64_t *left, uint32_t frame)
{
    if (oom || *left < RESERVE_CRITICAL) {
        if (reserve_give(RESERVE_GIVE)) {
            *left = free_bytes();
        }
        return;
    }
    u64 gave = __atomic_load_n(&g_res_gave_at, __ATOMIC_RELAXED);
    if (!frame || (gave && armTicksToNs(armGetSystemTick() - gave) < RESERVE_CALM_NS)) {
        return;
    }
    static u64 tried;
    u64 now = armGetSystemTick();
    if (tried && armTicksToNs(now - tried) < 1000000000ull) {
        return; /* at most once a second */
    }
    tried = now;
    if (o2n_nvn_reserve_take(*left, RESERVE_TAKE_FLOOR)) {
        *left = free_bytes();
    }
}

void o2n_reclaim_tick(void)
{
    o2n_swap_spill();
    u64 t = armGetSystemTick();
    if (!g_heap_sampled || armTicksToNs(t - g_heap_sampled) >= HEAP_SAMPLE_NS) {
        g_heap_sampled = t;
        struct mallinfo mi = mallinfo();
        if ((uint64_t)mi.arena > g_heap_most) {
            g_heap_most = (uint64_t)mi.arena;
        }
    }
    uint64_t left = free_bytes();
    uint32_t frame = __atomic_load_n(&g_o2n_gfx.frames, __ATOMIC_RELAXED);
    if (left < g_low_win) {
        g_low_win = left;
        g_low_win_frame = frame;
    }
    if (left < g_low_run) {
        g_low_run = left;
        g_low_run_frame = frame;
    }
    /* A map failed and a game thread waits for memory (o2n/commit.h): a
       pass now, whatever the free memory reads (the kernel's limit is what
       failed). */
    burst_tick(t, left, frame);
    if (!g_o2n_commit.sup_tls) {
        g_o2n_commit.sup_tls = (uint64_t)(uintptr_t)armGetTls();
    }
    bool oom = __atomic_exchange_n(&g_o2n_commit.oom_want, 0, __ATOMIC_ACQ_REL) != 0;
    oom_note(oom, left, frame);
    reserve_tick(oom, &left, frame);
    /* EVT168: the quick ways first (the card's copy of the store, then a burst
       of packing). What they gave is a failed map's answer, and the pass over
       all zero pages is left out then. */
    {
        const uint64_t card = card_tick(oom, left);
        left = card ? free_bytes() : left;
        const uint64_t packed = pack_burst(oom, left);
        left = packed ? free_bytes() : left;
        if (oom) {
            g_oom.card += card;
            g_oom.pack += packed;
            if (card + packed >= OOM_ENOUGH) {
                __atomic_store_n(&g_o2n_commit.oom_want, 0, __ATOMIC_RELEASE);
                return;
            }
        }
    }
#if 0 /* o2n-local: EVT162 off (see pass) */
    if (!oom) {
        pack_asked();
        left = free_bytes();
    }
#endif
    if (!oom) { /* memory_pack_steady: off unless game.ini sets it */
        pack_steady(left);
        left = free_bytes();
    }
    if (!oom && left >= RECLAIM_BELOW) {
        pack_early(left);
    }
    if (!g_ready || (left >= RECLAIM_BELOW && !oom)) {
        if (oom) {
            __atomic_add_fetch(&g_o2n_commit.oom_empty, 1, __ATOMIC_RELEASE);
        }
        return;
    }
    u64 now = armGetSystemTick();
    /* Under RECLAIM_URGENT the 2 s spacing let a save's buffers take the
       rest before the next pass: then every RECLAIM_NOW_EVERY_NS, but only
       while passes give back RECLAIM_NOW_WORTH or more (an urgent pass
       prescans at the supervisor's priority, up to 1 GiB, so four a second
       that find nothing would be the old periodic stutter again). */
    uint64_t every = left < RECLAIM_URGENT && g_last_got >= RECLAIM_NOW_WORTH
                         ? RECLAIM_NOW_EVERY_NS
                         : RECLAIM_EVERY_NS;
    if (!oom && g_last_pass && armTicksToNs(now - g_last_pass) < every) {
        return;
    }
    g_last_pass = now;
    if (oom) {
        g_stat.oom_passes++;
    }
    uint64_t want = left < RECLAIM_BELOW ? RECLAIM_BELOW - left : 0;
    want += oom ? RECLAIM_OOM_WANT : (64ull << 20);
    uint64_t passes0 = g_stat.passes, refused0 = g_stat.refused;
    uint32_t rc0 = g_stat.last_rc; /* kept for its log line, unless this pass sets one */
    g_stat.last_rc = 0;
    uint64_t got = pass(want, left >= RECLAIM_URGENT && !oom, oom, false);
    g_oom.passes += oom ? got : 0;
    bool cut = g_stat.last_rc != 0;
    if (!cut) {
        g_stat.last_rc = rc0;
    }
    g_last_got = got;
    uint32_t why = g_stat.refused != refused0 ? o2n_gate_inflight_why() & ~g_refused_told : 0;
    g_refused_told |= why;
    if (why & O2N_GATE_REFUSED_NO_SLOT) {
        O2N_INFO("memory reclaim: pass refused: a game thread was in the gate without an "
                 "in-flight slot (all %u taken)",
                 O2N_GATE_MAX_THREADS);
    }
    if (why & O2N_GATE_REFUSED_THREADS) {
        O2N_ERR("memory reclaim: pass refused: the game has a thread the runtime's list of %u "
                "could not hold; no pass runs from here on",
                O2N_GATE_MAX_THREADS);
    }
    if (why & O2N_GATE_REFUSED_IPC) {
        O2N_INFO("memory reclaim: pass refused: a game thread's IPC message in flight could not "
                 "be read");
    }
    if (oom) {
        /* The waiting thread set it again every 5 ms during this pass; one
           that still fails sets it again within 5 ms, so the next tick runs
           no second urgent pass for a map that has succeeded meanwhile. */
        __atomic_store_n(&g_o2n_commit.oom_want, 0, __ATOMIC_RELEASE);
        /* Nothing to give back: a pass that ran whole, or none possible. A
           pass refused or cut short by a thread it could not pause says
           nothing. */
        bool ran = g_stat.passes != passes0 && g_stat.refused == refused0 && !cut;
        if (!got && (ran || !g_o2n_commit.enabled)) {
            __atomic_add_fetch(&g_o2n_commit.oom_empty, 1, __ATOMIC_RELEASE);
        }
    }
    if (got < (1ull << 20) && (g_stat.passes & (g_stat.passes - 1))) {
        return; /* little to say: logged at passes 1, 2, 4, 8, ... */
    }
    O2N_INFO("memory reclaim: %lu MiB free, %lu MiB of zero pages given back (%lu runs so far: %lu "
             "kept by the kernel, %lu written meanwhile, %lu failed, %lu named by SVCs; %lu "
             "passes refused); longest pause %lu us",
             (unsigned long)(left >> 20), (unsigned long)(got >> 20), (unsigned long)g_stat.runs,
             (unsigned long)g_stat.busy, (unsigned long)g_stat.not_zero,
             (unsigned long)g_stat.failed, (unsigned long)g_stat.skipped,
             (unsigned long)g_stat.refused, (unsigned long)(g_stat.pause_ns_max / 1000));
    log_scan();
    if (g_stat.last_rc) {
        O2N_INFO("memory reclaim: a game thread could not be paused (0x%x); that pass stopped",
                 g_stat.last_rc);
        g_stat.last_rc = 0;
    }
}

uint64_t o2n_reclaim_pause_ns(void)
{
    return __atomic_load_n(&g_stat.pause_ns_total, __ATOMIC_RELAXED);
}

uint64_t o2n_reclaim_pauses(void)
{
    return __atomic_load_n(&g_stat.pauses, __ATOMIC_RELAXED);
}

uint64_t o2n_reclaim_now(uint64_t want, bool failed)
{
    if (!g_ready) {
        return 0;
    }
    /* memory_reserve_mib: a failed map takes the reserve first, at once. */
    uint64_t res = failed ? reserve_give(want) : 0;
    /* memory_pack_card: milliseconds, at any time. */
    res += res < want ? o2n_pack_card_drop(want - res) : 0;
    if (res >= want) {
        return res;
    }
    want -= res;
    u64 now = armGetSystemTick();
    if (g_last_now && armTicksToNs(now - g_last_now) < RECLAIM_NOW_EVERY_NS) {
        return res;
    }
    if (quiet_now(&g_now_quiet_until)) {
        g_now_skips++;
        return res;
    }
    g_last_now = now;
    g_service_ran = false;
    uint64_t got = pass(want, false, failed, true);
    if (g_service_ran) {
        quiet_after(&g_now_quiet_until, &g_now_quiets, got, want, "a graphics service pass");
    }
    return got + res;
}

void o2n_reclaim_log_status(bool final)
{
    o2n_pack_log(final);
    if (g_low_win != UINT64_MAX && (g_low_win < RECLAIM_BELOW || final)) {
        O2N_INFO("memory: least free %lu MiB since the last status line (at %u frames "
                 "presented); least in the run %lu MiB (at %u frames)",
                 (unsigned long)(g_low_win >> 20), g_low_win_frame,
                 (unsigned long)(g_low_run >> 20), g_low_run_frame);
    }
    g_low_win = UINT64_MAX;
    if (g_heap_most > g_heap_logged || final) {
        g_heap_logged = g_heap_most;
        O2N_INFO("memory: the runtime heap had at most %lu KiB taken (of %lu MiB)",
                 (unsigned long)(g_heap_most >> 10), (unsigned long)(O2N_LAUNCHER_HEAP >> 20));
    }
    if (!g_ready || !g_stat.passes) {
        return;
    }
    O2N_INFO_LONG("memory reclaim: %lu MiB given back in %lu passes (%lu pauses, longest %lu us, "
                  "%lu given up for a thread in a preemption-free section; %lu for a failed map); "
                  "%lu MiB free, system resource %lu KiB left%s",
                  (unsigned long)(g_stat.bytes >> 20), (unsigned long)g_stat.passes,
                  (unsigned long)g_stat.pauses, (unsigned long)(g_stat.pause_ns_max / 1000),
                  (unsigned long)g_stat.sections, (unsigned long)g_stat.oom_passes,
                  (unsigned long)(free_bytes() >> 20), (unsigned long)(resource_left() >> 10),
                  final ? "; final" : "");
    if (g_pack_asks) {
        O2N_INFO("memory packing: %lu graphics service passes left packing to the supervisor; "
                 "%lu stages there, %lu MiB packed in %lu ms (%lu below %lu MiB free, reading "
                 "in a hurry); %lu of the passes came during a pass or stage",
                 (unsigned long)g_pack_asks, (unsigned long)g_pack_ask_stages,
                 (unsigned long)(g_pack_ask_bytes >> 20),
                 (unsigned long)(g_pack_ask_ns / 1000000ull), (unsigned long)g_pack_ask_hurried,
                 (unsigned long)(PACK_HURRY >> 20), (unsigned long)g_pack_asks_busy);
    }
    if (g_steady_stages) {
        O2N_INFO("memory packing: %lu steady stages (memory_pack_steady, below %lu MiB free) packed "
                 "%lu MiB in %lu ms; %u bursts of %lu MiB or more so far",
                 (unsigned long)g_steady_stages, (unsigned long)(g_steady_below >> 20),
                 (unsigned long)(g_steady_bytes >> 20), (unsigned long)(g_steady_ns / 1000000ull),
                 g_bursts, (unsigned long)(BURST_DROP >> 20));
    }
    if (g_card_below && (g_card_rests || g_card_shorts)) {
        O2N_INFO("memory pack card: left alone in %lu ticks (memory_pack_card_below, %lu MiB "
                 "or more free), memory short in %lu",
                 (unsigned long)g_card_rests, (unsigned long)(g_card_below >> 20),
                 (unsigned long)g_card_shorts);
    }
    if (g_burst_stages) {
        O2N_INFO("memory packing: %lu burst stages (memory_pack_burst, below %lu MiB free) packed "
                 "%lu MiB in %lu ms, %lu MiB of it chunks read before",
                 (unsigned long)g_burst_stages, (unsigned long)(PACK_BURST_BELOW >> 20),
                 (unsigned long)(g_burst_bytes >> 20), (unsigned long)(g_burst_ns / 1000000ull),
                 (unsigned long)(g_burst_seen_bytes >> 20));
    }
    if (g_backoff_ns && (g_pack_quiets || g_now_quiets)) {
        O2N_INFO("memory reclaim: backoff (%lu ms): packing off %lu times, %lu stages left out; "
                 "graphics service passes off %lu times, %lu left out",
                 (unsigned long)(g_backoff_ns / 1000000ull), (unsigned long)g_pack_quiets,
                 (unsigned long)g_pack_skips, (unsigned long)g_now_quiets,
                 (unsigned long)g_now_skips);
    }
    log_scan();
}

typedef struct {
    uint64_t addr;
    uint32_t rc;
} RestoreArg;

static void restore_later(void *p)
{
    RestoreArg *a = p;
    svcSleepThread(5000000);
    a->rc = svcSetMemoryPermission((void *)(uintptr_t)a->addr, O2N_COMMIT_PAGE, Perm_Rw);
}

/* At boot, on the first two chunks of the heap range: a part of a chunk and
   a whole chunk given back and touched again (the exception entry maps the
   hole, or the chunk), and a write to a read-only page that another thread
   makes writable 5 ms later (the entry retries the permission fault).
   Everything is undone. A failure turns reclaims off; a broken exception
   entry stops the boot here (the summary says so). */
static bool self_test(void)
{
    O2nCommit *c = &g_o2n_commit;
    uint64_t chunk = 1ull << c->shift, base = c->base, page = O2N_COMMIT_PAGE;
    if (chunk < 16 * page || c->limit || !c->enabled) {
        O2N_INFO("memory reclaim self-test: skipped (chunk 0x%lx, limit 0x%lx, enabled %u)",
                 (unsigned long)chunk, (unsigned long)c->limit, c->enabled);
        return false;
    }
    o2n_summary_write("Stopped in the memory reclaim self-test at boot (a touch of a page it gave "
                      "back did not resume). See last.log.");
    O2N_INFO("memory reclaim self-test: on 0x%lx (if the log ends here, the exception entry does "
             "not map a reclaimed page again)",
             (unsigned long)base);
    o2n_logfile_pump();
    __atomic_store_n(&c->limit, 2 * chunk, __ATOMIC_RELEASE);
    bool ok = o2n_commit_range(c, base, 2 * chunk) == 0;
    volatile uint64_t *w = (volatile uint64_t *)(uintptr_t)base;
    MemoryInfo mi;
    u32 pi;
    uint64_t rep0 = c->repeats;
    O2nReclaimResult part = O2N_RECLAIM_BUSY, whole = O2N_RECLAIM_BUSY, again = O2N_RECLAIM_BUSY;
    uint32_t hole_type = 0xff, perm_rc = 0xffffffff;
    uint64_t back = 1;
    if (ok) {
        w[0] = 0x0123456789abcdefull; /* page 0 is not zero */
        part = o2n_commit_reclaim(c, base + 4 * page, 4 * page, &k_ops);
        svcQueryMemory(&mi, &pi, base + 5 * page);
        hole_type = mi.type;
        back = w[(5 * page) / 8 + 1];            /* a hole: mapped again by the entry */
        w[(6 * page) / 8] = 6;                    /* and written */
        again = o2n_commit_reclaim(c, base + 12 * page, 4 * page, &k_ops);
        whole = o2n_commit_reclaim(c, base + chunk, chunk, &k_ops);
        back |= *(volatile uint64_t *)(uintptr_t)(base + chunk + 64); /* mapped again */
        /* A permission fault the entry retries. */
        RestoreArg ra = {base + 8 * page, 0xffffffff};
        Thread t;
        if (R_SUCCEEDED(svcSetMemoryPermission((void *)(uintptr_t)ra.addr, page, Perm_R)) &&
            R_SUCCEEDED(threadCreate(&t, restore_later, &ra, NULL, 0x2000, 0x2c, -2))) {
            threadStart(&t);
            w[(8 * page) / 8] = 8;
            threadWaitForExit(&t);
            threadClose(&t);
            perm_rc = ra.rc;
        }
        ok = part == O2N_RECLAIM_DONE && hole_type == MemType_Unmapped && back == 0 &&
             w[(6 * page) / 8] == 6 && again == O2N_RECLAIM_DONE && whole == O2N_RECLAIM_DONE &&
             perm_rc == 0 && w[(8 * page) / 8] == 8 && w[0] == 0x0123456789abcdefull;
    }
    O2N_INFO("memory reclaim self-test: part of a chunk %d (then state 0x%x), touched again reads "
             "%s; whole chunk %d; read-only write retried (restore 0x%x); %lu retries -> %s",
             part, hole_type, back ? "not zero" : "zero", whole, perm_rc,
             (unsigned long)(c->repeats - rep0), ok ? "ok" : "FAILED");
    __atomic_store_n(&c->limit, 0, __ATOMIC_RELEASE);
    o2n_commit_release(c, o2n_commit_svc_unmap);
    svcQueryMemory(&mi, &pi, base);
    return ok && mi.type == MemType_Unmapped;
}

/* With own-memory reclaims, at boot, on two chunks near the top of the side range
   (inside the give-back's range, below the NVN self-test's 4 MiB, before any
   queue uses the range): a run that is not all zero is kept and stays
   writable; a zero chunk is given back and touched (the exception entry maps
   it again, it reads zero, its bit is cleared); a write to a read-only page
   that another thread makes writable 5 ms later is retried (`own` set).
   Everything is undone, the counters too. A failure leaves own-memory reclaims off;
   a broken exception entry stops the boot here (the summary says so). */
static bool own_self_test(void)
{
    O2nGiveback *g = &g_o2n_gb;
    uint64_t side = g_o2n_gate.lazy_side, page = O2N_COMMIT_PAGE;
    uint64_t a = side ? side + O2N_SIDE_SIZE - (4ull << 20) - 4 * OWN_CHUNK : 0;
    if (!a || !g->bits || a < g->base || a + 2 * OWN_CHUNK > g->base + g->size) {
        O2N_INFO("memory reclaim: own-memory self-test: skipped (side range 0x%lx, give-back "
                 "range 0x%lx+0x%lx)",
                 (unsigned long)side, (unsigned long)g->base, (unsigned long)g->size);
        return false;
    }
    uint32_t mrc = o2n_commit_svc_map(a, 2 * OWN_CHUNK);
    if (mrc) {
        O2N_INFO("memory reclaim: own-memory self-test: MapPhysicalMemory(0x%lx) -> 0x%x",
                 (unsigned long)a, mrc);
        return false;
    }
    uint64_t given0 = g->given, peak0 = g->peak, taken0 = g->taken, faults0 = g->faults,
             reclaimed0 = g->reclaimed, rep0 = g_o2n_commit.repeats;
    o2n_summary_write("Stopped in the own-memory self-test at boot (a touch of a chunk it gave "
                      "back did not resume). See last.log.");
    O2N_INFO("memory reclaim: own-memory self-test on 0x%lx (if the log ends here, the exception "
             "entry does not map a chunk given back again)",
             (unsigned long)a);
    o2n_logfile_pump();
    __atomic_store_n(&g->own, 1, __ATOMIC_RELEASE);
    volatile uint64_t *w = (volatile uint64_t *)(uintptr_t)a;
    const uint64_t second = OWN_CHUNK / 8;
    w[second + 3] = 0x5a5a5a5a; /* the second chunk is not zero */
    O2nReclaimResult nz = o2n_gb_reclaim(g, a, 2 * OWN_CHUNK, &k_ops);
    w[second + 4] = 4; /* writable again */
    O2nReclaimResult done = o2n_gb_reclaim(g, a, OWN_CHUNK, &k_ops);
    MemoryInfo mi;
    u32 pi;
    svcQueryMemory(&mi, &pi, a);
    uint32_t gone = mi.type;
    bool marked = o2n_gb_is_out(g, a);
    uint64_t back = w[7]; /* the entry maps it again: reads zero */
    bool cleared = !o2n_gb_is_out(g, a) && g->faults == faults0 + 1;
    RestoreArg ra = {a + 2 * page, 0xffffffff};
    Thread t;
    if (R_SUCCEEDED(svcSetMemoryPermission((void *)(uintptr_t)ra.addr, page, Perm_R)) &&
        R_SUCCEEDED(threadCreate(&t, restore_later, &ra, NULL, 0x2000, 0x2c, -2))) {
        threadStart(&t);
        w[(2 * page) / 8] = 8;
        threadWaitForExit(&t);
        threadClose(&t);
    }
    bool ok = nz == O2N_RECLAIM_NOT_ZERO && done == O2N_RECLAIM_DONE &&
              gone == MemType_Unmapped && marked && back == 0 && cleared && ra.rc == 0 &&
              w[(2 * page) / 8] == 8 && w[second + 3] == 0x5a5a5a5a && w[second + 4] == 4;
    O2N_INFO("memory reclaim: own-memory self-test: not zero %d, zero chunk %d (then state 0x%x, "
             "%s), touched again reads %s (%s); read-only write retried (restore 0x%x); %lu "
             "retries -> %s",
             nz, done, gone, marked ? "marked" : "not marked", back ? "not zero" : "zero",
             cleared ? "mark cleared" : "mark kept", ra.rc,
             (unsigned long)(g_o2n_commit.repeats - rep0), ok ? "ok" : "FAILED");
    uint32_t urc = o2n_commit_svc_unmap(a, 2 * OWN_CHUNK);
    (void)o2n_gb_forget(g, a, 2 * OWN_CHUNK);
    g->given = given0;
    g->peak = peak0;
    g->taken = taken0;
    g->faults = faults0;
    g->reclaimed = reclaimed0;
    svcQueryMemory(&mi, &pi, a);
    ok = ok && urc == 0 && mi.type == MemType_Unmapped;
    if (!ok) {
        __atomic_store_n(&g->own, 0, __ATOMIC_RELEASE);
    }
    return ok;
}

/* EVT167, at boot, on the first chunk of the heap range: a first touch with
   the thread's preemption disable count set, as inside the SDK's
   preemption-free sections. The kernel pins the thread at the fault; the
   exception entry sends it to o2n_unpin_tramp, which brings the memory in, and
   every register must be as it was. Everything is undone. On a failure the
   lazy heap is not packed (a packed chunk is what such a section would most
   likely find missing). */
static void section_self_test(void)
{
    O2nCommit *c = &g_o2n_commit;
    if (c->limit || !c->enabled) {
        return;
    }
    const uint64_t chunk = 1ull << c->shift, lets0 = g_o2n_unpin_count;
    o2n_summary_write("Stopped in the preemption-free section self-test at boot (a touch of fresh "
                      "memory did not resume). See last.log.");
    O2N_INFO("memory: section self-test on 0x%lx (if the log ends here, a fault inside a "
             "preemption-free section does not resume)",
             (unsigned long)c->base);
    o2n_logfile_pump();
    __atomic_store_n(&c->limit, chunk, __ATOMIC_RELEASE);
    char why[160];
    bool pinned = false;
    const char *bad = o2n_commit_check_fault(c->base, true, &pinned, why, sizeof(why));
    __atomic_store_n(&c->limit, 0, __ATOMIC_RELEASE);
    o2n_commit_release(c, o2n_commit_svc_unmap);
    const uint64_t lets = g_o2n_unpin_count - lets0;
    O2N_INFO("memory: section self-test: a fault with the preemption count set: %s; let go at the "
             "entry %lu times, %s after it -> %s",
             bad ? bad : "every register preserved", (unsigned long)lets,
             pinned ? "pinned" : "not pinned", bad ? "FAILED" : "ok");
    if (bad) {
        O2N_ERR("memory packing: the lazy heap is left out (the section self-test failed)");
        o2n_pack_lazy_off();
    }
}

void o2n_reclaim_own(void)
{
    if (g_ready) {
        section_self_test();
    }
    if (!g_ready || !g_own_hi) {
        O2N_INFO("memory reclaim: the memory the game maps itself is not given back (reclaims "
                 "are off, or there is no range for it)");
        return;
    }
    if (!o2n_nvn_gb_ready()) {
        O2N_INFO("memory reclaim: the memory the game maps itself is not given back (the "
                 "give-back cannot cover the alias region)");
        return;
    }
    if (!own_self_test()) {
        O2N_ERR("memory reclaim: own-memory self-test failed; the memory the game maps itself "
                "is only counted");
        return;
    }
    g_own_on = true;
    g_pack_own = o2n_pack_own_init();
    O2N_INFO("memory reclaim: own memory: passes also give back all-zero 64 KiB chunks of the "
             "memory the game maps itself (0x%lx..0x%lx) outside the NVN pools, in runs of at "
             "most %lu KiB",
             (unsigned long)g_own_lo, (unsigned long)g_own_hi,
             (unsigned long)(OWN_RUN_MAX >> 10));
}

bool o2n_reclaim_init(void)
{
    O2nCommit *c = &g_o2n_commit;
    if (!c->bitmap) {
        return false;
    }
    size_t words = o2n_commit_bitmap_words(c->cap, c->shift);
    uint64_t *holes = calloc(words, sizeof(uint64_t));
    g_skip = calloc(words, sizeof(uint64_t));
    if (!holes || !g_skip) {
        free(holes);
        free(g_skip);
        g_skip = NULL;
        O2N_ERR("memory reclaim: no memory for its bitmaps (%zu words); reclaims are off", words);
        return false;
    }
    g_skip_words = words;
    own_range();
    o2n_commit_set_holes(c, holes);
    if (!self_test()) {
        o2n_commit_set_holes(c, NULL);
        free(holes);
        O2N_ERR("memory reclaim: self-test failed; reclaims are off");
        return false;
    }
    g_ready = true;
    if (g_o2n_gate.pack_store) {
        o2n_pack_init(g_o2n_gate.pack_store, O2N_PACK_STORE_SIZE);
        o2n_commit_set_pack(c, &g_o2n_pack_bits, o2n_pack_restore_one, o2n_pack_discard);
    }
    return true;
}
