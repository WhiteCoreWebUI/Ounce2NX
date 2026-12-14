/* Packed memory and the exception entry, whole, on an emulated Horizon kernel:
 * the real src/runtime/commit_asm.s, pack.c, commit.c and giveback.c run as
 * AArch64 Linux code (qemu-aarch64), and the signal handlers here play the
 * kernel. tests/test_section_fault.py turns every "svc" of commit_asm.s into a
 * "brk" with the same number and its TLS register into a thread variable.
 *
 * What the kernel does here, after mesosphere:
 *  - a fault with the preemption disable count (TLS + 0x100) set pins the
 *    thread (TLS + 0x102), and a pinned thread that calls anything but
 *    GetInfo, SynchronizePreemptionState or ReturnFromException dies;
 *  - one thread at a time is in a user exception; it resumes with x0..x8, lr,
 *    sp, pc and pstate from the frame;
 *  - an SVC clears x8..x17, and outside an exception the SIMD registers a
 *    function call may lose;
 *  - SetThreadActivity(Paused) waits for a pinned thread to let go, and a
 *    thread that lets go with a pause asked for stops there (a pause that
 *    waits for too long fails the test).
 *
 * Modes: "unit" (each kind of fault inside a section), "loop" (how often one
 * such fault pins the thread in a second: the freeze up to EVT166), "held" (a
 * count that stays set: pauses are refused while the thread may run, and work
 * again once it is clear that it does not), "locks <seconds>" (threads that
 * come together to one of the SDK's busy mutexes in a packed chunk: no lock
 * taken twice), "stress <seconds>" (threads that write and check their own words while a supervisor
 * packs, with a graphics service thread that is not paused by a pack pause). */
#define _GNU_SOURCE
#include <switch.h>

#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <sched.h>
#include <setjmp.h>
#include <signal.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/syscall.h>
#include <time.h>
#include <ucontext.h>
#include <unistd.h>

#include "o2n/commit.h"
#include "o2n/commit_boot.h"
#include "o2n/gate.h"
#include "o2n/gfx.h"
#include "o2n/giveback.h"
#include "o2n/pack.h"
#include "o2n/reclaim.h"

#define CH 0x10000ull
#define NCH 512ull /* chunks of each space */
#define LAZY 0x1000000000ull
#define OWN 0x2000000000ull
#define STORE 0x3000000000ull
#define STACKS 0x4000000000ull
#define STACKS_SIZE 0x200000ull
#define MAXT 16

__thread uint8_t t_tls[512] __attribute__((aligned(512)));

void o2n_commit_test_regs(uint64_t addr);
void __wrap___libnx_exception_entry(void);
extern uint64_t g_o2n_unpin_count;

static void die(const char *fmt, ...)
{
    char b[300];
    va_list ap;
    va_start(ap, fmt);
    int n = vsnprintf(b, sizeof(b) - 1, fmt, ap);
    va_end(ap);
    b[n++] = '\n';
    if (write(2, "FAIL ", 5) < 0 || write(2, b, (size_t)n) < 0) {
    }
    _exit(1);
}

/* ---- threads */

enum { RUN, WAITING, PAUSED, GONE };
typedef struct {
    pid_t tid;
    uint8_t *tls;
    _Atomic int state, pause_req, in_kernel, stopped;
    bool game; /* in o2n_gate_threads */
} KThread;
static KThread g_t[MAXT];
static _Atomic uint32_t g_nt;
static __thread KThread *me;
static uint32_t g_service; /* handle: index + 1 */

static volatile uint16_t *tls16(uint8_t *tls)
{
    return (volatile uint16_t *)(tls + 0x100);
}

static void nap(long ns)
{
    struct timespec ts = {0, ns};
    nanosleep(&ts, NULL);
}

static void park(void)
{
    while (atomic_load(&me->pause_req)) {
        atomic_store(&me->state, PAUSED);
        while (atomic_load(&me->pause_req)) {
            nap(20000);
        }
        atomic_store(&me->state, RUN);
    }
}

static void k_enter(void)
{
    if (me) {
        atomic_fetch_add(&me->in_kernel, 1);
    }
}

static void k_leave(void)
{
    if (me && atomic_fetch_sub(&me->in_kernel, 1) == 1 && atomic_load(&me->pause_req)) {
        if (tls16(me->tls)[0] && !atomic_load(&me->stopped)) {
            tls16(me->tls)[1] = 1; /* the interrupt that would pause it pins it */
        } else {
            park();
        }
    }
}

static void may_call(uint32_t n)
{
    if (me && tls16(me->tls)[1] && n != 0x28 && n != 0x29 && n != 0x36) {
        die("svc 0x%x on a pinned thread: the process dies", n);
    }
}

static void on_usr1(int sig) /* the interrupt of a pause request, or a timer's */
{
    (void)sig;
    int e = errno;
    if (me && !atomic_load(&me->in_kernel)) {
        if (tls16(me->tls)[0]) {
            tls16(me->tls)[1] = 1;
        } else {
            park();
        }
    }
    errno = e;
}

Result svcSetThreadActivity(Handle h, ThreadActivity a)
{
    may_call(0x32);
    KThread *t = &g_t[h - 1];
    if (a == ThreadActivity_Runnable) {
        atomic_store(&t->stopped, 0);
        atomic_store(&t->pause_req, 0);
        return 0;
    }
    if (atomic_load(&t->state) == GONE || atomic_exchange(&t->pause_req, 1)) {
        return 0xfa01;
    }
    if (me) {
        atomic_store(&me->state, WAITING);
    }
    /* A thread that waits in the kernel counts as paused (it stops when it
       leaves), but not a pinned one. */
    for (int i = 0; atomic_load(&t->state) == RUN ||
                    (atomic_load(&t->state) == WAITING && tls16(t->tls)[1]);
         i++) {
        if (i % 16 == 0) {
            syscall(SYS_tgkill, getpid(), t->tid, SIGUSR1);
        }
        nap(10000);
        if (i > 1000000) {
            die("pausing thread %u never ends: it stays pinned", h - 1);
        }
    }
    atomic_store(&t->stopped, 1); /* it does not run: no interrupt pins it any more */
    if (me) {
        atomic_store(&me->state, RUN);
        if (atomic_load(&me->pause_req)) {
            k_enter();
            k_leave();
        }
    }
    return 0;
}

/* ---- memory: one file for all of it, so an alias shows the same bytes */

