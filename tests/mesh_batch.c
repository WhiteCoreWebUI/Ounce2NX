/* nvn_dk.c's mesh draws, alone and in batches (gpu_mesh_batch, EVT168), on a
   model GPU: test_mesh_batch.py cuts the replay's own code out of that file
   into mesh_batch.inc (the command ring and its lists, the constant rings,
   the bindings, the conditions, the mesh trail, the batches, mesh_draw). The
   same made-up frames, with the records Zelda's passes have, are replayed
   with batches off, on and alternating, each in a process of its own, and
   every step the GPU runs is compared.

   The model runs the lists in the order they were submitted, some lists
   behind the CPU. It has real memory (constants, mesh outputs, counters),
   and
   - a shader cache that keeps what it read until an invalidation;
   - the reads and writes of the work since the last wait for idle: a step
     that reads what such work writes, or writes over what it reads, is an
     error, and so is an indirect argument or a condition the command front
     end reads without a full barrier after its write;
   - command memory: a command whose bytes were written again, or given
     back, before the GPU ran it is an error.
   A step's result is a hash of all it read: its constants, buffers,
   textures and payloads. So a draw's hash holds the whole chain behind it,
   its tasks' and mesh workgroups' inputs included, and equal logs mean that
   every step saw the same. */
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

#include "nvn_priv.h"
#include "o2n/config.h"
#include "o2n/nvn_pack.h"

NvnState g_nvn;
static int g_verbose;
static uint64_t g_errors;
static uint64_t g_rec_no; /* the record being replayed */
static const char *const k_mode[3] = {"off", "on", "alternate"};
static uint32_t g_mode;

__attribute__((format(printf, 1, 2))) static void say(const char *f, ...)
{
    if (g_verbose) {
        va_list v;
        va_start(v, f);
        vprintf(f, v);
        va_end(v);
        printf("\n");
    }
}

__attribute__((format(printf, 1, 2))) static void bad(const char *f, ...)
{
    if (g_errors++ < 6) {
        va_list v;
        va_start(v, f);
        printf("model, batches %s: record %lu: ", k_mode[g_mode], (unsigned long)g_rec_no);
        vprintf(f, v);
        va_end(v);
        printf("\n");
    }
}

/* The code's own error lines: the command ring used up by one list is one of
   the model's too. */
__attribute__((format(printf, 1, 2))) static void err(const char *f, ...)
{
    if (strstr(f, "whole command ring")) {
        bad("%s", f);
    } else if (g_verbose) {
        printf("error line: %s\n", f);
    }
}

#define O2N_INFO say
#define O2N_ERR err
#define O2N_INFO_LONG say
#define ONCE say

typedef int32_t Result;
typedef int32_t s32;
typedef struct {
    int none;
} NvFence;

static uint64_t g_trace; /* the record whose steps are printed */
#define TRACE(g, ...) ((g)->rec == g_trace && g_trace ? (void)printf(__VA_ARGS__) : (void)0)

/* --- numbers ------------------------------------------------------------------------- */

static uint64_t mix(uint64_t a, uint64_t b)
{
    uint64_t z = (a ^ (b + 0x9E3779B97F4A7C15ull)) * 0xBF58476D1CE4E5B9ull;
    z = (z ^ (z >> 29)) * 0x94D049BB133111EBull;
    return z ^ (z >> 32);
}

typedef struct {
    uint64_t s;
} Rnd;
static Rnd g_game, g_time; /* the game's records; when the GPU runs and lists end */

static uint32_t rnd(Rnd *r, uint32_t n)
{
    r->s += 0x9E3779B97F4A7C15ull;
    return (uint32_t)(mix(r->s, 7) >> 16) % n;
}

/* --- memory -------------------------------------------------------------------------- */

struct ModelBlock {
    uint8_t *cpu;
    uint64_t gpu;
    uint32_t size;
    uint32_t *owner; /* the command each 16 bytes hold (command memory) */
    bool freed;
};
#define BLOCKS 4096u
#define BLOCK_AT 0x1000000000ull
#define BLOCK_STEP 0x10000000ull
static struct ModelBlock g_block[BLOCKS];
static uint32_t g_nblock;

void dkMemBlockMakerDefaults(DkMemBlockMaker *m, DkDevice d, uint32_t size)
{
    *m = (DkMemBlockMaker){d, size, 0, NULL};
}

/* What the next nvmap handles are for (gfx_service.c): not modelled. */
#include "o2n/nvroom.h"
int o2n_nv_for(int what)
{
    (void)what;
    return O2N_NV_FOR_ANY;
}

static DkMemBlock memblock_create(const DkMemBlockMaker *m)
{
    if (g_nblock == BLOCKS) {
        bad("too many memory blocks");
        exit(3);
    }
    DkMemBlock b = &g_block[g_nblock];
    b->cpu = calloc(1, m->size);
    b->gpu = BLOCK_AT + g_nblock++ * BLOCK_STEP;
    b->size = m->size;
    return b;
}

static DkMemBlock block_of(uint32_t size)
{
    DkMemBlockMaker mm;
    dkMemBlockMakerDefaults(&mm, NULL, size);
    return memblock_create(&mm);
}

void *dkMemBlockGetCpuAddr(DkMemBlock m)
{
    return m->cpu;
}

DkGpuAddr dkMemBlockGetGpuAddr(DkMemBlock m)
{
    return m->gpu;
}

void dkMemBlockDestroy(DkMemBlock m)
{
    m->freed = true;
    free(m->cpu);
    m->cpu = NULL;
}

static uint8_t *mem_at(uint64_t a, uint64_t n)
{
    const uint64_t i = (a - BLOCK_AT) / BLOCK_STEP, off = (a - BLOCK_AT) % BLOCK_STEP;
    if (a < BLOCK_AT || i >= g_nblock || off + n > g_block[i].size || g_block[i].freed) {
        bad("a GPU access outside memory: 0x%lx + 0x%lx", (unsigned long)a, (unsigned long)n);
        static uint8_t none[0x20000];
        return none;
    }
    return g_block[i].cpu + off;
}

/* --- commands ------------------------------------------------------------------------ */

enum {
    C_FENCE,
    C_BARRIER,
    C_INVAL,
    C_SHADERS,
    C_UBO,
    C_SBUF,
    C_TEX,
    C_IDX,
    C_POOL,
    C_STATE,
    C_DISPATCH,
    C_DISPATCH_IND,
    C_DRAW,
    C_DRAW_IND,
    C_DRAW_IDX,
    C_DRAW_IDX_IND,
    C_PUSH,
    C_CONST,
    C_REPORT,
    C_ENABLE,
    C_CLEAR,
    C_COPY,
    C_DEPTH_COPY,
    C_SAMPLES0,
    C_TABLE
};
typedef struct {
    uint32_t kind, id, st, n;
    DkMemBlock mem;
    uint32_t off, bytes;
    uint64_t a, b;
    uint64_t rec;
    void *data;
    uint32_t size;
} Cmd;
typedef struct {
    Cmd *c;
    uint32_t n;
    uint64_t ring_at; /* how far the compute constant ring was when it was submitted */
} List;
static uint64_t ring_now(void);
struct ModelCmdBuf {
    void *user;
    DkCmdBufAddMemFunc add;
    DkMemBlock mem;
    uint32_t start, pos, end;
    Cmd *c;
    uint32_t n, cap;
    bool cmds_ever;
    bool dead;
};
static uint32_t g_ids;

void dkCmdBufMakerDefaults(DkCmdBufMaker *m, DkDevice d)
{
    (void)d;
    *m = (DkCmdBufMaker){NULL, NULL};
}

DkCmdBuf dkCmdBufCreate(const DkCmdBufMaker *m)
{
    DkCmdBuf cb = calloc(1, sizeof(*cb));
    cb->user = m->userData;
    cb->add = m->cbAddMem;
    return cb;
}

void dkCmdBufDestroy(DkCmdBuf cb)
{
    free(cb->c);
    free(cb);
}

void dkCmdBufAddMemory(DkCmdBuf cb, DkMemBlock m, uint32_t off, uint32_t size)
{
    if (off + size > m->size || (off & 15) || (size & 15)) {
        bad("command memory outside its block");
        exit(3);
    }
    if (!m->owner) {
        m->owner = calloc(m->size / 16, 4);
    }
    cb->mem = m;
    cb->start = cb->pos = off;
    cb->end = off + size;
}

/* bytes: what the command takes of the command memory (deko3d keeps compute
   bindings, dispatches and fences outside it). */
static Cmd *emit(DkCmdBuf cb, uint32_t kind, uint32_t bytes)
{
    bytes = (bytes + 15u) & ~15u;
    if (bytes && (!cb->mem || cb->pos + bytes > cb->end)) {
        cb->add(cb->user, cb, bytes);
        if (cb->pos + bytes > cb->end) {
            bad("no command memory for %u bytes", bytes);
            exit(3);
        }
    }
    if (cb->n == cb->cap) {
        cb->cap = cb->cap ? cb->cap * 2 : 64;
        cb->c = realloc(cb->c, cb->cap * sizeof(Cmd));
    }
    Cmd *c = &cb->c[cb->n++];
    memset(c, 0, sizeof(*c));
    c->kind = kind;
    c->id = ++g_ids;
    c->rec = g_rec_no;
    c->mem = cb->mem;
    c->off = cb->pos;
    c->bytes = bytes;
    for (uint32_t i = 0; i < bytes; i += 16) {
        cb->mem->owner[(cb->pos + i) / 16] = c->id;
    }
    cb->pos += bytes;
    cb->cmds_ever = true;
    return c;
}

static void carry(Cmd *c, const void *d, uint32_t size)
{
    c->data = malloc(size ? size : 1);
    memcpy(c->data, d, size);
    c->size = size;
}

DkCmdList dkCmdBufFinishList(DkCmdBuf cb)
{
    if (!cb->n) {
        return 0;
    }
    List *l = malloc(sizeof(*l));
    l->c = malloc(cb->n * sizeof(Cmd));
    memcpy(l->c, cb->c, cb->n * sizeof(Cmd));
    l->n = cb->n;
    cb->n = 0;
    return (DkCmdList)l;
}

/* As deko3d: back to the start of the memory added last, in flight or not. */
void dkCmdBufClear(DkCmdBuf cb)
{
    for (uint32_t i = 0; i < cb->n; i++) {
        if (cb->c[i].kind != C_FENCE) { /* the caller's */
            free(cb->c[i].data);
        }
    }
    cb->n = 0;
    cb->pos = cb->start;
}

void dkCmdBufSignalFence(DkCmdBuf cb, DkFence *f, bool flush)
{
    (void)flush;
    emit(cb, C_FENCE, 0)->data = f;
}

void dkCmdBufBarrier(DkCmdBuf cb, DkBarrier b, uint32_t inval)
{
    Cmd *c = emit(cb, C_BARRIER, 32);
    c->a = b;
    c->b = inval;
}

void o2n_dkCmdBufInvalidateData(DkCmdBuf cb)
{
    emit(cb, C_INVAL, 16);
}

void dkCmdBufBindShaders(DkCmdBuf cb, uint32_t mask, const DkShader *const *sh, uint32_t n)
{
    Cmd *c = emit(cb, C_SHADERS, mask == DkStageFlag_Compute ? 0 : 64);
    c->a = mask;
    c->n = n;
    carry(c, sh, n * (uint32_t)sizeof(*sh));
}

static void bind(DkCmdBuf cb, uint32_t kind, uint32_t st, uint32_t first, const void *d, uint32_t n,
                 uint32_t size)
{
    Cmd *c = emit(cb, kind, st == DkStage_Compute ? 0 : 32 * n);
    c->st = st;
    c->a = first;
    c->n = n;
    carry(c, d, n * size);
}

void dkCmdBufBindUniformBuffers(DkCmdBuf cb, DkStage st, uint32_t first, const DkBufExtents *e,
                                uint32_t n)
{
    bind(cb, C_UBO, st, first, e, n, sizeof(*e));
}

void dkCmdBufBindStorageBuffers(DkCmdBuf cb, DkStage st, uint32_t first, const DkBufExtents *e,
                                uint32_t n)
{
    bind(cb, C_SBUF, st, first, e, n, sizeof(*e));
}

void dkCmdBufBindTextures(DkCmdBuf cb, DkStage st, uint32_t first, const DkResHandle *h, uint32_t n)
{
    bind(cb, C_TEX, st, first, h, n, sizeof(*h));
}

void dkCmdBufBindImages(DkCmdBuf cb, DkStage st, uint32_t first, const DkResHandle *h, uint32_t n)
{
    (void)cb, (void)st, (void)first, (void)h, (void)n;
}

