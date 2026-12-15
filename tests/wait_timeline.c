/* nvn_dk.c's wait timeline and flight recorder (EVT168: a long frame's time
   apart, a long submit by its parts), over a made-up GPU whose timestamps the
   test sets. The structs are the fields that code reads. */
#include <stdarg.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "o2n/nvn_abi.h"
#include "o2n/nvn_cmd.h"

typedef uint64_t DkGpuAddr;
typedef struct Blk {
    uint64_t gpu;
    void *cpu;
} *DkMemBlock;
typedef void *DkCmdBuf;
typedef struct {
    uint32_t size, flags;
} DkMemBlockMaker;
enum { DkMemBlockFlags_CpuUncached = 1, DkMemBlockFlags_GpuUncached = 2, DkCounter_Timestamp = 1 };
enum { DkStage_Fragment, DkStage_Compute };
#define NVN_MAX_QUEUES 8
#define NVN_MAX_SYNCS 4096
#define NVN_STAGES 8
typedef struct {
    uint32_t dk_stage;
    uint64_t key;
    void *mesh, *task;
} NvnShader;
typedef struct {
    uint32_t n, state;
    NvnShader *sh[NVN_STAGES];
} NvnProgHost;
typedef struct {
    uint32_t width, height;
} NvnTexHost;
typedef struct {
    DkCmdBuf cb;
    uint64_t records;
} NvnQueueHost;
typedef struct {
    uint64_t value, ts;
} TtMark;
static struct {
    NvnQueueHost queues[NVN_MAX_QUEUES];
    void *dev;
} g_nvn;

#include "ops.inc"

static NvnShader cs1 = {DkStage_Compute, 0x7c511cc200000001ull, NULL, NULL};
static NvnShader cs2 = {DkStage_Compute, 0xbc9d26e200000002ull, NULL, NULL};
static NvnShader tsk = {DkStage_Compute, 0x47f9b38400000003ull, NULL, &tsk};
static NvnShader ps = {DkStage_Fragment, 0x1111111100000004ull, NULL, NULL};
static NvnProgHost progs[5] = {{0}, {1, 1, {&cs1}}, {1, 1, {&cs2}}, {2, 1, {&tsk, &ps}}, {1, 1, {&ps}}};
static NvnTexHost texs[4] = {{0}, {960, 540}, {256, 256}, {128, 128}};
static NvnProgHost *nvn_prog_host(uint32_t i)
{
    return i && i < 5 ? &progs[i] : NULL;
}
static NvnTexHost *nvn_tex_host(uint32_t i)
{
    return i && i < 4 ? &texs[i] : NULL;
}
static uint8_t g_sync_from[NVN_MAX_SYNCS];
static uint64_t g_presents_seen;

static char *out;
static size_t out_n;
static uint32_t longest;
static void say(const char *f, ...)
{
    va_list v;
    __builtin_va_start(v, f);
    char l[1200];
    int n = vsnprintf(l, sizeof(l), f, v);
    __builtin_va_end(v);
    longest = (uint32_t)n > longest ? (uint32_t)n : longest;
    out = realloc(out, out_n + (size_t)n + 2);
    memcpy(out + out_n, l, (size_t)n);
    out_n += (size_t)n;
    out[out_n++] = '\n';
    out[out_n] = 0;
}
#define O2N_INFO say
#define O2N_INFO_LONG say
#define O2N_ERR say

static uint32_t counts[3] = {4, 5, 6}; /* an indirect dispatch's arguments */
static const uint8_t *o2n_nvn_gpu_to_cpu_any(uint64_t gpu, uint64_t size)
{
    return gpu == 0x500000000ull && size <= sizeof(counts) ? (const uint8_t *)counts : NULL;
}
static uint32_t asked; /* each is an SVC on the console */
static bool counts_gone;
static bool o2n_gate_readable(uint64_t at, uint64_t size)
{
    (void)size;
    asked++;
    return at >= 0x1000 && !(counts_gone && at == (uint64_t)(uintptr_t)counts);
}
static uint64_t gpu_us(uint64_t ticks)
{
    return ticks * 5u / 3072u;
}
static void dkMemBlockMakerDefaults(DkMemBlockMaker *m, void *dev, uint32_t size)
{
    (void)dev;
    m->size = size;
}
static struct Blk block;
static DkMemBlock memblock_create(const DkMemBlockMaker *m)
{
    block.gpu = 0x700000000ull;
    block.cpu = malloc(m->size);
    return &block;
}
static void *dkMemBlockGetCpuAddr(DkMemBlock b)
{
    return b->cpu;
}
static uint64_t dkMemBlockGetGpuAddr(DkMemBlock b)
{
    return b->gpu;
}
static uint64_t gpu_now = 1000; /* ticks */
static bool gpu_stopped;
static void dkCmdBufReportCounter(DkCmdBuf cb, int counter, uint64_t addr)
{
    (void)cb;
    (void)counter;
    if (!gpu_stopped) {
        TtMark *m = (TtMark *)((uint8_t *)block.cpu + (addr - block.gpu));
        m->ts = gpu_now;
    }
}
static void ms(double v)
{
    gpu_now += (uint64_t)(v * 614400.0);
}