static int g_fd;
static pthread_spinlock_t g_pt; /* the page table lock */
enum { P_NONE, P_RW, P_R, P_LOCKED };
static uint8_t g_page[3 * NCH * 16];
static _Atomic int g_map_fails; /* the next maps fail this often */
static _Atomic uint64_t g_maps;

static int64_t page_of(uint64_t a)
{
    if (a >= LAZY && a < LAZY + NCH * CH) {
        return (int64_t)((a - LAZY) >> 12);
    }
    if (a >= OWN && a < OWN + NCH * CH) {
        return (int64_t)(((a - OWN) >> 12) + NCH * 16);
    }
    if (a >= STORE && a < STORE + NCH * CH) {
        return (int64_t)(((a - STORE) >> 12) + 2 * NCH * 16);
    }
    return -1;
}

static void pt_lock(void)
{
    k_enter();
    pthread_spin_lock(&g_pt);
}

static void pt_unlock(void)
{
    pthread_spin_unlock(&g_pt);
    k_leave();
}

static uint32_t k_map(uint64_t a, uint64_t size)
{
    int left = atomic_load(&g_map_fails);
    while (left > 0 && !atomic_compare_exchange_weak(&g_map_fails, &left, left - 1)) {
    }
    if (left > 0) {
        return 0xd001;
    }
    for (uint64_t p = a; p < a + size; p += 0x1000) {
        int64_t k = page_of(p);
        if (k < 0) {
            return 0xdc01;
        }
        if (g_page[k] == P_NONE) {
            if (fallocate(g_fd, FALLOC_FL_PUNCH_HOLE | FALLOC_FL_KEEP_SIZE, k << 12, 0x1000) ||
                mmap((void *)p, 0x1000, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_FIXED, g_fd,
                     k << 12) == MAP_FAILED) {
                die("map 0x%lx: %s", (unsigned long)p, strerror(errno));
            }
            g_page[k] = P_RW;
        }
    }
    atomic_fetch_add(&g_maps, 1);
    return 0;
}

static uint32_t k_unmap(uint64_t a, uint64_t size)
{
    for (uint64_t p = a; p < a + size; p += 0x1000) {
        int64_t k = page_of(p);
        if (k < 0 || g_page[k] == P_LOCKED) {
            return 0xd401;
        }
    }
    munmap((void *)a, size);
    for (uint64_t p = a; p < a + size; p += 0x1000) {
        g_page[page_of(p)] = P_NONE;
    }
    return 0;
}

Result svcSetMemoryPermission(void *addr, u64 size, u32 perm)
{
    may_call(0x02);
    uint64_t a = (uint64_t)addr;
    pt_lock();
    for (uint64_t p = a; p < a + size; p += 0x1000) {
        int64_t k = page_of(p);
        if (k < 0 || (g_page[k] != P_RW && g_page[k] != P_R)) {
            pt_unlock();
            return 0xd401;
        }
    }
    mprotect(addr, size, perm == Perm_Rw ? PROT_READ | PROT_WRITE : PROT_READ);
    for (uint64_t p = a; p < a + size; p += 0x1000) {
        g_page[page_of(p)] = perm == Perm_Rw ? P_RW : P_R;
    }
    pt_unlock();
    return 0;
}

static uint64_t g_alias; /* the one alias at a time (under the pack lock) */

Result svcMapMemory(void *dst, void *src, u64 size)
{
    may_call(0x04);
    pt_lock();
    int64_t k = page_of((uint64_t)src);
    if (k < 0 || g_page[k] != P_RW || g_alias) {
        pt_unlock();
        return 0xd401;
    }
    mprotect(src, size, PROT_NONE);
    if (mmap(dst, size, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_FIXED, g_fd, k << 12) ==
        MAP_FAILED) {
        die("alias: %s", strerror(errno));
    }
    for (uint64_t i = 0; i < size >> 12; i++) {
        g_page[k + (int64_t)i] = P_LOCKED;
    }
    g_alias = (uint64_t)dst;
    pt_unlock();
    return 0;
}

Result svcUnmapMemory(void *dst, void *src, u64 size)
{
    may_call(0x05);
    pt_lock();
    int64_t k = page_of((uint64_t)src);
    munmap(dst, size);
    mprotect(src, size, PROT_READ | PROT_WRITE);
    for (uint64_t i = 0; i < size >> 12; i++) {
        g_page[k + (int64_t)i] = P_RW;
    }
    g_alias = 0;
    pt_unlock();
    return 0;
}

Result svcQueryMemory(MemoryInfo *mi, u32 *pi, u64 addr)
{
    may_call(0x06);
    memset(mi, 0, sizeof(*mi));
    *pi = 0;
    if (addr >= STACKS && addr < STACKS + STACKS_SIZE) {
        mi->addr = STACKS;
        mi->size = STACKS_SIZE;
        return 0; /* free */
    }
    pt_lock();
    int64_t k = page_of(addr);
    if (k < 0) {
        pt_unlock();
        return 0xd401;
    }
    int64_t lo = k & ~15ll; /* one chunk at a time is enough here */
    uint8_t s = g_page[k];
    int64_t a = k, b = k + 1;
    while (a > lo && g_page[a - 1] == s) {
        a--;
    }
    while (b < lo + 16 && g_page[b] == s) {
        b++;
    }
    mi->addr = (addr & ~0xfffull) - ((uint64_t)(k - a) << 12);
    mi->size = (uint64_t)(b - a) << 12;
    mi->type = s == P_NONE ? 0 : 5;
    mi->perm = s == P_RW ? Perm_Rw : s == P_R ? Perm_R : 0;
    mi->attr = s == P_LOCKED ? 1 : 0;
    pt_unlock();
    return 0;
}

Result svcGetThreadId(u64 *out, Handle h)
{
    may_call(0x25);
    *out = h == CUR_THREAD_HANDLE ? (me ? (u64)(me - g_t) + 1 : 99) : h;
    return 0;
}

Result svcGetInfo(u64 *out, u32 id0, Handle h, u64 id1)
{
    (void)h;
    (void)id1;
    *out = id0 == InfoType_StackRegionAddress ? STACKS : STACKS_SIZE;
    return 0;
}

void svcSleepThread(s64 ns)
{
    may_call(0x0B);
    k_enter();
    if (me) {
        atomic_store(&me->state, WAITING);
    }
    if (ns <= 0) {
        sched_yield();
    } else {
        nap((long)(ns > 1000000 ? 1000000 : ns));
    }
    if (me) {
        atomic_store(&me->state, RUN);
    }
    k_leave();
}