void dkCmdBufBindIdxBuffer(DkCmdBuf cb, DkIdxFormat f, DkGpuAddr a)
{
    (void)f;
    emit(cb, C_IDX, 32)->a = a;
}

void dkCmdBufBindImageDescriptorSet(DkCmdBuf cb, DkGpuAddr a, uint32_t n)
{
    Cmd *c = emit(cb, C_POOL, 32);
    c->a = a;
    c->b = n;
}

void dkCmdBufBindSamplerDescriptorSet(DkCmdBuf cb, DkGpuAddr a, uint32_t n)
{
    Cmd *c = emit(cb, C_POOL, 32);
    c->st = 1;
    c->a = a;
    c->b = n;
}

static void state(DkCmdBuf cb, uint32_t which, uint64_t v)
{
    Cmd *c = emit(cb, C_STATE, 128);
    c->st = which;
    c->a = v;
}

void dkCmdBufDispatchCompute(DkCmdBuf cb, uint32_t x, uint32_t y, uint32_t z)
{
    Cmd *c = emit(cb, C_DISPATCH, 0);
    c->n = x * y * z;
}

void dkCmdBufDispatchComputeIndirect(DkCmdBuf cb, DkGpuAddr a)
{
    emit(cb, C_DISPATCH_IND, 0)->a = a;
}

void dkCmdBufDraw(DkCmdBuf cb, DkPrimitive p, uint32_t count, uint32_t inst, uint32_t first,
                  uint32_t base)
{
    (void)p, (void)inst, (void)base;
    Cmd *c = emit(cb, C_DRAW, 64);
    c->n = count;
    c->a = first;
}

void dkCmdBufDrawIndirect(DkCmdBuf cb, DkPrimitive p, DkGpuAddr a)
{
    (void)p;
    emit(cb, C_DRAW_IND, 64)->a = a;
}

void dkCmdBufDrawIndexed(DkCmdBuf cb, DkPrimitive p, uint32_t count, uint32_t inst, uint32_t first,
                         int32_t vofs, uint32_t base)
{
    (void)p, (void)inst, (void)base, (void)vofs, (void)first;
    emit(cb, C_DRAW_IDX, 64)->n = count;
}

void dkCmdBufDrawIndexedIndirect(DkCmdBuf cb, DkPrimitive p, DkGpuAddr a)
{
    (void)p;
    emit(cb, C_DRAW_IDX_IND, 64)->a = a;
}

void dkCmdBufPushData(DkCmdBuf cb, DkGpuAddr a, const void *d, uint32_t n)
{
    Cmd *c = emit(cb, C_PUSH, 32 + n);
    c->a = a;
    carry(c, d, n);
}

void dkCmdBufPushConstants(DkCmdBuf cb, DkGpuAddr a, uint32_t n, uint32_t off, uint32_t size,
                           const void *d)
{
    (void)n;
    Cmd *c = emit(cb, C_CONST, 32 + size);
    c->a = a + off;
    carry(c, d, size);
}

void dkCmdBufReportCounter(DkCmdBuf cb, DkCounter k, DkGpuAddr a)
{
    Cmd *c = emit(cb, C_REPORT, 32);
    c->st = k;
    c->a = a;
}

void o2n_dkCmdBufSetRenderEnable(DkCmdBuf cb, uint32_t mode, DkGpuAddr a)
{
    Cmd *c = emit(cb, C_ENABLE, 16);
    c->n = mode;
    c->a = a;
}

/* --- the GPU ------------------------------------------------------------------------- */

/* nvn_dk.c's, which comes further down: other values there would not compile. */
#define MESH_SB_PARAM 13u
#define MESH_SB_VTX 14u
#define MESH_SB_IDX 15u
#define MESH_SB_TPAY 11u
#define MESHFIX_EMPTY 0x454D5054u
#define MESH_SB_TARGS 12u
enum { SH_TASK = 1, SH_MESH, SH_CHECK, SH_FIX, SH_CS, SH_PASSVS, SH_GFX };
enum { A_COMPUTE, A_ATOMIC, A_DRAW, A_CONST, A_PUSH, A_REPORT, A_COPY };
typedef struct {
    uint64_t lo, hi;
    uint32_t id;
    uint8_t kind, w;
} Access;
typedef struct {
    uint64_t line;
    uint32_t gen;
    uint8_t d[256];
} Line;
#define LINES (1u << 15)
typedef struct {
    Line *l; /* LINES, by address */
    uint32_t gen;
} Cache;
typedef struct {
    uint64_t hash, rec;
} Entry;

struct ModelQueue {
    List **q; /* submitted, not run yet */
    uint32_t nq, capq;
    const DkShader *sh[6];
    DkBufExtents ubo[6][16], sbuf[6][16];
    DkResHandle tex[6][32];
    uint64_t idx, pool[2][2], state[16];
    bool enable;
    uint64_t samples;
    Cache cs, gfx;
    Access *acc, *fe; /* since the last wait for idle; writes since the last full barrier */
    uint32_t nacc, capacc, nfe, capfe;
    uint64_t waits, idle_waits; /* barriers that wait, those with work to wait for */
    Entry *log;
    uint32_t nlog, caplog;
    uint32_t run_id;
    uint64_t rec;
};
static struct ModelQueue g_mq[2];
/* Each queue's two depth buffers, 256 bytes each: the first word stands for
   their whole content. State 0 (the targets) names the one that is bound. */
static DkMemBlock g_depth;
#define ML_SB 10u
#define ML_STEP1 0x4C475431u
#define ML_STEP2 0x4C475432u
static uint64_t g_hidden, g_depth_copies, g_light1, g_light2;
static bool g_second; /* a mesh draw's second step (gpu_mesh_light) */
static uint64_t depth_at(const struct ModelQueue *g)
{
    return g_depth->gpu + (uint64_t)(g - g_mq) * 512u + (g->state[0] & 1) * 256u;
}
static uint64_t g_clock, g_fence_no;
static bool g_hold; /* the GPU does not move (a wait with a time limit runs out) */
static uint64_t g_soft; /* compute steps that read a uniform update not waited for */
static uint64_t g_ran[8];
static uint64_t g_empty; /* meshfix runs that found no workgroup (gpu_mesh_empty_skip) */

static void note(struct ModelQueue *g, uint64_t h)
{
    if (g->nlog == g->caplog) {
        g->caplog = g->caplog ? g->caplog * 2 : 4096;
        g->log = realloc(g->log, g->caplog * sizeof(Entry));
    }
    g->log[g->nlog++] = (Entry){h, g->rec};
}

static const char *const k_acc[] = {"compute work", "an atomic", "a draw", "a uniform update",
                                    "a push", "a report", "a copy"};

/* This command reads or writes [a, a + n). */
static void touch(struct ModelQueue *g, uint32_t kind, uint64_t a, uint64_t n, bool w)
{
    if (!n) {
        return;
    }
    for (uint32_t i = 0; i < g->nacc; i++) {
        const Access *x = &g->acc[i];
        if (x->id == g->run_id || x->lo >= a + n || x->hi <= a || !(x->w || w)) {
            continue;
        }
        const bool x3d = x->kind == A_DRAW || x->kind == A_CONST || x->kind == A_REPORT;
        const bool t3d = kind == A_DRAW || kind == A_CONST || kind == A_REPORT;
        if ((x3d && t3d) || (x->kind == A_ATOMIC && kind == A_ATOMIC)) {
            continue;
        }
        if (x->kind == A_CONST && kind == A_COMPUTE && !w) {
            g_soft++;
            continue;
        }
        bad("%s %s 0x%lx + 0x%lx, which %s not waited for %s", k_acc[kind], w ? "writes" : "reads",
            (unsigned long)a, (unsigned long)n, k_acc[x->kind], x->w ? "writes" : "reads");
        break;
    }
    if (g->nacc == g->capacc) {
        g->capacc = g->capacc ? g->capacc * 2 : 1024;
        g->acc = realloc(g->acc, g->capacc * sizeof(Access));
    }
    g->acc[g->nacc++] = (Access){a, a + n, g->run_id, (uint8_t)kind, w};
    if (w) {
        if (g->nfe == g->capfe) {
            g->capfe = g->capfe ? g->capfe * 2 : 1024;
            g->fe = realloc(g->fe, g->capfe * sizeof(Access));
        }
        g->fe[g->nfe++] = (Access){a, a + n, g->run_id, (uint8_t)kind, 1};
    }
}

/* The command front end reads n bytes at a (arguments, a condition). */
static void front(struct ModelQueue *g, uint64_t a, uint32_t n, void *d, const char *what)
{
    for (uint32_t i = 0; i < g->nfe; i++) {
        if (g->fe[i].lo < a + n && g->fe[i].hi > a) {
            bad("%s at 0x%lx read with no full barrier after %s wrote it", what, (unsigned long)a,
                k_acc[g->fe[i].kind]);
            break;
        }
    }
    memcpy(d, mem_at(a, n), n);
}

/* Through the shader cache. */
static void fetch(Cache *c, uint64_t a, void *d, uint32_t n)
{
    uint8_t *o = d;
    while (n) {
        const uint64_t line = a >> 8;
        const uint32_t in = (uint32_t)(a & 0xFF), k = 256 - in < n ? 256 - in : n;
        Line *l = &c->l[line % LINES];
        if (l->gen != c->gen || l->line != line) {
            memcpy(l->d, mem_at(line << 8, 256), 256);
            l->line = line;
            l->gen = c->gen;
        }
        memcpy(o, l->d + in, k);
        o += k;
        a += k;
        n -= k;
    }
}

static uint64_t hash_mem(Cache *c, uint64_t a, uint32_t n)
{
    uint64_t h = n, w[32];
    for (uint32_t at = 0; at < n; at += sizeof(w)) {
        const uint32_t k = n - at < sizeof(w) ? n - at : (uint32_t)sizeof(w);
        memset(w, 0, sizeof(w));
        fetch(c, a + at, w, k);
        for (uint32_t i = 0; i < 32; i++) {
            h = mix(h, w[i]);
        }
    }
    return h;
}

/* The game's buffers a shader adds to with atomics (25 of Zelda's mesh and
   task shaders: counters no shader of the same pass reads). */
#define STAT_SLOT 3u
#define STORE_BINDING 9u /* what a shader writes (shader()) */

/* The raw-address tables (gmem_table): whether the queue has run the barrier
   that shows a new one to the GPU. */
#define SNAPS 256u
static DkMemBlock g_snap_mem;
static bool g_snap_seen[SNAPS];

/* A hash of all that shader s (stage st) reads through its bindings. */
static uint64_t binds(struct ModelQueue *g, uint32_t st, const NvnShader *s, uint32_t kind)
{
    Cache *c = st == DkStage_Compute ? &g->cs : &g->gfx;
    uint64_t h = s->key;
    for (uint32_t k = 0; k < s->ncbuf; k++) {
        const DkBufExtents e = g->ubo[st][s->cbuf[k].binding];
        /* Past a compute bank 2's words its ring slot holds what was there a
           round before. */
        const uint32_t most = s->cbuf[k].slot == O2N_PACK_CBUF_C2 ? O2N_PACK_C2_END : 0xA00;
        const uint32_t n = e.size < most ? e.size : most;
        touch(g, kind, e.addr, n, false);
        /* Of a compute bank 0, what c0_stage writes there: the workgroup
           counts and the storage buffer table. The rest of its ring slot
           holds what the ring held a round before. */
        const bool c0 = st == DkStage_Compute && s->cbuf[k].slot == 0;
        const uint64_t of = c0 ? mix(hash_mem(c, e.addr + 4, 12), hash_mem(c, e.addr + 0x310, 0x100))
                               : hash_mem(c, e.addr, n);
        TRACE(g, "  %lx cbuf %u slot %u: 0x%lx + 0x%x holds %lx\n", (unsigned long)s->key,
              s->cbuf[k].binding, s->cbuf[k].slot, (unsigned long)e.addr, n, (unsigned long)of);
        h = mix(h, of);
    }
    for (uint32_t k = 0; k < s->nsbuf; k++) {
        const DkBufExtents e = g->sbuf[st][s->sbuf[k].binding];
        if (s->sbuf[k].binding == STORE_BINDING) {
            continue;
        }
        if (s->sbuf[k].slot == STAT_SLOT && s->dk_stage == DkStage_Compute && (s->mesh || s->task)) {
            touch(g, A_ATOMIC, e.addr, 8, true);
            uint64_t v;
            memcpy(&v, mem_at(e.addr, 8), 8);
            v += g_second ? 0 : h & 0xFFFF;
            memcpy(mem_at(e.addr, 8), &v, 8);
            continue;
        }
        const uint32_t n = e.size < 0x100 ? e.size : 0x100;
        touch(g, kind, e.addr, n, false);
        if (s->sbuf[k].slot == O2N_PACK_SBUF_GLOBAL_MAP &&
            !g_snap_seen[(e.addr - g_snap_mem->gpu) / 0x200u]) {
            bad("%s reads a new raw-address table before the barrier that shows it", k_acc[kind]);
        }
        const uint64_t of = hash_mem(c, e.addr, n);
        TRACE(g, "  %lx sbuf %u slot %u: 0x%lx + 0x%x holds %lx\n", (unsigned long)s->key,
              s->sbuf[k].binding, s->sbuf[k].slot, (unsigned long)e.addr, n, (unsigned long)of);
        h = mix(h, of);
    }
    for (uint32_t k = 0; k < s->ntex; k++) {
        h = mix(h, g->tex[st][s->tex[k].binding]);
        h = mix(h, g->pool[0][0] + g->pool[1][0]);
        TRACE(g, "  %lx tex %u: %lx, pools 0x%lx 0x%lx\n", (unsigned long)s->key, s->tex[k].binding,
              (unsigned long)g->tex[st][s->tex[k].binding], (unsigned long)g->pool[0][0],
              (unsigned long)g->pool[1][0]);
    }
    return h;
}

