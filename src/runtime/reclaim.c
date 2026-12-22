/* Memory reclaim: gives back all-zero pages of the game's heap when the
   process runs short. See o2n/reclaim.h. Runtime threads only. */

#include <switch.h>

#include <malloc.h>
#include <stdio.h>

#include <stdlib.h>
#include <string.h>

#include "o2n/cardwhen.h"
#include "o2n/blockkeep.h"
#include "o2n/commit.h"
#include "o2n/commit_boot.h"
#include "o2n/gate.h"
#include "o2n/log.h"
#include "o2n/boot.h"
#include "o2n/gfx.h"
#include "o2n/giveback.h"
#include "o2n/loader.h"
#include "o2n/pack.h"
#include "o2n/packcard.h"
#include "o2n/packpolicy.h"
#include "o2n/reclaim.h"
#include "o2n/swap.h"
extern uint32_t g_section_aborts;
#include "o2n/heapalias.h"
#include "o2n/rpace.h"
#include "o2n/zlap.h"
#include "o2n/zram.h"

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
   with no thread waiting for memory) uses the short pause and the long gap,
   so a frame sees at most one pause. Long pauses close together would put
   several of them into one frame. */
#define RECLAIM_PAUSE_NS (8ull * 1000000ull)
#define RECLAIM_GAP_NS (2ull * 1000000ull)
#define RECLAIM_BG_PAUSE_NS (4ull * 1000000ull)
/* A pause waits this long for a thread to leave a preemption-free section of
   the SDK (microseconds long), then gives up (o2n/reclaim.h o2n_pause_thread). */
#define PAUSE_SECTION_NS (500ull * 1000ull)
#define RECLAIM_BG_GAP_NS (25ull * 1000000ull)
/* A pass no game thread waits for keeps the background form at any free
   memory, at the pace o2n/rpace.h sets (probation, no squeezes of chunks
   the game may still use); only a thread waiting for memory or a failed map
   gets the urgent form. */
/* A background pass with at least this much free is a light one: pauses of
   RECLAIM_LIGHT_PAUSE_NS (pausing and resuming the game's threads included),
   RECLAIM_LIGHT_GAP_NS apart, so a 30 fps frame sees one short pause at
   most. With longer pauses, background passes that run one after the other
   put a pause in nearly every frame, and a game whose frame-rate control
   drops to a lower rate after slow frames stays there. A light pass gives
   back less a second. Below RECLAIM_LIGHT the background pass takes over. */
#define RECLAIM_LIGHT O2N_RPACE_LIGHT
/* With the LZ4 packing on (o2n/pack.h), below this much free every pass is
   urgent, as in the fork before reclaim_urgent_below_mib (its RECLAIM_URGENT). */
/* o2n-local: 384 MiB with the swap on (4 GB with swap, its RECLAIM_URGENT). */
#define RECLAIM_PACK_URGENT (o2n_swap_on() ? (384ull << 20) : (256ull << 20))
#define RECLAIM_LIGHT_PAUSE_NS (1500ull * 1000ull)
#define RECLAIM_LIGHT_GAP_NS (45ull * 1000000ull)
/* A pass for a failed map wants at least this much on top. */
#define RECLAIM_OOM_WANT (128ull << 20)
/* After a pass for a failed map that gave nothing back, the next one waits
   this long: passes pause the game, and a thread that still fails asks
   again within 5 ms. */
#define RECLAIM_OOM_EMPTY_GAP_NS 100000000ull
/* And at least this long after one that did (memory_wait_wake: the
   supervisor looks every 2 ms, and a thread may still fail after a pass
   that gave memory back when others took it). */
#define RECLAIM_OOM_GAP_NS 20000000ull
/* A background pass prescans at this priority, below the game's threads
   (its main thread runs at 44), on any of the application's cores. At the
   supervisor's own priority (24) on core 0, the core the game pins its main
   thread to, the game would wait for that core while up to 1 GiB is read. */
#define RECLAIM_SCAN_PRIORITY 0x3B
#define RECLAIM_SCAN_CORES 0x7
/* Packing in a hurry (PACK_HURRY) reads above the game's threads, but just
   below the graphics service (26, gfx_service.c) and off core 0, or the
   game's main thread would stand still for a whole stage. */
#define RECLAIM_HURRY_PRIORITY 27
#define RECLAIM_HURRY_CORE 1
#define RECLAIM_HURRY_CORES 0x6
/* A read of the game's memory that may fault, from a thread lowered for one
   of those (o2n_reclaim_read_up): the supervisor's own priority (boot.c
   SUPERVISOR_PRIORITY), above every game thread. */
#define RECLAIM_READ_PRIORITY 24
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
   run, and the frames presented by then. */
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
    uint64_t light_passes; /* background passes with short pauses (RECLAIM_LIGHT) */
    uint64_t urgent_passes, waited_passes; /* o2n_reclaim_urgent_passes */
    /* Background RAM compression without pauses: rounds run and their time
       less the sleeps between them (the pace's zram_gap_ns). */
    uint64_t zr_rounds, zr_work_ns;
    uint64_t yielded; /* background passes stopped for a failed map (oom_hurry) */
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
    /* Packing pauses that could not pause the game (not for a section), the
       last such result, and threads not started yet that pauses went past. */
    uint64_t pack_stopped, pack_unstarted;
    uint32_t pack_stop_rc;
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

/* memory_pack_burst (o2n/config.h, EVT168; pack_burst): O2N_PACK_BURST_OFF,
   _ON, _URGENT or _AUTO (o2n/packpolicy.h). */
static uint32_t g_burst_pack;