/* Game seconds pass 1000 times as fast (the cold age, the back-off). */
static uint32_t g_speed = 1000;
u64 armGetSystemTick(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ((u64)ts.tv_sec * 1000000000ull + (u64)ts.tv_nsec) * 12 / 625 * g_speed;
}
u64 armTicksToNs(u64 t)
{
    return t / g_speed * 625 / 12; /* time by the clock */
}
void *armGetTls(void)
{
    return t_tls;
}
void virtmemLock(void)
{
}
void virtmemUnlock(void)
{
}
void *virtmemFindStack(size_t size, size_t guard)
{
    (void)guard;
    return (void *)(STACKS + STACKS_SIZE - size);
}
VirtmemReservation *virtmemAddReservation(void *mem, size_t size)
{
    (void)size;
    return mem;
}

/* ---- user exceptions */

typedef struct {
    uint64_t x[9], lr, sp, pc;
    uint32_t pstate, afsr0, afsr1, esr;
    uint64_t far;
} Frame;
_Static_assert(offsetof(Frame, esr) == 0x6c && offsetof(Frame, far) == 0x70, "frame");
static Frame g_frame __attribute__((aligned(16)));
static uint8_t g_exc_stack[0x2000] __attribute__((aligned(16)));
static _Atomic(KThread *) g_exc_owner;
static KThread g_nobody; /* the owner when the main thread has no KThread */

static struct fpsimd_context *fp_of(ucontext_t *u)
{
    uint8_t *p = u->uc_mcontext.__reserved;
    for (;;) {
        struct _aarch64_ctx *c = (struct _aarch64_ctx *)p;
        if (c->magic == FPSIMD_MAGIC) {
            return (struct fpsimd_context *)p;
        }
        if (!c->magic || !c->size) {
            die("no SIMD state in the signal frame");
        }
        p += c->size;
    }
}

static void on_fault(int sig, siginfo_t *si, void *uc)
{
    ucontext_t *u = uc;
    mcontext_t *m = &u->uc_mcontext;
    KThread *self = me ? me : &g_nobody;
    if (atomic_load(&g_exc_owner) == self) {
        die("a fault in the exception entry at pc 0x%lx, address 0x%lx", (unsigned long)m->pc,
            (unsigned long)si->si_addr);
    }
    if (tls16(t_tls)[0]) {
        tls16(t_tls)[1] = 1; /* pinned */
    }
    k_enter();
    atomic_store(&self->state, WAITING);
    for (;;) {
        KThread *none = NULL;
        if (atomic_compare_exchange_strong(&g_exc_owner, &none, self)) {
            break;
        }
        nap(5000);
    }
    atomic_store(&self->state, RUN);
    for (int i = 0; i < 9; i++) {
        g_frame.x[i] = m->regs[i];
    }
    g_frame.lr = m->regs[30];
    g_frame.sp = m->sp;
    g_frame.pc = m->pc;
    g_frame.pstate = (uint32_t)m->pstate;
    g_frame.far = (uint64_t)si->si_addr;
    g_frame.esr = sig == SIGILL                              ? 0
                  : sig == SIGBUS                            ? 0x92000021u
                  : si->si_code == SEGV_ACCERR               ? 0x9200000fu
                                                             : 0x92000007u;
    m->regs[0] = 0x100;
    m->regs[1] = (uint64_t)&g_frame;
    m->sp = (uint64_t)(g_exc_stack + sizeof(g_exc_stack));
    m->pc = (uint64_t)&__wrap___libnx_exception_entry;
    k_leave();
}

static void clobber(ucontext_t *u, bool simd)
{
    for (int i = 8; i < 18; i++) {
        u->uc_mcontext.regs[i] = 0xdead0000u + (unsigned)i;
    }
    if (simd) {
        struct fpsimd_context *f = fp_of(u);
        for (int i = 0; i < 32; i++) {
            if (i < 8 || i > 15) {
                memset(&f->vregs[i], 0xee, 16);
            }
        }
    }
}

static void on_trap(int sig, siginfo_t *si, void *uc)
{
    (void)sig;
    (void)si;
    ucontext_t *u = uc;
    mcontext_t *m = &u->uc_mcontext;
    const uint32_t insn = *(const uint32_t *)m->pc, n = (insn >> 5) & 0xffff;
    KThread *self = me ? me : &g_nobody;
    const bool exc = atomic_load(&g_exc_owner) == self;
    may_call(n);
    k_enter();
    switch (n) {
    case 0x28: /* ReturnFromException */
        if (!exc || m->regs[0]) {
            die("ReturnFromException(0x%lx), %s", (unsigned long)m->regs[0],
                exc ? "in an exception" : "outside an exception");
        }
        for (int i = 0; i < 9; i++) {
            m->regs[i] = g_frame.x[i];
        }
        m->regs[30] = g_frame.lr;
        m->sp = g_frame.sp;
        m->pc = g_frame.pc;
        m->pstate = g_frame.pstate;
        atomic_store(&g_exc_owner, NULL);
        k_leave();
        return;
    case 0x36: /* SynchronizePreemptionState */
        tls16(t_tls)[1] = 0;
        atomic_store(&self->state, RUN);
        if (me && atomic_load(&me->pause_req)) {
            atomic_fetch_sub(&me->in_kernel, 1);
            park();
            atomic_fetch_add(&me->in_kernel, 1);
        }
        m->regs[0] = 0;
        break;
    case 0x2C:
        pthread_spin_lock(&g_pt);
        m->regs[0] = k_map(m->regs[0], m->regs[1]);
        pthread_spin_unlock(&g_pt);
        break;
    case 0x2D:
        pthread_spin_lock(&g_pt);
        m->regs[0] = k_unmap(m->regs[0], m->regs[1]);
        pthread_spin_unlock(&g_pt);
        break;
    case 0x0B:
        atomic_store(&self->state, WAITING);
        nap(m->regs[0] > 200000 ? 200000 : (long)m->regs[0]);
        atomic_store(&self->state, RUN);
        break;
    case 0x06:
        m->regs[0] = 0;
        break;
    default:
        die("brk 0x%x at 0x%lx", n, (unsigned long)m->pc);
    }
    clobber(u, !exc);
    m->pc += 4;
    k_leave();
}