/* The mesh workgroups task t of a dispatch launches: at most one a thread,
   or with bit 0 of the shader's key set, more from some tasks (what a draw
   not in gpu_mesh_batch_tasks has room for holds them, a thread each does
   not). */
static uint32_t task_launch(const NvnShader *ts, uint32_t threads, uint32_t t, uint64_t h)
{
    if (ts->key & 1) {
        return (uint32_t)(h >> 8) % (t % 8u ? threads / 2u : threads * 5u);
    }
    /* Many tasks launch nothing. */
    return (h & 3) ? (uint32_t)(h >> 8) % (threads + 1u) : 0u;
}

static void put(uint64_t base, uint64_t off, uint32_t room, const void *d, uint32_t n)
{
    if (off + n > room) {
        bad("a write past its buffer: 0x%lx + 0x%lx of 0x%x", (unsigned long)off, (unsigned long)n,
            room);
        return;
    }
    memcpy(mem_at(base + off, n), d, n);
}

typedef struct {
    NvnShader s;
    const NvnProgHost *p;
} Host;
static const NvnMeshInfo *info(const DkShader *d)
{
    return &((const Host *)d->host)->p->mi;
}

static void run_dispatch(struct ModelQueue *g, uint32_t groups)
{
    const DkShader *d = g->sh[DkStage_Compute];
    const DkBufExtents *b = g->sbuf[DkStage_Compute];
    uint32_t tp[16], ta[16];
    if (!d) {
        bad("a dispatch with no shader");
        return;
    }
    g_ran[d->kind]++;
    if (d->kind == SH_CS) {
        const NvnShader *s = d->host;
        const uint64_t h = mix(binds(g, DkStage_Compute, s, A_COMPUTE), groups);
        /* Its output: storage slot 2's buffer. */
        const DkBufExtents e = g->sbuf[DkStage_Compute][STORE_BINDING];
        touch(g, A_COMPUTE, e.addr, 64, true);
        for (uint32_t i = 0; i < 8; i++) {
            const uint64_t v = mix(h, i);
            put(e.addr, i * 8, e.size, &v, 8);
        }
        note(g, h);
        return;
    }
    if (d->kind == SH_FIX) { /* shaders/meshfix_csh.glsl */
        uint32_t rec[2];
        touch(g, A_COMPUTE, b[0].addr, 8, false);
        touch(g, A_COMPUTE, b[1].addr, 64, true);
        fetch(&g->cs, b[0].addr, rec, 8);
        fetch(&g->cs, b[1].addr, tp, 64);
        const uint32_t m = rec[0] < tp[2] ? rec[0] : tp[2];
        const uint32_t w[10] = {m, m ? m : 1u, 1, 1, 0, m * tp[1], 1, 0, 0, 0};
        put(b[1].addr, 0, b[1].size, &rec[1], 4);
        put(b[1].addr, 12, b[1].size, w, 16);
        put(b[1].addr, 32, b[1].size, w + 5, 20);
        if (!m && tp[15] == MESHFIX_EMPTY) { /* gpu_mesh_empty_skip */
            const uint32_t thin = (tp[7] & 0xFFFF00FFu) | 0x100u;
            put(b[1].addr, 28, b[1].size, &thin, 4);
            g_empty++;
        }
        return;
    }
    if (d->kind == SH_CHECK) { /* shaders/meshcull_csh.glsl */
        uint32_t w[8];
        touch(g, A_COMPUTE, b[0].addr, 32, false);
        fetch(&g->cs, b[0].addr, w, 32);
        const uint32_t vper = w[0] * w[1] * 4u, iper = w[3] * w[4] * 4u;
        touch(g, A_COMPUTE, b[1].addr, (uint64_t)groups * vper, false);
        touch(g, A_COMPUTE, b[2].addr, (uint64_t)groups * iper, true);
        for (uint32_t gi = 0; gi < groups; gi++) {
            uint64_t v, i;
            fetch(&g->cs, b[1].addr + (uint64_t)gi * vper, &v, 8);
            fetch(&g->cs, b[2].addr + (uint64_t)gi * iper, &i, 8);
            i = mix(mix(i, v), w[2] + w[5]);
            put(b[2].addr, (uint64_t)gi * iper, b[2].size, &i, 8);
        }
        return;
    }
    const NvnShader *s = d->host;
    const NvnMeshInfo *mi = info(d);
    const DkBufExtents par = b[MESH_SB_PARAM], vtx = b[MESH_SB_VTX], idx = b[MESH_SB_IDX];
    const uint32_t vbytes = (uint32_t)mi->max_v * mi->words * 4u;
    uint32_t lw[3] = {0}; /* o2n_hidden.py light_step */
    const DkBufExtents lr = b[ML_SB];
    if (d->kind == SH_MESH) {
        fetch(&g->cs, par.addr + 112, lw, 12);
    }
    g_second = lw[0] == ML_STEP2;
    const uint64_t h = binds(g, DkStage_Compute, s, A_COMPUTE);
    if (g_second) {
        /* Each note {workgroup, 0, its vertices' value}, and the inputs its
           first step had. */
        uint32_t head[8];
        touch(g, A_COMPUTE, par.addr, 128, false);
        touch(g, A_COMPUTE, lr.addr, 64, false);
        touch(g, A_COMPUTE, lr.addr + lw[2] * 4ull, lw[1] * 4ull, false);
        touch(g, A_COMPUTE, vtx.addr, vtx.size, true);
        fetch(&g->cs, lr.addr, head, 32);
        if (groups != head[0]) {
            bad("a light step of %u workgroups, its header says %u", groups, head[0]);
        }
        for (uint32_t i = 0; i < head[3] && i < lw[1] / 8u; i++) {
            uint64_t n[4];
            fetch(&g->cs, lr.addr + lw[2] * 4ull + i * 32ull, n, 32);
            if (n[2] != h || n[3] != s->key) {
                bad("a light step does not have its first step's notes or inputs");
                return;
            }
            put(vtx.addr, n[0] * vbytes, vtx.size, &n[1], 8);
        }
        g_light2++;
        g_second = false;
        return;
    }
    touch(g, A_COMPUTE, par.addr, 64, d->kind == SH_TASK);
    fetch(&g->cs, par.addr, tp, 64);
    const uint32_t live = tp[3] < tp[2] ? tp[3] : tp[2];
    uint64_t seen = 0;
    bool hides = false;
    if (d->kind == SH_MESH) { /* tools/shaders/o2n_hidden.py */
        uint32_t hw[12];
        fetch(&g->cs, par.addr + 64, hw, sizeof(hw));
        if (hw[0]) {
            uint64_t now;
            const uint64_t at = hw[1] | (uint64_t)hw[2] << 32;
            const uint32_t size = hw[3] * hw[5] * 4u;
            touch(g, A_COMPUTE, at, size, false);
            fetch(&g->cs, at, &seen, 8);
            memcpy(&now, mem_at(depth_at(g), 8), 8);
            if (hw[0] != 0x4C454146u || (hw[3] & 3) || hw[3] < hw[4] || !size) {
                bad("the words of a draw that leaves out hidden vertices are wrong");
            }
            if (seen != now) {
                bad("a mesh draw reads a copy of the depth that is not its own");
            }
            g_hidden++;
            hides = true;
        }
    }
    TRACE(g, "%s %s: %u workgroups, inputs %lx, %u live of first %u, most %u\n", k_mode[g_mode],
          d->kind == SH_TASK ? "tasks" : "mesh", groups, (unsigned long)h, live, tp[0], tp[2]);
    if (d->kind == SH_TASK) { /* o2n_mesh.py wrap_task */
        uint32_t count = 0;
        touch(g, A_COMPUTE, vtx.addr, vtx.size, true);
        touch(g, A_COMPUTE, idx.addr, idx.size, true);
        for (uint32_t t = 0; t < groups && t < live; t++) {
            const uint64_t tok = mix(h, tp[0] + t);
            const uint32_t n = task_launch(s, mi->t_threads, t, tok);
            if (!n) {
                continue;
            }
            put(vtx.addr, (uint64_t)t * tp[15] * 4u, vtx.size, &tok, 8);
            for (uint32_t k = 0; k < n; k++) {
                if (count + k < tp[14]) {
                    const uint32_t m[2] = {t, k};
                    put(idx.addr, (uint64_t)(count + k) * 8u, idx.size, m, 8);
                }
            }
            count += n;
        }
        if (tp[1]) {
            if (groups != (tp[4] ? tp[4] : 1u)) {
                bad("%u task workgroups, the last of %u writes the arguments", groups, tp[4]);
            }
            const DkBufExtents out = b[MESH_SB_TARGS];
            touch(g, A_COMPUTE, out.addr, 64, true);
            fetch(&g->cs, out.addr, ta, 64);
            const uint32_t m = count < ta[2] ? count : ta[2];
            const uint32_t w[4] = {count, m ? m : 1u, 1, 1}, e[5] = {m * ta[1], 1, 0, 0, 0};
            put(out.addr, 0, out.size, &tp[13], 4);
            put(out.addr, 12, out.size, w, 16);
            put(out.addr, 32, out.size, e, 20);
        } else {
            const uint32_t w[2] = {count, 0};
            put(par.addr, 48, par.size, w, 8);
        }
        return;
    }
    /* SH_MESH: wrap_direct. */
    const uint32_t vper = (uint32_t)mi->max_v * mi->words * 4u;
    const uint32_t iper = (uint32_t)mi->max_p * mi->verts * 4u;
    const DkBufExtents pay = b[MESH_SB_TPAY], map = b[MESH_SB_TPAY + 1u];
    touch(g, A_COMPUTE, vtx.addr, (uint64_t)groups * vper, true);
    touch(g, A_COMPUTE, idx.addr, (uint64_t)groups * iper, true);
    if (mi->task_i && live) {
        touch(g, A_COMPUTE, pay.addr, pay.size, false);
        touch(g, A_COMPUTE, map.addr, (uint64_t)live * 8u, false);
    }
    uint32_t noted_n = 0;
    if (lw[0]) {
        uint32_t head[8];
        if (lw[0] != ML_STEP1 || !hides || lw[2] * 4ull + lw[1] * 4ull > lr.size) {
            bad("the light words of a mesh draw are wrong");
        }
        touch(g, A_COMPUTE, lr.addr, 64, true);
        touch(g, A_COMPUTE, lr.addr + lw[2] * 4ull, lw[1] * 4ull, true);
        fetch(&g->cs, lr.addr, head, 32);
        if (head[0] != 1 || head[1] != 1 || head[2] != 1 || head[3] || head[4]) {
            bad("the header of a light step is not new");
        }
        g_light1++;
    }
    for (uint32_t gi = 0; gi < groups; gi++) {
        uint64_t tok = 0;
        if (gi < live) {
            if (mi->task_i) {
                uint32_t m[2];
                uint64_t from;
                fetch(&g->cs, map.addr + (uint64_t)gi * 8u, m, 8);
                const uint32_t most = (tp[14] ? tp[14] : 1u) - 1u;
                const uint32_t t = m[0] < most ? m[0] : most;
                fetch(&g->cs, pay.addr + (uint64_t)t * tp[13] * 4u, &from, 8);
                tok = mix(mix(h, from), m[1]);
            } else {
                tok = mix(h, tp[0] + gi);
            }
        }
        tok = mix(tok, seen);
        const uint64_t nv[4] = {gi, tok, h, s->key}, not_yet = 0x0BAD0BAD0BAD0BADull;
        const bool noted = lw[0] == ML_STEP1 && (tok & 1) && noted_n < lw[1] / 8u;
        if (noted) {
            put(lr.addr, lw[2] * 4ull + noted_n++ * 32ull, lr.size, nv, 32);
        }
        put(vtx.addr, (uint64_t)gi * vper, vtx.size, noted ? &not_yet : &tok, 8);
        tok = mix(tok, tp[7]);
        put(idx.addr, (uint64_t)gi * iper, idx.size, &tok, 8);
    }
    if (lw[0]) {
        const uint32_t head[4] = {noted_n ? (noted_n + 31u) / 32u : 1u, 1, 1, noted_n};
        put(lr.addr, 0, lr.size, head, 16);
    }
}

