/* Packed memory and the exception entry, whole, on an emulated Horizon kernel:
 * the real src/runtime/commit_asm.s, pack.c, commit.c and giveback.c run as
 * AArch64 Linux code (qemu-aarch64), and the signal handlers here play the
 * kernel. tests/test_section_fault.py turns every "svc" of commit_asm.s into a
 * "brk" with the same number and its TLS register into a thread variable.
 *
 * What the kernel does here, after mesosphere:
 *  - a fault or an interrupt with the preemption disable count (TLS + 0x100)
 *    set pins the thread (TLS + 0x102), unless another one is pinned on its
 *    core (kern_exception_handlers.cpp HandleException). A pinned thread may
 *    call SynchronizePreemptionState, and inside a user exception GetInfo and
 *    ReturnFromException; one that is not pinned anything but
 *    SynchronizePreemptionState, ReturnFromException only inside an exception,
 *    and nothing at all with the count set (kern_k_thread.cpp
 *    Set*SvcPermissions, kern_svc_handlers_asm.s). Anything else ends the
 *    process;
 *  - threads that share a core (KThread core): while one is pinned there, waiting
 *    or not, no other one runs but the one in the user exception
 *    (kern_k_scheduler.cpp UpdateHighestPriorityThreadsImpl);
 *  - one thread at a time is in a user exception; it resumes with x0..x8, lr,
 *    sp, pc and pstate from the frame, and the others as they were at the
 *    ReturnFromException;
 *  - an SVC clears x8..x17 and leaves x1..x7 with anything, and outside an
 *    exception the SIMD registers a function call may lose;
 *  - SetThreadActivity(Paused) waits for a pinned thread to let go, and a
 *    thread that lets go with a pause asked for stops there (a pause that
 *    waits for too long fails the test);
 *  - the memory SVCs check the whole range as the page table does, and the
 *    whole pages of a request's receive buffer are out of reach until its reply.
 *
 * What it does not do: priorities decide nothing (they are only kept, and looked
 * at by the tests), threads that share a core still run at the same time unless
 * one of them is pinned, and the exception goes to any of its waiters.
 *
 * Modes: "unit" (each kind of fault inside a section), "loop" (how often one
 * such fault pins the thread in a second: the freeze up to EVT166), "held" (a
 * count that stays set: pauses are refused while the thread may run, and work
 * again once it is clear that it does not), "locks <seconds>" (threads that
 * come together to one of the SDK's busy mutexes in a packed chunk: no lock
 * taken twice), "stress <seconds>" (threads that write and check their own words while a supervisor
 * packs, with a graphics service thread that is not paused by a pack pause), "aside" (a thread
 * without memory waits while others fault: how long does the exception slot hold them up), "card"
 * (chunks that come back from the SD card, with reads that fail, stop short or bring wrong bytes),
 * "reader" (while a thread reads the card, another's touch of a packed chunk keeps no fault out),
 * "batch" (pack pauses while threads read the card: none is lost), "crowd <seconds>" (more threads
 * than memory: a limit as the kernel has it, all of them waiting for memory at times, the supervisor
 * packing and dropping meanwhile; every word they wrote is checked), "cores" (threads that share a
 * core with one that is pinned: none stops for good, none calls what it may not).
 * "self <how> <build ID>": src/runtime/packtest.c, the same path as the console's boot runs it,
 * with a card or registers that go wrong as <how> says, and its mark in sdmc:/switch/ounce2nx
 * under the current directory.
 * "locks" and "stress" take "card" as a further word: then the store's pages go to a card and out
 * of memory meanwhile, reads and writes of it fail at times, and so do maps. */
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
#include "o2n/boot.h"
#include "o2n/commit_boot.h"
#include "o2n/gate.h"
#include "o2n/gfx.h"
#include "o2n/giveback.h"
#include "o2n/log.h"
#include "o2n/pack.h"
#include "o2n/reclaim.h"
#ifndef O2N_TEST_NO_CARD
#include "o2n/packcard.h"
#endif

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
#define CORES 3
#define OWN_PRIO 44 /* what the game gave every thread here */
typedef struct {
    pid_t tid;
    uint8_t *tls;
    _Atomic int state, pause_req, in_kernel, stopped, pinned, prio;
    int core;             /* 1 to CORES, or 0: it shares its core with nobody */
    _Atomic int migrated; /* the scheduler has just put it on that core, whoever is pinned there */
    bool game;            /* in o2n_gate_threads */
} KThread;
static KThread g_t[MAXT];
static _Atomic uint32_t g_nt;
static __thread KThread *me;
static KThread g_nobody; /* the main thread, the supervisor in most tests */
static _Atomic(KThread *) g_exc_owner; /* the thread in a user exception */
static _Atomic(KThread *) g_pin_on[CORES + 1]; /* KProcess::m_pinned_threads */
static uint32_t g_service; /* handle: index + 1 */

static KThread *self_of(void)
{
    return me ? me : &g_nobody;
}

static volatile uint16_t *tls16(uint8_t *tls)
{
    return (volatile uint16_t *)(tls + 0x100);
}

static void nap(long ns)
{
    struct timespec ts = {0, ns};
    nanosleep(&ts, NULL);
}

/* KProcess::PinCurrentThread, at a fault or an interrupt with the count set. */
static void k_pin(KThread *t)
{
    if (atomic_load(&t->pinned)) {
        return;
    }
    KThread *none = NULL;
    if (t->core && !atomic_compare_exchange_strong(&g_pin_on[t->core], &none, t)) {
        return; /* another one is pinned on this core */
    }
    atomic_store(&t->pinned, 1);
    tls16(t->tls)[1] = 1;
    for (uint32_t i = 0; t->core && i < atomic_load(&g_nt); i++) { /* the others there stop */
        if (&g_t[i] != t && g_t[i].core == t->core && atomic_load(&g_t[i].state) == RUN) {
            syscall(SYS_tgkill, getpid(), g_t[i].tid, SIGUSR1);
        }
    }
}

static void k_unpin(KThread *t)
{
    tls16(t->tls)[1] = 0;
    atomic_store(&t->pinned, 0);
    if (t->core) {
        atomic_store(&g_pin_on[t->core], NULL);
    }
}

/* Waits while the scheduler would not run this thread: another one of its core is
   pinned. */
static void core_wait(void)
{
    if (!me || !me->core || atomic_load(&me->migrated)) {
        return;
    }
    KThread *p;
    bool waited = false;
    while ((p = atomic_load(&g_pin_on[me->core])) != NULL && p != me &&
           atomic_load(&g_exc_owner) != me) {
        atomic_store(&me->state, WAITING);
        waited = true;
        nap(5000);
    }
    if (waited) {
        atomic_store(&me->state, RUN);
    }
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
    if (me && atomic_load(&me->in_kernel) == 1) {
        core_wait();
    }
    if (me && atomic_fetch_sub(&me->in_kernel, 1) == 1 && atomic_load(&me->pause_req)) {
        if (tls16(me->tls)[0] && !atomic_load(&me->stopped)) {
            k_pin(me); /* the interrupt that would pause it pins it */
        }
        if (!atomic_load(&me->pinned)) {
            park();
        }
    }
}

static void may_call(uint32_t n)
{
    k_enter(); /* it cannot have come this far on a core that is another's */
    k_leave();
    KThread *t = self_of();
    const bool exc = atomic_load(&g_exc_owner) == t, pinned = atomic_load(&t->pinned);
    const uint32_t count = tls16(t_tls)[0];
    if (pinned != (tls16(t_tls)[1] != 0)) {
        die("the interrupt flag is %u on a thread that is %spinned", tls16(t_tls)[1],
            pinned ? "" : "not ");
    }
    if (pinned && n != 0x36 && !(exc && (n == 0x28 || n == 0x29))) {
        die("svc 0x%x on a pinned thread %s an exception: the process dies", n,
            exc ? "in" : "outside");
    }
    /* KThread::SetUnpinnedSvcPermissions takes it from every other thread:
       EVT168 died at the first wait outside the exception (desc 0x301). */
    if (!pinned && n == 0x36) {
        die("SynchronizePreemptionState on a thread that is not pinned: the process dies");
    }
    if (n == 0x28 && !exc) {
        die("ReturnFromException outside an exception: the process dies");
    }
    if (!pinned && count) {
        die("svc 0x%x with the disable count at %u on a thread that is not pinned: the process "
            "dies",
            n, count);
    }
}

static void on_usr1(int sig) /* the interrupt of a pause request, or a timer's */
{
    (void)sig;
    int e = errno;
    if (me && !atomic_load(&me->in_kernel)) {
        if (tls16(me->tls)[0]) {
            k_pin(me);
        }
        if (!atomic_load(&me->pinned)) {
            core_wait();
            park();
        }
    }
    errno = e;
}

Result svcSetThreadActivity(Handle h, ThreadActivity a)
{
    may_call(0x32);
    if (!h || h > MAXT) {
        return 0xe401; /* InvalidHandle */
    }
    KThread *t = &g_t[h - 1];
    if (t == me) {
        return 0xf401; /* Busy */
    }
    if (a == ThreadActivity_Runnable) {
        atomic_store(&t->stopped, 0);
        return atomic_exchange(&t->pause_req, 0) ? 0 : 0xfa01; /* InvalidState: not paused */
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
                    (atomic_load(&t->state) == WAITING && atomic_load(&t->pinned));
         i++) {
        if (i % 16 == 0) {
            syscall(SYS_tgkill, getpid(), t->tid, SIGUSR1);
        }
        nap(10000);
        if (i > 1000000) {
            die("pausing thread %u never ends: %s (state %d, in the kernel %d, the exception is "
                "thread %ld's)",
                h - 1, atomic_load(&t->pinned) ? "it stays pinned" : "it runs",
                atomic_load(&t->state),
                atomic_load(&t->in_kernel),
                atomic_load(&g_exc_owner) ? (long)(atomic_load(&g_exc_owner) - g_t) : -1L);
        }
    }
    atomic_store(&t->stopped, 1); /* it does not run: no interrupt pins it any more */
    if (me) {
        atomic_store(&me->state, RUN);
        k_enter();
        k_leave();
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
static int64_t g_used;           /* pages mapped; under the page table lock */
static _Atomic int64_t g_limit;  /* at most that many, 0: no limit */
static _Atomic uint64_t g_limited;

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
    if ((a | size) & 0xfff || !size) {
        die("map of 0x%lx+0x%lx", (unsigned long)a, (unsigned long)size);
    }
    int left = atomic_load(&g_map_fails);
    while (left > 0 && !atomic_compare_exchange_weak(&g_map_fails, &left, left - 1)) {
    }
    if (left > 0) {
        return 0xd001;
    }
    int64_t need = 0;
    for (uint64_t p = a; p < a + size; p += 0x1000) {
        const int64_t k = page_of(p);
        need += k >= 0 && g_page[k] == P_NONE;
    }
    if (atomic_load(&g_limit) && g_used + need > atomic_load(&g_limit)) {
        atomic_fetch_add(&g_limited, 1);
        return 0x10801;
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
            g_used++;
        }
    }
    atomic_fetch_add(&g_maps, 1);
    return 0;
}