/* The crash path: notes the fault and sends the thread to its recovery. */
static _Atomic uint32_t g_crashes;
static __thread sigjmp_buf t_recover;
static __thread volatile bool t_can;
static void recover(void)
{
    siglongjmp(t_recover, 1);
}
void __real___libnx_exception_entry(uint64_t type, Frame *f)
{
    (void)type;
    if (!t_can) {
        die("crash path: pc 0x%lx far 0x%lx esr 0x%x", (unsigned long)f->pc,
            (unsigned long)f->far, f->esr);
    }
    atomic_fetch_add(&g_crashes, 1);
    f->pc = (uint64_t)&recover;
    f->sp &= ~15ull;
    register uint64_t x0 asm("x0") = 0;
    asm volatile("brk #0x28" : : "r"(x0));
    __builtin_unreachable();
}

/* ---- what the runtime's other files give these */

O2nGateConfig g_o2n_gate;
O2nGiveback g_o2n_gb;
uint32_t o2n_misalign_fault(uint64_t *x, uint8_t *frame)
{
    (void)x;
    (void)frame;
    return 3;
}
uint32_t o2n_gfx_service_handle(void)
{
    return g_service;
}
uint32_t o2n_gate_threads(uint32_t *out, uint32_t max)
{
    uint32_t n = 0;
    for (uint32_t i = 0; i < atomic_load(&g_nt) && n < max; i++) {
        if (g_t[i].game && atomic_load(&g_t[i].state) != GONE) {
            out[n++] = i + 1;
        }
    }
    return n;
}
uint32_t o2n_gate_threads_at(uint32_t *out, uint8_t *at, uint32_t max)
{
    uint32_t n = o2n_gate_threads(out, max);
    for (uint32_t i = 0; i < n; i++) {
        at[i] = (uint8_t)(out[i] - 1);
    }
    return n;
}
uint64_t o2n_gate_thread_tls(uint8_t at)
{
    return at < MAXT && atomic_load(&g_t[at].state) != GONE ? (uint64_t)g_t[at].tls : 0;
}
uint32_t o2n_gate_in_section(uint8_t at)
{
    uint64_t tls = o2n_gate_thread_tls(at);
    uint32_t v = tls ? __atomic_load_n((uint32_t *)(tls + 0x100), __ATOMIC_ACQUIRE) : 0;
    return v & 0xffff ? v : 0;
}
static uint32_t g_plock;
void o2n_pause_lock(void)
{
    while (__atomic_exchange_n(&g_plock, 1, __ATOMIC_ACQUIRE)) {
        svcSleepThread(100000);
    }
}
bool o2n_pause_trylock(void)
{
    return !__atomic_exchange_n(&g_plock, 1, __ATOMIC_ACQUIRE);
}
void o2n_pause_unlock(void)
{
    __atomic_store_n(&g_plock, 0, __ATOMIC_RELEASE);
}
void o2n_log(int level, const char *fmt, ...)
{
    (void)level;
    if (getenv("O2N_TEST_LOG")) {
        va_list ap;
        va_start(ap, fmt);
        vprintf(fmt, ap);
        va_end(ap);
        putchar('\n');
    }
}
void o2n_log_long(int level, const char *fmt, ...)
{
    (void)level;
    if (getenv("O2N_TEST_LOG")) {
        va_list ap;
        va_start(ap, fmt);
        vprintf(fmt, ap);
        va_end(ap);
        putchar('\n');
    }
}
static const O2nGbOps k_gb = {o2n_commit_svc_unmap, o2n_commit_svc_map, o2n_safe_all_zero,
                              o2n_pack_restore_range};
/* gate.c's, but for the log line. */
uint32_t o2n_gate_commit(uint64_t addr, uint64_t size)
{
    uint32_t rc = o2n_gb_back(&g_o2n_gb, addr, size, &k_gb);
    for (uint32_t t = 0; o2n_commit_rc_waits(rc) && t < O2N_COMMIT_OOM_TRIES; t++) {
        svcSleepThread((s64)O2N_COMMIT_OOM_WAIT_NS);
        rc = o2n_gb_back(&g_o2n_gb, addr, size, &k_gb);
    }
    if (rc) {
        return rc;
    }
    uint64_t chunk = 0;
    rc = o2n_commit_try_range(&g_o2n_commit, addr, size, &chunk);
    for (uint32_t t = 0; o2n_commit_rc_waits(rc) && t < O2N_COMMIT_OOM_TRIES; t++) {
        svcSleepThread((s64)O2N_COMMIT_OOM_WAIT_NS);
        rc = o2n_commit_try_range(&g_o2n_commit, addr, size, &chunk);
    }
    return rc;
}

/* ---- set-up */

static void thread_in(KThread *t)
{
    static __thread uint8_t alt[65536] __attribute__((aligned(16)));
    stack_t ss = {.ss_sp = alt, .ss_size = sizeof(alt)};
    sigaltstack(&ss, NULL);
    if (t) {
        t->tid = (pid_t)syscall(SYS_gettid);
        t->tls = t_tls;
        me = t;
        atomic_store(&t->state, RUN);
    }
}

static void setup(void)
{
    struct sigaction sa = {0};
    sa.sa_flags = SA_SIGINFO | SA_ONSTACK;
    sigfillset(&sa.sa_mask);
    sa.sa_sigaction = on_fault;
    sigaction(SIGSEGV, &sa, NULL);
    sigaction(SIGBUS, &sa, NULL);
    sigaction(SIGILL, &sa, NULL);
    sa.sa_sigaction = on_trap;
    sigaction(SIGTRAP, &sa, NULL);
    struct sigaction su = {0};
    su.sa_flags = SA_ONSTACK | SA_RESTART;
    su.sa_handler = on_usr1;
    sigfillset(&su.sa_mask);
    sigaction(SIGUSR1, &su, NULL);
    pthread_spin_init(&g_pt, 0);
    g_fd = memfd_create("phys", 0);
    if (g_fd < 0 || ftruncate(g_fd, (off_t)(3 * NCH * CH))) {
        die("memfd");
    }
    thread_in(NULL);

    O2nCommit *c = &g_o2n_commit;
    uint64_t *bm = calloc(o2n_commit_bitmap_words(NCH * CH, 16), 8);
    if (!o2n_commit_init(c, LAZY, NCH * CH, 16, bm, o2n_commit_svc_map)) {
        die("o2n_commit_init");
    }
    o2n_commit_set_holes(c, calloc(o2n_commit_bitmap_words(NCH * CH, 16), 8));
    __atomic_store_n(&c->limit, NCH * CH, __ATOMIC_RELEASE);
    __atomic_store_n(&c->enabled, 1, __ATOMIC_RELEASE);
    if (!o2n_gb_init(&g_o2n_gb, OWN, NCH * CH, calloc(o2n_gb_words(NCH * CH), 8))) {
        die("o2n_gb_init");
    }
    g_o2n_gb.own = 1;
    g_o2n_gate.lazy = true;
    if (!o2n_pack_init(STORE, NCH * CH) || !o2n_pack_own_init()) {
        die("o2n_pack_init");
    }
    o2n_commit_set_pack(c, &g_o2n_pack_bits, o2n_pack_restore_one, o2n_pack_discard);
    if (o2n_commit_svc_map(OWN, NCH * CH)) { /* the game maps its own memory */
        die("own map");
    }
}