static void run_draw(struct ModelQueue *g, uint32_t count, bool indexed)
{
    const DkShader *vs = g->sh[DkStage_Vertex], *fs = g->sh[DkStage_Fragment];
    if (!vs) {
        bad("a draw with no vertex shader");
        return;
    }
    if (!g->enable) {
        note(g, 1);
        return;
    }
    uint64_t h = mix(vs->kind, indexed);
    TRACE(g, "%s draw: kind %u, %u vertices%s\n", k_mode[g_mode], vs->kind, count,
          indexed ? ", indexed" : "");
    if (vs->kind == SH_PASSVS) {
        const NvnMeshInfo *mi = info(vs);
        const uint32_t pv = (uint32_t)mi->max_p * mi->verts, m = count / pv;
        const uint32_t vper = (uint32_t)mi->max_v * mi->words * 4u;
        const DkBufExtents vtx = g->sbuf[DkStage_Vertex][MESH_SB_VTX];
        DkBufExtents idx = g->sbuf[DkStage_Vertex][MESH_SB_IDX];
        if (indexed) {
            idx.addr = g->idx;
        }
        touch(g, A_DRAW, vtx.addr, (uint64_t)m * vper, false);
        touch(g, A_DRAW, idx.addr, (uint64_t)m * pv * 4u, false);
        for (uint32_t gi = 0; gi < m; gi++) {
            uint64_t v, i;
            fetch(&g->gfx, vtx.addr + (uint64_t)gi * vper, &v, 8);
            fetch(&g->gfx, idx.addr + (uint64_t)gi * pv * 4u, &i, 8);
            h = mix(mix(h, v), i);
        }
        TRACE(g, "  outputs of %u workgroups: %lx\n", m, (unsigned long)h);
        g_ran[SH_PASSVS]++;
    } else {
        h = mix(h, binds(g, DkStage_Vertex, vs->host, A_DRAW));
        g_ran[SH_GFX]++;
    }
    h = mix(h, count);
    if (fs) {
        const NvnShader *s = fs->host;
        h = mix(h, binds(g, DkStage_Fragment, s, A_DRAW));
        if (s->stores) {
            const DkBufExtents e = g->sbuf[DkStage_Fragment][STORE_BINDING];
            touch(g, A_DRAW, e.addr, 8, true);
            const uint64_t v = h & 1;
            put(e.addr, 0, e.size, &v, 8);
        }
    }
    for (uint32_t i = 0; i < 16; i++) {
        h = mix(h, g->state[i]);
        TRACE(g, i < 5 ? "  state %u %lx\n" : "", i, (unsigned long)g->state[i]);
    }
    if ((g->state[4] & 3) == 3) { /* tests and writes depth */
        uint64_t z;
        touch(g, A_DRAW, depth_at(g), 8, true);
        memcpy(&z, mem_at(depth_at(g), 8), 8);
        z = mix(z, h);
        memcpy(mem_at(depth_at(g), 8), &z, 8);
    } else if (g->state[4] & 1) {
        touch(g, A_DRAW, depth_at(g), 8, false);
    }
    g->samples += h & 1;
    note(g, h);
}

static void run_cmd(struct ModelQueue *g, Cmd *c)
{
    uint32_t w[5];
    uint64_t v[4];
    g->run_id = c->id;
    g->rec = c->rec;
    if (c->bytes) {
        bool ok = !c->mem->freed;
        uint32_t by = 0;
        for (uint32_t i = 0; ok && i < c->bytes; i += 16) {
            by = c->mem->owner[(c->off + i) / 16];
            ok = by == c->id;
        }
        if (!ok) {
            bad("command %u (kind %u) of record %lu lost its memory (block %u + 0x%x, 0x%x bytes) "
                "before the GPU ran it: %s %u",
                c->id, c->kind, (unsigned long)c->rec, (uint32_t)(c->mem - g_block), c->off, c->bytes,
                c->mem->freed ? "given back; " : "written by command", by);
        }
    }
    switch (c->kind) {
    case C_FENCE:
        ((DkFence *)c->data)->done = c->a;
        c->data = NULL;
        break;
    case C_BARRIER:
        if (c->a == DkBarrier_Full || c->a == DkBarrier_Primitives) {
            g->waits++;
            g->idle_waits += g->nacc != 0;
            g->nacc = 0;
            if (c->a == DkBarrier_Full) {
                g->nfe = 0;
            }
        }
        if (c->b & DkInvalidateFlags_Shader) {
            g->cs.gen++;
            g->gfx.gen++;
        }
        break;
    case C_INVAL:
        g->cs.gen++;
        g->gfx.gen++;
        break;
    case C_SHADERS: {
        const DkShader *const *sh = c->data;
        if (c->a == DkStageFlag_Compute) {
            g->sh[DkStage_Compute] = sh[0];
            break;
        }
        for (uint32_t st = 0; st < DkStage_MaxGraphics; st++) {
            if (c->a >> st & 1) {
                g->sh[st] = NULL;
            }
        }
        for (uint32_t i = 0; i < c->n; i++) {
            const uint32_t st =
                sh[i]->kind == SH_PASSVS ? DkStage_Vertex : ((const NvnShader *)sh[i]->host)->dk_stage;
            g->sh[st] = sh[i];
        }
        break;
    }
    case C_UBO:
        memcpy(&g->ubo[c->st][c->a], c->data, c->size);
        break;
    case C_SBUF:
        memcpy(&g->sbuf[c->st][c->a], c->data, c->size);
        break;
    case C_TEX:
        memcpy(&g->tex[c->st][c->a], c->data, c->size);
        break;
    case C_IDX:
        g->idx = c->a;
        break;
    case C_POOL:
        g->pool[c->st][0] = c->a;
        g->pool[c->st][1] = c->b;
        break;
    case C_STATE:
        g->state[c->st] = c->a;
        break;
    case C_DISPATCH:
        run_dispatch(g, c->n);
        break;
    case C_DISPATCH_IND:
        front(g, c->a, 12, w, "a dispatch's arguments");
        run_dispatch(g, w[0] * w[1] * w[2]);
        break;
    case C_DRAW:
        run_draw(g, c->n, false);
        break;
    case C_DRAW_IDX:
        run_draw(g, c->n, true);
        break;
    case C_DRAW_IND:
    case C_DRAW_IDX_IND:
        front(g, c->a, c->kind == C_DRAW_IND ? 16 : 20, w, "a draw's arguments");
        run_draw(g, w[0] * w[1], c->kind == C_DRAW_IDX_IND);
        break;
    case C_PUSH:
        if (g->enable) { /* the render enable drops them too (EVT126) */
            touch(g, A_PUSH, c->a, c->size, true);
            memcpy(mem_at(c->a, c->size), c->data, c->size);
        }
        break;
    case C_CONST: /* in order with the draws, and seen by them */
        touch(g, A_CONST, c->a, c->size, true);
        memcpy(mem_at(c->a, c->size), c->data, c->size);
        g->gfx.gen++;
        break;
    case C_REPORT:
        v[0] = c->st == DkCounter_ZPassPixelCount ? g->samples : 0;
        v[1] = ++g_clock * 614u;
        if (c->st == DkCounter_ZPassPixelCount) {
            touch(g, A_REPORT, c->a, 16, true);
        }
        memcpy(mem_at(c->a, 16), v, 16);
        break;
    case C_SAMPLES0:
        g->samples = 0;
        break;
    case C_TABLE:
        g_snap_seen[c->a] = true;
        break;
    case C_ENABLE:
        g->enable = true;
        if (c->n == 3 || c->n == 4) {
            front(g, c->a, 32, v, "a condition's counters");
            g->enable = (v[0] == v[2]) == (c->n == 3);
        }
        break;
    case C_CLEAR:
        if (c->n) { /* the depth buffer */
            touch(g, A_DRAW, depth_at(g), 8, true);
            memcpy(mem_at(depth_at(g), 8), &c->a, 8);
        }
        note(g, g->enable ? mix(c->a, 3) : 2);
        break;
    case C_DEPTH_COPY:
        touch(g, A_COPY, depth_at(g), 8, false);
        touch(g, A_COPY, c->a, c->size, true);
        memcpy(mem_at(c->a, 8), mem_at(depth_at(g), 8), 8);
        g_depth_copies++;
        break;
    case C_COPY: {
        uint8_t d[256];
        touch(g, A_COPY, c->b, 256, false);
        touch(g, A_COPY, c->a, 256, true);
        memcpy(d, mem_at(c->b, 256), 256);
        memcpy(mem_at(c->a, 256), d, 256);
        break;
    }
    }
    free(c->data);
}

static bool run_list(struct ModelQueue *g)
{
    if (!g->nq) {
        return false;
    }
    List *l = g->q[0];
    memmove(g->q, g->q + 1, --g->nq * sizeof(*g->q));
    const uint64_t rec = g_rec_no;
    for (uint32_t i = 0; i < l->n; i++) {
        g_rec_no = l->c[i].rec;
        run_cmd(g, &l->c[i]);
    }
    g_rec_no = rec;
    free(l->c);
    free(l);
    return true;
}

void dkQueueSubmitCommands(DkQueue g, DkCmdList list)
{
    if (!list) {
        return;
    }
    List *l = (List *)list;
    for (uint32_t i = 0; i < l->n; i++) {
        if (l->c[i].kind == C_FENCE) {
            l->c[i].a = ((DkFence *)l->c[i].data)->want = ++g_fence_no;
        }
    }
    if (g->nq == g->capq) {
        g->capq = g->capq ? g->capq * 2 : 64;
        g->q = realloc(g->q, g->capq * sizeof(*g->q));
    }
    l->ring_at = ring_now();
    g->q[g->nq++] = l;
}

void dkQueueFlush(DkQueue g)
{
    (void)g;
}

void dkQueueWaitIdle(DkQueue g)
{
    while (run_list(g)) {
    }
}

bool dkQueueIsInErrorState(DkQueue g)
{
    (void)g;
    return false;
}

DkResult dkFenceWait(DkFence *f, int64_t ns)
{
    if (f->done < f->want && ns && !(g_hold && ns > 0)) {
        for (uint32_t i = 0; i < 2; i++) {
            while (f->done < f->want && run_list(&g_mq[i])) {
            }
        }
        if (f->done < f->want) {
            bad("a wait for a fence no list signals");
        }
    }
    g_clock += ns > 0 ? (uint64_t)ns / 50u : 0;
    return f->done >= f->want ? DkResult_Success : DkResult_Timeout;
}

void dkCmdBufCopyImageToBuffer(DkCmdBuf cb, const DkImageView *v, const DkImageRect *r,
                               const DkCopyBuf *b, uint32_t flags)
{
    (void)v, (void)flags;
    Cmd *c = emit(cb, C_DEPTH_COPY, 64);
    c->a = b->addr;
    c->size = b->rowLength * r->height;
}

/* --- what the code under test needs besides ------------------------------------------ */

static uint64_t g_ticks;
static uint64_t armGetSystemTick(void)
{
    return g_ticks += 20;
}
static uint64_t armTicksToNs(uint64_t t)
{
    return t * 625u / 12u;
}
static uint64_t armNsToTicks(uint64_t ns)
{
    return ns * 12u / 625u;
}
static void svcSleepThread(int64_t ns)
{
    g_ticks += armNsToTicks((uint64_t)ns);
    if (!g_hold) {
        run_list(&g_mq[0]);
        run_list(&g_mq[1]);
    }
}
static uint64_t g_ringwait_ticks, g_ring_taken, g_presents_seen, g_rec_index;
static uint32_t g_code_gen, g_dk_errors;
static uint64_t g_ring_rec_lo[NVN_MAX_QUEUES];
static uint64_t g_rc_sets, g_rc_draws, g_rc_offs;
static uint32_t g_queue_scratch, g_bisect_phase, g_unbound_cbuf, g_unbound_sbuf, g_img_notes;
static uint64_t g_bisect_left_out;
#define IMG_NOTES_MAX 0u
static DkMemBlock g_support;
#define SUPPORT_SIZE 0x100u
typedef struct NvnQueueHost_ NvnQueueHost_;
typedef struct GmemSnapshot {
    DkBufExtents map, log;
    DkFence done;
    bool used, retired;
} GmemSnapshot;