static _Atomic uint64_t g_ipc_lo, g_ipc_hi; /* a request in flight names this memory */

static uint32_t k_unmap(uint64_t a, uint64_t size)
{
    if (a < atomic_load(&g_ipc_hi) && a + size > atomic_load(&g_ipc_lo)) {
        die("unmap of 0x%lx, which a request in flight names", (unsigned long)a);
    }
    for (uint64_t p = a; p < a + size; p += 0x1000) {
        int64_t k = page_of(p);
        if (k < 0 || g_page[k] == P_LOCKED) {
            return 0xd401;
        }
    }
    munmap((void *)a, size);
    for (uint64_t p = a; p < a + size; p += 0x1000) {
        g_used -= g_page[page_of(p)] != P_NONE;
        g_page[page_of(p)] = P_NONE;
    }
    return 0;
}

Result svcSetMemoryPermission(void *addr, u64 size, u32 perm)
{
    may_call(0x02);
    uint64_t a = (uint64_t)addr;
    pt_lock();
    /* KPageTableBase::CheckMemoryState: one state and permission all over. */
    const int64_t k0 = page_of(a);
    for (uint64_t p = a; p < a + size; p += 0x1000) {
        int64_t k = page_of(p);
        if (k < 0 || (g_page[k] != P_RW && g_page[k] != P_R) || g_page[k] != g_page[k0]) {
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
    bool ok = k >= 0 && !g_alias;
    for (uint64_t i = 0; ok && i < size >> 12; i++) { /* the source all read-write */
        ok = page_of((uint64_t)src + (i << 12)) >= 0 && g_page[k + (int64_t)i] == P_RW;
    }
    if (!ok) {
        pt_unlock();
        return 0xd401;
    }
    if ((uint64_t)dst < STACKS || (uint64_t)dst + size > STACKS + STACKS_SIZE) {
        pt_unlock();
        return 0xdc01; /* InvalidMemoryRegion */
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

/* The next svcUnmapMemory of this thread takes until g_go is set: a restore stands
   there with the pack lock, the other threads running. */
static _Atomic(KThread *) g_slow;
static _Atomic int g_go, g_ran;

Result svcUnmapMemory(void *dst, void *src, u64 size)
{
    may_call(0x05);
    if (me && atomic_load(&g_slow) == me) {
        k_enter();
        atomic_store(&me->state, WAITING);
        atomic_store(&g_slow, NULL);
        while (!atomic_load(&g_go)) {
            nap(50000);
        }
        atomic_store(&me->state, RUN);
        k_leave();
    }
    pt_lock();
    int64_t k = page_of((uint64_t)src);
    for (uint64_t i = 0; i < size >> 12; i++) {
        if (k < 0 || g_alias != (uint64_t)dst || g_page[k + (int64_t)i] != P_LOCKED) {
            pt_unlock();
            return 0xd401;
        }
    }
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
    if (k < 0) { /* outside the address space: no error, but not free either */
        pt_unlock();
        mi->addr = addr & ~0xfffull;
        mi->size = 0x1000;
        mi->type = 0x10; /* Inaccessible */
        return 0;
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
    may_call(0x29);
    if (id0 == InfoType_TotalMemorySize) {
        *out = atomic_load(&g_limit) ? (u64)atomic_load(&g_limit) << 12 : 1ull << 40;
        return 0;
    }
    if (id0 == InfoType_UsedMemorySize) {
        pt_lock();
        *out = (u64)g_used << 12;
        pt_unlock();
        return 0;
    }
    *out = id0 == InfoType_StackRegionAddress ? STACKS : STACKS_SIZE;
    return 0;
}

Result svcGetThreadPriority(s32 *out, Handle h)
{
    may_call(0x0C);
    if (h != CUR_THREAD_HANDLE) {
        die("GetThreadPriority of another thread");
    }
    *out = atomic_load(&self_of()->prio);
    return 0;
}

Result svcSetThreadPriority(Handle h, u32 prio)
{
    may_call(0x0D);
    if (h != CUR_THREAD_HANDLE) {
        die("SetThreadPriority of another thread");
    }
    if (prio < 24 || prio > 59) { /* config/game.npdm.json */
        return 0xe001;
    }
    atomic_store(&self_of()->prio, (int)prio);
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
static _Atomic(KThread *) g_held_out; /* this thread does not get the exception yet */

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
    KThread *self = self_of();
    if (atomic_load(&g_exc_owner) == self) {
        die("a fault in the exception entry at pc 0x%lx, address 0x%lx", (unsigned long)m->pc,
            (unsigned long)si->si_addr);
    }
    if (tls16(t_tls)[0]) {
        k_pin(self);
    }
    k_enter();
    atomic_store(&self->state, WAITING);
    for (;;) {
        KThread *none = NULL;
        if (atomic_load(&g_held_out) != self &&
            atomic_compare_exchange_strong(&g_exc_owner, &none, self)) {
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
    for (int i = 1; i < 18; i++) { /* x1..x7: what the handler left */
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

static bool g_lose; /* a thread that has test_regs' values resumes with one wrong */

static void on_trap(int sig, siginfo_t *si, void *uc)
{
    (void)sig;
    (void)si;
    ucontext_t *u = uc;
    mcontext_t *m = &u->uc_mcontext;
    const uint32_t insn = *(const uint32_t *)m->pc, n = (insn >> 5) & 0xffff;
    KThread *self = self_of();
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
        if (g_lose && m->regs[21] == 0xa515 && m->regs[20] == 0xa514) {
            m->regs[20] = 0xbad;
        }
        atomic_store(&g_exc_owner, NULL);
        k_leave();
        return;
    case 0x36: /* SynchronizePreemptionState */
        k_unpin(self);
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
    case 0x34: /* WaitForAddress(addr, WaitIfEqual, value, ns): oom_wait */
        if (m->regs[1] != 2) {
            die("WaitForAddress of type %lu", (unsigned long)m->regs[1]);
        }
        if (__atomic_load_n((const int32_t *)m->regs[0], __ATOMIC_ACQUIRE) != (int32_t)m->regs[2]) {
            m->regs[0] = 0xfa01; /* InvalidState: the value moved before the wait */
            break;
        }
        /* With memory_wait_wake off nothing signals: it times out. */
        atomic_store(&self->state, WAITING);
        nap((int64_t)m->regs[3] > 200000 || (int64_t)m->regs[3] < 0 ? 200000 : (long)m->regs[3]);
        atomic_store(&self->state, RUN);
        m->regs[0] = 0xea01; /* TimedOut */
        break;
    case 0x35: /* SignalToAddress */
        die("SignalToAddress at 0x%lx: memory_wait_wake is off here",
            (unsigned long)m->pc);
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

/* Upstream's parts the entry reaches (RAM compression o2n/zram.h, heap
   aliases o2n/heapalias.h, helper threads for faults in a section
   o2n/pinfault.h, memory_wait_wake, the crash owner of crash.c), as boot.c
   leaves them with memory_pack on: off. The entry must take our paths, so
   reaching one of these functions fails the test (but o2n_pinned_fault in
   unit's case that turns the helpers on). */
uint64_t g_o2n_crash_owner, g_o2n_crash_parked;
uint64_t g_o2n_heap_delta;    /* no heap aliases: MapPhysicalMemory */
uint64_t g_o2n_zstack_top;    /* the stack o2n_heap_map_tramp's calls run on */
uint32_t g_o2n_oom_gen_seen;
uint8_t g_o2n_oom_wake;       /* memory_wait_wake off */
uint64_t g_o2n_oom_woken;
uint32_t o2n_zram_fault(uint64_t idx);
uint32_t o2n_heap_map(uint64_t g, uint64_t size);
uint32_t o2n_pinned_fault(const uint8_t *frame, uint32_t esr);
uint32_t o2n_zram_fault(uint64_t idx)
{
    die("o2n_zram_fault(%lu): RAM compression is off", (unsigned long)idx);
    return 2;
}
uint32_t o2n_heap_map(uint64_t g, uint64_t size)
{
    die("o2n_heap_map(0x%lx, 0x%lx): no heap aliases", (unsigned long)g, (unsigned long)size);
    return 2;
}
/* v0.1.6: gpu_map_first's hold (o2n/gpumap.h), never open here, and the heap
   alias map that takes the chunk's RAM compression word first. */
uint64_t g_o2n_gpu_first, g_o2n_gpu_first_held;
uint32_t o2n_heap_map_owned(uint64_t g, uint64_t size);
uint32_t o2n_heap_map_owned(uint64_t g, uint64_t size)
{
    die("o2n_heap_map_owned(0x%lx, 0x%lx): no heap aliases", (unsigned long)g,
        (unsigned long)size);
    return 2;
}
static _Atomic uint32_t g_pinned_ok, g_pinned_calls; /* unit's case with the helpers on */
uint32_t o2n_pinned_fault(const uint8_t *frame, uint32_t esr)
{
    (void)esr;
    if (!atomic_load(&g_pinned_ok)) {
        die("o2n_pinned_fault (far 0x%lx): upstream's helper threads are off",
            (unsigned long)*(const uint64_t *)(frame + 0x70));
    }
    atomic_fetch_add(&g_pinned_calls, 1);
    return 1; /* not served: the crash path */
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
    /* The report's first SVC would end the process without it. */
    if (atomic_load(&self_of()->pinned) || tls16(t_tls)[0]) {
        die("the crash path with the count at %u on a thread that is %spinned", tls16(t_tls)[0],
            atomic_load(&self_of()->pinned) ? "" : "not ");
    }
    if (!t_can) {
        die("crash path: pc 0x%lx far 0x%lx esr 0x%x", (unsigned long)f->pc,
            (unsigned long)f->far, f->esr);
    }
    atomic_fetch_add(&g_crashes, 1);
    /* The report ends the process; a run that goes on here is a new one,
       with no thread that owns a report (the entry's crash owner). */
    __atomic_store_n(&g_o2n_crash_owner, 0, __ATOMIC_RELEASE);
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
int32_t o2n_gate_own_priority(uint64_t *tid)
{
    may_call(0x25); /* GetThreadId */
    if (tid) {
        *tid = me ? (uint64_t)(me - g_t) + 1 : 99;
    }
    return me ? OWN_PRIO : -1;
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
int o2n_reclaim_read_up(void)
{
    return -1;
}
void o2n_reclaim_read_down(int was)
{
    (void)was;
}
void o2n_pause_unlock(void)
{
    __atomic_store_n(&g_plock, 0, __ATOMIC_RELEASE);
}
static const char *g_self_build; /* "self": the build's ID */
void o2n_log(int level, const char *fmt, ...)
{
    (void)level;
    /* packtest.c's: the console cuts longer ones. */
    if (g_self_build && !strncmp(fmt, "memory: ", 8)) {
        va_list ap;
        va_start(ap, fmt);
        if (vsnprintf(NULL, 0, fmt, ap) + 2 >= O2N_LOG_LINE_MAX) { /* "I " before it */
            die("a log line is too long: %.60s", fmt);
        }
        va_end(ap);
    }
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
/* The SD card: a file of the store's size, with a thread's message buffer
   overwritten by every read (the request and its reply are built there), and
   reads and writes that take a while and go wrong at the rates set. */
static uint64_t g_card_size;
#ifndef O2N_TEST_NO_CARD
static bool g_page_mode; /* memory_pack_card_read = page, readahead 3 */
static uint8_t *g_card;
static _Atomic uint32_t g_bad_reads, g_wrong_reads, g_short_reads, g_bad_writes; /* one in n */
static _Atomic uint64_t g_creads, g_cwrites, g_cfails;
static _Atomic uint32_t g_dice = 1;
static _Atomic long g_read_ns = 150000;

static bool one_in(uint32_t n)
{
    uint32_t v = atomic_fetch_add(&g_dice, 0x9e3779b9u) * 2654435761u;
    return n && (v >> 7) % n == 0;
}

void o2n_packcard_set(uint32_t mib)
{
    (void)mib;
}
uint64_t o2n_packcard_start(void)
{
    if (g_card_size) {
        g_card = malloc(g_card_size);
        memset(g_card, 0xCC, g_card_size); /* an earlier run's */
    }
    return g_card_size;
}
void o2n_packcard_hurry(bool on)
{
    (void)on;
}
uint32_t o2n_packcard_write(uint64_t off, const void *from, uint32_t size)
{
    may_call(0x21);
    static uint8_t was[2 << 20];
    if (size > sizeof(was) || off + size > g_card_size || (off | size) % CH) {
        die("card write 0x%lx+0x%x", (unsigned long)off, size);
    }
    atomic_store(&g_ipc_lo, (uint64_t)from);
    atomic_store(&g_ipc_hi, (uint64_t)from + size);
    memcpy(was, from, size);
    k_enter();
    nap(400000);
    k_leave();
    if (memcmp(was, from, size)) {
        die("the store changed at 0x%lx while it was written to the card", (unsigned long)from);
    }
    atomic_store(&g_ipc_hi, 0);
    atomic_fetch_add(&g_cwrites, 1);
    if (one_in(g_bad_writes)) { /* torn: half of it is there */
        memcpy(g_card + off, was, size / 2);
        atomic_fetch_add(&g_cfails, 1);
        return 0x1234;
    }
    memcpy(g_card + off, was, size);
    return 0;
}
#ifndef O2N_TEST_NO_WRITEV
/* memory_pack_card_layout = log: entries one after the other in the file, each
   written as above (the real one gathers them). */
static uint64_t g_cwritev, g_cwritev_entries;
uint32_t o2n_packcard_writev(const O2nPackcardIo *v, uint32_t n)
{
    g_cwritev++;
    g_cwritev_entries += n;
    for (uint32_t k = 0; k < n; k++) {
        const uint32_t rc = o2n_packcard_write(v[k].off, v[k].from, v[k].size);
        if (rc) {
            return rc;
        }
    }
    return 0;
}
void o2n_packcard_io_stats(O2nPackcardIoStats *t)
{
    *t = (O2nPackcardIoStats){.ios = g_cwritev_entries};
}
#endif
uint32_t o2n_packcard_read(uint64_t off, void *to, uint32_t size, uint64_t *got)
{
    may_call(0x21);
#ifndef O2N_TEST_NO_OVER
    if (me && atomic_load(&g_exc_owner) != me && atomic_load(&me->prio) >= OWN_PRIO) {
        die("a card read outside the exception at the thread's own priority");
    }
#endif
    if (off + size > g_card_size || off % 512 || size % 512 || !size) {
        die("card read 0x%lx+0x%x", (unsigned long)off, size);
    }
    memset(t_tls, 0xA5, 0x100);
    /* KPageTableBase::SetupForIpcClient */
    const uint64_t wlo = ((uint64_t)to + 0xfff) & ~0xfffull, whi = ((uint64_t)to + size) & ~0xfffull;
    if (wlo < whi) {
        mprotect((void *)wlo, whi - wlo, PROT_NONE);
    }
    k_enter();
    if (me) {
        atomic_store(&me->state, WAITING);
    }
    nap(atomic_load(&g_read_ns));
    if (wlo < whi) {
        mprotect((void *)wlo, whi - wlo, PROT_READ | PROT_WRITE);
    }
    if (me) {
        atomic_store(&me->state, RUN);
    }
    k_leave();
    atomic_fetch_add(&g_creads, 1);
    *got = size;
    if (one_in(g_bad_reads)) {
        atomic_fetch_add(&g_cfails, 1);
        return 0x1234;
    }
    memcpy(to, g_card + off, size);
    if (one_in(g_wrong_reads)) {
        atomic_fetch_add(&g_cfails, 1);
        ((uint8_t *)to)[size / 3] ^= 0x10;
    } else if (one_in(g_short_reads)) {
        atomic_fetch_add(&g_cfails, 1);
        *got = size / 2;
    }
    return 0;
}
#else
#define o2n_oom_tries() O2N_COMMIT_OOM_TRIES
#endif

static const O2nGbOps k_gb = {o2n_commit_svc_unmap, o2n_commit_svc_map, o2n_safe_all_zero,
                              o2n_pack_restore_range};
/* gate.c's o2n_commit_oom_wait (commit_boot.c) with memory_wait_wake off:
   oom_gen never moves, so each wait times out after 5 ms and counts as a
   try. */
static void gate_wait(void)
{
    __atomic_store_n(&g_o2n_commit.oom_want, 1, __ATOMIC_RELEASE);
    __atomic_add_fetch(&g_o2n_commit.oom_waits, 1, __ATOMIC_RELAXED);
    svcSleepThread((s64)O2N_COMMIT_OOM_WAIT_NS);
}

uint32_t o2n_gate_commit(uint64_t addr, uint64_t size)
{
    uint32_t rc = o2n_gb_back(&g_o2n_gb, addr, size, &k_gb);
    for (uint32_t t = 0; o2n_commit_rc_waits(rc) && t < o2n_oom_tries(); t++) {
        gate_wait();
        rc = o2n_gb_back(&g_o2n_gb, addr, size, &k_gb);
    }
    if (rc) {
        return rc;
    }
    uint64_t chunk = 0;
    rc = o2n_commit_try_range(&g_o2n_commit, addr, size, &chunk);
    for (uint32_t t = 0; o2n_commit_rc_waits(rc) && t < o2n_oom_tries(); t++) {
        gate_wait();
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
    KThread *k = t ? t : &g_nobody;
    k->tid = (pid_t)syscall(SYS_gettid);
    k->tls = t_tls;
    atomic_store(&k->prio, OWN_PRIO);
    if (t) {
        me = t;
        atomic_store(&t->state, RUN);
    }
}

static void prio_check(const char *who)
{
    if (atomic_load(&self_of()->prio) != OWN_PRIO) {
        die("%s: the thread is left at priority %d", who, atomic_load(&self_of()->prio));
    }
}

/* Its last act: a pause that comes after this finds it gone, and none that comes
   in between leaves it marked as running. */
static void thread_out(void)
{
    prio_check("a thread's end");
    sigset_t all;
    sigfillset(&all);
    pthread_sigmask(SIG_BLOCK, &all, NULL);
    atomic_store(&me->state, GONE);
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
#ifndef O2N_TEST_NO_OVER
    o2n_pack_section_over(); /* gate.c, after it */
#endif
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

/* Each thread's message buffer holds bytes of its own all the time: nothing
   the runtime does under a fault may change them. */
static void msg_fill(void)
{
    memset(t_tls, 0x40 + (int)(me ? me - g_t : 0), 0x100);
}

static void msg_check(const char *who)
{
    for (int i = 0; i < 0x100; i++) {
        if (t_tls[i] != 0x40 + (int)(me ? me - g_t : 0)) {
            die("%s: the thread's message buffer changed at +0x%x", who, i);
        }
    }
    prio_check(who);
}

/* Interrupts as a timer's, on any thread at any moment: one that stands in a
   section is pinned by it. */
static void *ticker(void *arg)
{
    (void)arg;
    uint32_t i = 0;
    for (;;) {
        nap(150000);
        const uint32_t nt = atomic_load(&g_nt);
        KThread *t = &g_t[nt ? i++ % nt : 0];
        if (nt && atomic_load(&t->state) == RUN && t->tid) {
            syscall(SYS_tgkill, getpid(), t->tid, SIGUSR1);
        }
    }
    return NULL;
}

/* Threads 0 to n - 1 on the three cores, with interrupts. */
static void on_cores(uint32_t n)
{
    for (uint32_t i = 0; i < n; i++) {
        g_t[i].core = 1 + (int)(i % CORES);
    }
    pthread_t t;
    pthread_create(&t, NULL, ticker, NULL);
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
    for (int k = 0; k < 3; k++) {
        uint32_t c0 = atomic_load(&g_crashes);
        if (!sigsetjmp(t_recover, 1)) {
            if (k == 1) {
                atomic_store(&g_map_fails, 1 << 30);
            }
            section_in();
            if (k == 2) {
                asm volatile(".inst 0" : : : "memory");
            }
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
               k == 2 ? "an undefined instruction"
               : k    ? "a map that always fails"
                      : "an address of nobody's",
               (unsigned long)g_o2n_unpin_count);
    }
#ifndef O2N_TEST_NO_UPSTREAM
    /* A fault in a section goes to upstream's helper threads (o2n/pinfault.h)
       only when boot.c started them (g_o2n_pin_helpers): on, the entry hands
       it to o2n_pinned_fault (here not served: the crash path), and our
       unpin path never sees it; off, as everywhere else here, it is ours. */
    {
        static uint8_t zstack[0x4000] __attribute__((aligned(16)));
        g_o2n_zstack_top = (uint64_t)(uintptr_t)(zstack + sizeof(zstack));
        const uint64_t u0 = g_o2n_unpin_count;
        const uint32_t c0 = atomic_load(&g_crashes);
        atomic_store(&g_pinned_ok, 1);
        g_o2n_pin_helpers = 1;
        if (!sigsetjmp(t_recover, 1)) {
            section_in();
            *(volatile uint64_t *)(LAZY + 60 * CH) = 1;
            die("no crash");
        }
        g_o2n_pin_helpers = 0;
        atomic_store(&g_pinned_ok, 0);
        CHECK(atomic_load(&g_pinned_calls) == 1 && atomic_load(&g_crashes) == c0 + 1 &&
              g_o2n_unpin_count == u0);
        tls16(t_tls)[0] = 0;
        if (tls16(t_tls)[1]) {
            svc36();
        }
        printf("with upstream's helper threads on, a fault in a section went to them\n");
        in_section_regs(LAZY + 61 * CH, "with them off again, a lazy chunk never mapped");
    }
#endif
    CHECK(!g_o2n_oom_woken && !g_o2n_crash_parked);
    t_can = false;
    o2n_pack_log(true);
    printf("unit passed\n");
}

/* ---- a thread that waits for memory */

#ifndef O2N_TEST_NO_CARD
extern uint64_t g_o2n_aside_count;
#endif
static _Atomic int g_step;
static const char *_Atomic g_waited_bad;

static void *waits_thread(void *arg)
{
    const uint64_t *a = arg;
    thread_in(&g_t[0]);
    msg_fill();
    for (int k = 0; a[k]; k++) {
        while (atomic_load(&g_step) != 2 * k + 1) {
            nap(20000);
        }
        t_can = true;
        if (sigsetjmp(t_recover, 1)) {
            atomic_store(&g_waited_bad, "went to the crash path");
            atomic_store(&g_step, -1);
            return NULL;
        }
        o2n_commit_test_regs(a[k]); /* finds no memory */
        t_can = false;
        const char *bad = regs_of(a[k]);
        CHECK(!tls16(t_tls)[0] && !tls16(t_tls)[1]);
        msg_check("waits");
        if (bad) {
            die("waits %d: %s", k, bad);
        }
        atomic_store(&g_step, 2 * k + 2);
    }
    return NULL;
}

/* The supervisor here is the main thread: it reads unmapped memory (as its
   status lines did) while the other thread finds none, and gives it some only
   after that. Up to EVT167 the read came back once the wait was over, which
   ended in the crash path. */
static void aside(void)
{
    const uint64_t lazy = LAZY + 5 * CH, own = OWN + 9 * CH, out = OWN + 20 * CH,
                   hole = LAZY + 7 * CH;
    fill_pat(lazy);
    fill_pat(own);
    *(volatile uint64_t *)hole = 1;
    CHECK(pack_one(lazy) && pack_one(own) && o2n_gb_give(&g_o2n_gb, out, CH, &k_gb) == CH);
    /* pages of a mapped chunk a reclaim gave back */
    CHECK(!o2n_commit_svc_unmap(hole, 0x8000));
    __atomic_fetch_or(&g_o2n_commit.holes[0], 1ull << 7, __ATOMIC_RELEASE);
    static uint64_t where_[6];
    where_[0] = LAZY + 30 * CH; /* never mapped */
    where_[1] = hole;
    where_[2] = out;
    where_[3] = lazy;
    where_[4] = own;
    static const char *const what[] = {"a chunk never mapped", "a hole", "an own chunk given back",
                                       "a packed lazy chunk", "a packed own chunk"};
#ifndef O2N_TEST_NO_CARD
    g_o2n_commit.oom_aside = 1;
    g_o2n_commit.oom_tries = 1u << 30;
#endif
    g_t[0].game = true;
    atomic_store(&g_t[0].state, WAITING);
    atomic_store(&g_nt, 1);
    pthread_t t;
    pthread_create(&t, NULL, waits_thread, where_);
    double worst = 0;
    for (int k = 0; k < 5; k++) {
        const uint64_t w0 = __atomic_load_n(&g_o2n_commit.oom_waits, __ATOMIC_RELAXED);
        atomic_store(&g_map_fails, 1 << 30);
        atomic_store(&g_step, 2 * k + 1);
        while (__atomic_load_n(&g_o2n_commit.oom_waits, __ATOMIC_RELAXED) < w0 + 3) {
            nap(50000);
        }
        for (int i = 0; i < 20; i++) {
            const u64 t0 = armGetSystemTick();
            CHECK(o2n_safe_all_zero((void *)(LAZY + 200 * CH), 64) == -1);
            const double ms = (double)armTicksToNs(armGetSystemTick() - t0) / 1e6;
            worst = ms > worst ? ms : worst;
            nap(100000);
        }
        printf("aside: the thread waits at %s; a read of unmapped memory comes back after at most "
               "%.1f ms\n",
               what[k], worst);
        if (atomic_load(&g_step) < 0) {
            printf("aside FAILED: the thread that waited %s\n", atomic_load(&g_waited_bad));
            exit(3);
        }
        CHECK(atomic_load(&g_step) == 2 * k + 1);
        atomic_store(&g_map_fails, 0);
        while (atomic_load(&g_step) == 2 * k + 1) {
            nap(50000);
        }
        CHECK(atomic_load(&g_step) == 2 * k + 2);
    }
    pthread_join(t, NULL);
    for (uint64_t a = lazy + 0x400; a < lazy + CH; a += 8) { /* past the registers' dump */
        CHECK(*(volatile uint64_t *)a == pat(a));
        CHECK(*(volatile uint64_t *)(a - lazy + own) == pat(a - lazy + own));
    }
    CHECK(worst < 50);
#ifndef O2N_TEST_NO_CARD
    CHECK(g_o2n_aside_count >= 5);
    /* In vain: the crash path, once the wait is over, and no thread that goes
       round for good. */
    g_o2n_commit.oom_tries = 500;
    atomic_store(&g_map_fails, 1 << 30);
    t_can = true;
    const uint32_t c0 = atomic_load(&g_crashes);
    if (!sigsetjmp(t_recover, 1)) {
        *(volatile uint64_t *)(LAZY + 50 * CH) = 1;
        die("no crash");
    }
    t_can = false;
    CHECK(atomic_load(&g_crashes) == c0 + 1 && !g_o2n_commit.oom_aside);
    atomic_store(&g_map_fails, 0);
#ifndef O2N_TEST_NO_BATCH
    /* The shortage is over: the next one waits outside the exception again. */
    o2n_oom_over();
    CHECK(g_o2n_commit.oom_aside == 1);
    const uint64_t a0 = g_o2n_aside_count;
    atomic_store(&g_map_fails, 20);
    *(volatile uint64_t *)(LAZY + 51 * CH) = 1;
    CHECK(g_o2n_aside_count == a0 + 1 && !atomic_load(&g_map_fails));
    g_o2n_commit.oom_tries = 0; /* neither switch: never */
    o2n_oom_over();
    CHECK(!g_o2n_commit.oom_aside);
#endif
#endif
    o2n_pack_log(true);
    printf("aside passed\n");
}

/* ---- chunks that come back from the card */

#ifdef O2N_TEST_NO_BATCH /* the sources before o2n_pack_batch_begin */
#define SLOTS 32
#define BATCH_BEGIN() false
#define BATCH_END() ((void)0)
#else
#define SLOTS 64 /* commit_asm.s UNPIN_SLOTS */
#define BATCH_BEGIN() o2n_pack_batch_begin()
#define BATCH_END() o2n_pack_batch_end()
#endif

#ifndef O2N_TEST_NO_CARD
/* Packs the chunk, has the store's pages written, and unmaps them. */
static void to_card(uint64_t chunk)
{
    nap(300000000); /* past its back-off */
    CHECK(pack_one(chunk));
    while (o2n_pack_card_write(true)) {
    }
    nap(10000000); /* 10 s: settled, whatever the pages hold */
    while (o2n_pack_card_write(true)) {
    }
    CHECK(o2n_pack_card_drop(1ull << 30));
}

/* A chunk that does not compress. */
static uint64_t raw_word(uint64_t a)
{
    const uint64_t v = (a + 0x1234567) * 0x9e3779b97f4a7c15ull;
    return v ^ v >> 29;
}

static void fill_raw(uint64_t chunk)
{
    for (uint64_t a = chunk; a < chunk + CH; a += 8) {
        *(volatile uint64_t *)a = raw_word(a);
    }
}

static bool good_raw(uint64_t chunk)
{
    for (uint64_t a = chunk; a < chunk + CH; a += 8) {
        if (*(volatile uint64_t *)a != raw_word(a)) {
            return false;
        }
    }
    return true;
}

#ifndef O2N_TEST_NO_RAW
/* Chunks that do not compress: whole in the store, in memory and on the card, in
   the lazy heap and in the game's own memory; a discard and a cancel free them. */
static void raw_unit(void)
{
    uint64_t lz, ow, st0, st1;
    o2n_pack_bytes(&lz, &ow, &st0);
    const uint64_t a = LAZY + 130 * CH, b = OWN + 30 * CH;
    for (uint64_t i = 0; i < 6; i++) {
        fill_raw(a + i * CH);
        fill_raw(b + i * CH);
        CHECK(pack_one(a + i * CH) && o2n_pack_is_raw(a + i * CH));
        CHECK(pack_one(b + i * CH) && o2n_pack_is_raw(b + i * CH));
    }
    const uint64_t r0 = atomic_load(&g_creads);
    CHECK(good_raw(a) && good_raw(b) && atomic_load(&g_creads) == r0); /* from memory */
    o2n_pack_card_hurry(true);
    nap(10000000);
    while (o2n_pack_card_write(true)) {
    }
    o2n_pack_card_hurry(false);
    CHECK(o2n_pack_card_drop(1ull << 30) >= 10 * CH);
    for (uint64_t i = 1; i < 5; i++) {
        CHECK(good_raw(a + i * CH) && good_raw(b + i * CH));
        msg_check("a chunk that does not compress");
    }
    /* (Whole pages with three more: neighbours come in the same read.) */
    CHECK(g_page_mode ? atomic_load(&g_creads) <= r0 + 8 && atomic_load(&g_creads) > r0
                      : atomic_load(&g_creads) == r0 + 8);
    o2n_pack_discard(a + 5 * CH);
    CHECK(*(volatile uint64_t *)(a + 5 * CH + 8) == 0);
    in_section_regs(b + 5 * CH, "a chunk that does not compress, on the card");
    uint64_t h;
    const uint64_t c = LAZY + 140 * CH;
    fill_raw(c);
    (void)o2n_pack_prepare(c, &h);
    nap(7000000);
    CHECK(o2n_pack_prepare(c, &h) == 1 && !o2n_pack_is_raw(LAZY + 141 * CH));
    *(volatile uint64_t *)c = 5;
    CHECK(!o2n_pack_commit(c, h));
    o2n_pack_cancel(c);
    o2n_pack_bytes(&lz, &ow, &st1);
    CHECK(*(volatile uint64_t *)(c + 8) == raw_word(c + 8) && !lz && !ow);
    printf("card: chunks that do not compress came back whole (%lu KiB of store then, %lu before)\n",
           (unsigned long)(st1 >> 10), (unsigned long)(st0 >> 10));
}
#endif

static void card_unit(void)
{
    const uint64_t many = 40;
    msg_fill();
    g_o2n_commit.oom_aside = 1;
    g_o2n_commit.oom_tries = 4000;
    for (uint64_t i = 0; i < many; i++) { /* enough blobs for some to go over a page's end */
        fill_pat(LAZY + (60 + i) * CH);
        CHECK(pack_one(LAZY + (60 + i) * CH));
    }
    uint64_t lz, ow, st0, st1;
    o2n_pack_bytes(&lz, &ow, &st0);
    nap(10000000);
    uint64_t wrote = 0, n;
    while ((n = o2n_pack_card_write(true)) != 0) {
        wrote += n;
    }
    const uint64_t dropped = o2n_pack_card_drop(1ull << 30);
    o2n_pack_bytes(&lz, &ow, &st1);
    printf("card: %lu KiB packed in %lu KiB of store; %lu KiB written, %lu KiB given back, %lu KiB "
           "left (the empty pages)\n",
           (unsigned long)(lz >> 10), (unsigned long)(st0 >> 10), (unsigned long)(wrote >> 10),
           (unsigned long)(dropped >> 10), (unsigned long)(st1 >> 10));
    CHECK(wrote == dropped && dropped && st0 - st1 == dropped);
    const uint64_t r0 = atomic_load(&g_creads);
    for (uint64_t i = 0; i < many; i++) {
        CHECK(good_pat(LAZY + (60 + i) * CH));
        msg_check("card");
    }
    if (g_page_mode) { /* pages come back whole, a run at a time: fewer reads than chunks */
        CHECK(atomic_load(&g_creads) > r0 && atomic_load(&g_creads) < r0 + many);
        printf("card: %lu chunks back in %lu reads (whole pages)\n", (unsigned long)many,
               (unsigned long)(atomic_load(&g_creads) - r0));
    } else {
        CHECK(atomic_load(&g_creads) >= r0 + many);
    }
#ifndef O2N_TEST_NO_RAW
    raw_unit();
#endif

    /* A touch, with every register; inside a section; own memory. */
    const uint64_t p = LAZY + 5 * CH, q = OWN + 9 * CH;
    fill_pat(p);
    fill_pat(q);
    to_card(p);
    o2n_commit_test_regs(p);
    CHECK(!regs_of(p));
    msg_check("a touch");
    to_card(q);
    o2n_commit_test_regs(q);
    CHECK(!regs_of(q));
    to_card(q);
    in_section_regs(q, "a chunk on the card, of the game's own memory");
    msg_check("in a section");
    to_card(p);
    CHECK(!o2n_pack_restore_range(p, 8) && good_pat(p + 0) == false); /* an SVC names it */
    for (uint64_t a = p + 0x400; a < p + CH; a += 8) {
        CHECK(*(volatile uint64_t *)a == pat(a));
        CHECK(*(volatile uint64_t *)(a - p + q) == pat(a - p + q));
    }

    /* No slot to wait in: read in the exception. */
    extern uint8_t g_o2n_unpin_slots[];
    to_card(p);
    for (int i = 0; i < SLOTS; i++) {
        *(volatile uint64_t *)(g_o2n_unpin_slots + 256 * i) = 1;
    }
    const uint64_t a0 = g_o2n_aside_count;
    CHECK(*(volatile uint64_t *)(p + 0x400) == pat(p + 0x400) && g_o2n_aside_count == a0);
    msg_check("in the exception");
    for (int i = 0; i < SLOTS; i++) {
        *(volatile uint64_t *)(g_o2n_unpin_slots + 256 * i) = 0;
    }

    /* Reads that fail, stop short or bring wrong bytes, and maps that fail. */
    atomic_store(&g_bad_reads, 2);
    atomic_store(&g_wrong_reads, 2);
    atomic_store(&g_short_reads, 2);
    for (int i = 0; i < 3; i++) {
        const uint64_t c = LAZY + (110 + (uint64_t)i) * CH;
        fill_pat(c);
        to_card(c);
        atomic_store(&g_map_fails, 7);
        CHECK(good_pat(c));
        msg_check("bad reads");
    }
    CHECK(atomic_load(&g_cfails) > 0);
    printf("card: %lu of %lu reads went wrong, every chunk came back whole\n",
           (unsigned long)atomic_load(&g_cfails), (unsigned long)atomic_load(&g_creads));

    /* A failed write leaves the page in memory. */
    atomic_store(&g_bad_reads, 0);
    atomic_store(&g_wrong_reads, 0);
    atomic_store(&g_short_reads, 0);
    atomic_store(&g_bad_writes, 1);
    const uint64_t d = LAZY + 120 * CH;
    fill_pat(d);
    CHECK(pack_one(d));
    nap(10000000);
    CHECK(!o2n_pack_card_write(true));
    atomic_store(&g_bad_writes, 0);
    const uint64_t r1 = atomic_load(&g_creads);
    (void)o2n_pack_card_drop(1ull << 30);
    CHECK(good_pat(d) && atomic_load(&g_creads) == r1);

    /* The file is overwritten: the chunk never comes back wrong. */
    to_card(LAZY + 111 * CH);
    memset(g_card, 0, g_card_size);
    t_can = true;
    const uint32_t c0 = atomic_load(&g_crashes);
    if (!sigsetjmp(t_recover, 1)) {
        (void)*(volatile uint64_t *)(LAZY + 111 * CH);
        die("a lost chunk was read");
    }
    t_can = false;
    CHECK(atomic_load(&g_crashes) == c0 + 1);
    o2n_pack_log(true);
    printf("card passed\n");
}
#endif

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
    section_in();
    k_pin(me); /* now pinned in a section, running */
    while (atomic_load(&g_go) < 3) {
        sched_yield();
    }
    section_out();
    thread_out();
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

/* Where writer id's word of chunk c is. */
static uint64_t word_at(uint32_t c, uint32_t id)
{
    uint64_t a = (c < NCH ? LAZY + c * CH : OWN + (c - NCH) * CH) + id * 8 +
                 (c * 4096ull + id * 640) % 0xf000;
    a &= ~63ull;
    return a + id * 8;
}

/* With a card one chunk in four does not compress: all its words but the writers'
   hold noise, which must be there to the end. */
static void noise(bool check)
{
#if !defined(O2N_TEST_NO_CARD) && !defined(O2N_TEST_NO_RAW)
    if (!g_card_size) {
        return;
    }
    for (uint32_t c = 1; c < 2 * NCH - 32; c += 4) {
        if (c >= ZF0 && c < NCH) {
            continue;
        }
        const uint64_t chunk = c < NCH ? LAZY + c * CH : OWN + (c - NCH) * CH;
        for (uint64_t a = chunk; a < chunk + CH; a += 8) {
            bool theirs = false;
            for (uint32_t id = 0; id < WRITERS; id++) {
                theirs |= a == word_at(c, id);
            }
            if (theirs) {
                continue;
            }
            if (!check) {
                *(volatile uint64_t *)a = raw_word(a);
            } else if (*(volatile uint64_t *)a != raw_word(a)) {
                die("a chunk that does not compress reads 0x%lx at 0x%lx",
                    (unsigned long)*(volatile uint64_t *)a, (unsigned long)a);
            }
        }
    }
#else
    (void)check;
#endif
}

static void *writer(void *arg)
{
    const uint32_t id = (uint32_t)(uintptr_t)arg;
    thread_in(&g_t[id]);
    if (!id) {
        noise(false);
    }
    uint32_t s = 0x1234567u * (id + 1), base = 0;
    uint64_t *last = calloc(2 * NCH, 8);
    msg_fill();
    for (uint64_t n = 1; !atomic_load(&g_stop); n++) {
        if (n % 400 == 0) {
            msg_check("writer");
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
        const uint64_t a = word_at(c, id);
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
    if (!id) {
        noise(true);
    }
    thread_out();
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
    thread_out();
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
    thread_out();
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

static _Atomic uint64_t g_asked_back;

/* The supervisor: prepares cold chunks, then packs them with the game's
   threads paused (not the service). With a card it writes the store there and
   takes its memory back, at times all of it, and maps fail now and then. */
static void supervise(double secs)
{
    u64 t0 = armGetSystemTick();
    uint64_t cur = 0;
    uint32_t s = 5;
    while (armTicksToNs(armGetSystemTick() - t0) < (u64)(secs * 1e9)) {
        (void)s;
#ifndef O2N_TEST_NO_CARD
        if (g_card_size) {
            o2n_pack_set_burst(rnd(&s) % 2);
            (void)o2n_pack_card_write(rnd(&s) % 2);
            if (rnd(&s) % 8 == 0) {
                atomic_fetch_add(&g_asked_back,
                                 o2n_pack_card_drop(rnd(&s) % 3 ? CH * (rnd(&s) % 64) : 1u << 30));
            }
            if (rnd(&s) % 16 == 0) {
                atomic_store(&g_map_fails, (int)(rnd(&s) % 30));
            }
        }
#endif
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
        const bool batch = BATCH_BEGIN();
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
        if (batch) {
            BATCH_END();
        }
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

/* locks_on_card: not 0 in the locks test, the chunks of locks that were on the
   card only when their threads came to them (all in sections: none of those
   faults counts as one that waited aside). */
static void card_sum(uint32_t locks_on_card)
{
    (void)locks_on_card;
#ifndef O2N_TEST_NO_CARD
    if (g_card_size) {
        printf("with the card: %lu writes, %lu reads, %lu of both went wrong, %lu MiB of store given "
               "back, %lu faults waited outside the exception\n",
               (unsigned long)g_cwrites, (unsigned long)g_creads, (unsigned long)g_cfails,
               (unsigned long)(g_asked_back >> 20), (unsigned long)g_o2n_aside_count);
        if (locks_on_card ? g_creads < locks_on_card
                          : !g_creads || !g_cfails || !g_o2n_aside_count || !g_asked_back) {
            die("the card was not tested (%u chunks of locks were on it)", locks_on_card);
        }
    }
#endif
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
    on_cores(n);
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
    card_sum(0);
}

/* ---- locks: the SDK's busy mutex (taken with the count set, as its code has
   it), in chunks that get packed, by threads that come to one lock together
   after it went cold. Each lock guards a count in a chunk of its own. A lock
   taken twice, or a write that a restore covers, makes the sums wrong.
   Two locks at once only in a thread that has its core to itself: one that
   spins for the second has its count set all the time, so once an interrupt
   pins it, it keeps its core for good if the lock's owner is a thread of that
   core. Here those two run side by side; on a console the owner is pinned when
   it is interrupted in its section, and the other one does not run. */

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

static bool alone_on_core(uint32_t id)
{
    for (uint32_t i = 0; i < LOCKERS; i++) {
        if (i != id && g_t[i].core == g_t[id].core) {
            return false;
        }
    }
    return true;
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
        /* In order: they never wait for each other. */
        const bool two = k < o && rnd(&s) % 3 == 0 && alone_on_core(id);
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
    thread_out();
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
    on_cores(LOCKERS);
    for (uint32_t k = 0; k < NLOCK; k++) { /* something to bring back around them */
        fill_pat(LAZY + (100 + k) * CH);
        atomic_store(lock_of(k), 0);
        *(volatile uint64_t *)(LAZY + (120 + k) * CH + 0x80) = 0;
    }
    for (uint32_t i = 0; i < LOCKERS; i++) {
        pthread_create(&th[i], NULL, locker, (void *)(uintptr_t)i);
    }
    uint32_t on_card = 0;
#ifndef O2N_TEST_NO_CARD
    /* A lock that comes back in a section is never packed again, so its one
       time is from the card: packed, written and dropped before anybody comes. */
    if (g_card_size) {
        nap(50000000);
        supervise(2);
        for (uint32_t i = 0; i < 4000 && o2n_pack_card_write(true) + 1; i++) {
            nap(1000000);
        }
        atomic_fetch_add(&g_asked_back, o2n_pack_card_drop(1u << 30));
        for (uint32_t k = 0; k < 2 * NLOCK; k++) {
            const uint64_t c = LAZY + (k < NLOCK ? 100 + k : 120 + k - NLOCK) * CH;
            on_card += (g_o2n_pack_bits[(c - LAZY) / CH / 64] >> ((c - LAZY) / CH % 64)) & 1;
        }
        printf("locks: %u of %u chunks of locks and counts are packed, %lu MiB of store given back\n",
               on_card, 2 * NLOCK, (unsigned long)(g_asked_back >> 20));
    }
#endif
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
    card_sum(on_card ? on_card : 1);
    _exit(bad ? 1 : 0);
}

#ifndef O2N_TEST_NO_CARD
/* ---- the card while others need memory */

static void *touch_thread(void *arg)
{
    const uint64_t *a = arg; /* the thread's place, then chunks of fill_pat, 0 */
    thread_in(&g_t[a[0]]);
    msg_fill();
    for (int k = 1; a[k]; k++) {
        if (!good_pat(a[k])) {
            die("chunk 0x%lx came back wrong", (unsigned long)a[k]);
        }
    }
    msg_check("touch");
    atomic_fetch_add(&g_ran, 1);
    thread_out();
    return NULL;
}

/* One thread reads its chunk from a slow card; another touches a chunk that is
   packed in memory. That one waits for the first (one restore at a time), but
   outside the exception: the main thread's reads of unmapped memory, which need
   the exception too, do not wait. */
static void reader(void)
{
    static uint64_t a[3] = {0, LAZY + 5 * CH, 0}, b[3] = {1, LAZY + 6 * CH, 0};
    g_o2n_commit.oom_aside = 1;
    g_o2n_commit.oom_tries = 4000;
    fill_pat(a[1]);
    fill_pat(b[1]);
    to_card(a[1]);
    CHECK(pack_one(b[1]));
    atomic_store(&g_read_ns, 90000000);
    for (int i = 0; i < 2; i++) {
        g_t[i].game = true;
        atomic_store(&g_t[i].state, WAITING);
    }
    atomic_store(&g_nt, 2);
    pthread_t t[2];
    pthread_create(&t[0], NULL, touch_thread, a);
    nap(15000000);
    pthread_create(&t[1], NULL, touch_thread, b);
    nap(10000000);
    CHECK(!atomic_load(&g_ran));
    double worst = 0;
    for (int i = 0; i < 40; i++) {
        const u64 t0 = armGetSystemTick();
        CHECK(o2n_safe_all_zero((void *)(LAZY + 200 * CH), 64) == -1);
        const double ms = (double)armTicksToNs(armGetSystemTick() - t0) / 1e6;
        worst = ms > worst ? ms : worst;
        nap(500000);
    }
    pthread_join(t[0], NULL);
    pthread_join(t[1], NULL);
    printf("reader: with a card read of 90 ms under way, a read of unmapped memory comes back after "
           "at most %.1f ms\n",
           worst);
    if (worst > 30) {
        printf("reader FAILED\n");
        exit(3);
    }
    printf("reader passed\n");
}

/* Two threads fetch one chunk after the other from the card, while the
   supervisor packs other chunks, 24 a pause. */
static void batch(void)
{
    enum { EACH = 150, COLD = 400 };
    static uint64_t a[2][EACH + 2];
    g_o2n_commit.oom_aside = 1;
    g_o2n_commit.oom_tries = 4000;
    for (uint64_t i = 0; i < 2 * EACH; i++) {
        const uint64_t c = LAZY + i * CH;
        a[i % 2][0] = i % 2;
        a[i % 2][1 + i / 2] = c;
        fill_pat(c);
        uint64_t h;
        (void)o2n_pack_prepare(c, &h);
    }
    nap(10000000);
    for (uint64_t i = 0; i < 2 * EACH; i++) {
        uint64_t h;
        const uint64_t c = LAZY + i * CH;
        CHECK(o2n_pack_prepare(c, &h) == 1 && o2n_pack_commit(c, h));
    }
    nap(10000000);
    while (o2n_pack_card_write(true)) {
    }
    CHECK(o2n_pack_card_drop(1ull << 30));
    for (uint64_t i = 0; i < COLD; i++) {
        uint64_t h;
        fill_pat(OWN + i * CH);
        (void)o2n_pack_prepare(OWN + i * CH, &h);
    }
    nap(10000000);
    atomic_store(&g_read_ns, 8000000);
    for (int i = 0; i < 2; i++) {
        g_t[i].game = true;
        atomic_store(&g_t[i].state, WAITING);
    }
    atomic_store(&g_nt, 2);
    pthread_t t[2];
    for (int i = 0; i < 2; i++) {
        pthread_create(&t[i], NULL, touch_thread, a[i]);
    }
    nap(20000000);
    uint32_t ready = 0, packed = 0, pauses = 0, empty = 0;
    for (uint64_t i = 0; i + 24 <= COLD && !atomic_load(&g_ran); i += 24) {
        uint64_t h[24];
        uint32_t got = 0, n = 0;
        uint64_t c[24];
        for (uint64_t k = 0; k < 24; k++) {
            if (o2n_pack_prepare(OWN + (i + k) * CH, &h[n]) == 1) {
                c[n++] = OWN + (i + k) * CH;
            }
        }
        uint32_t hd[MAXT];
        uint8_t at[MAXT];
        nap(400000); /* reclaim.c gives its core and priority back here */
        const uint32_t nt = o2n_gate_threads_at(hd, at, MAXT);
        const bool held = BATCH_BEGIN();
        o2n_pause_lock();
        bool p[MAXT];
        for (uint32_t k = 0; k < nt; k++) {
            p[k] = !PAUSE(hd[k], at[k]);
        }
        for (uint32_t k = 0; k < n; k++) {
            got += o2n_pack_commit(c[k], h[k]);
        }
        for (uint32_t k = 0; k < nt; k++) {
            if (p[k]) {
                svcSetThreadActivity(hd[k], ThreadActivity_Runnable);
            }
        }
        o2n_pause_unlock();
        if (held) {
            BATCH_END();
        }
        for (uint32_t k = 0; k < n; k++) {
            o2n_pack_cancel(c[k]);
        }
        ready += n;
        packed += got;
        pauses++;
        empty += !got;
        nap(1000000);
    }
    const bool early = atomic_load(&g_ran) != 0;
    pthread_join(t[0], NULL);
    pthread_join(t[1], NULL);
    printf("batch: %u of %u chunks packed in %u pauses while the card was read all the time; %u "
           "pauses packed nothing%s\n",
           packed, ready, pauses, empty, early ? " (the reads ended first)" : "");
    if (pauses < 4 || packed * 10 < ready * 9) {
        printf("batch FAILED\n");
        exit(3);
    }
    printf("batch passed\n");
}

/* Many more bytes than memory. */
#define CROWD 14
#define CROWD_CH 600u /* chunks: what the store's range and the card have room for */
static _Atomic uint64_t g_crowd_ops[CROWD];

static void *crowd_thread(void *arg)
{
    const uint32_t id = (uint32_t)(uintptr_t)arg;
    thread_in(&g_t[id]);
    uint32_t s = 0x2345671u * (id + 1), base = 0;
    uint64_t *last = calloc(2 * NCH, 8);
    msg_fill();
    /* All of them are known before one touches anything: a restore pauses the
       threads it knows. */
    atomic_fetch_add(&g_ran, 1);
    while (atomic_load(&g_ran) < CROWD) {
        nap(20000);
    }
    for (uint64_t n = 1; !atomic_load(&g_stop); n++) {
        if (n % 64 == 0) {
            msg_check("crowd");
            base = rnd(&s);
        }
        const uint32_t c = (base + rnd(&s) % 8) % CROWD_CH;
        uint64_t a = (c < NCH ? LAZY + c * CH : OWN + (c - NCH) * CH) +
                     (((c * 4096ull + id * 640) % 0xf000) & ~63ull) + id * 8;
        const uint64_t v = *(volatile uint64_t *)a, want = last[c] ? last[c] : pat(a);
        if (v != want) {
            die("crowd %u: chunk %u at 0x%lx reads 0x%lx, not 0x%lx", id, c, (unsigned long)a,
                (unsigned long)v, (unsigned long)want);
        }
        last[c] = n << 8 | id;
        *(volatile uint64_t *)a = last[c];
        atomic_fetch_add(&g_crowd_ops[id], 1);
    }
    thread_out();
    return NULL;
}

/* One supervisor tick: what reclaim.c does when a map failed. */
static uint32_t crowd_pack(uint64_t *cur)
{
    uint64_t cand[24], hash[24];
    uint32_t n = 0, got = 0;
    for (uint32_t k = 0; k < CROWD_CH && n < 24; k++) {
        const uint64_t i = (*cur)++ % CROWD_CH;
        const uint64_t a = i < NCH ? LAZY + i * CH : OWN + (i - NCH) * CH;
        if ((i < NCH ? !o2n_commit_mapped(&g_o2n_commit, a) : o2n_gb_is_out(&g_o2n_gb, a)) ||
            !o2n_pack_candidate(a)) {
            continue;
        }
        if (o2n_pack_prepare(a, &hash[n]) == 1) {
            cand[n++] = a;
        }
    }
    if (!n) {
        return 0;
    }
    uint32_t h[MAXT];
    uint8_t at[MAXT];
    bool p[MAXT], ok = true;
    uint32_t nt = o2n_gate_threads_at(h, at, MAXT);
    const bool held = BATCH_BEGIN();
    o2n_pause_lock();
    for (uint32_t i = 0; i < nt; i++) {
        const uint32_t rc = PAUSE(h[i], at[i]);
        p[i] = !rc;
        if (rc == O2N_PAUSE_SECTION) {
            nt = i;
            ok = false;
        }
    }
    for (uint32_t i = 0; i < n && ok; i++) {
        got += o2n_pack_commit(cand[i], hash[i]);
    }
    o2n_pack_store_fill();
    for (uint32_t i = 0; i < nt; i++) {
        if (p[i]) {
            svcSetThreadActivity(h[i], ThreadActivity_Runnable);
        }
    }
    o2n_pause_unlock();
    if (held) {
        BATCH_END();
    }
    for (uint32_t i = 0; i < n; i++) {
        o2n_pack_cancel(cand[i]);
    }
    atomic_fetch_add(&g_packs, got);
    return got;
}

static void crowd(double secs)
{
    g_o2n_commit.oom_aside = 1;
    g_o2n_commit.oom_tries = 20000; /* some 20 s: far more than the test's shortages take */
    for (uint64_t i = 0; i < CROWD_CH; i++) {
        fill_pat(i < NCH ? LAZY + i * CH : OWN + (i - NCH) * CH);
    }
    CHECK(!o2n_commit_svc_unmap(OWN + (CROWD_CH - NCH) * CH, (2 * NCH - CROWD_CH) * CH));
    uint64_t cur = 0;
    o2n_pack_set_burst(true);
    const int64_t limit = 18ll << 8; /* MiB in pages */
    for (int k = 0; g_used > limit - (6 << 8) && k < 400; k++) {
        (void)crowd_pack(&cur);
        while (o2n_pack_card_write(true)) {
        }
        (void)o2n_pack_card_drop(1ull << 30);
        nap(1000000);
    }
    o2n_pack_set_burst(false);
    printf("crowd: %ld MiB of %llu in memory at the start, the limit is %ld\n",
           (long)(g_used >> 8), CROWD_CH * CH >> 20, (long)(limit >> 8));
    CHECK(g_used <= limit - (6 << 8));
    atomic_store(&g_limit, limit);
    for (uint32_t i = 0; i < CROWD; i++) {
        g_t[i].game = true;
        atomic_store(&g_t[i].state, GONE); /* until it runs */
    }
    atomic_store(&g_nt, CROWD);
    on_cores(CROWD);
    pthread_t t[CROWD];
    for (uint32_t i = 0; i < CROWD; i++) {
        pthread_create(&t[i], NULL, crowd_thread, (void *)(uintptr_t)i);
    }
    const u64 t0 = armGetSystemTick();
    uint64_t seen[CROWD] = {0}, ticks = 0, shorts = 0;
    u64 moved[CROWD];
    double still = 0;
    for (uint32_t i = 0; i < CROWD; i++) {
        moved[i] = t0;
    }
    while (armTicksToNs(armGetSystemTick() - t0) < (u64)(secs * 1e9)) {
        const bool oom = __atomic_exchange_n(&g_o2n_commit.oom_want, 0, __ATOMIC_ACQ_REL);
        const bool tight = oom || g_used > limit - (3 << 8);
        ticks++;
        shorts += oom;
        if (tight) {
            for (int k = 0; k < 4 && o2n_pack_card_write(true); k++) {
            }
            (void)o2n_pack_card_drop(4ull << 20);
            o2n_pack_set_burst(true);
            (void)crowd_pack(&cur);
            o2n_pack_set_burst(false);
        } else {
            nap(500000);
        }
        const u64 now = armGetSystemTick();
        for (uint32_t i = 0; i < CROWD; i++) {
            const uint64_t ops = atomic_load(&g_crowd_ops[i]);
            if (ops != seen[i]) {
                seen[i] = ops;
                moved[i] = now;
            }
            const double w = (double)armTicksToNs(now - moved[i]) / 1e9;
            still = w > still ? w : still;
            if (w > 15) {
                o2n_pack_log(true);
                die("crowd: thread %u has not moved for 15 s (%ld of %ld pages used)", i,
                    (long)g_used, (long)limit);
            }
        }
    }
    atomic_store(&g_stop, true);
    atomic_store(&g_limit, 0);
    uint64_t ops = 0;
    for (uint32_t i = 0; i < CROWD; i++) {
        pthread_join(t[i], NULL);
        ops += atomic_load(&g_crowd_ops[i]);
    }
    o2n_pack_log(true);
    printf("crowd passed: %lu checked words by %d threads, the longest wait of one %.2f s; %lu maps "
           "found no memory, %lu waits, %lu of %lu ticks short; %lu packs, %lu card reads\n",
           (unsigned long)ops, CROWD, still, (unsigned long)g_limited,
           (unsigned long)g_o2n_commit.oom_waits, (unsigned long)shorts, (unsigned long)ticks,
           (unsigned long)g_packs, (unsigned long)g_creads);
    CHECK(g_limited && shorts && g_creads);
}
#endif

/* ---- cores */

#ifndef O2N_TEST_NO_CARD
static _Atomic int g_done[3];

/* Reads its chunk (arg: the thread's place, the chunk, whether in a section):
   every register is as it was after the fault. */
static void *core_thread(void *arg)
{
    const uint64_t *a = arg;
    thread_in(&g_t[a[0]]);
    msg_fill();
    if (a[2]) {
        section_in();
    }
    o2n_commit_test_regs(a[1]);
    if (a[2]) {
        CHECK(tls16(t_tls)[0] == 1);
        section_out();
    }
    const char *bad = regs_of(a[1]);
    if (bad) {
        die("cores, thread %lu: %s", (unsigned long)a[0], bad);
    }
    msg_check("cores");
    atomic_store(&g_done[a[0]], 1);
    thread_out();
    return NULL;
}

static void cores_start(uint32_t n)
{
    for (uint32_t i = 0; i < n; i++) {
        g_t[i].game = true;
        atomic_store(&g_t[i].state, WAITING);
        atomic_store(&g_t[i].migrated, 0);
        atomic_store(&g_done[i], 0);
    }
    atomic_store(&g_nt, n);
}

static void cores_end(uint32_t n, pthread_t *t, const char *what)
{
    for (uint32_t i = 0; i < n; i++) {
        for (int k = 0; !atomic_load(&g_done[i]); k++) {
            nap(1000000);
            if (k > 5000) {
                KThread *o = atomic_load(&g_exc_owner);
                printf("cores FAILED: %s: thread %u has stopped for good (the exception is thread "
                       "%ld's, pinned: %d %d %d)\n",
                       what, i, o ? (long)(o - g_t) : -1L, atomic_load(&g_t[0].pinned),
                       atomic_load(&g_t[1].pinned), atomic_load(&g_t[2].pinned));
                exit(3);
            }
        }
    }
    for (uint32_t i = 0; i < n; i++) {
        pthread_join(t[i], NULL);
    }
    printf("cores: %s: all went on\n", what);
}

static void cores(void)
{
    static uint64_t a[3][3];
    pthread_t t[3];
    g_o2n_commit.oom_aside = 1;
    g_o2n_commit.oom_tries = 4000;

    /* Thread 0 brings a chunk back outside the exception and holds the pack lock;
       thread 1, on another core, touches a packed chunk; thread 2 faults in a
       section on thread 0's core, where it is pinned until it had the exception.
       If thread 1 waited for the lock in the exception, none of them would go
       on. */
    a[0][0] = 0, a[0][1] = LAZY + 5 * CH, a[0][2] = 0;
    a[1][0] = 1, a[1][1] = LAZY + 6 * CH, a[1][2] = 0;
    a[2][0] = 2, a[2][1] = LAZY + 7 * CH, a[2][2] = 1;
    g_t[0].core = 1, g_t[1].core = 2, g_t[2].core = 1;
    fill_pat(a[0][1]);
    fill_pat(a[1][1]);
    to_card(a[0][1]);
    CHECK(pack_one(a[1][1]));
    cores_start(3);
    atomic_store(&g_slow, &g_t[0]);
    pthread_create(&t[0], NULL, core_thread, a[0]);
    while (atomic_load(&g_slow)) {
        nap(100000);
    }
    pthread_create(&t[1], NULL, core_thread, a[1]);
    nap(20000000);
    pthread_create(&t[2], NULL, core_thread, a[2]);
    nap(20000000);
    CHECK(!atomic_load(&g_done[0]) && !atomic_load(&g_done[1]));
    atomic_store(&g_go, 1);
    cores_end(3, t, "a fault in a section on the core of the pack lock's holder");

    /* Thread 0 is pinned and waits for the exception; the scheduler has put
       thread 1 on its core, which faults in a section of its own: the kernel does
       not pin it, and refuses it every SVC until its count is 0. */
    for (int k = 0; k < 3; k++) {
        a[0][1] = LAZY + (10 + 2 * (uint64_t)k) * CH, a[0][2] = 1;
        a[1][1] = k == 2 ? OWN + 9 * CH : LAZY + (11 + 2 * (uint64_t)k) * CH, a[1][2] = 1;
        g_t[0].core = g_t[1].core = 1;
        if (k) {
            fill_pat(a[1][1]);
            if (k == 1) {
                CHECK(pack_one(a[1][1]));
            } else {
                to_card(a[1][1]);
            }
        }
        cores_start(2);
        atomic_store(&g_t[1].migrated, 1);
        atomic_store(&g_held_out, &g_t[0]);
        pthread_create(&t[0], NULL, core_thread, a[0]);
        while (!atomic_load(&g_t[0].pinned)) {
            nap(100000);
        }
        pthread_create(&t[1], NULL, core_thread, a[1]);
        nap(50000000);
        CHECK(!atomic_load(&g_done[0]) && !atomic_load(&g_done[1]));
        atomic_store(&g_held_out, NULL);
        cores_end(2, t, "a fault in a section on a core with another thread pinned");
    }

    /* No slot is free, and the thread is pinned: it tries again until one is. */
    extern uint8_t g_o2n_unpin_slots[];
    a[0][1] = LAZY + 20 * CH, a[0][2] = 1;
    cores_start(1);
    for (int i = 0; i < SLOTS; i++) {
        *(volatile uint64_t *)(g_o2n_unpin_slots + 256 * i) = 1;
    }
    pthread_create(&t[0], NULL, core_thread, a[0]);
    nap(50000000);
    CHECK(!atomic_load(&g_done[0]));
    *(volatile uint64_t *)(g_o2n_unpin_slots + 256 * 7) = 0;
    cores_end(1, t, "a fault in a section with no slot free");
    printf("cores passed\n");
}
#endif

/* ---- the boot self-test of the same path (src/runtime/packtest.c) */

#if !defined(O2N_TEST_NO_CARD) && !defined(O2N_TEST_NO_SELF)
#define SELF_MARK O2N_SD_ROOT "/memory-pack.test"
extern uint64_t g_o2n_test_short;

static bool self_marked(void)
{
    char b[64] = "";
    FILE *f = fopen(SELF_MARK, "r");
    if (!f) {
        return false;
    }
    CHECK(fread(b, 1, sizeof(b) - 1, f) == strlen(g_self_build) && !strcmp(b, g_self_build));
    fclose(f);
    return true;
}
void svcSynchronizePreemptionState(void)
{
    svc36();
}
void o2n_summary_write(const char *text)
{
    CHECK(self_marked() && *text); /* the mark is there before anything can go wrong */
}
void o2n_logfile_pump(void)
{
}

/* died: what boot.c does then, both switches off. */
static void self(const char *how, bool died)
{
    O2nCommit *c = &g_o2n_commit;
    const bool off = died || !strcmp(how, "off"), card = g_card_size != 0;
    const bool good = !off && (!strcmp(how, "good") || !strcmp(how, "cardonly") ||
                               !strcmp(how, "wait"));
    thread_in(&g_t[0]); /* the launcher's main thread: the kernel's rules hold for it too */
    msg_fill();
    __atomic_store_n(&c->limit, 0, __ATOMIC_RELEASE);
    c->oom_tries = off || !strcmp(how, "cardonly") ? 0 : 6000;
    c->oom_aside = c->oom_tries || card;
    g_wrong_reads = !strcmp(how, "wrong");
    g_bad_reads = !strcmp(how, "fails");
    g_short_reads = !strcmp(how, "short");
    g_bad_writes = !strcmp(how, "unwritten");
    g_lose = !strcmp(how, "register");
    extern uint8_t g_o2n_unpin_slots[];
    const bool full = !strcmp(how, "inside"); /* no slot to wait in: it waits in the exception */
    for (int i = 0; full && i < SLOTS; i++) {
        *(volatile uint64_t *)(g_o2n_unpin_slots + 256 * i) = 1;
    }
    O2nCommit was = *c;
    const int64_t used = g_used;
    const u64 t0 = armGetSystemTick();
    o2n_pack_selftest(g_self_build);
    const double ms = (double)armTicksToNs(armGetSystemTick() - t0) / 1e6;

    for (int i = 0; full && i < SLOTS; i++) {
        *(volatile uint64_t *)(g_o2n_unpin_slots + 256 * i) = 0;
    }

    /* As if nothing had been, but for the switches if it found something. */
    CHECK(ms < 1000 && g_used == used && self_marked() == died);
    CHECK(!tls16(t_tls)[0] && !tls16(t_tls)[1] && !g_o2n_test_short);
    msg_check("self");
    if (!good) {
        was.oom_tries = was.oom_aside = 0;
    }
    CHECK(!memcmp(&was, c, sizeof(was)));
    for (uint64_t i = 0; i < o2n_commit_bitmap_words(NCH * CH, 16); i++) {
        CHECK(!c->bitmap[i] && !c->holes[i] && !g_o2n_pack_bits[i]);
    }
    uint64_t lz, ow, st;
    o2n_pack_bytes(&lz, &ow, &st);
    CHECK(!lz && !ow && !st && !g_o2n_aside_count && !g_o2n_unpin_count);
    CHECK(o2n_pack_card_on() == (good && card));
#ifndef O2N_TEST_NO_WRITEV
    /* A chunk over a page's end is one read: its pages went to the card in one
       write, one slot after the other (memory_pack_card_layout = log). */
    CHECK(!good || atomic_load(&g_creads) == (card ? 6 : 0));
#else
    CHECK(!good || atomic_load(&g_creads) == (card ? 8 : 0));
#endif
    CHECK(!off || !atomic_load(&g_cwrites));

    /* And the game: one of the same chunks, with the card only if all was well. */
    __atomic_store_n(&c->limit, NCH * CH, __ATOMIC_RELEASE);
    g_wrong_reads = g_bad_reads = g_short_reads = g_bad_writes = 0;
    g_lose = false;
    const uint64_t p = LAZY + 2 * CH, r0 = atomic_load(&g_creads);
    fill_pat(p);
    if (good && card) {
        to_card(p);
    } else {
        CHECK(pack_one(p));
        nap(100000000);
        CHECK(!o2n_pack_card_write(true) && !o2n_pack_card_drop(1ull << 30));
    }
    CHECK(good_pat(p));
    CHECK((atomic_load(&g_creads) > r0) == (good && card) &&
          g_o2n_aside_count == (good && card));
    o2n_pack_log(true);
    printf("self passed: %s, %s, %.0f ms\n", how,
           off     ? "left out"
           : good  ? "all well"
                   : "found, and off for the run",
           ms);
}
#endif

int main(int argc, char **argv)
{
    setvbuf(stdout, NULL, _IOLBF, 0);
    for (int i = 1; i < argc; i++) {
        g_card_size = !strcmp(argv[i], "card") || !strcmp(argv[i], "reader") ||
                              !strcmp(argv[i], "batch") || !strcmp(argv[i], "crowd") ||
                              !strcmp(argv[i], "cores")
                          ? (NCH - 40) * CH
                          : g_card_size;
#ifndef O2N_TEST_NO_WRITEV
        /* The card's other layout, and chunks back with their whole pages and
           three more (memory_pack_card_layout, _read, _readahead). */
        if (!strcmp(argv[i], "scatter")) {
            o2n_pack_card_layout(O2N_PACK_LAYOUT_SCATTER, O2N_PACK_READ_BLOB, 0, true);
        } else if (!strcmp(argv[i], "page")) {
            o2n_pack_card_layout(O2N_PACK_LAYOUT_LOG, O2N_PACK_READ_PAGE, 3, true);
            g_page_mode = true;
        }
#endif
    }
#if !defined(O2N_TEST_NO_CARD) && !defined(O2N_TEST_NO_SELF)
    if (argc > 3 && !strcmp(argv[1], "self")) {
        g_self_build = argv[3];
        const bool died = strcmp(argv[2], "off") && o2n_pack_selftest_died(g_self_build);
        const bool none = died || !strcmp(argv[2], "off") || !strcmp(argv[2], "wait") ||
                          !strcmp(argv[2], "inside");
        g_card_size = none ? 0 : (NCH - 40) * CH;
        setup();
        self(argv[2], died);
        return 0;
    }
#endif
    setup();
#ifndef O2N_TEST_NO_CARD
    if (g_card_size && (!strcmp(argv[1], "locks") || !strcmp(argv[1], "stress"))) { /* locks and stress, on a bad card */
        g_bad_reads = 30;
        g_wrong_reads = 30;
        g_short_reads = 30;
        g_bad_writes = 15;
        g_o2n_commit.oom_aside = 1;
        g_o2n_commit.oom_tries = 100000;
    }
#endif
    if (argc > 1 && !strcmp(argv[1], "loop")) {
        loop();
    } else if (argc > 1 && !strcmp(argv[1], "aside")) {
        aside();
#ifndef O2N_TEST_NO_CARD
    } else if (argc > 1 && !strcmp(argv[1], "card")) {
        card_unit();
    } else if (argc > 1 && !strcmp(argv[1], "reader")) {
        reader();
    } else if (argc > 1 && !strcmp(argv[1], "batch")) {
        batch();
    } else if (argc > 1 && !strcmp(argv[1], "crowd")) {
        crowd(argc > 2 ? atof(argv[2]) : 5);
    } else if (argc > 1 && !strcmp(argv[1], "cores")) {
        cores();
#endif
#ifndef O2N_TEST_OLD
    } else if (argc > 1 && !strcmp(argv[1], "held")) {
        held();
#endif
    } else if (argc > 1 && !strcmp(argv[1], "locks")) {
        locks(argc > 2 ? atof(argv[2]) : 5);
    } else if (argc > 1 && !strcmp(argv[1], "stress")) {
        stress(argc > 2 ? atof(argv[2]) : 5,
               !(argc > 3 && !strcmp(argv[argc - 1], "nosections")));
    } else {
        unit();
    }
    return 0;
}