static void section_in(void)
{
    tls16(t_tls)[0]++;
    atomic_signal_fence(memory_order_seq_cst);
}

static void svc36(void)
{
    asm volatile("brk #0x36"
                 :
                 :
                 : "x0", "x1", "x2", "x3", "x4", "x5", "x6", "x7", "x8", "x9", "x10", "x11",
                   "x12", "x13", "x14", "x15", "x16", "x17", "v0", "v1", "v2", "v3", "v4", "v5",
                   "v6", "v7", "v16", "v17", "v18", "v19", "v20", "v21", "v22", "v23", "v24",
                   "v25", "v26", "v27", "v28", "v29", "v30", "v31", "memory");
}

static void section_out(void)
{
    atomic_signal_fence(memory_order_seq_cst);
    tls16(t_tls)[0]--;
    atomic_signal_fence(memory_order_seq_cst);
    if (!tls16(t_tls)[0] && tls16(t_tls)[1]) {
        svc36();
    }
}

#define CHECK(x)                                                                                   \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            die("%s:%d: %s", __FILE__, __LINE__, #x);                                              \
        }                                                                                          \
    } while (0)

static uint64_t pat(uint64_t a)
{
    return (a * 0x9e3779b97f4a7c15ull) >> ((a >> 3) % 7 ? 40 : 1);
}

static void fill_pat(uint64_t chunk)
{
    for (uint64_t a = chunk; a < chunk + CH; a += 8) {
        *(volatile uint64_t *)a = pat(a);
    }
}

static bool good_pat(uint64_t chunk)
{
    for (uint64_t a = chunk; a < chunk + CH; a += 8) {
        if (*(volatile uint64_t *)a != pat(a)) {
            return false;
        }
    }
    return true;
}

/* Packs one chunk, as a stage does. */
static bool pack_one(uint64_t chunk)
{
    uint64_t h;
    (void)o2n_pack_prepare(chunk, &h);
    nap(7000000); /* 7 s */
    if (!o2n_pack_candidate(chunk) || o2n_pack_prepare(chunk, &h) != 1) {
        return false;
    }
    return o2n_pack_commit(chunk, h);
}

/* ---- unit */

static const char *regs_of(uint64_t d)
{
    static char b[160];
    const uint64_t *x = (const uint64_t *)d;
    for (unsigned n = 1; n <= 30; n++) {
        if (n != 18 && x[n] != 0xa500u + n) {
            snprintf(b, sizeof(b), "x%u = 0x%lx", n, (unsigned long)x[n]);
            return b;
        }
    }
    if ((x[32] & 0xf0000000u) != 0x60000000u) {
        return "nzcv";
    }
    for (unsigned n = 0; n < 32; n++) {
        if (x[64 + 2 * n] != 0x5100u + n || x[65 + 2 * n] != 0x5100u + n) {
            snprintf(b, sizeof(b), "q%u = 0x%lx", n, (unsigned long)x[64 + 2 * n]);
            return b;
        }
    }
    return NULL;
}

static void in_section_regs(uint64_t a, const char *what)
{
    uint64_t u0 = g_o2n_unpin_count;
    section_in();
    o2n_commit_test_regs(a);
    CHECK(tls16(t_tls)[0] == 1);
    section_out();
    const char *bad = regs_of(a);
    if (bad) {
        die("%s: %s", what, bad);
    }
    CHECK(g_o2n_unpin_count == u0 + 1);
    printf("%s: resumed in the section, every register kept, 1 round\n", what);
}

static void unit(void)
{
    /* Outside a section first: the entry as it was. */
    o2n_commit_test_regs(LAZY);
    CHECK(!regs_of(LAZY) && g_o2n_unpin_count == 0);
    in_section_regs(LAZY + CH, "a lazy chunk never mapped");

    uint64_t p = LAZY + 5 * CH;
    fill_pat(p);
    CHECK(pack_one(p) && !o2n_commit_mapped(&g_o2n_commit, p));
    CHECK(good_pat(p)); /* by touch, no section */
    CHECK(o2n_commit_mapped(&g_o2n_commit, p) && g_o2n_unpin_count == 1);
    nap(70000000);
    CHECK(pack_one(p));
    in_section_regs(p, "a packed lazy chunk");
    for (uint64_t a = p + 0x400; a < p + CH; a += 8) { /* past the registers' dump */
        CHECK(*(volatile uint64_t *)a == pat(a));
    }
    nap(300000000);
    CHECK(!o2n_pack_candidate(p)); /* never packed again */

    p = OWN + 9 * CH;
    fill_pat(p);
    CHECK(pack_one(p) && o2n_gb_is_out(&g_o2n_gb, p));
    in_section_regs(p, "a packed chunk of the game's own memory");
    CHECK(!o2n_gb_is_out(&g_o2n_gb, p));
    for (uint64_t a = p + 0x400; a < p + CH; a += 8) {
        CHECK(*(volatile uint64_t *)a == pat(a));
    }

    p = OWN + 20 * CH;
    CHECK(o2n_gb_give(&g_o2n_gb, p, CH, &k_gb) == CH);
    in_section_regs(p, "an own chunk given back");

    atomic_store(&g_map_fails, 7);
    in_section_regs(LAZY + 30 * CH, "a lazy chunk whose map fails 7 times");
    CHECK(atomic_load(&g_map_fails) == 0);

    /* A write that loses: the bytes changed after prepare. The chunk stays,
       and is writable again. */
    p = LAZY + 40 * CH;
    fill_pat(p);
    uint64_t h;
    (void)o2n_pack_prepare(p, &h);
    nap(7000000);
    CHECK(o2n_pack_prepare(p, &h) == 1);
    *(volatile uint64_t *)(p + 64) = 1;
    CHECK(!o2n_pack_commit(p, h));
    o2n_pack_cancel(p);
    CHECK(o2n_commit_mapped(&g_o2n_commit, p) && g_page[page_of(p)] == P_RW);

    /* An address of nobody's, and a map that never works: the crash path,
       not a thread that goes round for good. */
    t_can = true;
    for (int k = 0; k < 2; k++) {
        uint32_t c0 = atomic_load(&g_crashes);
        if (!sigsetjmp(t_recover, 1)) {
            if (k) {
                atomic_store(&g_map_fails, 1 << 30);
            }
            section_in();
            *(volatile uint64_t *)(k ? LAZY + 50 * CH : 0x5000000000ull) = 1;
            die("no crash");
        }
        CHECK(atomic_load(&g_crashes) == c0 + 1);
        atomic_store(&g_map_fails, 0);
        tls16(t_tls)[0] = 0;
        if (tls16(t_tls)[1]) {
            svc36();
        }
        printf("%s in a section: the crash path after %lu rounds in all\n",
               k ? "a map that always fails" : "an address of nobody's",
               (unsigned long)g_o2n_unpin_count);
    }
    t_can = false;
    o2n_pack_log(true);
    printf("unit passed\n");
}