static void ts_poll(void) {}
static void ts_submitted(const NvnQueueHost *q, DkFence *f, uint32_t seq, bool prog)
{
    (void)q, (void)f, (void)seq, (void)prog;
}
static void gpu_error_poll(const NvnQueueHost *q, uint64_t lo)
{
    (void)q, (void)lo;
}
static volatile uint32_t g_dkq_in;
static void note_image(const NvnShader *s, uint32_t k, DkResHandle h)
{
    (void)s, (void)k, (void)h;
}
static bool bisect_leaves_out(const NvnReplayState *rs)
{
    (void)rs;
    return false;
}
static void fp_draw(NvnQueueHost *q)
{
    (void)q;
}
/* gpu_draw_timing's note of a wait, and gpu_light_cap's look at a draw's
   limit (count sends nothing to the GPU). */
static void ds_wait(const NvnQueueHost *q, bool now)
{
    (void)q, (void)now;
}
static void lc_draw(NvnQueueHost *q)
{
    (void)q;
}
static void gs_check(const NvnReplayState *rs)
{
    (void)rs;
}
static bool prog_load(NvnProgHost *p)
{
    return p->state == 1;
}
enum { CW_DRAW };
static void compute_wait(NvnQueueHost *q, uint32_t what);
static void compute_order(NvnQueueHost *q)
{
    (void)q;
}
static GmemSnapshot *gmem_table(DkCmdBuf cb);
static uint64_t gmem_current_map(DkCmdBuf cb);
static void draw_pools(NvnQueueHost *q, DkCmdBuf cb, NvnReplayState *rs)
{
    (void)q, (void)cb, (void)rs;
}
static bool meshfix_ready(void);
static bool mcull_ready(void);
static NvnShader *mesh_vsi(NvnShader *ms)
{
    return ms->vsi;
}
static void mrb_copy(DkCmdBuf cb, uint64_t key, const RecMeshDraw *r, const NvnProgHost *p,
                     uint32_t cap, DkGpuAddr par, DkBufExtents vtx, DkBufExtents idx);
static void mesh_pass_none(void) {}
static bool g_depth_lequal;
static void ce_sync(const NvnQueueHost *q, bool copy)
{
    (void)q, (void)copy;
}
static bool target_view(const RecTarget *rt, DkImageView *v)
{
    (void)rt;
    *v = (DkImageView){0, 0};
    return true;
}
typedef struct {
    uint32_t image;
} O2nNvnFormat;
static const O2nNvnFormat *o2n_nvn_format(uint32_t f)
{
    static O2nNvnFormat z;
    (void)f;
    z.image = DkImageFormat_ZF32;
    return &z;
}

/* Upstream's switches and diagnostics, off as in Zelda's profile:
   gpu_l2_wait, gpu_serialize, gpu_skip, gpu_marks (g_mk_want, in the code
   under test), gpu_gs_fold (no fold recipes), the diagnostics (g_o2n_gfx).
   What only such a switch reaches is a model error here. */
O2nGfxRuntime g_o2n_gfx;
static uint32_t g_prog_gen; /* the model's programs are loaded once, before the first draw */
static uint32_t g_l2_wait;
static uint32_t g_serialize;
static bool g_serialize_sent;
static uint64_t g_handoff_ticks, g_handoff_n;
static void serialize_idle(uint32_t i)
{
    bad("gpu_serialize is off, yet queue %u was waited for", i);
}
static uint32_t g_skip_n;
static bool g_skip_last;
static uint64_t g_skip_draws_left_out;
static bool skip_leaves_out(const NvnReplayState *rs)
{
    (void)rs;
    bad("gpu_skip is off, yet a draw was looked up in its list");
    return false;
}
static uint64_t g_skip_mesh_left_out, g_skip_left_out;
static bool skip_shader(NvnShader *s)
{
    (void)s;
    bad("gpu_skip is off, yet a mesh draw was looked up in its list");
    return false;
}
static uint32_t g_thin_n;
static uint32_t mesh_thin_of(const NvnShader *s)
{
    (void)s;
    bad("gpu_mesh_thin is off, yet a mesh draw was looked up in its list");
    return 0u;
}
/* gpu_skip_shadow is off: the model binds no shadow map (rs->shadow_rt stays 0). */
static bool g_skip_shadow;
static uint64_t g_shadow_draws_left_out, g_shadow_mesh_left_out;
static uint32_t g_gsf_n;
static bool fold_plan(NvnQueueHost *q, uint32_t prim)
{
    (void)q, (void)prim;
    bad("gpu_gs_fold has no recipes, yet a draw was planned for a fold");
    return true;
}
static void mk_mark(NvnQueueHost *q, bool compute)
{
    (void)q, (void)compute;
}
static uint64_t fp_stage_key(const NvnQueueHost *q, uint32_t st);
static void compute_idle(NvnQueueHost *q);
/* Diagnostics only (g_o2n_gfx.diagnostics). */
static const uint8_t *gpu_cpu_any(uint64_t gpu, uint64_t n)
{
    bad("diagnostics are off, yet 0x%lx was read", (unsigned long)gpu);
    (void)n;
    return NULL;
}
static const void *c1_cpu(uint64_t gpu)
{
    bad("diagnostics are off, yet constants at 0x%lx were read", (unsigned long)gpu);
    return NULL;
}
static uint64_t tic_addr(const uint32_t *w)
{
    (void)w;
    bad("diagnostics are off, yet a texture descriptor was read");
    return 0;
}
static const uint32_t *tic_words(const NvnReplayState *rs, uint32_t id)
{
    (void)rs, (void)id;
    bad("diagnostics are off, yet a texture descriptor was looked up");
    return NULL;
}
static int note_pool(uint64_t gpu)
{
    bad("diagnostics are off, yet the pool of 0x%lx was looked up", (unsigned long)gpu);
    return 0;
}
__attribute__((format(printf, 3, 4))) static void note_uncached(uint32_t slot, uint64_t tag,
                                                                const char *fmt, ...)
{
    (void)slot, (void)tag, (void)fmt;
    bad("diagnostics are off, yet an uncached pool was noted");
}
static void note_pitch(const NvnReplayState *rs, NvnShader *s, uint32_t binding, uint32_t h)
{
    (void)rs, (void)s, (void)binding, (void)h;
    bad("diagnostics are off, yet a pitch texture was looked for");
}
/* Upstream's raw global memory (window shaders): the model has none. */
static uint32_t g_raw_gen = 1;

#include "mesh_batch.inc"

static uint64_t ring_now(void)
{
    return g_c0_ring_total;
}

static bool meshfix_ready(void)
{
    g_meshfix = (DkShader){SH_FIX, NULL};
    return true;
}

static bool mcull_ready(void)
{
    if (!g_mcull_mb) {
        g_mcull_mb = block_of(0x1000);
        g_mcull_cnt = (volatile uint32_t *)g_mcull_mb->cpu;
        g_mcull = (DkShader){SH_CHECK, NULL};
    }
    return true;
}

static uint32_t mesh_pass_mark(uint32_t qi)
{
    return qi;
}

static void compute_wait(NvnQueueHost *q, uint32_t what)
{
    (void)what;
    if (q->cs_open) {
        q->cs_open = false;
        shader_inval(q->cb, DkBarrier_Primitives, DkInvalidateFlags_Image);
    }
}

/* The readback of the foliage alone (EVT176) is never asked for here. */
static bool leaf_fs(const NvnShader *ps)
{
    (void)ps;
    return false;
}

/* The readback reads a draw's outputs through the copy engine. */
static void mrb_copy(DkCmdBuf cb, uint64_t key, const RecMeshDraw *r, const NvnProgHost *p,
                     uint32_t cap, DkGpuAddr par, DkBufExtents vtx, DkBufExtents idx)
{
    (void)cb, (void)key, (void)r, (void)p, (void)cap, (void)par, (void)vtx, (void)idx;
    g_mrb_n++;
}

/* The raw-address table (nvn_dk.c gmem_table): each queue's command buffer has
   the one made for the last pool change it saw; the one before goes back when
   a fence in that buffer has passed. Asked for through a step buffer, it
   would be kept for that one. */
static uint32_t g_raw_ver = 1;
static bool g_raw_fail;
static GmemSnapshot g_snap[SNAPS];
static GmemSnapshot *g_snap_cur[2];
static GmemSnapshot *gmem_table(DkCmdBuf cb)
{
    GmemSnapshot **const cur = g_snap_cur;
    static uint32_t ver[2];
    uint32_t qi = 0;
    while (qi < 2 && g_nvn.queues[qi].cb != cb) {
        qi++;
    }
    if (qi == 2) {
        bad("the raw-address table asked for through a step buffer");
        return NULL;
    }
    if (g_raw_fail) {
        return NULL;
    }
    if (cur[qi] && ver[qi] == g_raw_ver) {
        return cur[qi];
    }
    if (cur[qi]) {
        dkCmdBufSignalFence(cb, &cur[qi]->done, false);
        cur[qi]->retired = true;
    }
    for (uint32_t i = 0; i < SNAPS; i++) {
        GmemSnapshot *s = &g_snap[i];
        if (s->used && !(s->retired && s->done.want && s->done.done >= s->done.want)) {
            continue;
        }
        *s = (GmemSnapshot){{g_snap_mem->gpu + i * 0x200u, 0x100},
                            {g_snap_mem->gpu + i * 0x200u + 0x100, 0x100},
                            {0, 0},
                            true,
                            false};
        uint64_t *w = (uint64_t *)(g_snap_mem->cpu + i * 0x200u);
        for (uint32_t k = 0; k < 64; k++) {
            w[k] = mix(g_raw_ver, k);
        }
        dkCmdBufBarrier(cb, DkBarrier_None, DkInvalidateFlags_Shader | DkInvalidateFlags_L2Cache);
        g_snap_seen[i] = false;
        emit(cb, C_TABLE, 0)->a = i;
        cur[qi] = s;
        ver[qi] = g_raw_ver;
        return s;
    }
    bad("no free raw-address table");
    return NULL;
}

static uint64_t gmem_current_map(DkCmdBuf cb)
{
    for (uint32_t qi = 0; qi < 2; qi++) {
        if (g_nvn.queues[qi].cb == cb && g_snap_cur[qi]) {
            return g_snap_cur[qi]->map.addr;
        }
    }
    return 0;
}

/* --- the game ------------------------------------------------------------------------ */

static DkMemBlock g_game_mem; /* fresh uniform and storage data, never used twice */
static uint32_t g_game_at;
static DkMemBlock g_fixed;    /* buffers that stay: see the FX_* offsets */
enum {
    FX_UBO = 0,          /* uniform buffers the command stream updates, 4 of 256 bytes a queue */
    FX_CHAIN = 0x2000,   /* a dispatch's output, 16 of 256 bytes a queue */
    FX_STAT = 0x4000,    /* atomic counters, 256 bytes a queue */
    FX_COUNT = 0x5000,   /* counter pairs, 64 of 32 bytes a queue */
    FX_STORE = 0x6000,   /* a storing pixel shader's words */
    FX_IND = 0x7000,     /* indirect mesh draw records, 64 of 16 bytes */
    FX_SIZE = 0x10000
};

static uint64_t fresh(uint32_t size)
{
    if (g_game_at + size > g_game_mem->size) {
        bad("the game's memory is used up");
        exit(3);
    }
    uint64_t *w = (uint64_t *)(g_game_mem->cpu + g_game_at);
    for (uint32_t i = 0; i < size / 8; i++) {
        w[i] = mix(g_game_at, i ^ g_game.s);
    }
    const uint64_t a = g_game_mem->gpu + g_game_at;
    g_game_at += (size + 0xFFu) & ~0xFFu;
    return a;
}

enum { P_GFX = 1, P_GFX_N = 8, P_STORE = 9, P_TASK = 10, P_TASK_N = 7, P_MESH = 17, P_MESH_N = 3,
       P_CS = 20, P_CS_N = 2, P_END = 22 };
static uint64_t g_tight[8];
static uint32_t g_ntight;