void o2n_reclaim_set_burst(uint32_t mode)
{
    g_burst_pack = mode;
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
   per memory block. Reading an unmapped page would fault and wait for the
   user exception slot, which a game thread waiting for memory after a
   failed map holds for up to 2 s (commit_asm.s) while it waits for this
   very pass. The reads still go through o2n_safe_all_zero for a page locked
   after the query (an IPC request's buffer), at the supervisor's own priority
   (scan_chunk, o2n_reclaim_read_up). */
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
        g_block_readable = (mi.type == 0x05 /* Normal */ ||
                            (mi.type == MemType_ModuleCodeMutable && o2n_heap_inside(a, n))) &&
                           (mi.perm & Perm_R) && mi.attr == 0;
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
    const int up = o2n_reclaim_read_up(); /* the reads may fault */
    int32_t z = o2n_commit_zero_runs(&g_o2n_commit, addr, RECLAIM_MIN_PAGES, scan_all_zero,
                                     add_run, NULL);
    o2n_reclaim_read_down(up);
    if (z > 0) {
        g_scan.zero_pages += (uint64_t)z;
    }
    return g_nruns < RECLAIM_MAX_RUNS && g_run_bytes < g_scan.want &&
           g_scan.chunks < RECLAIM_SCAN_CHUNKS;
}

/* The game's own memory: what it maps itself with MapPhysicalMemory, in the
   alias region below the runtime's side range (o2n/gate.h lazy_side). A
   title that maps all of its memory this way has no lazy heap, so the scan
   above reads nothing. Each prescan also counts the all-zero 64 KiB chunks
   of that memory outside the NVN pools and outside what the pools gave back
   (o2n/giveback.h), as far as RECLAIM_SCAN_CHUNKS allows, going on from
   where the last one stopped. Without own-memory reclaims they are counted
   only, which says what giving them back would gain. */
#define OWN_CHUNK O2N_GB_CHUNK
#define OWN_PAGE 0x1000ull
#define OWN_MAX_SPANS (O2N_NVN_MAX_POOLS + O2N_BK_MAX) /* pools and kept GPU blocks */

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
                                    : g_o2n_gate.lazy_b;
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
    const int up = o2n_reclaim_read_up(); /* the reads may fault */
    int z = 1;
    for (uint64_t off = 0; off < OWN_CHUNK && z == 1; off += OWN_PAGE) {
        z = o2n_safe_all_zero((const void *)(uintptr_t)(addr + off), OWN_PAGE);
    }
    o2n_reclaim_read_down(up);
    return z;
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
                if (o2n_zram_in_store(c, OWN_CHUNK)) {
                    own_run_end(); /* RAM compression's store and its reserve */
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

/* Every block of the range plain. With the heap as aliases a chunk whose
   holes were shown again stays two blocks or more (the kernel does not merge
   a code alias's head), so one block is not asked for. */
static bool plain(uint64_t addr, uint64_t size)
{
    const bool heap = o2n_heap_inside(addr, size);
    for (uint64_t a = addr; a < addr + size;) {
        MemoryInfo mi;
        u32 pi;
        if (R_FAILED(svcQueryMemory(&mi, &pi, a)) || mi.addr + mi.size <= a) {
            return false;
        }
        if (!(mi.type == 0x05 /* Normal: MapPhysicalMemory's (self-test) */ ||
              (mi.type == MemType_ModuleCodeMutable && heap)) ||
            mi.perm != Perm_Rw || mi.attr != 0) {
            return false;
        }
        a = mi.addr + mi.size;
    }
    return true;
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

static const O2nReclaimOps k_ops = {plain, protect, o2n_heap_unmap, plain_all_zero};

const O2nReclaimOps *o2n_reclaim_ops(void)
{
    return &k_ops;
}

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

/* RAM compression (o2n/zram.h): the chunks of a round and their copies in
   the store (0: none). Up to ZRAM_BATCH chunks a round, ZRAM_ROUNDS rounds a
   pass; a lap (every candidate had its turn) lets chunks brought back go
   again, at most every ZRAM_LAP_NS. */
#define ZRAM_BATCH 32
#define ZRAM_ROUNDS 32

/* Probation (how long a chunk is left alone before it is cold, how many a
   pass puts on it) comes from the pace (o2n/rpace.h): each chunk on it that
   is touched comes back with a fault of about 25 us. */
static uint64_t g_zc[ZRAM_BATCH], g_zcursor;
static uint32_t g_zr[ZRAM_BATCH], g_nzc;
static u64 g_zlap;

/* One pause: the game's threads stopped, the runs from *next on reclaimed
   until the time is up or want is met (kept: the data finalized pools left
   instead, 1 without the reused runs and 2 with them, *more as kept_batch
   returns; 3: the compressed copies of the round from *next on). Returns
   false if the game could not be paused safely (the pass stops). */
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
    uint32_t later[O2N_GATE_MAX_THREADS], nlater = 0;
    g_o2n_reclaim_step = "the pause lock";
    o2n_pause_lock();
    g_o2n_reclaim_step = "pausing the game's threads";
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
           paused, and does not run; one not started yet is tried again
           once the others are paused; anything else stops the pass. */
        s32 idx = -1;
        if (R_FAILED(svcWaitSynchronization(&idx, &handles[i], 1, 0))) {
            if (rc == KERNELRESULT(InvalidState)) {
                later[nlater++] = i; /* not started yet: tried again below */
                continue;
            }
            g_stat.last_rc = rc;
            ok = false;
        }
    }
    /* A thread not started yet cannot be paused (InvalidState). With every
       other game thread paused nothing starts it now, and one started
       meanwhile is paused here. A game may make a thread it never starts,
       and the pass must not stop at it. */
    for (uint32_t k = 0; ok && k < nlater; k++) {
        uint32_t i = later[k];
        Result rc = svcSetThreadActivity(handles[i], ThreadActivity_Paused);
        paused[i] = R_SUCCEEDED(rc);
        if (!paused[i] && rc != KERNELRESULT(InvalidState) && rc != KERNELRESULT(InvalidHandle)) {
            g_stat.last_rc = rc;
            ok = false;
        }
    }
    bool own_ok = false;
    g_o2n_reclaim_step = "giving back, the game paused";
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
    if (ok && kept == 3) {
        g_stat.pauses++;
        while (*next < g_nzc) {
            uint32_t i = (*next)++;
            if (skipped(g_zc[i])) {
                o2n_zram_forget(g_zr[i]); /* now in a pool or named by an SVC */
            } else {
                *got += o2n_zram_commit(g_zc[i], g_zr[i], &k_ops);
            }
            g_zr[i] = 0;
            if (armTicksToNs(armGetSystemTick() - t0) >= pause_ns) {
                break;
            }
        }
    } else if (ok && kept) {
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
                if (in_spans(r->addr, r->size) || held_by_svc(r->addr, r->size) ||
                    o2n_zram_in_store(r->addr, r->size)) {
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
    g_o2n_reclaim_step = "resuming the game's threads";
    for (uint32_t i = 0; i < n; i++) {
        if (paused[i]) {
            svcSetThreadActivity(handles[i], ThreadActivity_Runnable);
        }
    }
    uint64_t ns = armTicksToNs(armGetSystemTick() - t0);
    o2n_pause_unlock();
    g_o2n_reclaim_step = "between pauses";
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
    uint32_t later[O2N_GATE_MAX_THREADS], nlater = 0;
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
        /* As in a reclaim pass: a thread not started yet (InvalidState) is
           tried again once the others are paused. MKW makes one it does not
           start during its first loading: up to then every packing pause
           stopped at it, and nothing was ever packed (29600 chunks read and
           let go in one run). */
        s32 idx = -1;
        if (R_FAILED(svcWaitSynchronization(&idx, &handles[i], 1, 0))) {
            if (rc == KERNELRESULT(InvalidState)) {
                later[nlater++] = i;
                continue;
            }
            g_stat.pack_stop_rc = rc;
            ok = false;
        }
    }
    for (uint32_t k = 0; ok && k < nlater; k++) {
        uint32_t i = later[k];
        Result rc = svcSetThreadActivity(handles[i], ThreadActivity_Paused);
        paused[i] = R_SUCCEEDED(rc);
        if (!paused[i] && rc != KERNELRESULT(InvalidState) && rc != KERNELRESULT(InvalidHandle)) {
            g_stat.pack_stop_rc = rc;
            ok = false;
        }
        g_stat.pack_unstarted += !paused[i];
    }
    g_stat.pack_stopped += !ok && !section;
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

/* A background pass's work while the game runs: at a low priority on any
   application core, then the thread's priority and cores as they were. */
typedef struct {
    s32 prio;
    u64 mask;
    bool low, wide;
} LowPrio;

/* 1 while a background pass has the supervisor at RECLAIM_SCAN_PRIORITY, 2
   once the run watchdog gave it its own priority back (boot.c) because it
   got no CPU there: later passes keep its priority. */
volatile uint32_t g_o2n_reclaim_low;

int o2n_reclaim_read_up(void)
{
    s32 was;
    if (R_FAILED(svcGetThreadPriority(&was, CUR_THREAD_HANDLE)) ||
        was <= RECLAIM_HURRY_PRIORITY ||
        R_FAILED(svcSetThreadPriority(CUR_THREAD_HANDLE, RECLAIM_READ_PRIORITY))) {
        return -1;
    }
    return was;
}

void o2n_reclaim_read_down(int was)
{
    /* Not lowered again once the run watchdog gave the supervisor its
       priority back meanwhile (2 stays). */
    if (was >= 0 && __atomic_load_n(&g_o2n_reclaim_low, __ATOMIC_ACQUIRE) != 2) {
        svcSetThreadPriority(CUR_THREAD_HANDLE, (u32)was);
    }
}

static void low_enter(LowPrio *l)
{
    s32 ideal = 0;
    l->prio = -1;
    l->mask = 0;
    bool have_prio = R_SUCCEEDED(svcGetThreadPriority(&l->prio, CUR_THREAD_HANDLE));
    bool have_mask = R_SUCCEEDED(svcGetThreadCoreMask(&ideal, &l->mask, CUR_THREAD_HANDLE));
    /* Cores first (-3: keep the ideal core): lowered on core 0 alone, it
       can get no CPU for many seconds while the game loads. */
    l->wide = have_mask && R_SUCCEEDED(svcSetThreadCoreMask(CUR_THREAD_HANDLE, -3,
                                                            RECLAIM_SCAN_CORES));
    uint32_t off = 0;
    l->low = have_prio && __atomic_compare_exchange_n(&g_o2n_reclaim_low, &off, 1, false,
                                                      __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE);
    if (l->low && R_FAILED(svcSetThreadPriority(CUR_THREAD_HANDLE, RECLAIM_SCAN_PRIORITY))) {
        l->low = false;
        __atomic_store_n(&g_o2n_reclaim_low, 0, __ATOMIC_RELEASE);
    }
}

/* The priority first, then the cores: the reverse of low_enter. Back on core
   0 alone while still low, the supervisor waits there behind the game's
   threads, and a background pass leaves once for every chunk it packs: in
   a battle that held a pass for over 5 s, with enough CPU now and then that
   the run watchdog never saw it starve. */
static void low_leave(const LowPrio *l)
{
    if (l->low) {
        svcSetThreadPriority(CUR_THREAD_HANDLE, (u32)l->prio);
        uint32_t on = 1; /* 2 stays */
        __atomic_compare_exchange_n(&g_o2n_reclaim_low, &on, 0, false, __ATOMIC_ACQ_REL,
                                    __ATOMIC_ACQUIRE);
    }
    if (l->wide) {
        svcSetThreadCoreMask(CUR_THREAD_HANDLE, -3, l->mask);
    }
}

static void prescan_low(uint64_t want)
{
    LowPrio lp;
    low_enter(&lp);
    prescan(want);
    low_leave(&lp);
    bool low = lp.low, wide = lp.wide;
    if (!g_stat.bg_noted) {
        g_stat.bg_noted = true;
        O2N_INFO("memory reclaim: background passes prescan at priority 0x%x on cores 0x%lx "
                 "(%s, %s) and pause the game %lu us at a time, %lu ms apart with %lu MiB "
                 "or more free, else %lu ms at a time, %lu ms apart; only a pass for a thread "
                 "waiting for memory runs as before",
                 RECLAIM_SCAN_PRIORITY, (unsigned long)RECLAIM_SCAN_CORES,
                 low ? "priority set" : "priority unchanged",
                 wide ? "cores set" : "cores unchanged",
                 (unsigned long)(RECLAIM_LIGHT_PAUSE_NS / 1000ull),
                 (unsigned long)(RECLAIM_LIGHT_GAP_NS / 1000000ull),
                 (unsigned long)(RECLAIM_LIGHT >> 20),
                 (unsigned long)(RECLAIM_BG_PAUSE_NS / 1000000ull),
                 (unsigned long)(RECLAIM_BG_GAP_NS / 1000000ull));
    }
}

extern uint64_t g_o2n_launcher_tid;

/* A once-only line before a step, written to the card at once on the
   launcher thread (the only one that writes the log file): a log that ends
   at it shows the step never ended. */
static void mark(bool *done, const char *what)
{
    if (*done) {
        return;
    }
    *done = true;
    u64 tid = 0;
    svcGetThreadId(&tid, CUR_THREAD_HANDLE);
    O2N_INFO("memory reclaim: %s (thread %lu; if the log ends here, that step never ended)", what,
             (unsigned long)tid);
    if (tid == g_o2n_launcher_tid) {
        o2n_logfile_pump();
    }
}

static bool g_mark_pass, g_mark_copy, g_mark_give;

/* The last pass for a failed map: when, and what it gave back. */
static u64 g_oom_pass_at;
static uint64_t g_oom_pass_got;

bool o2n_reclaim_oom_ready(void)
{
    if (!g_oom_pass_at) {
        return true;
    }
    uint64_t since = armTicksToNs(armGetSystemTick() - g_oom_pass_at);
    return since >= (g_oom_pass_got ? RECLAIM_OOM_GAP_NS : RECLAIM_OOM_EMPTY_GAP_NS);
}

/* A background pass stops when a game thread waits for memory after a
   failed map: its pauses are far apart (a light pass runs about 20 s), and
   the waiting thread gives up after O2N_COMMIT_OOM_TRIES waits (2 s), while
   the supervisor that answers oom_want with a full pass was inside this one.
   oom_want stays set for the next tick. */
static bool oom_hurry(bool background)
{
    return background && __atomic_load_n(&g_o2n_commit.oom_want, __ATOMIC_ACQUIRE) != 0;
}

/* RAM compression's candidates (o2n_commit_scan): marked mapped, outside the
   pools the last refresh saw, without holes, not compressed and not in use. */
static bool zram_pick(void *ctx, uint64_t addr)
{
    (void)ctx;
    uint64_t idx = (addr - g_o2n_commit.base) >> g_o2n_commit.shift;
    if (!skipped(addr) && !o2n_commit_has_holes(&g_o2n_commit, addr) && o2n_zram_candidate(idx)) {
        g_zc[g_nzc++] = addr;
    }
    return g_nzc < ZRAM_BATCH;
}

/* After a scan: a lap if one is due (o2n/zlap.h), so chunks kept out
   since the last one may go again. */
static void zram_lap_check(O2nZlapLevel level)
{
    u64 now = armGetSystemTick();
    if (!g_zlap) {
        g_zlap = now; /* the first lap counts from the first scan */
        return;
    }
    if (o2n_zlap_due(level, g_nzc, ZRAM_BATCH, armTicksToNs(now - g_zlap))) {
        g_zlap = now;
        o2n_zram_lap(level == O2N_ZLAP_WAITING);
    }
}

/* The pace of the supervisor's pass that runs now (o2n/rpace.h). */
static O2nRpace g_pace;
/* reclaim_urgent_below_mib (o2n/config.h), bytes; 0: off. */
static uint64_t g_urgent_below;

void o2n_reclaim_set_urgent_below(uint32_t mib)
{
    g_urgent_below = (uint64_t)mib << 20;
}

/* After the zero pages: chunks compressed until want is met. Each round
   makes its copies while the game runs (low priority in a background pass),
   then gives the chunks back in pauses. With the heap as code-memory
   aliases there is no pause: a background pass puts chunks on probation
   and gives back those left alone g_pace.probe_ns (o2n/zram.h, o2n/rpace.h); a pass for a
   thread waiting for memory, or a failed map, also compresses
   chunks straight away (o2n_zram_commit_live). */
static void zram_pass(uint64_t want, uint64_t *got, uint64_t pause_ns, uint64_t gap_ns,
                      bool background, bool waiting)
{
    const O2nZlapLevel level = waiting                          ? O2N_ZLAP_WAITING
                               : background && !g_pace.short_laps ? O2N_ZLAP_CALM
                                                                  : O2N_ZLAP_SHORT;
    /* The heap as code-memory aliases: chunks go back without a pause
       (o2n_zram_commit_live), each checked against the pools here and the
       SVCs in flight there. */
    const bool live = o2n_heap_alias_on();
    uint32_t probed = 0;
    /* A background pass with the heap as aliases makes no pause: its rounds
       and the gap between them come from the pace (o2n/rpace.h). */
    const uint32_t rounds = background && live ? g_pace.zram_rounds : ZRAM_ROUNDS;
    const uint64_t zgap = background && live ? g_pace.zram_gap_ns : gap_ns;
    for (uint32_t round = 0; round < rounds && *got < want &&
                             resource_left() > RECLAIM_RESOURCE_SPARE &&
                             o2n_zram_may_give(!background || g_pace.ignore_hold);
         round++) {
        if (background && live) {
            g_stat.zr_rounds++;
        }
        if (live) {
            /* Copies left in the reserve move to store pages of their own
               while memory allows (it stops at the first map that fails),
               so that the next squeeze finds room there. */
            o2n_zram_reserve_tidy();
            memset(g_skip, 0, g_skip_words * sizeof(uint64_t));
            /* Only the pools' memory the GPU may read (zram_pools); each
               take checks again (zram.c may_take). */
            o2n_nvn_gpu_spans(skip_range, NULL);
            /* Cold chunks first: copied while the game runs, then given
               back. A pass for a thread waiting for memory takes every
               chunk on probation, however long it has been there. */
            uint32_t n = o2n_zram_cold(g_zc, ZRAM_BATCH, background ? g_pace.probe_ns : 0);
            if (n && !background) {
                /* For a thread waiting for memory: each given back before
                   its copy's store pages are mapped (there may be no memory
                   left for them first). */
                for (uint32_t i = 0; i < n; i++) {
                    *got += o2n_zram_squeeze(g_zc[i], false);
                }
                svcSleepThread(gap_ns);
                continue;
            }
            if (n) {
                mark(&g_mark_copy, "first RAM compression copies");
                for (uint32_t i = 0; i < n; i++) {
                    g_zr[i] = 0;
                    if (oom_hurry(background) || !o2n_zram_copy_cold(g_zc[i])) {
                        continue;
                    }
                    LowPrio lp;
                    if (background) {
                        low_enter(&lp);
                    }
                    g_zr[i] = o2n_zram_pack_copied(g_zc[i]);
                    if (background) {
                        low_leave(&lp);
                    }
                }
                mark(&g_mark_give, "first compressed chunks given back");
                for (uint32_t i = 0; i < n; i++) {
                    *got += o2n_zram_evict(g_zc[i], g_zr[i]); /* without a copy: shown again */
                    g_zr[i] = 0;
                }
                if (oom_hurry(background)) {
                    return;
                }
                svcSleepThread(zgap);
                continue;
            }
            /* None cold yet: more chunks on probation, as much as is still
               wanted; the next passes give back those left alone. */
            if (background) {
                if (((uint64_t)o2n_zram_probing() << g_o2n_commit.shift) >= want - *got ||
                    probed >= g_pace.probe_step) {
                    return;
                }
                probed += ZRAM_BATCH;
                g_nzc = 0;
                o2n_commit_scan(&g_o2n_commit, &g_zcursor, zram_pick, NULL);
                zram_lap_check(level);
                for (uint32_t i = 0; i < g_nzc; i++) {
                    o2n_zram_probe(g_zc[i]);
                }
                if (!g_nzc) {
                    return;
                }
                svcSleepThread(zgap);
                continue;
            }
        }
        g_nzc = 0;
        o2n_commit_scan(&g_o2n_commit, &g_zcursor, zram_pick, NULL);
        zram_lap_check(level);
        if (!g_nzc) {
            return;
        }
        if (live && !background) {
            for (uint32_t i = 0; i < g_nzc && *got < want; i++) {
                *got += o2n_zram_squeeze(g_zc[i], true);
            }
            svcSleepThread(gap_ns);
            continue;
        }
        mark(&g_mark_copy, "first RAM compression copies");
        LowPrio lp;
        if (background) {
            low_enter(&lp);
        }
        for (uint32_t i = 0; i < g_nzc; i++) {
            g_zr[i] = oom_hurry(background) ? 0 : o2n_zram_prepare(g_zc[i]);
        }
        if (background) {
            low_leave(&lp);
        }
        uint32_t next = 0;
        int more = 0;
        mark(&g_mark_give, "first compressed chunks given back");
        if (live) {
            /* At the supervisor's own priority: a chunk is busy from its
               take to its unmap, and a game thread that touches it waits. */
            for (; next < g_nzc; next++) {
                if (oom_hurry(background) || *got >= want) {
                    break;
                }
                *got += o2n_zram_commit_live(g_zc[next], g_zr[next]);
                g_zr[next] = 0;
            }
            for (; next < g_nzc; next++) {
                o2n_zram_forget(g_zr[next]);
                g_zr[next] = 0;
            }
            if (oom_hurry(background)) {
                return;
            }
            svcSleepThread(gap_ns);
            continue;
        }
        while (next < g_nzc) {
            if (oom_hurry(background) || !batch(&next, want, got, pause_ns, 3, &more)) {
                for (; next < g_nzc; next++) {
                    o2n_zram_forget(g_zr[next]);
                    g_zr[next] = 0;
                }
                return;
            }
            svcSleepThread(gap_ns);
        }
    }
}

/* failed: a map has failed (the game's, or the runtime's own of given-back
   memory): the reused runs of the kept data may go too, last. service: the
   graphics service's pass (o2n_reclaim_now), else the supervisor's. who: the
   pass, for the log line of a slow urgent one. */
/* An urgent pass that took this long gets a line with its parts (log
   only). */
#define PASS_SLOW_MS 20u
#define PASS_SLOW_LINES 128u

static uint64_t ms_between(u64 a, u64 b)
{
    return armTicksToNs(b - a) / 1000000ull;
}

static uint64_t pass(uint64_t want, bool background, bool light, bool failed, bool service,
                     const char *who)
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
    const u64 p0 = armGetSystemTick();
    if (want > RECLAIM_MAX_PASS) {
        want = RECLAIM_MAX_PASS;
    }
    mark(&g_mark_pass, "first pass starts");
    g_o2n_reclaim_step = "scanning";
    uint64_t got = 0;
    if (background) {
        prescan_low(want + want / 4);
    } else {
        prescan(want + want / 4);
    }
    const u64 p_scan = armGetSystemTick();
    light = light && background;
    uint64_t pause_ns = light        ? RECLAIM_LIGHT_PAUSE_NS
                        : background ? RECLAIM_BG_PAUSE_NS
                                     : RECLAIM_PAUSE_NS;
    uint64_t gap_ns = light ? RECLAIM_LIGHT_GAP_NS : background ? RECLAIM_BG_GAP_NS : RECLAIM_GAP_NS;
    if (light) {
        g_stat.light_passes++;
    }
    if (!background) {
        __atomic_add_fetch(&g_stat.urgent_passes, 1, __ATOMIC_RELAXED);
        o2n_nvn_kept_flush_ask(); /* gpu_block_reuse: the kept blocks' memory is wanted */
        if (failed) {
            __atomic_add_fetch(&g_stat.waited_passes, 1, __ATOMIC_RELAXED);
        }
    }
    uint32_t next = 0;
    bool stopped = false;
    int more = 0;
    while (next < g_nruns && got < want && resource_left() > RECLAIM_RESOURCE_SPARE) {
        if (oom_hurry(background)) {
            g_stat.yielded++;
            stopped = true;
            break;
        }
        uint64_t got0 = got;
        bool ok = batch(&next, want, &got, pause_ns, 0, &more);
        if (got != got0) {
            o2n_commit_oom_freed(&g_o2n_commit); /* a thread waiting for memory maps again */
        }
        if (!ok) {
            stopped = true;
            break;
        }
        svcSleepThread(gap_ns); /* let the game run between pauses */
    }
    const u64 p_zero = armGetSystemTick();
    const uint64_t got_zero = got;
    /* Then packing: unused chunks kept compressed (o2n/pack.h). Never with
       RAM compression (o2n_memory_packer: one of the two at most). */
    if (!stopped && got < want && o2n_pack_on()) {
        g_o2n_reclaim_step = "packing";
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
    const u64 p_pack = armGetSystemTick();
    const uint64_t got_pack = got;
    /* Then the data finalized pools left (o2n/giveback.h O2nGbKeep): only
       when memory must be found (a thread waiting, a failed map, the
       runtime's own map, or a background pass under O2N_RPACE_LOW). A game
       may make a pool over that data again and use it, so it goes last:
       first the runs it never made a pool over again, then, only for a map
       that failed, the others. No pause when nothing is noted. */
    for (int kind = 1; kind <= (failed ? 2 : 1); kind++) {
        if ((background && !g_pace.ignore_hold) || !g_own_on || stopped ||
            !__atomic_load_n(&g_o2n_gb_keep.n, __ATOMIC_RELAXED)) {
            break;
        }
        uint32_t knext = 0, locked = 0;
        more = 1;
        while (more && got < want && resource_left() > RECLAIM_RESOURCE_SPARE) {
            uint64_t got0 = got;
            bool ok = batch(&knext, want, &got, pause_ns, kind, &more);
            if (got != got0) {
                o2n_commit_oom_freed(&g_o2n_commit);
            }
            if (!ok) {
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
    const u64 p_keep = armGetSystemTick();
    const uint64_t got_keep = got;
    if (!stopped && got < want && o2n_zram_on()) {
        g_o2n_reclaim_step = "compressing";
        uint64_t r0 = g_stat.zr_rounds;
        u64 z0 = armGetSystemTick();
        zram_pass(want, &got, pause_ns, gap_ns, background, failed);
        uint64_t zr = g_stat.zr_rounds - r0, zns = armTicksToNs(armGetSystemTick() - z0);
        uint64_t slept = zr * g_pace.zram_gap_ns;
        g_stat.zr_work_ns += zns > slept ? zns - slept : 0;
        if (oom_hurry(background)) {
            g_stat.yielded++;
        }
    }
    if (got) {
        o2n_commit_oom_freed(&g_o2n_commit); /* RAM compression's part (its squeezes signal too) */
    }
    g_stat.passes++;
    g_stat.bytes += got;
    g_stat.last_bytes = got;
    g_o2n_reclaim_step = "none";
    const u64 p_end = armGetSystemTick();
    const uint64_t chunks = g_scan.chunks, queries = g_scan.queries;
    const uint32_t nruns = g_nruns;
    __atomic_store_n(&g_busy, 0, __ATOMIC_RELEASE);
    static uint32_t slow_told;
    if (!background && ms_between(p0, p_end) >= PASS_SLOW_MS && slow_told < PASS_SLOW_LINES) {
        slow_told++;
        O2N_INFO_LONG("memory reclaim: an urgent pass %s took %lu ms: scan %lu ms (%lu chunks, %lu "
                      "memory queries, %u runs of zero pages), zero pages %lu ms (%lu MiB), "
                      "LZ4 packing %lu ms (%lu MiB), finalized pools' data %lu ms (%lu MiB), RAM "
                      "compression %lu ms (%lu MiB)%s",
                      who, (unsigned long)ms_between(p0, p_end),
                      (unsigned long)ms_between(p0, p_scan), (unsigned long)chunks,
                      (unsigned long)queries, nruns, (unsigned long)ms_between(p_scan, p_zero),
                      (unsigned long)(got_zero >> 20), (unsigned long)ms_between(p_zero, p_pack),
                      (unsigned long)((got_pack - got_zero) >> 20),
                      (unsigned long)ms_between(p_pack, p_keep),
                      (unsigned long)((got_keep - got_pack) >> 20),
                      (unsigned long)ms_between(p_keep, p_end),
                      (unsigned long)((got - got_keep) >> 20),
                      stopped ? "; stopped early" : "");
    }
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

/* memory_pack_burst = auto (o2n/packpolicy.h has the rules and why): what
   packing cost in each POLICY_WINDOW_NS, and a line for it. The counts are
   taken in every mode, so runs with on, urgent or off show the same line;
   only auto acts on them. */
#define POLICY_WINDOW_NS (10000ull * 1000000ull)
static O2nPackPolicy g_policy;
static u64 g_oom_at; /* the last failed map, 0 none yet */
static uint32_t g_steady_cold = O2N_PACK_COLD_SECONDS;
static struct {
    u64 at;
    uint64_t packs, young, card_reads, card_ticks; /* totals at the window's start */
    uint64_t restores, card_backs, card_young, young_s, runs, hits, warm;
} g_pol_from;
/* This window's burst ticks: for a failed map, a fast fall, low free memory
   alone (all of on), gentle ones, those held back for a thrash, and those
   left out under urgent; the gentle ones' bytes. */
static struct {
    uint64_t oom, fall, low, gentle, held, skipped, gentle_bytes;
} g_pol_win;
static uint64_t g_pol_windows;

static bool oom_recent(u64 now)
{
    return g_oom_at && armTicksToNs(now - g_oom_at) < O2N_PACK_OOM_RECENT_S * 1000000000ull;
}

static const char *burst_mode_name(uint32_t m)
{
    return m == O2N_PACK_BURST_AUTO     ? "auto"
           : m == O2N_PACK_BURST_URGENT ? "urgent"
           : m == O2N_PACK_BURST_ON     ? "on"
                                        : "off";
}

/* A count since the window began; 0 if the counts were reset meanwhile (the
   boot's pack self-test ends that way). */
static uint64_t since(uint64_t now, uint64_t from)
{
    return now >= from ? now - from : 0;
}

static void churn_from(const O2nPackFrameTotals *t)
{
    g_pol_from.restores = t->restores;
    g_pol_from.card_backs = t->card_backs;
    g_pol_from.card_young = t->card_young_backs;
    g_pol_from.young_s = t->young_packed_s;
    g_pol_from.runs = t->card_runs;
    g_pol_from.hits = t->card_hits;
    g_pol_from.warm = t->warm_packs;
}

/* The burst's hot guard (o2n/packpolicy.h) and the restores of each policy
   window by how long their chunks had been packed (from the totals at the
   window's start). */
static O2nHotGuard g_guard;
static O2nPackGapTotals g_gap_from;
static O2nHotGuard g_guard_from;

static void gap_buckets(char *out, size_t size, const uint64_t *now, const uint64_t *from)
{
    size_t at = 0;
    out[0] = 0;
    for (uint32_t i = 0; i < O2N_PACK_GAP_BUCKETS && at < size; i++) {
        int k = snprintf(out + at, size - at, i ? "/%lu" : "%lu",
                         (unsigned long)since(now[i], from[i]));
        if (k < 0) {
            break;
        }
        at += (size_t)k;
    }
}

static void gap_log(void)
{
    O2nPackGapTotals t;
    o2n_pack_gap_totals(&t);
    char all[96], card[96], own[96], first[96];
    gap_buckets(all, sizeof(all), t.gap, g_gap_from.gap);
    gap_buckets(card, sizeof(card), t.card, g_gap_from.card);
    gap_buckets(own, sizeof(own), t.own, g_gap_from.own);
    gap_buckets(first, sizeof(first), t.first, g_gap_from.first);
    O2N_INFO_LONG("memory pack gaps: chunks back after 0/1/2-3/4-7/8-15/16-29/30-59/60+ s packed: "
                  "%s; of them from the card %s, of the game's own memory %s, first returns %s; "
                  "%lu hot (back within %u s); hot guard: bursts left hot chunks %lu times, %lu "
                  "guarded stages, off %lu times (%lu stages while off)",
                  all, card, own, first,
                  (unsigned long)since(t.hot_backs, g_gap_from.hot_backs), O2N_PACK_HOT_GAP_S,
                  (unsigned long)since(t.guard_held, g_gap_from.guard_held),
                  (unsigned long)since(g_guard.stages, g_guard_from.stages),
                  (unsigned long)since(g_guard.offs, g_guard_from.offs),
                  (unsigned long)since(g_guard.open_stages, g_guard_from.open_stages));
    g_gap_from = t;
    g_guard_from = g_guard;
}

/* The re-pack and restore churn of one policy window (EVT219's fights in
   Hyrule Field: 60 to 95% of what was packed came back within 30 s, from the
   card), and the working set out of memory it says (o2n_pack_cycling_bytes):
   about how much more memory would have kept it. */
static void churn_log(const O2nPackFrameTotals *t, uint64_t packs, uint64_t young,
                      uint64_t window_ns)
{
    const uint64_t back = since(t->restores, g_pol_from.restores);
    if (!packs && !back) {
        return;
    }
    const uint64_t ms = window_ns / 1000000ull ? window_ns / 1000000ull : 1;
    const uint64_t young_s = since(t->young_packed_s, g_pol_from.young_s);
    const uint64_t cycling = o2n_pack_cycling_bytes(young, young_s, window_ns);
    O2N_INFO_LONG("memory pack churn: %lu chunks packed (%lu KiB/s) and %lu back (%lu KiB/s) in "
             "%lu ms; %lu back within %u s of their packing, packed %lu.%lu s on average: some "
             "%lu MiB of the working set out of memory at any time; %lu back from the card "
             "(%lu of them young), %lu runs of pages read whole, %lu chunks from those with no "
             "read; %lu packed warm; %lu MiB free",
             (unsigned long)packs, (unsigned long)(packs * 64000ull / ms), (unsigned long)back,
             (unsigned long)(back * 64000ull / ms), (unsigned long)ms, (unsigned long)young,
             O2N_PACK_YOUNG_S, (unsigned long)(young ? (2 * young_s + young) / (2 * young) : 0),
             (unsigned long)(young ? (2 * young_s + young) * 5 / young % 10 : 0),
             (unsigned long)(cycling >> 20),
             (unsigned long)since(t->card_backs, g_pol_from.card_backs),
             (unsigned long)since(t->card_young_backs, g_pol_from.card_young),
             (unsigned long)since(t->card_runs, g_pol_from.runs),
             (unsigned long)since(t->card_hits, g_pol_from.hits),
             (unsigned long)since(t->warm_packs, g_pol_from.warm),
             (unsigned long)(free_bytes() >> 20));
    gap_log();
}

static void policy_tick(u64 now, bool oom)
{
    if (oom) {
        g_oom_at = now;
    }
    if (!g_pol_from.at) {
        O2nPackFrameTotals t;
        o2n_pack_frame_totals(&t);
        g_pol_from.at = now;
        g_pol_from.packs = t.packs;
        g_pol_from.young = t.young_backs;
        g_pol_from.card_reads = t.card_reads;
        g_pol_from.card_ticks = t.card_read_ticks;
        churn_from(&t);
        return;
    }
    const uint64_t window_ns = armTicksToNs(now - g_pol_from.at);
    if (window_ns < POLICY_WINDOW_NS) {
        return;
    }
    O2nPackFrameTotals t;
    o2n_pack_frame_totals(&t);
    const O2nChurnSample smp = {
        .packs = since(t.packs, g_pol_from.packs),
        .young = since(t.young_backs, g_pol_from.young),
        .card_ns = armTicksToNs(since(t.card_read_ticks, g_pol_from.card_ticks)),
        .window_ns = window_ns,
    };
    const uint64_t reads = since(t.card_reads, g_pol_from.card_reads);
    churn_log(&t, smp.packs, smp.young, window_ns);
    churn_from(&t);
    g_pol_from.at = now;
    g_pol_from.packs = t.packs;
    g_pol_from.young = t.young_backs;
    g_pol_from.card_reads = t.card_reads;
    g_pol_from.card_ticks = t.card_read_ticks;
    const bool was = g_policy.thrash;
    o2n_pack_policy_window(&g_policy, &smp);
    g_pol_windows++;
    const uint32_t cold = o2n_pack_calm_cold(g_burst_pack, &g_policy, O2N_PACK_COLD_SECONDS);
    if (cold != g_steady_cold) {
        g_steady_cold = cold;
        o2n_pack_set_steady_cold(cold);
    }
    const uint64_t ticks = g_pol_win.oom + g_pol_win.fall + g_pol_win.low + g_pol_win.gentle +
                           g_pol_win.held + g_pol_win.skipped;
    if (smp.packs || smp.young || reads || ticks || was != g_policy.thrash) {
        O2N_INFO_LONG("memory packing policy: %s, %s%s; churn %u%% (%lu chunks came back within %u s "
                 "of their packing, %lu packed, in this %lu ms; weighted %lu of %lu), card reads "
                 "%lu in %lu ms (%u%%); burst ticks %lu for failed maps, %lu for fast falls, %lu full and %lu gentle "
                 "(%lu MiB) for less than %lu MiB free, %lu held back, %lu left out; cold after "
                 "%u s outside bursts; %u thrashes so far%s",
                 burst_mode_name(g_burst_pack), g_policy.thrash ? "thrash" : "calm",
                 was == g_policy.thrash ? "" : (g_policy.thrash ? " (began)" : " (over)"),
                 g_policy.churn_pct, (unsigned long)smp.young, O2N_PACK_YOUNG_S,
                 (unsigned long)smp.packs, (unsigned long)(window_ns / 1000000ull),
                 (unsigned long)g_policy.young, (unsigned long)g_policy.packs,
                 (unsigned long)reads, (unsigned long)(smp.card_ns / 1000000ull),
                 g_policy.card_pct, (unsigned long)g_pol_win.oom, (unsigned long)g_pol_win.fall,
                 (unsigned long)g_pol_win.low, (unsigned long)g_pol_win.gentle,
                 (unsigned long)(g_pol_win.gentle_bytes >> 20), (unsigned long)(PACK_HURRY >> 20),
                 (unsigned long)g_pol_win.held, (unsigned long)g_pol_win.skipped, g_steady_cold,
                 g_policy.thrashes, oom_recent(now) ? "; a map failed in the last minute" : "");
    }
    g_pol_win = (__typeof__(g_pol_win)){0};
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
    const bool fast = o2n_pack_card_fast(g_burst_pack, g_burst, left < PACK_HURRY, oom_recent(t0));
    uint64_t to;
    const O2nCardDo what = o2n_card_when(left, g_card_below, oom, fast, &to);
    o2n_pack_card_hurry(oom || fast);
    o2n_pack_card_rest(what == O2N_CARD_REST);
    /* A thread that waits for memory waits for these writes: no room for reads
       between their pieces then (o2n/cardq.h). */
    o2n_packcard_urgent(oom || __atomic_load_n(&g_o2n_commit.oom_want, __ATOMIC_ACQUIRE) != 0);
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

/* Burst ticks that ran, by what started them: a map that found no memory, the
   free memory falling fast (burst_tick), or only less than PACK_HURRY free;
   and those the last would have started under memory_pack_burst = urgent. */
static uint64_t g_burst_why_oom, g_burst_why_fall, g_burst_why_low, g_burst_low_skipped;

/* memory_pack_burst = urgent: no burst for being under PACK_HURRY alone. EVT210
   with gpu_map_quick sat at 101 MiB free at the median, so bursts (at the
   hurry priority, above every game thread, with chunks cold after 1 to 2 s)
   ran in plain play: 204 stages, 46 s, and 24305 of 42888 chunks packed came
   back by touch, 9138 of them read back from the card (56.8 s). The steady
   and the graphics service's passes still pack there with the usual ages; a
   map that fails or a fast fall (a warp, EVT167) still starts a burst.
   memory_pack_burst = auto decides that case by what packing cost lately
   (o2n_pack_burst_plan, o2n/packpolicy.h): a full burst as on, a gentle one
   (the steady ages and back-offs, up to O2N_PACK_BAND_TO free, at a low
   priority above O2N_PACK_BAND_HURRY_BELOW), or none while it thrashes. */
static uint64_t g_burst_gentle, g_burst_gentle_bytes, g_burst_low_held;

static uint64_t pack_burst(bool oom, uint64_t left)
{
    const bool low = left < PACK_HURRY;
    if (!g_burst_pack || left >= PACK_BURST_BELOW || !(oom || g_burst || low) || !g_ready ||
        !g_o2n_commit.enabled || !o2n_pack_on()) {
        return 0;
    }
    const u64 now = armGetSystemTick();
    const O2nBurstPlan plan =
        o2n_pack_burst_plan(g_burst_pack, &g_policy, oom, g_burst, low, oom_recent(now));
    if (plan == O2N_BURST_URGENT_ONLY) {
        g_burst_low_skipped++;
        g_pol_win.skipped++;
        return 0;
    }
    if (plan == O2N_BURST_HELD) {
        g_burst_low_held++;
        g_pol_win.held++;
        return 0;
    }
    if (plan == O2N_BURST_NO) {
        return 0;
    }
    if (g_burst_rest && (int64_t)(now - g_burst_rest) < 0) {
        return 0;
    }
    if (__atomic_exchange_n(&g_busy, 1, __ATOMIC_ACQUIRE)) {
        return 0;
    }
    __atomic_store_n(&g_pack_ask, 0, __ATOMIC_RELEASE); /* this is the packing it asked for */
    g_pack_early_last = now;
    const bool gentle = plan == O2N_BURST_BAND;
    if (oom) {
        g_burst_why_oom++;
        g_pol_win.oom++;
    } else if (g_burst) {
        g_burst_why_fall++;
        g_pol_win.fall++;
    } else if (gentle) {
        g_burst_gentle++;
        g_pol_win.gentle++;
    } else {
        g_burst_why_low++;
        g_pol_win.low++;
    }
    /* A gentle burst keeps the steady ages: o2n_pack_set_burst is left alone. */
    if (!gentle) {
        o2n_pack_set_burst(true);
        g_pack_bursting = true;
    }
    uint64_t got = 0;
    const uint64_t to = gentle ? O2N_PACK_BAND_TO : PACK_BURST_TO;
    const uint64_t want = left < to ? to - left : 0;
    const bool low_prio = gentle && !o2n_pack_band_hurry(left);
    bool stopped = false;
    /* A gentle stage ends once a map has failed: the next tick bursts for it. */
    g_pack_yields = gentle;
    for (uint32_t k = 0; k < PACK_BURST_STAGES && got < want && !stopped &&
                         !(gentle && __atomic_load_n(&g_o2n_commit.oom_want, __ATOMIC_ACQUIRE));
         k++) {
        g_pack_seen_only = g_burst_phase < PACK_BURST_ROUND / 2;
        /* The hot guard: off for a while once a guarded stage found too
           little with memory pressed, so bursts take hot chunks as before. */
        const bool guarded =
            !gentle && o2n_pack_guard_on(&g_guard, armTicksToNs(armGetSystemTick()));
        o2n_pack_set_hot_guard(guarded);
        const uint64_t n = pack_stage(want - got, RECLAIM_GAP_NS, low_prio, &stopped);
        if (!gentle) {
            /* Pressed: a map failed, a thread waits for memory, or the free
               memory falls fast (a scene loads). */
            o2n_pack_guard_stage(&g_guard, guarded, n,
                                 oom || g_burst ||
                                     __atomic_load_n(&g_o2n_commit.oom_want, __ATOMIC_ACQUIRE),
                                 free_bytes(), armTicksToNs(armGetSystemTick()));
        }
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
    g_pack_yields = false;
    o2n_pack_set_hot_guard(true);
    if (!gentle) {
        g_pack_bursting = false;
        o2n_pack_set_burst(false);
    } else {
        g_burst_gentle_bytes += got;
        g_pol_win.gentle_bytes += got;
    }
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
    policy_tick(t, oom);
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
        if (g_ready && g_o2n_commit.enabled && o2n_heap_alias_on()) {
            o2n_zram_reserve_tidy(); /* no pass runs: room for the reserve's copies */
        }
        if (oom) {
            __atomic_add_fetch(&g_o2n_commit.oom_empty, 1, __ATOMIC_RELEASE);
        }
        return;
    }
    u64 now = armGetSystemTick();
    /* The spacing comes from the pace (o2n/rpace.h): under 256 MiB, 2 s
       between passes lets a save's buffers take the rest before the next
       pass, so passes come every 250 ms there while they give back 32 MiB
       or more or chunks wait out their probation. An urgent prescan four
       times a second that finds nothing would stutter. */
    g_pace = o2n_rpace(left, o2n_zram_probing(), g_last_got);
    uint64_t every = g_pace.every_ns;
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
    /* reclaim_urgent_below_mib: below it a pass runs in the old, urgent form.
       With the LZ4 packing (ours) the fork's own bound holds as well: below
       RECLAIM_PACK_URGENT every pass was urgent, and no pass was light. */
    const bool lz4 = o2n_pack_on();
    const uint64_t urgent_below =
        lz4 && g_urgent_below < RECLAIM_PACK_URGENT ? RECLAIM_PACK_URGENT : g_urgent_below;
    bool old_form = left < urgent_below;
    uint64_t got = pass(want, !oom && !old_form, !lz4 && g_pace.light && !oom && !old_form, oom,
                        false, oom ? "of the supervisor for a failed map" : "of the supervisor");
    g_oom.passes += oom ? got : 0;
    bool cut = g_stat.last_rc != 0;
    if (!cut) {
        g_stat.last_rc = rc0;
    }
    g_last_got = got;
    if (oom) {
        g_oom_pass_at = now;
        g_oom_pass_got = got;
    }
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

uint64_t o2n_reclaim_urgent_passes(void)
{
    return __atomic_load_n(&g_stat.urgent_passes, __ATOMIC_RELAXED);
}

uint64_t o2n_reclaim_waited_passes(void)
{
    return __atomic_load_n(&g_stat.waited_passes, __ATOMIC_RELAXED);
}

uint64_t o2n_reclaim_bytes(void)
{
    return __atomic_load_n(&g_stat.bytes, __ATOMIC_RELAXED);
}

uint64_t o2n_reclaim_pause_ns(void)
{
    return __atomic_load_n(&g_stat.pause_ns_total, __ATOMIC_RELAXED);
}

uint64_t o2n_reclaim_pauses(void)
{
    return __atomic_load_n(&g_stat.pauses, __ATOMIC_RELAXED);
}

bool o2n_reclaim_ran_short(void)
{
    return __atomic_load_n(&g_low_run, __ATOMIC_RELAXED) < RECLAIM_BELOW;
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
    uint64_t got =
        pass(want, false, false, failed, true, "on the graphics service thread for a GPU map");
    if (g_service_ran) {
        quiet_after(&g_now_quiet_until, &g_now_quiets, got, want, "a graphics service pass");
    }
    return got + res;
}

/* The largest block one allocation gets, to 64 KiB, below hi. */
static uint64_t largest_block(uint64_t hi)
{
    uint64_t lo = 0;
    while (hi - lo > (64u << 10)) {
        uint64_t mid = ((lo + hi) / 2) & ~(uint64_t)0xFFFF;
        if (mid <= lo) {
            break;
        }
        void *p = malloc(mid);
        if (p) {
            free(p);
            lo = mid;
        } else {
            hi = mid;
        }
    }
    return lo;
}

void o2n_heap_text(char *buf, size_t cap, bool largest)
{
    struct mallinfo mi = mallinfo();
    uint64_t arena = (uint64_t)mi.arena, inside = (uint64_t)mi.fordblks;
    const uint64_t heap = o2n_launcher_heap();
    int n = snprintf(buf, cap, "%lu of %lu KiB taken, %lu in use, %lu free in it",
                     (unsigned long)(arena >> 10), (unsigned long)(heap >> 10),
                     (unsigned long)((uint64_t)mi.uordblks >> 10),
                     (unsigned long)(inside >> 10));
    if (largest && n > 0 && (size_t)n < cap) {
        uint64_t left = arena < heap ? heap - arena : 0;
        snprintf(buf + n, cap - (size_t)n, ", largest block %lu KiB",
                 (unsigned long)(largest_block(left + inside + (64u << 10)) >> 10));
    }
}

bool o2n_heap_room(uint64_t a, uint64_t b, uint64_t margin)
{
    void *pa = a ? memalign(0x1000, a) : NULL;
    void *pb = b && (pa || !a) ? memalign(0x1000, b) : NULL;
    void *pm = margin && (pa || !a) && (pb || !b) ? malloc(margin) : NULL;
    bool ok = (pa || !a) && (pb || !b) && (pm || !margin);
    free(pm);
    free(pb);
    free(pa);
    return ok;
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
                 (unsigned long)(g_heap_most >> 10), (unsigned long)(o2n_launcher_heap() >> 20));
    }
    if (!g_ready || !g_stat.passes) {
        return;
    }
    O2N_INFO_LONG("memory reclaim: %lu MiB given back in %lu passes (%lu light; %lu pauses, "
                  "longest %lu us, %lu given up for a thread in a preemption-free section; %lu "
                  "for a failed map, %lu stopped for one); %lu MiB free, system resource %lu "
                  "KiB left%s",
                  (unsigned long)(g_stat.bytes >> 20), (unsigned long)g_stat.passes,
                  (unsigned long)g_stat.light_passes, (unsigned long)g_stat.pauses,
                  (unsigned long)(g_stat.pause_ns_max / 1000), (unsigned long)g_stat.sections,
                  (unsigned long)g_stat.oom_passes, (unsigned long)g_stat.yielded,
                  (unsigned long)(free_bytes() >> 20), (unsigned long)(resource_left() >> 10),
                  final ? "; final" : "");
    if (g_stat.pack_stopped || g_stat.pack_unstarted) {
        O2N_INFO("memory packing: %lu pauses could not pause the game (last 0x%x); %lu times a "
                 "thread not started yet was left as it was",
                 (unsigned long)g_stat.pack_stopped, g_stat.pack_stop_rc,
                 (unsigned long)g_stat.pack_unstarted);
    }
    if (g_stat.zr_rounds) {
        O2N_INFO("memory reclaim: background RAM compression rounds %lu, %lu us of work a round "
                 "on average; urgent passes %lu (%lu for a thread waiting or a failed map)",
                 (unsigned long)g_stat.zr_rounds,
                 (unsigned long)(g_stat.zr_work_ns / g_stat.zr_rounds / 1000ull),
                 (unsigned long)g_stat.urgent_passes, (unsigned long)g_stat.waited_passes);
    }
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
        O2nPackGapTotals gt;
        o2n_pack_gap_totals(&gt);
        O2N_INFO("memory packing: hot guard: %lu guarded burst stages, %lu while off (off %lu "
                 "times); bursts left hot chunks %lu times; %lu chunks came back hot (within %u s)",
                 (unsigned long)g_guard.stages, (unsigned long)g_guard.open_stages,
                 (unsigned long)g_guard.offs, (unsigned long)gt.guard_held,
                 (unsigned long)gt.hot_backs, O2N_PACK_HOT_GAP_S);
    }
    if (g_burst_why_oom + g_burst_why_fall + g_burst_why_low + g_burst_low_skipped +
        g_burst_gentle + g_burst_low_held) {
        O2N_INFO("memory packing: burst ticks by cause: %lu for a map that found no memory, %lu "
                 "while the free memory fell fast, %lu with only less than %lu MiB free; %lu of "
                 "those left out (memory_pack_burst %s), %lu gentle (%lu MiB), %lu held back for "
                 "a thrash (%u thrashes in %lu windows)",
                 (unsigned long)g_burst_why_oom, (unsigned long)g_burst_why_fall,
                 (unsigned long)g_burst_why_low, (unsigned long)(PACK_HURRY >> 20),
                 (unsigned long)g_burst_low_skipped, burst_mode_name(g_burst_pack),
                 (unsigned long)g_burst_gentle, (unsigned long)(g_burst_gentle_bytes >> 20),
                 (unsigned long)g_burst_low_held, g_policy.thrashes,
                 (unsigned long)g_pol_windows);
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
    o2n_commit_release(c, o2n_heap_unmap);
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
    o2n_commit_release(c, o2n_heap_unmap); /* the plain unmap unless the heap is aliased */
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