/* ---- the freeze: rounds of one fault in a second */

static void *loop_thread(void *arg)
{
    thread_in(&g_t[0]);
    uint64_t p = LAZY + 5 * CH;
    fill_pat(p);
    CHECK(pack_one(p));
    section_in();
    uint64_t v = *(volatile uint64_t *)(p + 8);
    section_out();
    CHECK(v == pat(p + 8));
    atomic_store((_Atomic int *)arg, 1);
    return NULL;
}

static void loop(void)
{
    static _Atomic int done;
    atomic_store(&g_nt, 1);
    g_t[0].game = true;
    pthread_t t;
    pthread_create(&t, NULL, loop_thread, (void *)&done);
    nap(999999999);
    nap(500000000);
    uint64_t n = __atomic_load_n(&g_o2n_unpin_count, __ATOMIC_RELAXED);
    printf("loop: the read in a section %s; pinned %lu times so far\n",
           atomic_load(&done) ? "came through" : "never came through", (unsigned long)n);
    fflush(stdout);
    _exit(atomic_load(&done) ? 0 : 3);
}

/* ---- a count that stays set */

#ifndef O2N_TEST_OLD
static _Atomic int g_go, g_ran;

static void *held_thread(void *arg)
{
    (void)arg;
    thread_in(&g_t[0]);
    section_in();
    k_enter(); /* waits in the kernel, not pinned */
    atomic_store(&me->state, WAITING);
    while (!atomic_load(&g_go)) {
        nap(50000);
    }
    atomic_store(&me->state, RUN);
    k_leave();
    atomic_fetch_add(&g_ran, 1);
    section_out();
    while (atomic_load(&g_go) < 2) {
        sched_yield();
    }
    tls16(t_tls)[1] = 1; /* now pinned in a section, running */
    section_in();
    while (atomic_load(&g_go) < 3) {
        sched_yield();
    }
    section_out();
    atomic_store(&me->state, GONE);
    return NULL;
}

static uint32_t held_until(double secs, double *took)
{
    const u64 t0 = armGetSystemTick();
    uint32_t tries = 0, rc;
    do {
        nap(10000000);
        rc = o2n_pause_thread(1, 0, 500000);
        tries++;
        *took = (double)armTicksToNs(armGetSystemTick() - t0) / 1e9;
    } while (rc == O2N_PAUSE_SECTION && *took < secs);
    printf("held: pause -> 0x%x after %u tries, %.2f s\n", rc, tries, *took);
    return rc;
}

static void held(void)
{
    pthread_t t;
    double took;
    g_t[0].game = true;
    atomic_store(&g_t[0].state, RUN);
    atomic_store(&g_nt, 1);
    pthread_create(&t, NULL, held_thread, NULL);
    while (atomic_load(&g_t[0].state) != WAITING) {
        nap(1000000);
    }
    CHECK(held_until(10, &took) == 0 && took > 1.9 && took < 4);
    atomic_store(&g_go, 1); /* it would come back from the kernel: but it is paused */
    nap(200000000);
    CHECK(!atomic_load(&g_ran));
    svcSetThreadActivity(1, ThreadActivity_Runnable);
    nap(200000000);
    CHECK(atomic_load(&g_ran) == 1 && !tls16(g_t[0].tls)[0]);
    CHECK(held_until(1, &took) == 0 && took < 0.2); /* out of the section: at once */
    svcSetThreadActivity(1, ThreadActivity_Runnable);
    atomic_store(&g_go, 2);
    nap(50000000);
    CHECK(held_until(4, &took) == O2N_PAUSE_SECTION); /* pinned: never asked for */
    atomic_store(&g_go, 3);
    pthread_join(t, NULL);
    printf("held passed\n");
}
#endif

/* ---- stress */

#define WRITERS 4 /* game threads 0..2 and the service, each with words of its own */
#define SECT0 (NCH - 16) /* lazy chunks only the section thread touches, in sections */
#define ZF0 (NCH - 32)   /* lazy chunks only the zero-fill thread uses */
static _Atomic bool g_stop;
static _Atomic uint64_t g_ops, g_packs, g_secs, g_fills;
/* Chunks the supervisor is packing: the writers aim at them, the service while
   they are packed, the paused game threads right after. */
static _Atomic uint32_t g_hint[8];

static uint32_t rnd(uint32_t *s)
{
    *s ^= *s << 13;
    *s ^= *s >> 17;
    *s ^= *s << 5;
    return *s;
}

static void *writer(void *arg)
{
    const uint32_t id = (uint32_t)(uintptr_t)arg;
    thread_in(&g_t[id]);
    uint32_t s = 0x1234567u * (id + 1), base = 0;
    uint64_t *last = calloc(2 * NCH, 8);
    for (uint64_t n = 1; !atomic_load(&g_stop); n++) {
        if (n % 400 == 0) {
            base = rnd(&s); /* the working set moves: the rest goes cold */
            for (int k = 0; k < 100; k++) {
                if (id == WRITERS - 1 && atomic_load(&g_hint[k % 8])) {
                    break; /* the service: at once to what is being packed */
                }
                nap(50000);
            }
        }
        uint32_t c = (base + rnd(&s) % 24) % (uint32_t)(2 * NCH - 32);
        if (c >= ZF0) {
            c += 32; /* past the lazy chunks of the other threads: own ones */
        }
        if (rnd(&s) % 4 < (id == WRITERS - 1 ? 3u : 1u)) {
            uint32_t h = atomic_load(&g_hint[rnd(&s) % 8]);
            if (h && (h - 1 < ZF0 || h - 1 >= NCH)) {
                c = h - 1;
            }
        }
        uint64_t a = (c < NCH ? LAZY + c * CH : OWN + (c - NCH) * CH) + id * 8 +
                     (c * 4096ull + id * 640) % 0xf000;
        a &= ~63ull;
        a += id * 8;
        uint64_t v = *(volatile uint64_t *)a;
        if (v != last[c]) {
            die("writer %u: %s chunk %u at 0x%lx reads 0x%lx, not 0x%lx (%lu packs so far)", id,
                c < NCH ? "lazy" : "own", c, (unsigned long)a, (unsigned long)v,
                (unsigned long)last[c], (unsigned long)atomic_load(&g_packs));
        }
        last[c] = n << 8 | id;
        *(volatile uint64_t *)a = last[c];
        atomic_fetch_add_explicit(&g_ops, 1, memory_order_relaxed);
    }
    atomic_store(&g_t[id].state, GONE);
    return NULL;
}