static NvnShader *shader(const NvnProgHost *p, uint32_t kind, uint32_t st, uint64_t key, uint32_t what)
{
    Host *h = calloc(1, sizeof(*h));
    NvnShader *s = &h->s;
    h->p = p;
    s->shader = (DkShader){kind, s};
    s->dk_stage = st;
    s->key = key;
    s->mesh = kind == SH_MESH;
    s->task = kind == SH_TASK;
    if (kind == SH_PASSVS) {
        return s;
    }
    /* Two of the game's uniform buffers, and some of: its own constants, the
       driver's banks 0 and 2. */
    s->cbuf[s->ncbuf++] = (NvnBind){1, O2N_PACK_CBUF_GAME};
    s->cbuf[s->ncbuf++] = (NvnBind){2, O2N_PACK_CBUF_GAME + 1};
    if (what & 1) {
        s->cbuf[s->ncbuf++] = (NvnBind){3, 0};
    }
    if (what & 2) {
        s->cbuf[s->ncbuf++] = (NvnBind){4, O2N_PACK_CBUF_C2};
    }
    if (what & 4) {
        s->c1_gpu = fresh(256);
        s->c1_size = 256;
        s->cbuf[s->ncbuf++] = (NvnBind){5, O2N_PACK_CBUF_OWN};
    }
    s->sbuf[s->nsbuf++] = (NvnBind){1, 0};
    if (what & 8) {
        s->sbuf[s->nsbuf++] = (NvnBind){2, 1};
    }
    if (what & 16) {
        s->sbuf[s->nsbuf++] = (NvnBind){5, O2N_PACK_SBUF_GLOBAL_MAP};
        s->sbuf[s->nsbuf++] = (NvnBind){6, O2N_PACK_SBUF_GLOBAL_LOG};
    }
    if (what & 32) {
        s->sbuf[s->nsbuf++] = (NvnBind){4, STAT_SLOT};
    }
    if (kind == SH_CS || (what & 64)) {
        s->sbuf[s->nsbuf++] = (NvnBind){STORE_BINDING, 2};
        s->stores = kind != SH_CS;
    }
    if (what & 128) {
        s->tex[s->ntex++] = (NvnBind){0, 0};
    }
    /* The shader loader's raw_kind, cut from nvn_dk.c (raw_kind.inc): the
       raw-address table's stages are told by it. */
#include "raw_kind.inc"
    return s;
}

static void game_start(bool wrong_list)
{
    g_game_mem = block_of(64u << 20);
    g_fixed = block_of(FX_SIZE);
    g_snap_mem = block_of(SNAPS * 0x200);
    g_support = block_of(0x1000);
    g_depth = block_of(0x1000);
    g_nvn.tex[0] = calloc(NVN_TEX_BLOCK, sizeof(NvnTexHost));
    for (uint32_t i = 1; i < 3; i++) {
        NvnTexHost *t = nvn_tex_host(i);
        *t = (NvnTexHost){.used = 1, .ok = 1, .width = 320 + i * 64, .height = 200, .samples = 1,
                          .gen = 10 + i};
    }
    for (uint32_t i = 0; i < FX_SIZE / 8; i++) {
        ((uint64_t *)g_fixed->cpu)[i] = i < FX_STAT / 8 ? mix(i, 5) : 0;
    }
    for (uint32_t i = 0; i < 64; i++) {
        uint32_t *w = (uint32_t *)(g_fixed->cpu + FX_IND + i * 16);
        w[0] = rnd(&g_game, 12);
        w[1] = rnd(&g_game, 50);
    }
    g_nvn.prog[0] = calloc(NVN_PROG_BLOCK, sizeof(NvnProgHost));
    for (uint32_t i = 1; i < P_END; i++) {
        NvnProgHost *p = nvn_prog_host(i);
        const uint32_t what = rnd(&g_game, 256) & ~(32u | 64u);
        const uint64_t key = (uint64_t)i << 32 | 0x1000u;
        p->used = 1;
        p->state = 1;
        if (i < P_TASK) {
            p->sh[p->n++] = shader(p, SH_GFX, DkStage_Vertex, key | 2, what & ~16u);
            p->sh[p->n++] = shader(p, SH_GFX, DkStage_Fragment, key | 4,
                                   (rnd(&g_game, 256) & ~(16u | 32u | 64u)) |
                                       (i == P_STORE ? 64u : i == P_GFX ? 16u : 0u));
            p->dk_mask = 1u << DkStage_Vertex | 1u << DkStage_Fragment;
        } else if (i < P_CS) {
            const bool ts = i < P_MESH;
            /* The last two task shaders launch more than one a thread. */
            const bool loose = ts && i >= P_TASK + P_TASK_N - 2;
            if (ts) {
                p->sh[p->n++] = shader(p, SH_TASK, DkStage_Compute, key | 8 | loose,
                                       what | (i == P_TASK ? 32u | 16u : 0u));
                p->mi.task_i = (uint8_t)p->n;
                p->mi.t_payload = (uint16_t)(16u << rnd(&g_game, 5));
                p->mi.t_threads = i & 1 ? 32 : 16;
                if (!loose || wrong_list) {
                    g_tight[g_ntight++] = key | 8 | loose;
                }
            }
            NvnShader *ms = shader(p, SH_MESH, DkStage_Compute, key | 16,
                                   (rnd(&g_game, 256) & ~(16u | 64u)) | (i == P_TASK + 1 ? 16u : 0u));
            p->sh[p->n++] = ms;
            p->mi.mesh_i = (uint8_t)p->n;
            p->sh[p->n++] = shader(p, SH_GFX, DkStage_Fragment, key | 4,
                                   (rnd(&g_game, 256) & ~(16u | 32u | 64u)) | (i == P_TASK + 2 ? 64u : 0u));
            p->mi.verts = 3;
            p->mi.max_v = (uint16_t)(32u + rnd(&g_game, 97));
            p->mi.max_p = (uint16_t)(32u + rnd(&g_game, 95));
            p->mi.words = p->mi.sph_words = (uint8_t)(4u + rnd(&g_game, 12));
            p->mi.pos_all = 1;
            p->mesh_vs = shader(p, SH_PASSVS, DkStage_Vertex, key | 32, 0);
            ms->vsi = i % 3 ? shader(p, SH_PASSVS, DkStage_Vertex, key | 64, 0) : NULL;
            p->dk_mask = 1u << DkStage_Fragment;
        } else {
            p->sh[p->n++] = shader(p, SH_CS, DkStage_Compute, key | 128, what | 8u);
        }
    }
    for (uint32_t i = 0; i < 2; i++) {
        NvnQueueHost *q = &g_nvn.queues[i];
        QueueRing *r = &g_rings[i];
        DkCmdBufMaker cm;
        q->used = 1;
        q->q = &g_mq[i];
        g_mq[i].enable = true;
        g_mq[i].cs = (Cache){calloc(LINES, sizeof(Line)), 1};
        g_mq[i].gfx = (Cache){calloc(LINES, sizeof(Line)), 1};
        cm.userData = q;
        cm.cbAddMem = cb_add_mem;
        q->cb = dkCmdBufCreate(&cm);
        r->nslices = RING_SLICES;
        r->ring = block_of(RING_SLICES * RING_SLICE);
        r->prog = block_of(0x1000);
        r->prog_cpu = (volatile ProgSlot *)r->prog->cpu;
        r->prog_gpu = r->prog->gpu;
        q->rs.c0_gpu = block_of(C0_GFX_BLOCK)->gpu;
    }
    g_c0_ring = block_of(C0_RING_SIZE);
}

static uint64_t g_splits, g_given_up;
static bool g_whole; /* no list ends by itself (give_up) */

static void list_split(NvnQueueHost *q)
{
    ring_submit(q);
    ring_begin(q);
    g_splits++;
}

/* replay_rec's order of things: whether the list ends here, whether the open
   batch ends here, then the record. */
static void replay(NvnQueueHost *q, uint32_t op, const void *pl)
{
    NvnReplayState *rs = &q->rs;
    const uint32_t qi = (uint32_t)(q - g_nvn.queues);
    QueueRing *ring = &g_rings[qi];
    q->records++;
    g_rec_no++;
    g_rec_index = q->records;
    if (!rnd(&g_time, 400) && !g_whole) {
        list_split(q); /* the timer */
    }
    if (g_whole) {
    } else if (ring->ntouched >= ring->nslices / 2 || q->list_ents >= LIST_ENTS_MAX) {
        list_split(q);
    }
    if (g_mb_cur) {
        mb_record(q, op, pl);
    }
    if (g_mh[qi].fresh) {
        mh_record(&g_mh[qi], op, pl);
    }
    DkCmdBuf cb = q->cb;
    switch (op) {
    case OP_RENDER_TARGETS:
        state(cb, 0, *(const uint64_t *)pl);
        rs->have_rt = 1;
        rs->last_rt.depth.tex = 1 + (*(const uint64_t *)pl & 1);
        rs->last_rt_gen[0] = nvn_tex_host(rs->last_rt.depth.tex)->gen;
        break;
    case OP_CLEAR_DS: {
        Cmd *c = emit(cb, C_CLEAR, 64);
        c->n = 1;
        c->a = *(const uint64_t *)pl;
        break;
    }
    case OP_VIEWPORTS: {
        const uint64_t v = *(const uint64_t *)pl;
        float d[8] = {(float)(v & 0xFFF)};
        rs->vp[0] = (DkViewport){0, 0, (float)(16 + v % 600), (float)(16 + v % 300), 0, 1};
        state(cb, 1, v);
        dkCmdBufPushConstants(cb, g_support->gpu, SUPPORT_SIZE, 0x90, sizeof(d), d);
        break;
    }
    case OP_DEPTH_STENCIL:
        memcpy(&rs->ds, ((const RecWords *)pl)->words, 8);
        rs->have_ds = 1;
        state(cb, 4, *(const uint64_t *)((const RecWords *)pl)->words);
        break;
    case OP_BLEND:
    case OP_SCISSORS:
        state(cb, op == OP_BLEND ? 2 : 3, *(const uint64_t *)pl);
        break;
    case OP_PROGRAM:
        bind_program(q, pl);
        break;
    case OP_UBO:
    case OP_SSBO: {
        const RecBuffer *r = pl;
        uint64_t(*to)[16][2] = op == OP_UBO ? rs->ubo : rs->ssbo;
        to[r->stage][r->slot][0] = r->addr;
        to[r->stage][r->slot][1] = r->size;
        rs->dirty |= r->stage == NVN_STAGE_COMPUTE ? NVN_DIRTY_COMPUTE : NVN_DIRTY_GFX;
        break;
    }
    case OP_TEXTURE: {
        const RecHandle *r = pl;
        rs->tex[r->stage][r->slot] = r->handle;
        c2_touch(rs, r->stage, O2N_PACK_C2_TEX + r->slot * 8);
        rs->dirty |= r->stage == NVN_STAGE_COMPUTE ? NVN_DIRTY_COMPUTE : NVN_DIRTY_GFX;
        break;
    }
    case OP_TEX_POOL:
    case OP_SAMP_POOL: {
        const RecPool *r = pl;
        uint64_t *to = op == OP_TEX_POOL ? rs->tex_pool : rs->samp_pool;
        if (op == OP_TEX_POOL) {
            dkCmdBufBindImageDescriptorSet(cb, r->addr, r->n);
        } else {
            dkCmdBufBindSamplerDescriptorSet(cb, r->addr, r->n);
        }
        to[0] = r->addr;
        to[1] = r->n;
        break;
    }
    case OP_CLEAR_COLOR: {
        bool rc = rc_begin(q);
        emit(cb, C_CLEAR, 64)->a = *(const uint64_t *)pl;
        rc_end(q, rc);
        break;
    }
    case OP_DRAW: {
        const RecDraw *r = pl;
        if (draw_ready(q, r->prim)) {
            bool rc = rc_begin(q);
            dkCmdBufDraw(cb, DkPrimitive_Triangles, r->count, 1, r->first, 0);
            rc_end(q, rc);
            rcw_after_draw(q);
        }
        break;
    }
    case OP_MESH_DRAW:
        compute_wait(q, CW_DRAW);
        mesh_draw(q, pl);
        break;
    case OP_DISPATCH: {
        const uint32_t groups[3] = {*(const uint32_t *)pl, 1, 1};
        const NvnShader *cs = nvn_prog_host(rs->cprog)->sh[0];
        const bool due = c0_cs_groups(cs, groups);
        compute_wait(q, CW_DRAW);
        if ((cs_binds_due(q, cs) || due) && !flush_bindings(q, true)) {
            break;
        }
        dkCmdBufDispatchCompute(cb, groups[0], 1, 1);
        rcw_compute(qi);
        q->cs_open = true;
        break;
    }
    case OP_BARRIER:
        shader_inval(cb, DkBarrier_Full, DkInvalidateFlags_Image);
        rcw_clear(qi);
        q->cs_open = false;
        break;
    case OP_UPDATE_UBO: {
        const uint64_t *w = pl; /* address, then 4 words */
        dkCmdBufPushConstants(cb, w[0], 256, 0, 32, w + 1);
        break;
    }
    case OP_COUNTER: {
        const uint64_t a = *(const uint64_t *)pl;
        if (!a) {
            emit(cb, C_SAMPLES0, 16);
        } else {
            dkCmdBufReportCounter(cb, DkCounter_ZPassPixelCount, a);
            rp_note(qi, a);
        }
        break;
    }
    case OP_STATE: {
        const uint64_t *w = pl; /* 0: off, else 1 + mode; the counters */
        if (w[0]) {
            rc_set(q, (uint32_t)w[0] - 1u, w[1]);
        } else {
            rc_off(q);
        }
        break;
    }
    case OP_COPY_BUF: {
        const uint64_t *w = pl;
        dkCmdBufBarrier(cb, DkBarrier_Full, 0);
        rcw_clear(qi);
        Cmd *c = emit(cb, C_COPY, 64);
        c->a = w[0];
        c->b = w[1];
        dkCmdBufBarrier(cb, DkBarrier_Full, DkInvalidateFlags_Shader);
        rcw_clear(qi);
        break;
    }
    default:
        bad("a record the test does not have: %u", op);
    }
}