/* The game's address of a replayed record minus its address in the replay's
   window: 0, the records here are replayed where the game wrote them. */
static intptr_t g_rec_delta;

#include "recorder.inc"
#include "timeline.inc"

static uint32_t failed;
#define CHECK(c)                                                                                   \
    do {                                                                                           \
        if (!(c)) {                                                                                \
            failed++;                                                                              \
            printf("line %d: %s\n", __LINE__, #c);                                                 \
        }                                                                                          \
    } while (0)

/* A record of queue q in its command memory (a ring, as the game's). */
static uint64_t cmd[8192];
static uint32_t cmd_at;
static void rec(NvnQueueHost *q, uint32_t op, const void *pl, uint32_t size)
{
    size = (size + 7u) & ~7u;
    if (cmd_at + 1 + size / 8 > 8192) {
        cmd_at = 0;
    }
    uint32_t *h = (uint32_t *)&cmd[cmd_at];
    h[0] = op;
    h[1] = size + 8;
    memset(h + 2, 0, size);
    memcpy(h + 2, pl, size);
    cmd_at += 1 + size / 8;
    q->records++;
    fr_put(q, op, h + 2, size);
}
static void targets(NvnQueueHost *q, uint32_t color, uint32_t depth)
{
    RecRenderTargets r;
    memset(&r, 0, sizeof(r));
    r.ncolor = color != 0;
    r.color[0].tex = color;
    r.depth.tex = depth;
    rec(q, OP_RENDER_TARGETS, &r, sizeof(r));
}
static void prog(NvnQueueHost *q, uint32_t p)
{
    RecProgram r = {p, 0x20};
    rec(q, OP_PROGRAM, &r, sizeof(r));
}
static void dispatch(NvnQueueHost *q, uint32_t x, uint32_t y, uint32_t z)
{
    uint32_t w[6] = {3, 0, x, y, z, 0};
    rec(q, OP_DISPATCH, w, sizeof(w));
}
static void dispatch_ind(NvnQueueHost *q)
{
    RecBuffer r = {0};
    r.addr = 0x500000000ull;
    rec(q, OP_DISPATCH_INDIRECT, &r, sizeof(r));
}
static void draw(NvnQueueHost *q, uint32_t n)
{
    RecDraw r = {0};
    RecMeshDraw m = {0};
    for (uint32_t i = 0; i < n; i++) {
        rec(q, OP_DRAW, &r, sizeof(r));
    }
    rec(q, OP_MESH_DRAW, &m, sizeof(m));
}
static void hold(NvnQueueHost *q, uint64_t ev, uint32_t value, double t, uint8_t src)
{
    RecEvent r = {ev, 1, 1, 0, value};
    rec(q, OP_EVENT, &r, sizeof(r));
    uint32_t s = wt_begin(q, q->cb, WT_EVENT, ev, value, src);
    ms(t);
    wt_end(q, q->cb, s);
}

/* One frame of queue 1 (and 2): held by the CPU, then 8 lists of work. */
static void frame(double held, double work)
{
    NvnQueueHost *q = &g_nvn.queues[0], *q2 = &g_nvn.queues[1];
    wt_submit_start(q);
    hold(q, 0x58a880004ull, 7, held, WT_SRC_CPU);
    for (uint32_t l = 0; l < 8; l++) {
        wt_list(q, 0xABC000 + l * 0x10);
        targets(q, 1, 2);
        prog(q, 4);
        draw(q, 5 + l);
        targets(q, 0, 3);
        draw(q, 1);
        if (l == 2) {
            hold(q, 0x5558c0000ull, 9, 1.5, 2);
        }
        prog(q, l & 1 ? 2 : 1);
        prog(q, 3); /* task and pixel shader: binds no compute shader */
        dispatch(q, 10, 20, 1);
        dispatch_ind(q);
        ms(l == 5 ? work : 0.5);
    }
    wt_submit_end(q);
    wt_submit_start(q2);
    dispatch(q2, 1, 1, 1);
    ms(2);
    wt_submit_end(q2);
}

static uint32_t times(const char *what)
{
    uint32_t n = 0;
    for (const char *p = out; p && (p = strstr(p, what)); p++) {
        n++;
    }
    return n;
}
static void clear(void)
{
    out_n = 0;
    if (out) {
        out[0] = 0;
    }
}

int main(void)
{
    g_nvn.queues[0].cb = g_nvn.queues[1].cb = &g_nvn;
    /* Records past 32 bits: the entries keep the low half. */
    g_nvn.queues[0].records = 0xFFFFFFF0ull;
    for (uint32_t f = 1; f <= 40; f++) {
        g_presents_seen = f;
        frame(f == 20 ? 550.0 : 1.0, f == 30 ? 200.0 : 0.5);
        wt_read();
        if (f == 19) {
            clear();
        }
        if (f == 20) {
            /* The CPU's: no submit is told, and the frame's line says who. */
            CHECK(times("NVN spike") == 0);
            wt_frame_log(20);
            CHECK(times("frame 20: queue 1 was 555.5 ms") == 1);
            CHECK(times("held 550.0 ms at events") == 1 && times("the longest 550.0 ms") == 1);
            CHECK(times("event 0x58a880004 for 0x7), 1.") == 1 && times("queue 2 was 2.") == 1);
            fputs(out, stdout);
            clear();
            wt_frame_log(3); /* a ring ago */
            CHECK(out_n == 0);
        }
        if (f == 30) {
            /* The GPU's own: the long part is list 6, with its shader and counts. */
            fputs(out, stdout);
            CHECK(times("NVN spike: queue 1's submit of frame 30 took the GPU 206.") == 1);
            CHECK(times("NVN spike:   +") == 1);
            CHECK(times("200.0 ms, list 0xabc050") == 1);
            CHECK(times("2 passes, 11 draws, 2 mesh draws, 2 dispatches") == 1);
            CHECK(times("0 records gone; dispatches bc9d26e200000002 x2 (320 groups, 1 indirect)") == 1);
            CHECK(times("; passes 960x540: 10+1, 128x128 depth: 1+1") == 1);
            /* The payloads of 2 target binds and 2 dispatches and the counts,
               not of all its records. */
            CHECK(asked == 5);
            clear();
        }
    }
    CHECK(times("NVN spike") == 0);
    /* The summary still reads: no list start among its waits. */
    wt_window_log(39); /* the timeline starts at present 2 */
    CHECK(times("NVN waits: queue 1: 1.0 submits a frame") == 1 && times("at 2.0 waits a frame") == 1);
    clear();
    /* Every frame long: SPIKE_WINDOW told between two summaries, and at most
       SPIKE_SUBMITS a run (one told above). */
    counts_gone = true;
    for (uint32_t f = 41; f <= 60; f++) {
        g_presents_seen = f;
        frame(1.0, 150.0 + f);
        wt_read();
    }
    CHECK(times("NVN spike: queue") == SPIKE_WINDOW);
    CHECK(times("(200 groups, 1 indirect, 1 sizes gone)") > 0);
    counts_gone = false;
    wt_window_log(20); /* the summary that ends this window */
    for (uint32_t f = 61; f <= 80; f++) {
        g_presents_seen = f;
        frame(1.0, 150.0 + f);
        wt_window_log(1);
    }
    CHECK(times("NVN spike: queue") == SPIKE_WINDOW + 20);
    for (uint32_t i = 0; i < SPIKE_SUBMITS; i++) {
        g_presents_seen = 80;
        frame(1.0, 150.0);
        wt_window_log(1);
    }
    CHECK(times("NVN spike: queue") == SPIKE_SUBMITS - 1);
    clear();
    /* The GPU stops: nothing is read, then given up, with no line and no crash. */
    gpu_stopped = true;
    for (uint32_t f = 81; f <= 300; f++) {
        g_presents_seen = f;
        frame(1.0, 1.0);
        wt_read();
        wt_frame_log(f > 8 ? f - 8 : 0);
    }
    gpu_stopped = false;
    for (uint32_t f = 301; f <= 400; f++) {
        g_presents_seen = f;
        frame(1.0, 1.0);
        wt_read();
    }
    wt_frame_log(400);
    CHECK(times("frame 400: queue 1 was") == 1);
    CHECK(longest < 1024);
    free(out);
    free((void *)block.cpu);
    free(g_wt);
    if (failed) {
        return 1;
    }
    puts("wait timeline passed");
    return 0;
}