static void *section_thread(void *arg)
{
    const uint32_t id = (uint32_t)(uintptr_t)arg;
    thread_in(&g_t[id]);
    uint64_t last[16] = {0};
    uint32_t s = 77;
    for (uint64_t n = 1; !atomic_load(&g_stop); n++) {
        uint32_t c = rnd(&s) % 16;
        volatile uint64_t *w = (volatile uint64_t *)(LAZY + (SECT0 + c) * CH + 0x800);
        section_in();
        uint64_t v = *w;
        *w = n;
        section_out();
        if (v != last[c]) {
            die("section: chunk %u reads %lu, not %lu", c, (unsigned long)v,
                (unsigned long)last[c]);
        }
        last[c] = n;
        atomic_fetch_add(&g_secs, 1);
        nap(n % 64 ? 1000 : 8000000);
    }
    atomic_store(&g_t[id].state, GONE);
    return NULL;
}

static void zfill(void *ctx, uint64_t addr, uint64_t size)
{
    (void)ctx;
    for (uint64_t a = addr; a < addr + size; a += 8) {
        *(volatile uint64_t *)a = 0;
    }
}

static void *zero_thread(void *arg)
{
    const uint32_t id = (uint32_t)(uintptr_t)arg;
    thread_in(&g_t[id]);
    uint32_t s = 99;
    while (!atomic_load(&g_stop)) {
        uint64_t a = LAZY + (ZF0 + rnd(&s) % 12) * CH, n = 1 + rnd(&s) % 4;
        for (uint64_t k = 0; k < n; k++) {
            *(volatile uint64_t *)(a + k * CH + 0x100) = 0x55;
        }
        nap((long)(rnd(&s) % 16000000));
        (void)o2n_commit_zero_fill(&g_o2n_commit, a, n * CH, zfill, NULL);
        for (uint64_t k = 0; k < n; k++) {
            if (*(volatile uint64_t *)(a + k * CH + 0x100)) {
                die("zero fill: chunk 0x%lx holds its old data", (unsigned long)(a + k * CH));
            }
        }
        atomic_fetch_add(&g_fills, 1);
    }
    atomic_store(&g_t[id].state, GONE);
    return NULL;
}

/* O2N_TEST_OLD: the sources before o2n_pause_thread (EVT166). */
static _Atomic uint64_t g_given_up;
#ifdef O2N_TEST_OLD
#define O2N_PAUSE_SECTION 0xfffffffeu
#define PAUSE(h, at) ((void)(at), svcSetThreadActivity(h, ThreadActivity_Paused))
#else
#define PAUSE(h, at) o2n_pause_thread(h, at, 500000)
#endif

/* The supervisor: prepares cold chunks, then packs them with the game's
   threads paused (not the service). */
static void supervise(double secs)
{
    u64 t0 = armGetSystemTick();
    uint64_t cur = 0;
    while (armTicksToNs(armGetSystemTick() - t0) < (u64)(secs * 1e9)) {
        uint64_t cand[24], hash[24];
        uint32_t n = 0;
        for (uint32_t k = 0; k < 400 && n < 24; k++) {
            uint64_t i = cur++ % (2 * NCH);
            uint64_t a = i < NCH ? LAZY + i * CH : OWN + (i - NCH) * CH;
            if ((i < NCH && !o2n_commit_mapped(&g_o2n_commit, a)) ||
                (i >= NCH && o2n_gb_is_out(&g_o2n_gb, a)) || !o2n_pack_candidate(a)) {
                continue;
            }
            if (o2n_pack_prepare(a, &hash[n]) == 1) {
                cand[n++] = a;
            }
        }
        if (!n) {
            nap(500000);
            continue;
        }
        uint32_t h[MAXT];
        uint8_t at[MAXT];
        bool p[MAXT], ok = true;
        uint32_t nt = o2n_gate_threads_at(h, at, MAXT);
        o2n_pause_lock();
        for (uint32_t i = 0; i < nt; i++) {
            uint32_t rc = PAUSE(h[i], at[i]);
            p[i] = !rc;
            if (rc == O2N_PAUSE_SECTION) {
                nt = i;
                ok = false;
                atomic_fetch_add(&g_given_up, 1);
            }
        }
        for (uint32_t i = 0; i < n && ok; i++) {
            atomic_store(&g_hint[i % 8], (uint32_t)(cand[i] < OWN ? (cand[i] - LAZY) / CH
                                                                  : (cand[i] - OWN) / CH + NCH) +
                                             1);
            if (o2n_pack_commit(cand[i], hash[i])) {
                atomic_fetch_add(&g_packs, 1);
                cand[i] = 0;
            }
        }
        o2n_pack_store_fill();
        for (uint32_t i = 0; i < nt; i++) {
            if (p[i]) {
                svcSetThreadActivity(h[i], ThreadActivity_Runnable);
            }
        }
        o2n_pause_unlock();
        for (uint32_t i = 0; i < n; i++) {
            if (cand[i]) {
                o2n_pack_cancel(cand[i]);
            }
        }
        nap(300000);
        for (uint32_t i = 0; i < 8; i++) {
            atomic_store(&g_hint[i], 0);
        }
    }
}