static void one(NvnQueueHost *q, uint32_t op, uint64_t v)
{
    replay(q, op, &v);
}

/* A depth state: half of them test for equal depth and write none. */
static void depth_state(NvnQueueHost *q)
{
    const DkDepthStencilState eq = {.depthTestEnable = 1, .depthCompareOp = DkCompareOp_Equal},
                              wr = {.depthTestEnable = 1, .depthWriteEnable = 1,
                                    .depthCompareOp = DkCompareOp_Less};
    uint64_t w[2] = {2, 0};
    memcpy(&w[1], rnd(&g_game, 2) ? &eq : &wr, 8);
    replay(q, OP_DEPTH_STENCIL, w);
}

static void bind_buf(NvnQueueHost *q, uint32_t op, uint32_t stage, uint32_t slot, uint64_t a)
{
    RecBuffer r = {stage, slot, a, 256};
    replay(q, op, &r);
}

static void program(NvnQueueHost *q, uint32_t prog, uint32_t stages)
{
    RecProgram r = {prog, stages};
    replay(q, OP_PROGRAM, &r);
}

/* Each queue has buffers of its own: nothing orders the two. */
static uint32_t g_gq; /* the queue the records are made for */
static uint64_t g_held[2], g_store_at[2]; /* the condition in force; where storing shaders write */
static uint32_t g_recent[2][4], g_nrecent[2]; /* the counter pairs reported last */

static uint64_t pair(uint32_t i)
{
    return g_fixed->gpu + FX_COUNT + (g_gq * 64u + i % 64) * 32u;
}

static uint64_t updated(void)
{
    return g_fixed->gpu + FX_UBO + (g_gq * 4u + rnd(&g_game, 4)) * 256u;
}

static uint64_t store_only(uint32_t st)
{
    return g_fixed->gpu + FX_STORE + (g_gq * 8u + st) * 256u;
}

static uint64_t stat_at(void)
{
    return g_fixed->gpu + FX_STAT + g_gq * 256u;
}

static void all_bound(NvnQueueHost *q)
{
    RecPool tp = {0x777000, 256, 0}, sp = {0x888000, 64, 0};
    replay(q, OP_TEX_POOL, &tp);
    replay(q, OP_SAMP_POOL, &sp);
    for (uint32_t st = 0; st < NVN_STAGES; st++) {
        for (uint32_t i = 0; i < 2; i++) {
            bind_buf(q, OP_UBO, st, i, fresh(256));
            bind_buf(q, OP_SSBO, st, i, fresh(256));
        }
        bind_buf(q, OP_SSBO, st, 2, store_only(st));
        bind_buf(q, OP_SSBO, st, STAT_SLOT, stat_at());
        RecHandle h = {st, 0, 1 + st};
        replay(q, OP_TEXTURE, &h);
    }
}

static uint64_t g_mesh_recs;

/* A stretch of a pass: draws, and what Zelda has between its mesh draws
   (EVT167's gaps: mostly counters and binds, now and then the rest). */
static void pass(NvnQueueHost *q, uint32_t draws, uint32_t mesh_share)
{
    Rnd *g = &g_game;
    one(q, OP_RENDER_TARGETS, g->s);
    one(q, OP_VIEWPORTS, 64 + rnd(g, 1024));
    if (rnd(g, 2)) {
        one(q, OP_CLEAR_COLOR, g->s);
    }
    if (rnd(g, 2)) {
        one(q, OP_CLEAR_DS, g->s);
    }
    for (uint32_t i = 0; i < draws; i++) {
        const uint32_t e = rnd(g, 1000);
        if (e < 12) {
            one(q, OP_BARRIER, 0);
        } else if (e < 24) { /* a uniform buffer the next draws read */
            uint64_t w[5] = {updated(), g->s, i, 3, 4};
            replay(q, OP_UPDATE_UBO, w);
        } else if (e < 34) { /* a culling chain: dispatch, barrier, its output read */
            const uint64_t out = g_fixed->gpu + FX_CHAIN + (g_gq * 16u + rnd(g, 16)) * 256u;
            one(q, OP_BARRIER, 0);
            program(q, P_CS + rnd(g, P_CS_N), 1u << NVN_STAGE_COMPUTE);
            bind_buf(q, OP_UBO, NVN_STAGE_COMPUTE, 0, fresh(256));
            bind_buf(q, OP_SSBO, NVN_STAGE_COMPUTE, 1, stat_at());
            bind_buf(q, OP_SSBO, NVN_STAGE_COMPUTE, 2, out);
            one(q, OP_DISPATCH, 1 + rnd(g, 9));
            one(q, OP_BARRIER, 0);
            bind_buf(q, OP_SSBO, rnd(g, 2) ? NVN_STAGE_TESS_CONTROL : NVN_STAGE_TESS_EVALUATION,
                     rnd(g, 2), out);
        } else if (e < 40) {
            uint64_t w[2] = {updated(), fresh(256)};
            replay(q, OP_COPY_BUF, w);
        } else if (e < 46) {
            one(q, OP_RENDER_TARGETS, g->s);
        } else if (e < 52) { /* the game made or freed memory */
            g_raw_ver++;
        } else if (e < 56) {
            g_raw_fail = !g_raw_fail && rnd(g, 2);
        } else if (e < 62) {
            g_code_gen++; /* a shader was loaded */
        } else if (e < 74 && e >= 68) {
            one(q, OP_CLEAR_DS, g->s);
        } else if (e < 68) {
            RecPool tp = {0x777000 + rnd(g, 2) * 0x1000u, 256, 0};
            replay(q, OP_TEX_POOL, &tp);
        }
        if (!rnd(g, 4)) {
            if (rnd(g, 2)) {
                one(q, OP_BLEND, g->s);
            } else {
                depth_state(q);
            }
        }
        if (g_held[g_gq] && !rnd(g, 5)) {
            uint64_t w[2] = {0, 0};
            replay(q, OP_STATE, w);
            g_held[g_gq] = 0;
        } else if (!rnd(g, 6)) {
            /* A condition on counters of earlier passes, or of the draws just
               before (a batch holds both). */
            uint64_t w[2] = {1 + rnd(g, 2), pair(rnd(g, 2) ? rnd(g, 64) : g_recent[g_gq][rnd(g, 4)])};
            if (w[1] != g_store_at[g_gq]) {
                replay(q, OP_STATE, w);
                g_held[g_gq] = w[1];
            }
        }
        /* Nothing writes the counters of a condition while it holds: NVN reads
           them when it is set, the replay at each draw under it. */
        uint32_t at = rnd(g, rnd(g, 3) ? 64 : 8);
        const bool count = !rnd(g, 3) && pair(at) != g_held[g_gq];
        if (count) {
            if (!rnd(g, 4)) {
                one(q, OP_COUNTER, 0);
            }
            one(q, OP_COUNTER, pair(at));
        }
        if (rnd(g, 100) < mesh_share) {
            const uint32_t k = rnd(g, 20);
            const bool ts = k < 17;
            const uint32_t prog = ts ? P_TASK + (k < 15 ? rnd(g, P_TASK_N - 2) : P_TASK_N - 2 + rnd(g, 2))
                                     : P_MESH + rnd(g, P_MESH_N);
            program(q, prog, 0xC2u);
            for (uint32_t st = NVN_STAGE_TESS_CONTROL; st <= NVN_STAGE_TESS_EVALUATION; st++) {
                if (rnd(g, 3)) {
                    bind_buf(q, OP_UBO, st, 0,
                             rnd(g, 5) ? fresh(256) : updated());
                }
                if (!rnd(g, 4)) {
                    bind_buf(q, OP_SSBO, st, rnd(g, 2), fresh(256));
                }
                if (!rnd(g, 8)) {
                    RecHandle h = {st, 0, 1 + rnd(g, 200)};
                    replay(q, OP_TEXTURE, &h);
                }
            }
            if (!rnd(g, 12)) {
                /* What a storing draw wrote, with no barrier of the game: the
                   replay's own waits before the tasks have ordered the two. */
                bind_buf(q, OP_SSBO, NVN_STAGE_TESS_CONTROL, rnd(g, 2), store_only(0));
            }
            RecMeshDraw r = {rnd(g, 100), ts ? 1 + rnd(g, rnd(g, 8) ? 8 : 90) : 1 + rnd(g, 80), 0};
            /* Indirect: one in 25, one in 4 of those without tasks (the
               draws gpu_mesh_cond_ind holds back under a condition). */
            if (!rnd(g, ts ? 25 : 4)) {
                r.ind = g_fixed->gpu + FX_IND + rnd(g, 64) * 16u;
            }
            g_mesh_recs++;
            replay(q, OP_MESH_DRAW, &r);
        } else {
            if (rnd(g, 4)) {
                program(q, rnd(g, 30) ? P_GFX + rnd(g, P_GFX_N) : P_STORE, 3);
            }
            if (rnd(g, 2)) {
                bind_buf(q, OP_UBO, NVN_STAGE_VERTEX, rnd(g, 2), fresh(256));
            }
            if (!rnd(g, 4)) {
                bind_buf(q, OP_UBO, NVN_STAGE_FRAGMENT, 0, updated());
            }
            if (!rnd(g, 20)) {
                /* A storing pixel shader writes a later condition's counter. */
                const uint64_t a = rnd(g, 2) ? pair(rnd(g, 8)) : store_only(0);
                if (a != g_held[g_gq]) {
                    bind_buf(q, OP_SSBO, NVN_STAGE_FRAGMENT, 2, a);
                    g_store_at[g_gq] = a;
                }
            }
            RecDraw r = {0, rnd(g, 50), 3 + rnd(g, 3000), 0, 1, 0};
            replay(q, OP_DRAW, &r);
        }
        if (count) {
            one(q, OP_COUNTER, pair(at) + 16);
            g_recent[g_gq][g_nrecent[g_gq]++ % 4] = at;
        }
    }
}

static void submit(uint32_t qi, uint32_t passes)
{
    NvnQueueHost *q = &g_nvn.queues[qi];
    g_mh[qi].fresh = false;
    ring_begin(q);
    bc_clear(qi);
    g_gq = qi;
    g_held[qi] = 0;
    if (!q->submits) {
        all_bound(q);
    }
    for (uint32_t i = 0; i < passes; i++) {
        pass(q, 3 + rnd(&g_game, 40), rnd(&g_game, 4) ? 15 + rnd(&g_game, 50) : 0);
    }
    rc_off(q);
    ring_submit(q);
}

/* A submit that deko3d stopped with an error (o2n_nvn_service's guard): what
   was recorded since the last list is given up, an open batch with it, and
   the next submit begins as usual. The same records are lost in each mode. */
static void give_up(uint32_t qi)
{
    NvnQueueHost *q = &g_nvn.queues[qi];
    ring_begin(q);
    bc_clear(qi);
    g_gq = qi;
    g_held[qi] = 0;
    g_whole = true;
    const uint32_t ver = g_raw_ver;
    const bool fail = g_raw_fail;
    pass(q, 3 + rnd(&g_game, 12), 60);
    g_raw_ver = ver;
    g_raw_fail = fail;
    g_whole = false;
    g_given_up += g_mb_cur != NULL;
    /* What the replay took for recorded (a table's barrier, the waits for the
       counters, the pools, the depth state) is not what is tested. */
    dkQueueWaitIdle(&g_mq[qi]);
    g_mq[qi].nacc = g_mq[qi].nfe = 0;
    g_mq[qi].cs.gen++;
    g_mq[qi].gfx.gen++;
    for (uint32_t i = 0; g_snap_cur[qi] && i < SNAPS; i++) {
        g_snap_seen[i] |= g_snap_cur[qi] == &g_snap[i];
    }
    if (q->rs.have_ds) {
        memcpy(&g_mq[qi].state[4], &q->rs.ds, 8);
    }
    memcpy(q->rs.tex_pool, g_mq[qi].pool[0], sizeof(q->rs.tex_pool));
    memcpy(q->rs.samp_pool, g_mq[qi].pool[1], sizeof(q->rs.samp_pool));
    rc_off(q);
}

typedef struct {
    uint64_t errors, nlog[2], waits[2], idle[2], mesh, batches, batched, most_pend, splits, spills,
        soft, launched[2], counted[2], over, harvested, go, ran[8], cs_rounds, ended[16], forgot,
        given_up, hidden, copies, light1, light2, condind[3], empty;
} Result_;

static void play(uint32_t seed, uint32_t frames, uint32_t mode, bool wrong_list, FILE *out)
{
    static Result_ res;
    g_mode = mode;
    g_game.s = seed;
    g_time.s = seed * 1000u + mode;
    game_start(wrong_list);
    o2n_nvn_set_mesh_task_args(true);
    o2n_nvn_set_mesh_indexed(true);
    o2n_nvn_set_mesh_cull(seed % 3 != 0);
    o2n_nvn_set_mesh_cond(true);
    /* gpu_mesh_cond_ind: in two seeds of three, indirect draws without tasks
       under a condition hold their workgroups back too. */
    o2n_nvn_set_mesh_cond_ind(seed % 3 != 1 ? O2N_MESH_BATCH_ON : O2N_MESH_BATCH_OFF);
    o2n_nvn_set_mesh_empty_skip(seed & 1 ? O2N_MESH_BATCH_ON : O2N_MESH_BATCH_OFF);
    o2n_nvn_set_cond_wait(O2N_COND_WAIT_STORES);
    o2n_nvn_set_data_invalidate(seed & 1 ? O2N_DATA_INVALIDATE_ON : O2N_DATA_INVALIDATE_OFF);
    o2n_nvn_set_bind_cache(O2N_BIND_CACHE_ON);
    o2n_nvn_set_mesh_batch(mode, g_tight, g_ntight);
    /* gpu_mesh_batch_ind: indirect draws join the batches. */
    o2n_nvn_set_mesh_batch_ind(mode);
    /* Half of the mesh shaders leave out hidden vertices. */
    uint64_t hidden[O2N_MESH_HIDDEN_MAX];
    uint32_t nhidden = 0;
    for (uint32_t i = P_TASK; i < P_CS; i += 2) {
        hidden[nhidden++] = (uint64_t)i << 32 | 0x1000u | 16;
    }
    o2n_nvn_set_mesh_hidden(O2N_MESH_HIDDEN_ON, hidden, nhidden);
    o2n_nvn_set_mesh_light(O2N_MESH_LIGHT_ON);
    for (uint32_t f = 0; f < frames; f++) {
        g_pass_on = f == 5; /* a timed frame: its first mesh draws run alone */
        for (uint32_t i = 0, n = 1 + rnd(&g_game, 2); i < n; i++) {
            submit(0, 2 + rnd(&g_game, 4));
        }
        if (!rnd(&g_game, 3)) {
            submit(1, 1);
        }
        if (f > 5 && !rnd(&g_game, 5)) {
            give_up(0);
        }
        g_presents_seen++;
        g_hold = !rnd(&g_time, 6);
        const uint32_t behind = rnd(&g_time, 8);
        for (uint32_t i = 0; i < 2; i++) {
            /* No fence keeps the CPU out of the compute constant ring's slots
               the GPU has not read: on the console it was 1.3 of the 2 MiB
               ahead at most (nvn_dk.c C0_RING_OLD). */
            while ((!g_hold && g_mq[i].nq > behind) ||
                   (g_mq[i].nq && ring_now() - g_mq[i].q[0]->ring_at > (5u << 18))) {
                run_list(&g_mq[i]);
            }
        }
        mb_harvest();
        if (f % 8 == 7 || f + 1 == frames) {
            if (f + 1 == frames) {
                dkQueueWaitIdle(&g_mq[0]);
                dkQueueWaitIdle(&g_mq[1]);
                g_presents_seen += 3;
                mb_harvest();
            }
            for (uint32_t k = 0; k < 2; k++) {
                res.launched[k] += g_mb_steps[k].launched;
                res.counted[k] += g_mb_steps[k].counted;
                res.over += g_mb_steps[k].over;
                res.harvested += g_mb_steps[k].n;
            }
            res.batches += g_mb_batches;
            res.batched += g_mb_draws;
            for (uint32_t k = 0; k < MB_WHY_N; k++) {
                res.ended[k] += g_mb_ended[k];
            }
            mb_window_log(8);
            if (mode == O2N_MESH_BATCH_ALTERNATE) {
                g_mesh_batch = !g_mesh_batch;
            }
        }
        if (g_mb_cur && !g_given_up) {
            bad("a batch is open after a submit");
        }
    }
    res.errors = g_errors;
    for (uint32_t i = 0; i < 2; i++) {
        res.nlog[i] = g_mq[i].nlog;
        res.waits[i] = g_mq[i].waits;
        res.idle[i] = g_mq[i].idle_waits;
    }
    res.mesh = g_mesh_recs;
    res.splits = g_splits;
    res.given_up = g_given_up;
    res.hidden = g_hidden;
    res.copies = g_depth_copies;
    res.light1 = g_light1;
    res.light2 = g_light2;
    /* gpu_mesh_cond_ind: the draws held back, and of those still in the
       trail, the ones the condition let go and the ones it rejected. */
    res.condind[0] = g_mcond_ind_draws;
    res.empty = g_empty;
    for (uint32_t d = 0; g_tt_state == 1 && d < TT_SLOTS; d++) {
        if (g_tt_d[d].cond == TT_COND_IND) {
            res.condind[*tt_go(d) ? 1 : 2]++;
        }
    }
    res.spills = g_spill_takes;
    res.soft = g_soft;
    res.cs_rounds = g_c0_ring_rounds;
    memcpy(res.ran, g_ran, sizeof(res.ran));
    fwrite(&res, sizeof(res), 1, out);
    for (uint32_t i = 0; i < 2; i++) {
        fwrite(g_mq[i].log, sizeof(Entry), g_mq[i].nlog, out);
    }
    fflush(out);
}

int main(int argc, char **argv)
{
    const uint32_t seed = argc > 1 ? (uint32_t)atoi(argv[1]) : 1;
    const uint32_t frames = argc > 2 ? (uint32_t)atoi(argv[2]) : 40;
    const bool wrong_list = argc > 3 && !strcmp(argv[3], "wrong-list");
    g_verbose = argc > 3 && !strcmp(argv[3], "log");
    g_trace = argc > 4 && !strcmp(argv[3], "trace") ? (uint64_t)atol(argv[4]) : 0;
    Result_ r[3];
    Entry *log[3][2] = {{NULL}};
    for (uint32_t m = 0; m < 3; m++) {
        FILE *f = tmpfile();
        fflush(stdout);
        const pid_t pid = fork();
        if (!pid) {
            play(seed, frames, m, wrong_list, f);
            fflush(stdout);
            _exit(0);
        }
        int st = 0;
        waitpid(pid, &st, 0);
        rewind(f);
        if (!WIFEXITED(st) || WEXITSTATUS(st) || fread(&r[m], sizeof(r[m]), 1, f) != 1) {
            printf("seed %u, batches %s: the replay stopped (status 0x%x)\n", seed, k_mode[m], st);
            return 1;
        }
        for (uint32_t i = 0; i < 2; i++) {
            log[m][i] = malloc((r[m].nlog[i] + 1) * sizeof(Entry));
            if (fread(log[m][i], sizeof(Entry), r[m].nlog[i], f) != r[m].nlog[i]) {
                printf("no log\n");
                return 1;
            }
        }
        fclose(f);
    }
    int fail = 0;
    for (uint32_t m = 0; m < 3; m++) {
        const Result_ *x = &r[m];
        const double d = x->mesh ? (double)x->mesh : 1.0;
        printf("seed %u, batches %-9s: %lu mesh draws (%lu in %lu batches), %lu steps compared, %.2f "
               "waits for idle a mesh draw (%.2f with work to wait for), %lu lists split, %lu spill "
               "slices, %lu ring rounds, %lu launched by %lu draws read, %lu past their room, %lu open "
               "batches given up\n",
               seed, k_mode[m], (unsigned long)x->mesh, (unsigned long)x->batched,
               (unsigned long)x->batches, (unsigned long)(x->nlog[0] + x->nlog[1]),
               (double)(x->waits[0] + x->waits[1]) / d, (double)(x->idle[0] + x->idle[1]) / d,
               (unsigned long)x->splits, (unsigned long)x->spills, (unsigned long)x->cs_rounds,
               (unsigned long)(x->launched[0] + x->launched[1]),
               (unsigned long)(x->counted[0] + x->counted[1]), (unsigned long)x->over,
               (unsigned long)x->given_up);
        printf("  %lu mesh dispatches read %lu copies of the depth\n", (unsigned long)x->hidden,
               (unsigned long)x->copies);
        printf("  %lu of them put off the light of seen vertices\n", (unsigned long)x->light1);
        printf("  %lu indirect draws without tasks held back under a condition; in the trail %lu "
               "let go, %lu rejected\n",
               (unsigned long)x->condind[0], (unsigned long)x->condind[1],
               (unsigned long)x->condind[2]);
        printf("  %lu meshfix runs found no workgroup and skip the body (gpu_mesh_empty_skip)\n",
               (unsigned long)x->empty);
        if ((seed & 1) && x->empty < 3) {
            printf("too few empty indirect draws for gpu_mesh_empty_skip\n");
            fail = 1;
        }
        if (seed % 3 != 1 && (!x->condind[1] || !x->condind[2])) {
            printf("too few indirect draws held back by gpu_mesh_cond_ind\n");
            fail = 1;
        }
        if (x->light1 != x->light2 || x->light1 < 5) {
            printf("%lu light steps for %lu mesh dispatches\n", (unsigned long)x->light2,
                   (unsigned long)x->light1);
            fail = 1;
        }
        if (x->copies < 5 || x->hidden <= x->copies) {
            printf("too few mesh draws left out hidden vertices\n");
            fail = 1;
        }
        if (m) {
            printf("  ended by:");
            for (uint32_t k = 0; k < MB_WHY_N; k++) {
                if (x->ended[k]) {
                    printf(" %s %lu;", k_mb_why[k], (unsigned long)x->ended[k]);
                }
            }
            printf("\n");
        }
        if (x->errors) {
            printf("batches %s: %lu errors of the model\n", k_mode[m], (unsigned long)x->errors);
            fail = 1;
        }
        if (m && x->soft > r[0].soft) {
            printf("batches %s: more uniform updates read without a wait: %lu, alone %lu\n",
                   k_mode[m], (unsigned long)x->soft, (unsigned long)r[0].soft);
            fail = 1;
        }
        for (uint32_t i = 0; m && i < 2 && !wrong_list; i++) {
            if (x->nlog[i] != r[0].nlog[i]) {
                printf("batches %s: queue %u ran %lu steps, alone %lu\n", k_mode[m], i + 1,
                       (unsigned long)x->nlog[i], (unsigned long)r[0].nlog[i]);
                fail = 1;
            }
            for (uint64_t k = 0; k < x->nlog[i] && k < r[0].nlog[i]; k++) {
                if (log[m][i][k].hash != log[0][i][k].hash) {
                    printf("batches %s: queue %u's step %lu (record %lu) differs from alone's\n",
                           k_mode[m], i + 1, (unsigned long)k, (unsigned long)log[m][i][k].rec);
                    fail = 1;
                    break;
                }
            }
        }
    }
    if (!r[1].batches || r[1].batched < r[1].mesh / 2 || r[0].batches || !r[2].batches ||
        !r[0].counted[0] || !r[1].counted[1] || (!wrong_list && (r[0].over || r[1].over || r[2].over)) ||
        (wrong_list && (r[0].over || !r[1].over))) {
        printf("the test did not cover what it should\n");
        fail = 1;
    }
    for (uint32_t m = 0; m < 3; m++) {
        free(log[m][0]);
        free(log[m][1]);
    }
    if (fail) {
        return 1;
    }
    printf("mesh batch passed\n");
    return 0;
}