static void stress(double secs, bool sections)
{
    pthread_t th[WRITERS + 2];
    uint32_t n = 0;
    for (uint32_t i = 0; i < WRITERS; i++, n++) {
        g_t[i].game = i != WRITERS - 1;
        atomic_store(&g_t[i].state, WAITING);
    }
    g_t[n].game = true;
    atomic_store(&g_t[n++].state, sections ? WAITING : GONE);
    g_t[n].game = true;
    atomic_store(&g_t[n++].state, WAITING);
    atomic_store(&g_nt, n);
    for (uint32_t i = 0; i < n; i++) {
        if (i == WRITERS && !sections) {
            continue;
        }
        pthread_create(&th[i], NULL,
                       i < WRITERS    ? writer
                       : i == WRITERS ? section_thread
                                      : zero_thread,
                       (void *)(uintptr_t)i);
    }
    g_service = WRITERS; /* the last writer's handle */
    nap(50000000);
    supervise(secs);
    atomic_store(&g_stop, true);
    for (uint32_t i = 0; i < n; i++) {
        if (i != WRITERS || sections) {
            pthread_join(th[i], NULL);
        }
    }
    o2n_pack_log(true);
    uint64_t sc = __atomic_load_n(&g_o2n_unpin_count, __ATOMIC_RELAXED);
    printf("stress passed: %lu checked writes, %lu packs, %lu sections (%lu rounds at the entry, "
           "%lu pauses given up), %lu zero fills\n",
           (unsigned long)g_ops, (unsigned long)g_packs, (unsigned long)g_secs, (unsigned long)sc,
           (unsigned long)g_given_up, (unsigned long)g_fills);
}

/* ---- locks: the SDK's busy mutex (taken with the count set, as its code has
   it), in chunks that get packed, by threads that come to one lock together
   after it went cold. Each lock guards a count in a chunk of its own. A lock
   taken twice, or a write that a restore covers, makes the sums wrong. */

#define LOCKERS 5
#define NLOCK 12
static _Atomic uint64_t g_lround, g_lcount[NLOCK];

static _Atomic uint32_t *lock_of(uint32_t k)
{
    return (_Atomic uint32_t *)(LAZY + (100 + k) * CH + 0x40);
}

static void busy_lock(_Atomic uint32_t *l)
{
    volatile uint16_t *t = tls16(t_tls);
    const uint16_t was = t[0];
    uint32_t none = 0;
    t[0] = was + 1;
    while (!atomic_compare_exchange_strong(l, &none, 1)) {
        none = 0;
        t[0] = was;
        if (!was && t[1]) {
            svc36();
        }
        t[0] = was + 1;
    }
}

static void busy_unlock(_Atomic uint32_t *l)
{
    atomic_store_explicit(l, 0, memory_order_release);
    section_out();
}

static void *locker(void *arg)
{
    const uint32_t id = (uint32_t)(uintptr_t)arg;
    thread_in(&g_t[id]);
    uint32_t s = 0x9876u * (id + 1);
    uint64_t seen = 0;
    while (!atomic_load(&g_stop)) {
        uint64_t r = atomic_load(&g_lround);
        if (r == seen) {
            if (id < 2) {
                nap(2000);
            }
            continue;
        }
        seen = r;
        const uint32_t k = (uint32_t)(r * 7) % NLOCK, o = (k + 5) % NLOCK;
        _Atomic uint32_t *l = lock_of(k), *l2 = lock_of(o);
        const bool two = k < o && rnd(&s) % 3 == 0; /* in order: they never wait for each other */
        busy_lock(l);
        if (two) {
            busy_lock(l2);
            volatile uint64_t *d = (volatile uint64_t *)(LAZY + (120 + o) * CH + 0x80);
            *d = *d + 1;
            atomic_fetch_add(&g_lcount[o], 1);
            busy_unlock(l2);
        }
        volatile uint64_t *d = (volatile uint64_t *)(LAZY + (120 + k) * CH + 0x80);
        *d = *d + 1;
        atomic_fetch_add(&g_lcount[k], 1);
        busy_unlock(l);
        atomic_fetch_add(&g_secs, 1);
    }
    atomic_store(&g_t[id].state, GONE);
    return NULL;
}

static void *rounds(void *arg)
{
    (void)arg;
    while (!atomic_load(&g_stop)) {
        nap(1500000);
        atomic_fetch_add(&g_lround, 1);
    }
    return NULL;
}

static void locks(double secs)
{
    pthread_t th[LOCKERS + 1];
    for (uint32_t i = 0; i < LOCKERS; i++) {
        g_t[i].game = true;
        atomic_store(&g_t[i].state, WAITING);
    }
    atomic_store(&g_nt, LOCKERS);
    for (uint32_t k = 0; k < NLOCK; k++) { /* something to bring back around them */
        fill_pat(LAZY + (100 + k) * CH);
        atomic_store(lock_of(k), 0);
        *(volatile uint64_t *)(LAZY + (120 + k) * CH + 0x80) = 0;
    }
    for (uint32_t i = 0; i < LOCKERS; i++) {
        pthread_create(&th[i], NULL, locker, (void *)(uintptr_t)i);
    }
    pthread_create(&th[LOCKERS], NULL, rounds, NULL);
    nap(50000000);
    supervise(secs);
    atomic_store(&g_stop, true);
    for (uint32_t i = 0; i <= LOCKERS; i++) {
        pthread_join(th[i], NULL);
    }
    o2n_pack_log(true);
    uint64_t bad = 0;
    for (uint32_t k = 0; k < NLOCK; k++) {
        const uint64_t v = *(volatile uint64_t *)(LAZY + (120 + k) * CH + 0x80);
        bad += atomic_load(&g_lcount[k]) - v;
    }
    printf("locks %s: %lu takes, %lu increments lost, %lu packs, %lu rounds at the entry, %lu "
           "pauses given up\n",
           bad ? "FAILED" : "passed", (unsigned long)g_secs, (unsigned long)bad,
           (unsigned long)g_packs, (unsigned long)g_o2n_unpin_count, (unsigned long)g_given_up);
    _exit(bad ? 1 : 0);
}

int main(int argc, char **argv)
{
    setvbuf(stdout, NULL, _IOLBF, 0);
    setup();
    if (argc > 1 && !strcmp(argv[1], "loop")) {
        loop();
#ifndef O2N_TEST_OLD
    } else if (argc > 1 && !strcmp(argv[1], "held")) {
        held();
#endif
    } else if (argc > 1 && !strcmp(argv[1], "locks")) {
        locks(argc > 2 ? atof(argv[2]) : 5);
    } else if (argc > 1 && !strcmp(argv[1], "stress")) {
        stress(argc > 2 ? atof(argv[2]) : 5, !(argc > 3 && !strcmp(argv[3], "nosections")));
    } else {
        unit();
    }
    return 0;
}
