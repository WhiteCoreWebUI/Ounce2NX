/*
 * Lazy memory: the exception entry and its self-test. See o2n/commit.h.
 *
 * For a user exception the kernel enters the process entry point, and
 * libnx's crt0 branches to __libnx_exception_entry with x0 = the exception
 * type and x1 = the kernel's frame (ThreadExceptionFrameA64: x0..x8 at 0x00,
 * lr 0x48, sp 0x50, pc 0x58, pstate 0x60, afsr0/afsr1, esr 0x6c, far 0x70).
 * The link wraps that symbol (-Wl,--wrap), so this entry runs first:
 *
 *  - a data abort with a translation fault inside the lazy heap maps the
 *    chunk (svcMapPhysicalMemory) and calls svcReturnFromException(0). The
 *    kernel then resumes the faulting instruction with x0..x8, lr, sp, pc
 *    and pstate from the frame and every other register as it was at the
 *    svcReturnFromException (mesosphere: CallReturnFromException64 saves
 *    x12..x29, the SVC entry x9..x11 and x18; SIMD/FP state is restored in
 *    full while in a user exception);
 *  - a translation fault in a chunk already marked mapped maps the chunk
 *    again (pages a reclaim unmapped) and resumes, waiting before later
 *    retries; a permission fault inside the heap (a reclaim's read-only
 *    moment) is retried the same way;
 *  - a translation fault in a chunk the runtime gave back from a GPU-only
 *    pool (o2n/giveback.h, g_o2n_gb) maps that chunk again, clears its bit
 *    and resumes: the game's CPU should never touch such a pool, but if it
 *    does it gets fresh zero pages instead of a crash. Out of memory, it
 *    waits for a reclaim pass as the lazy heap does. While reclaims give
 *    back the game's own memory too (g_o2n_gb.own), a permission fault in
 *    that range (a reclaim's read-only moment) and a translation fault in a
 *    chunk whose bit is clear (mapped again by another thread meanwhile)
 *    are retried like the lazy heap's repeats;
 *  - where such a fault finds no memory, packed bytes that are on the SD card,
 *    or another thread's restore under way, and g_o2n_commit.oom_aside is set
 *    (EVT168), the thread waits or reads outside the exception, at
 *    o2n_unpin_tramp, so other faults are served meanwhile (at 80);
 *  - a chunk marked mapped whose memory RAM compression gave back
 *    (g_o2n_commit.zrec, o2n/zram.h) comes back through o2n_zram_fault; a
 *    chunk not mapped whose data our cold-memory packing holds
 *    (g_o2n_pack_bits, o2n/pack.h) comes back through o2n_pack_fault. The two
 *    are never on together (boot.c starts RAM compression only with
 *    memory_pack off);
 *  - a data abort inside an SDK critical section (the TLS disable count set)
 *    goes to upstream's helper threads (o2n_pinned_fault, o2n/pinfault.h)
 *    when boot.c started them (g_o2n_pin_helpers), else it is let go and
 *    served outside the exception at o2n_unpin_tramp (see the entry);
 *  - a data abort at o2n_safe_all_zero's or o2n_safe_copy's load resumes at
 *    its fix-up, which returns -1 (diagnostics and RAM compression read
 *    memory the game owns: a buffer in an IPC request is NotMapped until the
 *    reply, and so is a MapMemory source, kern_k_page_table_base.cpp);
 *  - anything else goes to libnx's entry (__real___libnx_exception_entry)
 *    with x0, x1, x9..x30 and sp as the kernel left them, so crash reports
 *    are unchanged.
 *
 * An ordinary SVC return clears x8..x17 (mesosphere SvcHandler64; run 15's
 * self-test saw x9 come back 0), so x9..x17 are saved around the map. Only
 * x0..x8 are used (the frame holds them). The stack is the kernel's: 0x140
 * bytes in the process-local region (this entry uses up to 0x80, libnx's 0x90).
 * The kernel lets one thread at a time into a user exception
 * (KProcess::EnterUserException waits), so the shared frame and stack are
 * safe. No locks and no logging: the faulting thread may hold any of the
 * runtime's locks.
 */

#define F_LR  0x48
#define F_SP  0x50
#define F_PSTATE 0x60
/* A pinned thread's state while it lets itself go (see the entry), and the
   stack it brings the memory in on (o2n_unpin_tramp). */
#define UNPIN_SLOTS 64 /* pack.c SECTION_SLOTS; with more threads waiting than
                          that, the next one waits in the exception */
#define UNPIN_SLOT_SHIFT 8
#define UNPIN_SLOT  (1 << UNPIN_SLOT_SHIFT) /* tls, x0..x8, lr, sp, pc, pstate, x9..x17,
                                               the fault address (0xb8), x18 (0xc0), the
                                               preemption disable count (0xc8) */
#define UNPIN_STACK_SHIFT 14 /* o2n-local: 16 KiB, a restore may read the swap file through fsp-srv */
#define UNPIN_STACK (1 << UNPIN_STACK_SHIFT)
#define F_PC  0x58
#define F_ESR 0x6c
#define F_FAR 0x70

#define C_BASE       0x00
#define C_LIMIT      0x08
#define C_BITMAP     0x10
#define C_SHIFT      0x18
#define C_ENABLED    0x1c
#define C_CHUNKS     0x20
#define C_FAULTS     0x28
#define C_REPEATS    0x30
#define C_FAIL_RC    0x38
#define C_FAIL_COUNT 0x3c
#define C_FAIL_ADDR  0x40
#define C_PC_OTHER   0x48
#define C_REP_FAR    0x50
#define C_REP_RUN    0x58
#define C_GAVE_UP    0x5c
#define C_PCS        0x60
#define C_OOM_WANT   0x860
#define C_OOM_GEN    0x864
#define C_OOM_WAITS  0x868
#define C_ZREC       0x870
#define C_OOM_ASIDE  0x878
#define RC_ASIDE     0xfffe          /* O2N_COMMIT_ASIDE */
#define OOM_TRIES    400             /* O2N_COMMIT_OOM_TRIES */
#define RC_NOMEM     0xd001          /* O2N_COMMIT_RC_NOMEM; RC_LIMIT is 0x10801 */
#define RC_AGAIN     0x3ff           /* O2N_COMMIT_RC_AGAIN */
#define REPEAT_FAST  8               /* resumed at once */
#define REPEAT_MAX   520             /* then 1 ms waits: about half a second */
#define PC_PROBES    4

/* O2nGiveback (o2n/giveback.h; offsets asserted there). */
#define GB_BASE   0x00
#define GB_SIZE   0x08
#define GB_BITS   0x10
#define GB_OUT    0x18
#define GB_TAKEN  0x30
#define GB_FAULTS 0x38
#define GB_OWN    0x40

    .macro load_state reg
    adrp    \reg, g_o2n_commit
    add     \reg, \reg, :lo12:g_o2n_commit
    .endm

    /* Branches to \no if a wait must take place in the exception: oom_aside is
       0, or no slot was free (g_o2n_aside_here). Clobbers x4, x5. */
    .macro aside_or no
    load_state x4
    ldr     w5, [x4, #C_OOM_ASIDE]
    cbz     w5, \no
    adrp    x5, g_o2n_aside_here
    ldr     w5, [x5, :lo12:g_o2n_aside_here]
    cbnz    w5, \no
    .endm

    /* *(u64 *)addr += 1, atomically. Clobbers x6, w7. */
    .macro atomic_inc addr
1:  ldxr    x6, [\addr]
    add     x6, x6, #1
    stxr    w7, x6, [\addr]
    cbnz    w7, 1b
    .endm

    /* Wait up to 5 ms for memory: WaitForAddress on oom_gen while it holds
       its value now; with memory_wait_wake on, a reclaim that gives memory
       back raises it and wakes the thread (o2n/commit.h). A wait that ends
       so (success, or InvalidState: oom_gen moved before the wait) does not
       count as a try (the count at [sp + tries], already raised for this
       one) and counts in g_o2n_oom_woken: the thread may find the memory
       taken by another, and the tries must still add up to 2 s before the
       crash path. Any other result counts, so the thread never loops
       without a wait. With memory_wait_wake on it first signals oom_want,
       which the caller set, to wake the supervisor (boot.c supervise). x4
       the state (loaded again after the signal); clobbers x0..x3, x5..x7
       and, across the SVCs, x8..x17. */
    .macro oom_wait tries
    dmb     ish                     /* oom_waits counted before oom_gen is read (o2n_commit_oom_freed) */
    /* oom_gen before the signal: the supervisor, woken on this core at a
       higher priority, may give memory back before this thread waits. One
       thread at a time is in here, so one word keeps it across the SVC. */
    ldr     w2, [x4, #C_OOM_GEN]
    adrp    x5, g_o2n_oom_gen_seen
    str     w2, [x5, :lo12:g_o2n_oom_gen_seen]
    adrp    x5, g_o2n_oom_wake
    ldrb    w5, [x5, :lo12:g_o2n_oom_wake]
    cbz     w5, .Loom_nosig\@
    add     x0, x4, #C_OOM_WANT
    mov     w1, #0                  /* SignalType_Signal */
    mov     w2, #0
    mov     w3, #1                  /* the supervisor (boot.c supervise sleeps on oom_want) */
    svc     #0x35                   /* SignalToAddress: x1..x17 lost */
    load_state x4
.Loom_nosig\@:
    add     x0, x4, #C_OOM_GEN
    mov     w1, #2                  /* ArbitrationType_WaitIfEqual */
    adrp    x5, g_o2n_oom_gen_seen
    ldr     w2, [x5, :lo12:g_o2n_oom_gen_seen]
    movz    x3, #0x4b40
    movk    x3, #0x4c, lsl #16      /* 5000000 ns */
    svc     #0x34                   /* WaitForAddress: clears x8..x17 */
    cbz     w0, .Loom_woken\@
    mov     w6, #0xfa01             /* InvalidState */
    cmp     w0, w6
    b.ne    .Loom_timed\@
.Loom_woken\@:
    ldr     x6, [sp, #\tries]
    sub     x6, x6, #1
    str     x6, [sp, #\tries]
    adrp    x5, g_o2n_oom_woken
    add     x5, x5, :lo12:g_o2n_oom_woken
    atomic_inc x5
.Loom_timed\@:
    .endm

    /* svcMapPhysicalMemory(x0, x1) for lazy heap chunks; with the heap as
       code-memory aliases (o2n/heapalias.h, g_o2n_heap_delta set)
       o2n_heap_map_owned(x0, x1) instead, in C on the runtime's own stack
       through o2n_heap_map_tramp: the chunk's RAM compression word is taken
       first, so a chunk RAM compression took during the hold below (or
       during the waits for memory) is not shown over it (RC_AGAIN, nothing
       done: the fault comes again and reads the word). w0 the result; x2..x17 are lost, as across an SVC
       (which clears x8..x17); x18, x30, sp and the SIMD and FP state are
       kept. */
    .macro heap_map_svc
    /* gpu_map_first (o2n/gpumap.h): while a waiting GPU map's window is
       open, the thread sleeps 1 ms at a time (each counted) and maps once
       it has closed: no try of the out-of-memory waits is spent on it. The
       arguments wait on the stack (an SVC may change x1..x17). */
.Lhm_hold\@:
    adrp    x6, g_o2n_gpu_first
    ldr     x6, [x6, :lo12:g_o2n_gpu_first]
    cbz     x6, .Lhm_go\@
    mrs     x7, cntpct_el0
    cmp     x7, x6
    b.hs    .Lhm_go\@
    adrp    x5, g_o2n_gpu_first_held
    add     x5, x5, :lo12:g_o2n_gpu_first_held
    atomic_inc x5
    stp     x0, x1, [sp, #-16]!
    movz    x0, #0x4240
    movk    x0, #0xf, lsl #16       /* 1000000 ns */
    svc     #0x0B                   /* SleepThread */
    ldp     x0, x1, [sp], #16
    b       .Lhm_hold\@
.Lhm_go\@:
    adrp    x6, g_o2n_heap_delta
    ldr     x6, [x6, :lo12:g_o2n_heap_delta]
    cbnz    x6, .Lhm_c\@
    svc     #0x2C
    b       .Lhm_done\@
.Lhm_c\@:
    adrp    x6, o2n_hsave
    add     x6, x6, :lo12:o2n_hsave
    str     x30, [x6, #0x08]
    adrp    x7, o2n_heap_map_owned
    add     x7, x7, :lo12:o2n_heap_map_owned
    bl      o2n_heap_map_tramp
    adrp    x6, o2n_hsave
    add     x6, x6, :lo12:o2n_hsave
    ldr     x30, [x6, #0x08]
.Lhm_done\@:
    .endm

    .section .text.o2n_commit_entry, "ax", %progbits
    .global __wrap___libnx_exception_entry
    .type   __wrap___libnx_exception_entry, %function
    .balign 4
__wrap___libnx_exception_entry:
    cbz     x1, 90f
    /* The SDK's preemption-free sections: a thread with a nonzero disable
       count (TLS + 0x100) that an interrupt reaches is pinned (interrupt
       flag at TLS + 0x102 set), and then may call no SVC but GetInfo,
       SynchronizePreemptionState and ReturnFromException; any other is an
       undefined SVC and the process dies (runs 39, 40). Letting it go
       here with the count set took its right to ReturnFromException too
       (run 43), so a data
       abort on a pinned thread first resumes at o2n_unpin_tramp, which
       calls SynchronizePreemptionState outside the exception, brings the
       memory in (o2n_pack_section_fault) and traps back here at
       o2n_unpin_trap; that resumes the thread where it faulted, with every
       register as it was. Up to EVT166 it only let the thread go, for the
       access to fault again unpinned; but the count is still set then, and
       the kernel pins a thread at every fault taken with it: the same fault
       came back for good (860694 times in ten seconds once lazy chunks were
       packed), holding a lock of the game's.
       Each thread's state waits in a slot of g_o2n_unpin_slots (its TLS
       address names it). The safe readers' loads need no memory, only
       ReturnFromException, which a pinned thread may call: at 61.
       The count goes into the slot and is 0 from here until the thread is back
       at its access. The kernel refuses every SVC of a thread that has it set
       and is not pinned, ReturnFromException too (kern_svc_handlers_asm.s
       SvcHandler64), and not every such fault pins: one thread a core is
       pinned, and the scheduler may move another one there while that one waits
       for the exception (kern_k_scheduler.cpp UpdateHighestPriorityThreadsImpl,
       the idle cores). */
    ldr     x5, [x1, #F_PC]
    adr     x6, o2n_unpin_trap
    cmp     x5, x6
    b.ne    60f
    mrs     x6, tpidrro_el0
    adrp    x4, g_o2n_unpin_slots
    add     x4, x4, :lo12:g_o2n_unpin_slots
    mov     w5, #UNPIN_SLOTS
65: ldr     x7, [x4]
    cmp     x7, x6
    b.eq    66f
    add     x4, x4, #UNPIN_SLOT
    subs    w5, w5, #1
    b.ne    65b
    b       99f
66: ldr     w2, [x6, #0x100]        /* the count, and at 0x102 the interrupt flag */
    cbz     w2, 67f
    lsr     w3, w2, #16
    cbnz    w3, 67f
    /* The count is set and this trap did not pin the thread: another one is
       pinned on this core. ReturnFromException needs a count of 0, and the
       thread one that is set: it waits outside and traps again. */
    strh    wzr, [x6, #0x100]
    strh    w2, [x4, #0xc8]
    adr     x2, o2n_unpin_again
    str     x2, [x1, #F_PC]
    mov     w0, #0
    svc     #0x28                   /* ReturnFromException(0) */
    brk     #0
67: ldp     x2, x3, [x4, #0x08]     /* x0..x8, lr, sp, pc back into the frame */
    stp     x2, x3, [x1, #0x00]
    ldp     x2, x3, [x4, #0x18]
    stp     x2, x3, [x1, #0x10]
    ldp     x2, x3, [x4, #0x28]
    stp     x2, x3, [x1, #0x20]
    ldp     x2, x3, [x4, #0x38]
    stp     x2, x3, [x1, #0x30]
    ldp     x2, x3, [x4, #0x48]
    stp     x2, x3, [x1, #0x40]
    ldp     x2, x3, [x4, #0x58]
    stp     x2, x3, [x1, #0x50]
    ldr     w2, [x4, #0x68]
    str     w2, [x1, #F_PSTATE]
    ldp     x9, x10, [x4, #0x70]    /* the kernel keeps x9..x17 as they are now */
    ldp     x11, x12, [x4, #0x80]
    ldp     x13, x14, [x4, #0x90]
    ldp     x15, x16, [x4, #0xa0]
    ldr     x17, [x4, #0xb0]
    stlr    xzr, [x4]
    mov     w0, #0
    svc     #0x28                   /* ReturnFromException(0) */
    brk     #0
60: adrp    x6, g_o2n_aside_here
    str     wzr, [x6, :lo12:g_o2n_aside_here]
    mrs     x6, tpidrro_el0
    ldr     w7, [x6, #0x100]        /* the count, and at 0x102 the interrupt flag */
    cbz     w7, 61f
    adr     x3, o2n_safe_all_zero_load
    cmp     x5, x3
    b.eq    61f
    adr     x3, o2n_safe_copy_load
    cmp     x5, x3
    b.eq    61f
    ldr     w2, [x1, #F_ESR]
    lsr     w3, w2, #26
    cmp     w3, #0x24               /* data abort from EL0 */
    b.ne    61f
    /* With upstream's helper threads started (o2n/pinfault.h; boot.c starts
       them only when no switch of ours needs this path and the game may have
       more threads), a fault with the count set goes to them (at 40), as
       upstream does; one with only the interrupt flag takes the plain path. */
    adrp    x3, g_o2n_pin_helpers
    ldrb    w3, [x3, :lo12:g_o2n_pin_helpers]
    cbz     w3, 59f
    ldrh    w3, [x6, #0x100]        /* the SDK's disable counter (o2n/pinfault.h) */
    cbnz    w3, 40f
    b       61f
59: adrp    x3, g_o2n_unpin_count
    add     x3, x3, :lo12:g_o2n_unpin_count
    b       85f
    /* From the entry's own paths, with x1 the frame and x0, x9..x30 and sp as
       at the entry: the thread waits for memory, or reads the SD card, outside
       the exception, as a pinned thread does. Not if it has a slot already (a
       fault in what it does there): then it waits here. */
80: mrs     x6, tpidrro_el0
    adrp    x4, g_o2n_unpin_slots
    add     x4, x4, :lo12:g_o2n_unpin_slots
    mov     w5, #UNPIN_SLOTS
83: ldr     x7, [x4]
    cmp     x7, x6
    b.eq    86f
    add     x4, x4, #UNPIN_SLOT
    subs    w5, w5, #1
    b.ne    83b
    adrp    x3, g_o2n_aside_count
    add     x3, x3, :lo12:g_o2n_aside_count
85: adrp    x4, g_o2n_unpin_slots
    add     x4, x4, :lo12:g_o2n_unpin_slots
    mov     w5, #UNPIN_SLOTS
62: ldaxr   x7, [x4]
    cbnz    x7, 63f
    stlxr   w8, x6, [x4]
    cbnz    w8, 62b
    b       64f
63: clrex
    add     x4, x4, #UNPIN_SLOT
    subs    w5, w5, #1
    b.ne    62b
    ldrh    w5, [x6, #0x102]        /* no slot */
    cbnz    w5, 87f
86: adrp    x4, g_o2n_aside_here    /* in the exception, as before */
    mov     w5, #1
    str     w5, [x4, :lo12:g_o2n_aside_here]
    b       61f
87: mov     w0, #0                  /* pinned: no SVC that brings memory in is allowed here. The */
    svc     #0x28                   /* access faults again, until a slot is free */
    brk     #0
64: atomic_inc x3
    ldp     x2, x3, [x1, #0x00]
    stp     x2, x3, [x4, #0x08]
    ldp     x2, x3, [x1, #0x10]
    stp     x2, x3, [x4, #0x18]
    ldp     x2, x3, [x1, #0x20]
    stp     x2, x3, [x4, #0x28]
    ldp     x2, x3, [x1, #0x30]
    stp     x2, x3, [x4, #0x38]
    ldp     x2, x3, [x1, #0x40]
    stp     x2, x3, [x4, #0x48]
    ldp     x2, x3, [x1, #0x50]
    stp     x2, x3, [x4, #0x58]
    ldr     w2, [x1, #F_PSTATE]
    str     w2, [x4, #0x68]
    ldr     x2, [x1, #F_FAR]
    str     x2, [x4, #0xb8]
    mrs     x6, tpidrro_el0
    ldrh    w2, [x6, #0x100]
    str     w2, [x4, #0xc8]
    strh    wzr, [x6, #0x100]
    str     x4, [x1, #0x00]         /* x0: the slot */
    adr     x6, o2n_unpin_tramp
    str     x6, [x1, #F_PC]
    mov     w0, #0
    svc     #0x28                   /* ReturnFromException(0) */
    brk     #0
61: ldr     w2, [x1, #F_ESR]
    lsr     w3, w2, #26
    cmp     w3, #0x24               /* data abort from EL0 */
    b.ne    90f
    ldr     x5, [x1, #F_PC]
    adr     x6, o2n_safe_all_zero_load
    cmp     x5, x6
    b.ne    5f
    adr     x6, o2n_safe_all_zero_fix
    str     x6, [x1, #F_PC]         /* the kernel takes the frame's pc back */
    mov     w0, #0
    svc     #0x28                   /* ReturnFromException(0) */
    brk     #0
5:  adr     x6, o2n_safe_copy_load
    cmp     x5, x6
    b.ne    2f
    adr     x6, o2n_safe_copy_fix
    str     x6, [x1, #F_PC]
    mov     w0, #0
    svc     #0x28                   /* ReturnFromException(0) */
    brk     #0
2:  and     w3, w2, #0x3f
    cmp     w3, #0x21               /* alignment fault: a misaligned atomic (at 70) */
    b.eq    70f
71: and     w3, w2, #0x3c           /* DFSC[5:2] == 0b0001: translation fault, any level */
    cmp     w3, #0x04
    b.eq    3f
    cmp     w3, #0x0c               /* 0b0011: permission fault, any level */
    b.ne    90f

    /* A permission fault inside the lazy heap: a reclaim (o2n_commit_reclaim)
       has the page read-only while it checks that it is all zero, which
       takes microseconds; then the page is writable again or unmapped (the
       retry then maps a fresh one). Retried like a repeat below, so a write
       to memory that stays read-only still reaches the crash path, about
       half a second later. */
    load_state x4
    ldr     w3, [x4, #C_ENABLED]
    cbz     w3, 90f
    ldr     x2, [x1, #F_FAR]
    ldr     x3, [x4, #C_BASE]
    ldr     x5, [x4, #C_LIMIT]
    sub     x6, x2, x3
    cmp     x6, x5
    b.hs    90f
    b       4f

3:  load_state x4
    ldr     w3, [x4, #C_ENABLED]
    cbz     w3, 90f
    ldr     x2, [x1, #F_FAR]
    ldr     x3, [x4, #C_BASE]
    ldr     x5, [x4, #C_LIMIT]
    sub     x6, x2, x3
    cmp     x6, x5
    b.hs    90f                     /* outside [base, base + limit) */
    ldr     w7, [x4, #C_SHIFT]
    lsr     x8, x6, x7              /* chunk index */

    /* Already marked mapped: another thread mapped it while this one waited
       to enter, or the kernel has the page unmapped for a moment: a cache
       attribute change maps the range invalid while it flushes
       (kern_k_page_table.cpp ChangePermissions with refresh; GPU blocks over
       CPU-uncached pools), and a buffer in an IPC request is NotMapped until
       the reply. Resume at once a few times, then wait (QueryMemory takes
       the page table lock such a change holds; then 1 ms) before each
       retry, and give up after about half a second for one address. */
    ldr     x5, [x4, #C_BITMAP]
    lsr     x6, x8, #6
    ldr     x5, [x5, x6, lsl #3]
    lsr     x5, x5, x8
    tbz     x5, #0, 10f

    /* RAM compression (o2n/zram.h): a chunk whose memory was given back for
       a compressed copy. Busy (being given back or brought back): retried
       like a repeat. Else o2n_zram_fault brings it back, in C on the
       runtime's own stack (one thread at a time is in here, so one stack and
       one save area do), with x9..x18, x30 and every SIMD register saved:
       the kernel resumes those as they are at ReturnFromException, and the
       crash path takes x30 as the kernel left it. */
    ldr     x5, [x4, #C_ZREC]
    cbz     x5, 12f
    ldr     w6, [x5, x8, lsl #2]
    cbz     w6, 12f
    cmn     w6, #1
    b.eq    4f
    adrp    x5, o2n_zsave
    add     x5, x5, :lo12:o2n_zsave
    stp     x0, x1, [x5, #0x00]
    stp     x9, x10, [x5, #0x10]
    stp     x11, x12, [x5, #0x20]
    stp     x13, x14, [x5, #0x30]
    stp     x15, x16, [x5, #0x40]
    stp     x17, x18, [x5, #0x50]
    mov     x6, sp
    mrs     x7, fpsr
    stp     x6, x7, [x5, #0x60]
    mrs     x7, fpcr
    stp     x7, x30, [x5, #0x70]
    add     x6, x5, #0x80
    stp     q0, q1, [x6, #0x000]
    stp     q2, q3, [x6, #0x020]
    stp     q4, q5, [x6, #0x040]
    stp     q6, q7, [x6, #0x060]
    stp     q8, q9, [x6, #0x080]
    stp     q10, q11, [x6, #0x0a0]
    stp     q12, q13, [x6, #0x0c0]
    stp     q14, q15, [x6, #0x0e0]
    stp     q16, q17, [x6, #0x100]
    stp     q18, q19, [x6, #0x120]
    stp     q20, q21, [x6, #0x140]
    stp     q22, q23, [x6, #0x160]
    stp     q24, q25, [x6, #0x180]
    stp     q26, q27, [x6, #0x1a0]
    stp     q28, q29, [x6, #0x1c0]
    stp     q30, q31, [x6, #0x1e0]
    adrp    x6, g_o2n_zstack_top
    ldr     x6, [x6, :lo12:g_o2n_zstack_top]
    mov     sp, x6
    mov     x0, x8
    bl      o2n_zram_fault
    mov     w8, w0
    adrp    x5, o2n_zsave
    add     x5, x5, :lo12:o2n_zsave
    add     x6, x5, #0x80
    ldp     q0, q1, [x6, #0x000]
    ldp     q2, q3, [x6, #0x020]
    ldp     q4, q5, [x6, #0x040]
    ldp     q6, q7, [x6, #0x060]
    ldp     q8, q9, [x6, #0x080]
    ldp     q10, q11, [x6, #0x0a0]
    ldp     q12, q13, [x6, #0x0c0]
    ldp     q14, q15, [x6, #0x0e0]
    ldp     q16, q17, [x6, #0x100]
    ldp     q18, q19, [x6, #0x120]
    ldp     q20, q21, [x6, #0x140]
    ldp     q22, q23, [x6, #0x160]
    ldp     q24, q25, [x6, #0x180]
    ldp     q26, q27, [x6, #0x1a0]
    ldp     q28, q29, [x6, #0x1c0]
    ldp     q30, q31, [x6, #0x1e0]
    ldp     x6, x7, [x5, #0x60]
    mov     sp, x6
    msr     fpsr, x7
    ldp     x7, x30, [x5, #0x70]
    msr     fpcr, x7
    ldp     x9, x10, [x5, #0x10]
    ldp     x11, x12, [x5, #0x20]
    ldp     x13, x14, [x5, #0x30]
    ldp     x15, x16, [x5, #0x40]
    ldp     x17, x18, [x5, #0x50]
    ldp     x0, x1, [x5, #0x00]
    cbz     w8, 7f                  /* back, or changed meanwhile: resume */
    cmp     w8, #1
    b.ne    90f                     /* could not be brought back: the crash path */
    ldr     x2, [x1, #F_FAR]
    load_state x4
    b       4f                      /* someone else has the game paused: retried later */
12:


    /* Marked mapped, but a reclaim may have unmapped pages in it (a hole):
       MapPhysicalMemory maps only the unmapped pages of the chunk and does
       nothing when there are none (kern_k_page_table_base.cpp counts every
       block that is not free as mapped); o2n_heap_map shows only the parts
       of an aliased chunk that are not shown. Its result is not checked: if the
       page stays unmapped the retries below end in the crash path. */
    lsl     x6, x8, x7
    add     x6, x3, x6              /* chunk address */
    mov     x5, #1
    lsl     x5, x5, x7              /* chunk size */
    sub     sp, sp, #0x80           /* x0 (the exception type, for the crash path), x1, x2,
                                       x9..x17, the chunk, its size, failed maps so far */
    stp     x0, x1, [sp, #0x00]
    stp     x2, x9, [sp, #0x10]
    stp     x10, x11, [sp, #0x20]
    stp     x12, x13, [sp, #0x30]
    stp     x14, x15, [sp, #0x40]
    stp     x16, x17, [sp, #0x50]
    stp     x6, x5, [sp, #0x60]
    str     xzr, [sp, #0x70]
17: ldp     x0, x1, [sp, #0x60]
    heap_map_svc                    /* MapPhysicalMemory(chunk, size), or the alias */
    cbz     w0, 19f
    /* Out of memory (as at 30 below; a page given back by a reclaim and
       written again lands here): ask for a reclaim pass, wait up to 5 ms
       (oom_wait) and map again, up to OOM_TRIES timed-out waits. Then record
       it and go to the crash path at once (the repeats below would wait
       again for every retry). With oom_aside set the thread waits outside
       the exception instead (at 80). */
    mov     w6, #0x0801
    movk    w6, #0x1, lsl #16       /* RC_LIMIT */
    cmp     w0, w6
    b.eq    18f
    mov     w6, #RC_NOMEM
    cmp     w0, w6
    b.ne    19f
18: aside_or 81f
    mov     w6, #2                  /* restored below, then to 80 */
    b       36f
81: ldr     x6, [sp, #0x70]
    cmp     x6, #OOM_TRIES
    b.hs    34f
    add     x6, x6, #1
    str     x6, [sp, #0x70]
    load_state x4
    mov     w6, #1
    str     w6, [x4, #C_OOM_WANT]
    add     x5, x4, #C_OOM_WAITS
    atomic_inc x5
    oom_wait 0x70
    b       17b
34: load_state x4
    ldr     w6, [x4, #C_FAIL_RC]
    cbnz    w6, 35f
    str     w0, [x4, #C_FAIL_RC]
    ldr     x6, [sp, #0x60]
    str     x6, [x4, #C_FAIL_ADDR]
35: ldr     w6, [x4, #C_FAIL_COUNT]
    add     w6, w6, #1
    str     w6, [x4, #C_FAIL_COUNT]
    mov     w6, #1                  /* restored below, then to the crash path */
    b       36f
19: mov     w6, #0
36: ldp     x0, x1, [sp, #0x00]     /* the SVC return cleared x8..x17 */
    ldp     x2, x9, [sp, #0x10]
    ldp     x10, x11, [sp, #0x20]
    ldp     x12, x13, [sp, #0x30]
    ldp     x14, x15, [sp, #0x40]
    ldp     x16, x17, [sp, #0x50]
    add     sp, sp, #0x80
    cmp     w6, #2
    b.eq    80b
    cbnz    w6, 90f
    load_state x4

4:  ldr     x5, [x4, #C_REP_FAR]
    cmp     x5, x2
    b.eq    5f
    str     x2, [x4, #C_REP_FAR]
    str     wzr, [x4, #C_REP_RUN]
5:  ldr     w5, [x4, #C_REP_RUN]
    add     w5, w5, #1
    str     w5, [x4, #C_REP_RUN]
    cmp     w5, #REPEAT_MAX
    b.hi    6f
    mov     w8, w5
    add     x5, x4, #C_REPEATS
    atomic_inc x5
    cmp     w8, #REPEAT_FAST
    b.ls    7f
    sub     sp, sp, #0x80           /* x9..x17 (an SVC return clears x8..x17), MemoryInfo */
    stp     x9, x10, [sp, #0x00]
    stp     x11, x12, [sp, #0x10]
    stp     x13, x14, [sp, #0x20]
    stp     x15, x16, [sp, #0x30]
    str     x17, [sp, #0x40]
    add     x0, sp, #0x50           /* MemoryInfo (0x28 bytes); x2 = the address */
    svc     #0x06                   /* QueryMemory: waits for the page table lock */
    movz    x0, #0x4240
    movk    x0, #0xf, lsl #16       /* 1000000 ns */
    svc     #0x0B                   /* SleepThread */
    ldp     x9, x10, [sp, #0x00]
    ldp     x11, x12, [sp, #0x10]
    ldp     x13, x14, [sp, #0x20]
    ldp     x15, x16, [sp, #0x30]
    ldr     x17, [sp, #0x40]
    add     sp, sp, #0x80
7:  mov     w0, #0
    svc     #0x28                   /* ReturnFromException(0): resume */
    brk     #0
6:  ldr     w5, [x4, #C_GAVE_UP]
    add     w5, w5, #1
    str     w5, [x4, #C_GAVE_UP]
    b       99f                     /* given up (the give-back path below retries here too) */

    /* Not mapped. Packed (o2n/pack.h): o2n_pack_fault brings its data back,
       in C on its own stack (one thread at a time is in a user exception),
       with x0, x1, x9..x18, x29 and x30 saved; the C code uses general
       registers only. Then resume, or the crash path if it could not. */
10: adrp    x5, g_o2n_pack_bits
    ldr     x5, [x5, :lo12:g_o2n_pack_bits]
    cbz     x5, 50f
    lsr     x6, x8, #6
    ldr     x6, [x5, x6, lsl #3]
    lsr     x6, x6, x8
    tbz     x6, #0, 50f
    lsl     x6, x8, x7
    add     x2, x3, x6              /* chunk address */
    mov     x5, sp
    adrp    x6, g_o2n_pack_stack + 16384
    add     x6, x6, :lo12:g_o2n_pack_stack + 16384
    mov     sp, x6
    sub     sp, sp, #0x80
    stp     x0, x1, [sp, #0x00]
    stp     x9, x10, [sp, #0x10]
    stp     x11, x12, [sp, #0x20]
    stp     x13, x14, [sp, #0x30]
    stp     x15, x16, [sp, #0x40]
    stp     x17, x18, [sp, #0x50]
    stp     x29, x30, [sp, #0x60]
    str     x5, [sp, #0x70]
    mov     x0, x2
    bl      o2n_pack_fault          /* (chunk): 0, RC_ASIDE or a failure */
    mov     w6, w0
    ldp     x0, x1, [sp, #0x00]
    ldp     x9, x10, [sp, #0x10]
    ldp     x11, x12, [sp, #0x20]
    ldp     x13, x14, [sp, #0x30]
    ldp     x15, x16, [sp, #0x40]
    ldp     x17, x18, [sp, #0x50]
    ldp     x29, x30, [sp, #0x60]
    ldr     x5, [sp, #0x70]
    mov     sp, x5
    cbz     w6, 88f
    mov     w5, #RC_ASIDE
    cmp     w6, w5
    b.eq    80b
    b       99f
88: mov     w0, #0
    svc     #0x28                   /* ReturnFromException(0): resume */
    brk     #0

50: lsl     x6, x8, x7
    add     x2, x3, x6              /* chunk address */
    mov     x3, #1
    lsl     x3, x3, x7              /* chunk size */
    stp     x0, x1, [sp, #-0x70]!
    stp     x16, x17, [sp, #0x10]
    stp     x2, x8, [sp, #0x20]
    stp     x9, x10, [sp, #0x30]
    stp     x11, x12, [sp, #0x40]
    stp     x13, x14, [sp, #0x50]
    stp     x15, xzr, [sp, #0x60]   /* 0x68: failed maps of this fault so far */
    mov     x0, x2
    mov     x1, x3
16: adrp    x5, g_o2n_test_short
    ldr     x6, [x5, :lo12:g_o2n_test_short]
    cmp     x6, x0
    b.eq    45f
    heap_map_svc                    /* MapPhysicalMemory(chunk, size), or the alias */
46: ldp     x9, x10, [sp, #0x30]    /* the SVC return cleared x8..x17 */
    ldp     x11, x12, [sp, #0x40]
    ldp     x13, x14, [sp, #0x50]
    ldr     x15, [sp, #0x60]
    ldp     x2, x8, [sp, #0x20]
    load_state x4
    cbnz    w0, 30f

    /* Mark it: bitmap[idx / 64] |= 1 << (idx % 64). */
    ldr     x5, [x4, #C_BITMAP]
    lsr     x6, x8, #6
    add     x5, x5, x6, lsl #3
    and     x6, x8, #63
    mov     x3, #1
    lsl     x3, x3, x6
11: ldaxr   x6, [x5]
    orr     x7, x6, x3
    stlxr   w1, x7, [x5]
    cbnz    w1, 11b
    tst     x6, x3
    b.ne    20f                     /* set meanwhile by o2n_commit_range */
    add     x5, x4, #C_CHUNKS
    atomic_inc x5
    add     x5, x4, #C_FAULTS
    atomic_inc x5

    /* Count the faulting pc and lr pair: a small open-addressed table of
       32-byte entries {pc, count, lr, seen} (diagnostics). x0 is restored
       from the stack below. */
    ldr     x1, [sp, #8]            /* the frame */
    ldr     x2, [x1, #F_PC]
    ldr     x0, [x1, #F_LR]
    /* An lr that is no return address counts as 0: a leaf copy routine
       may keep data in x30, which would spread its faults over thousands of
       pairs and fill the table. */
    tst     x0, #3
    csel    x0, xzr, x0, ne
    ldr     x3, [x4, #C_BASE]
    ldr     x7, [x4, #C_LIMIT]
    sub     x3, x0, x3
    cmp     x3, x7
    csel    x0, xzr, x0, lo
    eor     x3, x2, x0
    ubfx    x3, x3, #2, #6
    mov     w8, #PC_PROBES
12: add     x5, x4, #C_PCS
    add     x5, x5, x3, lsl #5
    ldr     x7, [x5]
    cbz     x7, 13f
    cmp     x7, x2
    b.ne    15f
    ldr     x7, [x5, #16]
    cmp     x7, x0
    b.eq    14f
15: add     x3, x3, #1
    and     x3, x3, #63
    subs    w8, w8, #1
    b.ne    12b
    add     x5, x4, #C_PC_OTHER
    atomic_inc x5
    b       20f
13: str     x0, [x5, #16]           /* lr first: a pair is matched by its pc */
    str     x2, [x5]
14: add     x5, x5, #8
    atomic_inc x5

20: str     xzr, [x4, #C_REP_FAR]
    ldp     x16, x17, [sp, #0x10]
    ldp     x0, x1, [sp], #0x70
    mov     w0, #0
    svc     #0x28                   /* ReturnFromException(0): resume */
    brk     #0

    /* The map failed (w0). Out of memory (LimitReached or OutOfMemory, see
       o2n_commit_rc_waits): ask the supervisor for a reclaim pass
       (oom_want), wait up to 5 ms (oom_wait) and try again, up to OOM_TRIES
       timed-out waits (2 s); with oom_aside set, outside the exception (at 80).
       Other faulting threads wait to enter meanwhile; the supervisor's
       prescan reads only what QueryMemory shows readable, so it never
       waits here (reclaim.c). Then, or for any other result, record it and
       let the crash path report it. */
30: cmp     w0, #RC_AGAIN
    b.ne    37f
    /* RAM compression has the chunk now (o2n_commit_map_owned): it was
       mapped and marked by another thread meanwhile and then taken. Not
       marked here; resumed as a repeat (by the fault's address, as every
       repeat), so the fault comes again and reads the chunk's state. */
    ldp     x16, x17, [sp, #0x10]
    ldp     x0, x1, [sp], #0x70
    ldr     x2, [x1, #F_FAR]
    b       4b
37: mov     w6, #0x0801
    movk    w6, #0x1, lsl #16       /* RC_LIMIT */
    cmp     w0, w6
    b.eq    32f
    mov     w6, #RC_NOMEM
    cmp     w0, w6
    b.ne    33f
32: aside_or 82f
    ldp     x16, x17, [sp, #0x10]
    ldp     x0, x1, [sp], #0x70
    b       80b
82: ldr     x6, [sp, #0x68]
    cmp     x6, #OOM_TRIES
    b.hs    33f
    add     x6, x6, #1
    str     x6, [sp, #0x68]
    mov     w6, #1
    str     w6, [x4, #C_OOM_WANT]
    add     x5, x4, #C_OOM_WAITS
    atomic_inc x5
    oom_wait 0x68
    ldp     x2, x8, [sp, #0x20]
    load_state x4
    ldr     w7, [x4, #C_SHIFT]
    mov     x1, #1
    lsl     x1, x1, x7              /* chunk size */
    mov     x0, x2
    b       16b
33: ldr     w6, [x4, #C_FAIL_RC]
    cbnz    w6, 31f
    str     w0, [x4, #C_FAIL_RC]
    str     x2, [x4, #C_FAIL_ADDR]
31: ldr     w6, [x4, #C_FAIL_COUNT]
    add     w6, w6, #1
    str     w6, [x4, #C_FAIL_COUNT]
    ldp     x16, x17, [sp, #0x10]
    ldp     x0, x1, [sp], #0x70
    b       90f

    /* The boot self-test (packtest.c): this chunk's map finds no memory, once.
       Another SVC in its place, so x8..x17 are lost as after the map. */
45: str     xzr, [x5, :lo12:g_o2n_test_short]
    mov     x0, #0
    svc     #0x0B                   /* SleepThread(0) */
    mov     w0, #0x0801
    movk    w0, #0x1, lsl #16       /* RC_LIMIT */
    b       46b

    /* Not lazy memory's. A fault in the range the give-back covers
       (o2n/giveback.h): a translation fault in a chunk given back maps it
       again (64 KiB), clears its bit and resumes; out of memory, it asks for
       a reclaim pass and waits up to 5 ms between maps (oom_wait), up to
       OOM_TRIES timed-out waits (outside the exception with oom_aside set).
       With `own` set, a permission fault there and a translation fault in a
       chunk whose bit is clear go to the repeats above (x4 the lazy state,
       x2 the address), which resume until the access goes through and give
       up to the crash path after about half a second. Anything else goes to
       the crash path, with x0, x1, x9..x30 and sp as the kernel left them. */
90: cbz     x1, 99f
    ldr     w2, [x1, #F_ESR]
    lsr     w3, w2, #26
    cmp     w3, #0x24               /* data abort from EL0 */
    b.ne    99f
    and     w3, w2, #0x3c           /* DFSC[5:2]: 0b0001 translation, 0b0011 permission */
    adrp    x4, g_o2n_gb
    add     x4, x4, :lo12:g_o2n_gb
    ldr     x5, [x4, #GB_BITS]
    cbz     x5, 99f
    ldr     x2, [x1, #F_FAR]
    ldr     x6, [x4, #GB_BASE]
    ldr     x7, [x4, #GB_SIZE]
    sub     x6, x2, x6
    cmp     x6, x7
    b.hs    99f
    lsr     x8, x6, #16             /* chunk index (O2N_GB_SHIFT) */
    cmp     w3, #0x04
    b.eq    91f
    cmp     w3, #0x0c
    b.ne    99f
    ldr     w6, [x4, #GB_OWN]       /* a permission fault: a reclaim's read-only moment */
    cbz     w6, 99f
    load_state x4
    b       4b
91: lsr     x6, x8, #6
    ldr     x6, [x5, x6, lsl #3]
    lsr     x6, x6, x8
    tbnz    x6, #0, 92f
    ldr     w6, [x4, #GB_OWN]       /* bit clear: mapped again meanwhile, or a fault of its own */
    cbz     w6, 99f
    load_state x4
    b       4b
    /* Given back with its data packed (o2n/pack.h, own memory):
       o2n_pack_own_fault brings it back, as at 10 above. */
92: adrp    x5, g_o2n_pack_own_bits
    ldr     x5, [x5, :lo12:g_o2n_pack_own_bits]
    cbz     x5, 97f
    lsr     x6, x8, #6
    ldr     x6, [x5, x6, lsl #3]
    lsr     x6, x6, x8
    tbz     x6, #0, 97f
    and     x2, x2, #0xffffffffffff0000
    mov     x5, sp
    adrp    x6, g_o2n_pack_stack + 16384
    add     x6, x6, :lo12:g_o2n_pack_stack + 16384
    mov     sp, x6
    sub     sp, sp, #0x80
    stp     x0, x1, [sp, #0x00]
    stp     x9, x10, [sp, #0x10]
    stp     x11, x12, [sp, #0x20]
    stp     x13, x14, [sp, #0x30]
    stp     x15, x16, [sp, #0x40]
    stp     x17, x18, [sp, #0x50]
    stp     x29, x30, [sp, #0x60]
    str     x5, [sp, #0x70]
    mov     x0, x2
    bl      o2n_pack_own_fault
    mov     w6, w0
    ldp     x0, x1, [sp, #0x00]
    ldp     x9, x10, [sp, #0x10]
    ldp     x11, x12, [sp, #0x20]
    ldp     x13, x14, [sp, #0x30]
    ldp     x15, x16, [sp, #0x40]
    ldp     x17, x18, [sp, #0x50]
    ldp     x29, x30, [sp, #0x60]
    ldr     x5, [sp, #0x70]
    mov     sp, x5
    cbz     w6, 88f
    mov     w5, #RC_ASIDE
    cmp     w6, w5
    b.eq    80b
    b       99f
88: mov     w0, #0
    svc     #0x28                   /* ReturnFromException(0): resume */
    brk     #0
97: and     x2, x2, #0xffffffffffff0000
    sub     sp, sp, #0x70           /* x0, x1, x9..x17, the chunk index, the chunk, waits */
    stp     x0, x1, [sp, #0x00]
    stp     x9, x10, [sp, #0x10]
    stp     x11, x12, [sp, #0x20]
    stp     x13, x14, [sp, #0x30]
    stp     x15, x16, [sp, #0x40]
    stp     x17, x8, [sp, #0x50]
    stp     x2, xzr, [sp, #0x60]
93: ldr     x0, [sp, #0x60]
    mov     x1, #0x10000
    svc     #0x2C                   /* MapPhysicalMemory(chunk, 64 KiB): clears x8..x17 */
    cbz     w0, 95f
    mov     w6, #0x0801
    movk    w6, #0x1, lsl #16       /* RC_LIMIT */
    cmp     w0, w6
    b.eq    94f
    mov     w6, #RC_NOMEM
    cmp     w0, w6
    b.ne    95f
94: aside_or 87f
    ldp     x9, x10, [sp, #0x10]    /* the SVC return cleared x8..x17 */
    ldp     x11, x12, [sp, #0x20]
    ldp     x13, x14, [sp, #0x30]
    ldp     x15, x16, [sp, #0x40]
    ldr     x17, [sp, #0x50]
    ldp     x0, x1, [sp, #0x00]
    add     sp, sp, #0x70
    b       80b
87: ldr     x6, [sp, #0x68]
    cmp     x6, #OOM_TRIES
    b.hs    95f
    add     x6, x6, #1
    str     x6, [sp, #0x68]
    load_state x4
    mov     w6, #1
    str     w6, [x4, #C_OOM_WANT]
    add     x5, x4, #C_OOM_WAITS
    atomic_inc x5
    oom_wait 0x68
    b       93b
95: mov     w6, w0
    ldp     x9, x10, [sp, #0x10]    /* the SVC return cleared x8..x17 */
    ldp     x11, x12, [sp, #0x20]
    ldp     x13, x14, [sp, #0x30]
    ldp     x15, x16, [sp, #0x40]
    ldp     x17, x8, [sp, #0x50]
    ldp     x0, x1, [sp, #0x00]
    add     sp, sp, #0x70
    cbnz    w6, 99f
    adrp    x4, g_o2n_gb
    add     x4, x4, :lo12:g_o2n_gb
    ldr     x5, [x4, #GB_BITS]
    lsr     x6, x8, #6
    add     x5, x5, x6, lsl #3
    and     x6, x8, #63
    mov     x3, #1
    lsl     x3, x3, x6
41: ldaxr   x6, [x5]                /* bits[idx / 64] &= ~(1 << (idx % 64)) */
    bic     x7, x6, x3
    stlxr   w2, x7, [x5]
    cbnz    w2, 41b
    tst     x6, x3
    b.eq    43f                     /* cleared meanwhile: counted there */
    add     x5, x4, #GB_OUT
42: ldxr    x6, [x5]
    mov     x7, #0x10000
    cmp     x6, x7
    csel    x7, x7, x6, hs
    sub     x6, x6, x7
    stxr    w2, x6, [x5]
    cbnz    w2, 42b
    add     x5, x4, #GB_TAKEN
44: ldxr    x6, [x5]
    add     x6, x6, #0x10000
    stxr    w2, x6, [x5]
    cbnz    w2, 44b
    add     x5, x4, #GB_FAULTS
    atomic_inc x5
43: mov     w0, #0
    svc     #0x28                   /* ReturnFromException(0): resume */
    brk     #0

    /* An alignment fault (o2n/misalign.h): an exclusive loop the rewrite
       made for an LSE atomic, on an address the Switch 2 serves misaligned.
       o2n_misalign_fault runs the loop in C on the pack stack (one thread at
       a time is in a user exception), from every register: x0..x8, lr and
       sp from the frame, x9..x29 as they are now (registers[32] at sp; x0,
       x1, the kernel's sp and x30 after it). The kernel keeps x9..x29 as
       they are at ReturnFromException, so they are loaded from the array
       first; the C code wrote x0..x8, lr, pc and NZCV into the frame. Not
       mapped or not writable: on as a translation or permission fault
       (ESR's DFSC rewritten in the frame), which maps it and resumes at the
       LDXR; anything else to the crash path. */
70: mov     x5, sp
    adrp    x6, g_o2n_pack_stack + 16384
    add     x6, x6, :lo12:g_o2n_pack_stack + 16384
    mov     sp, x6
    sub     sp, sp, #0x120
    ldp     x2, x3, [x1, #0x00]
    stp     x2, x3, [sp, #0x00]
    ldp     x2, x3, [x1, #0x10]
    stp     x2, x3, [sp, #0x10]
    ldp     x2, x3, [x1, #0x20]
    stp     x2, x3, [sp, #0x20]
    ldp     x2, x3, [x1, #0x30]
    stp     x2, x3, [sp, #0x30]
    ldr     x2, [x1, #0x40]
    stp     x2, x9, [sp, #0x40]
    stp     x10, x11, [sp, #0x50]
    stp     x12, x13, [sp, #0x60]
    stp     x14, x15, [sp, #0x70]
    stp     x16, x17, [sp, #0x80]
    stp     x18, x19, [sp, #0x90]
    stp     x20, x21, [sp, #0xa0]
    stp     x22, x23, [sp, #0xb0]
    stp     x24, x25, [sp, #0xc0]
    stp     x26, x27, [sp, #0xd0]
    stp     x28, x29, [sp, #0xe0]
    ldp     x2, x3, [x1, #F_LR]     /* lr and sp: registers 30 and 31 */
    stp     x2, x3, [sp, #0xf0]
    stp     x0, x1, [sp, #0x100]
    stp     x5, x30, [sp, #0x110]
    mov     x0, sp
    bl      o2n_misalign_fault      /* (registers, frame): x1 is the frame */
    mov     w6, w0
    ldp     x0, x1, [sp, #0x100]
    ldr     x9, [sp, #0x48]
    ldp     x10, x11, [sp, #0x50]
    ldp     x12, x13, [sp, #0x60]
    ldp     x14, x15, [sp, #0x70]
    ldp     x16, x17, [sp, #0x80]
    ldp     x18, x19, [sp, #0x90]
    ldp     x20, x21, [sp, #0xa0]
    ldp     x22, x23, [sp, #0xb0]
    ldp     x24, x25, [sp, #0xc0]
    ldp     x26, x27, [sp, #0xd0]
    ldp     x28, x29, [sp, #0xe0]
    ldp     x5, x30, [sp, #0x110]
    mov     sp, x5
    cbnz    w6, 72f
    mov     w0, #0
    svc     #0x28                   /* ReturnFromException(0): resume after the loop */
    brk     #0
72: ldr     w2, [x1, #F_ESR]
    cmp     w6, #1                  /* O2N_MISALIGN_UNMAPPED */
    b.eq    73f
    cmp     w6, #2                  /* O2N_MISALIGN_READ_ONLY */
    b.ne    99f
    and     w2, w2, #0xffffffc0
    orr     w2, w2, #0x0f           /* permission fault, level 3 */
    b       74f
73: and     w2, w2, #0xffffffc0
    orr     w2, w2, #0x07           /* translation fault, level 3 */
74: str     w2, [x1, #F_ESR]
    b       71b

    /* A data abort taken inside an SDK critical section (the TLS disable
       counter set): the kernel has pinned the thread, which may call no SVC
       but ReturnFromException (o2n/pinfault.h). o2n_pinned_fault hands a
       lazy heap fault to a helper thread and spins until it is done: 0
       resumes, else the crash path with x0, x1 and x30 as the kernel left
       them. */
40: adrp    x6, o2n_hsave
    add     x6, x6, :lo12:o2n_hsave
    str     x0, [x6, #0x280]
    str     x1, [x6, #0x288]
    str     x30, [x6, #0x08]
    mov     x0, x1                  /* the frame */
    mov     w1, w2                  /* esr */
    adrp    x7, o2n_pinned_fault
    add     x7, x7, :lo12:o2n_pinned_fault
    bl      o2n_heap_map_tramp
    adrp    x6, o2n_hsave
    add     x6, x6, :lo12:o2n_hsave
    ldr     x30, [x6, #0x08]
    mov     w8, w0
    ldr     x0, [x6, #0x280]
    ldr     x1, [x6, #0x288]
    cbnz    w8, 99f
    mov     w0, #0
    svc     #0x28                   /* ReturnFromException(0): allowed while pinned */
    brk     #0

    /* The crash path. libnx's entry leaves the user exception
       (svcReturnFromException) before its handler runs, and the handler
       runs on one exception stack with one register dump for every thread,
       so a second thread faulting meanwhile would write over the first
       one's report. The first thread to get here owns the report
       (g_o2n_crash_owner = its TLS pointer, which is per thread) and goes on
       to libnx's entry. If it faults again in its handler it goes on too.
       Any other thread is counted (g_o2n_crash_parked) and resumed in a
       sleep loop on its own stack, which also leaves the user exception, so
       faults of other threads (lazy memory) are still served while the
       report is written. A parked thread's disable count goes to 0 first
       (the kernel refuses every SVC of a thread that has it set and is not
       pinned, ReturnFromException included); one the kernel pinned (the
       interrupt flag at TLS + 0x102) parks at o2n_crash_park_pinned, which
       lets it go. */
99: cbz     x1, 126f                /* no frame: libnx aborts at once */
    adrp    x2, g_o2n_crash_owner
    add     x2, x2, :lo12:g_o2n_crash_owner
    mrs     x3, tpidrro_el0
128: ldaxr  x4, [x2]
    cbz     x4, 127f
    clrex
    cmp     x4, x3
    b.eq    126f                    /* the reporting thread itself */
    ldr     x7, [x1, #F_PC]
    adr     x8, o2n_crash_park_pinned
    sub     x7, x7, x8
    cmp     x7, #4
    b.ls    125f                    /* its unpin was refused: it was not pinned, so it may sleep */
    adrp    x5, g_o2n_crash_parked
    add     x5, x5, :lo12:g_o2n_crash_parked
    atomic_inc x5
    ldr     w8, [x3, #0x100]        /* the count, and at 0x102 the interrupt flag */
    cbz     w8, 125f
    strh    wzr, [x3, #0x100]
    lsr     w8, w8, #16
    adr     x6, o2n_crash_park_pinned
    cbnz    w8, 124f
125: adr    x6, o2n_crash_park
124: str    x6, [x1, #F_PC]         /* the kernel takes the frame's pc back */
    mov     w0, #0
    svc     #0x28                   /* ReturnFromException(0): to the park */
    brk     #0
127: stxr   w5, x3, [x2]
    cbnz    w5, 128b

    /* The crash report makes SVCs a pinned thread may not, and none is allowed
       with the count set: a crash inside a section ended the process without a
       word. The thread is let go first. (It keeps its right to
       ReturnFromException: KThread::SetUnpinnedSvcPermissions. What killed run
       43 was the count, still set, on a thread no longer pinned.) */
126: mrs    x2, tpidrro_el0
    ldr     w3, [x2, #0x100]
    cbz     w3, 98f
    strh    wzr, [x2, #0x100]
    lsr     w3, w3, #16
    cbz     w3, 98f
    stp     x0, x1, [sp, #-0x60]!
    stp     x9, x10, [sp, #0x10]
    stp     x11, x12, [sp, #0x20]
    stp     x13, x14, [sp, #0x30]
    stp     x15, x16, [sp, #0x40]
    str     x17, [sp, #0x50]
    svc     #0x36                   /* SynchronizePreemptionState: clears x8..x17 */
    ldp     x9, x10, [sp, #0x10]
    ldp     x11, x12, [sp, #0x20]
    ldp     x13, x14, [sp, #0x30]
    ldp     x15, x16, [sp, #0x40]
    ldr     x17, [sp, #0x50]
    ldp     x0, x1, [sp], #0x60
98: b       __real___libnx_exception_entry
    .size   __wrap___libnx_exception_entry, . - __wrap___libnx_exception_entry

    /* A thread that faulted inside an SDK critical section may be pinned:
       the kernel then allows it no SleepThread, and runs no other thread of
       the process on its core, the reporting thread's included. It unpins
       itself first (SynchronizePreemptionState, allowed only while pinned).
       If it was not pinned, the kernel refuses the call, and the entry above
       sends it on to the plain park. */
    .global o2n_crash_park_pinned
    .type   o2n_crash_park_pinned, %function
    .balign 4
o2n_crash_park_pinned:
    svc     #0x36                   /* SynchronizePreemptionState */
    b       o2n_crash_park
    .size   o2n_crash_park_pinned, . - o2n_crash_park_pinned

    /* A thread that faulted while another one's crash is reported sleeps
       here for good: the report ends the game. No stack is used. */
    .global o2n_crash_park
    .type   o2n_crash_park, %function
    .balign 4
o2n_crash_park:
    mov     x0, #-1
    lsr     x0, x0, #1              /* INT64_MAX ns */
    svc     #0x0b                   /* SleepThread */
    b       o2n_crash_park
    .size   o2n_crash_park, . - o2n_crash_park

    /* The C function at x7 with x0, x1 (o2n_heap_map for heap_map_svc,
       o2n_pinned_fault for 40 above): x9..x18, the SIMD and FP state and sp
       saved around the call, which runs on the runtime's stack (as
       o2n_zram_fault does); x2..x8 are lost. One thread at a time is in the
       entry, so one save area does. Returns with w0 the result and x30 as
       the bl left it (the caller takes the game's back from o2n_hsave). */
    .type   o2n_heap_map_tramp, %function
    .balign 4
o2n_heap_map_tramp:
    adrp    x5, o2n_hsave
    add     x5, x5, :lo12:o2n_hsave
    str     x30, [x5, #0x00]
    stp     x9, x10, [x5, #0x10]
    stp     x11, x12, [x5, #0x20]
    stp     x13, x14, [x5, #0x30]
    stp     x15, x16, [x5, #0x40]
    stp     x17, x18, [x5, #0x50]
    mov     x6, sp
    mrs     x8, fpsr                /* x7 holds the function */
    stp     x6, x8, [x5, #0x60]
    mrs     x8, fpcr
    str     x8, [x5, #0x70]
    add     x6, x5, #0x80
    stp     q0, q1, [x6, #0x000]
    stp     q2, q3, [x6, #0x020]
    stp     q4, q5, [x6, #0x040]
    stp     q6, q7, [x6, #0x060]
    stp     q8, q9, [x6, #0x080]
    stp     q10, q11, [x6, #0x0a0]
    stp     q12, q13, [x6, #0x0c0]
    stp     q14, q15, [x6, #0x0e0]
    stp     q16, q17, [x6, #0x100]
    stp     q18, q19, [x6, #0x120]
    stp     q20, q21, [x6, #0x140]
    stp     q22, q23, [x6, #0x160]
    stp     q24, q25, [x6, #0x180]
    stp     q26, q27, [x6, #0x1a0]
    stp     q28, q29, [x6, #0x1c0]
    stp     q30, q31, [x6, #0x1e0]
    adrp    x6, g_o2n_zstack_top
    ldr     x6, [x6, :lo12:g_o2n_zstack_top]
    mov     sp, x6
    blr     x7
    mov     w8, w0
    adrp    x5, o2n_hsave
    add     x5, x5, :lo12:o2n_hsave
    add     x6, x5, #0x80
    ldp     q0, q1, [x6, #0x000]
    ldp     q2, q3, [x6, #0x020]
    ldp     q4, q5, [x6, #0x040]
    ldp     q6, q7, [x6, #0x060]
    ldp     q8, q9, [x6, #0x080]
    ldp     q10, q11, [x6, #0x0a0]
    ldp     q12, q13, [x6, #0x0c0]
    ldp     q14, q15, [x6, #0x0e0]
    ldp     q16, q17, [x6, #0x100]
    ldp     q18, q19, [x6, #0x120]
    ldp     q20, q21, [x6, #0x140]
    ldp     q22, q23, [x6, #0x160]
    ldp     q24, q25, [x6, #0x180]
    ldp     q26, q27, [x6, #0x1a0]
    ldp     q28, q29, [x6, #0x1c0]
    ldp     q30, q31, [x6, #0x1e0]
    ldp     x6, x7, [x5, #0x60]
    mov     sp, x6
    msr     fpsr, x7
    ldr     x7, [x5, #0x70]
    msr     fpcr, x7
    ldp     x9, x10, [x5, #0x10]
    ldp     x11, x12, [x5, #0x20]
    ldp     x13, x14, [x5, #0x30]
    ldp     x15, x16, [x5, #0x40]
    ldp     x17, x18, [x5, #0x50]
    ldr     x30, [x5, #0x00]
    mov     w0, w8
    ret
    .size   o2n_heap_map_tramp, . - o2n_heap_map_tramp

    /* A pinned thread, or one that waits for memory (80 above), out of its
       exception: x0 is its slot. x9..x18 go to
       the slot (x0..x8, lr and sp are there already; C keeps x19..x29) and
       every SIMD register to the slot's own stack, before the first SVC: the
       thread may stand in the middle of a memcpy, and its stack may be small.
       Then it lets itself go and brings the memory in
       (o2n_pack_section_fault, after WhiteCoreWebUI's fix in
       https://github.com/WhiteCoreWebUI/Ounce2NX, 2e96055). */
    .global o2n_unpin_tramp
    .type   o2n_unpin_tramp, %function
    .balign 4
o2n_unpin_tramp:
    stp     x9, x10, [x0, #0x70]
    stp     x11, x12, [x0, #0x80]
    stp     x13, x14, [x0, #0x90]
    stp     x15, x16, [x0, #0xa0]
    str     x17, [x0, #0xb0]
    str     x18, [x0, #0xc0]
    adrp    x9, g_o2n_unpin_slots
    add     x9, x9, :lo12:g_o2n_unpin_slots
    sub     x9, x0, x9
    lsr     x9, x9, #UNPIN_SLOT_SHIFT /* the slot's number */
    add     x10, x9, #1
    lsl     x10, x10, #UNPIN_STACK_SHIFT
    adrp    x11, g_o2n_unpin_stacks
    add     x11, x11, :lo12:g_o2n_unpin_stacks
    add     x10, x10, x11
    mov     sp, x10
    sub     sp, sp, #0x220
    stp     q0, q1, [sp, #0x020]
    stp     q2, q3, [sp, #0x040]
    stp     q4, q5, [sp, #0x060]
    stp     q6, q7, [sp, #0x080]
    stp     q8, q9, [sp, #0x0a0]
    stp     q10, q11, [sp, #0x0c0]
    stp     q12, q13, [sp, #0x0e0]
    stp     q14, q15, [sp, #0x100]
    stp     q16, q17, [sp, #0x120]
    stp     q18, q19, [sp, #0x140]
    stp     q20, q21, [sp, #0x160]
    stp     q22, q23, [sp, #0x180]
    stp     q24, q25, [sp, #0x1a0]
    stp     q26, q27, [sp, #0x1c0]
    stp     q28, q29, [sp, #0x1e0]
    stp     q30, q31, [sp, #0x200]
    mrs     x10, fpsr
    mrs     x11, fpcr
    stp     x10, x11, [sp, #0x00]
    stp     x0, x9, [sp, #0x10]
    /* SynchronizePreemptionState lets a pinned thread go. Only such a thread
       may call it: the kernel takes it from every other one (KThread::
       SetUnpinnedSvcPermissions), where it is an undefined SVC and the process
       dies (EVT168, at the first packed chunk that had to come from the SD
       card). One that only waits for memory was never pinned. The count is 0
       here (the entry keeps it in the slot), so no interrupt pins the thread
       before it is done. */
    mrs     x10, tpidrro_el0
    ldrh    w10, [x10, #0x102]
    cbz     w10, 1f
    svc     #0x36
1:
    ldp     x3, x1, [sp, #0x10]
    ldr     x0, [x3, #0xb8]
    ldr     w2, [x3, #0xc8]
    bl      o2n_pack_section_fault  /* (address, slot number, the count): puts the count back */
2:  ldp     q0, q1, [sp, #0x020]
    ldp     q2, q3, [sp, #0x040]
    ldp     q4, q5, [sp, #0x060]
    ldp     q6, q7, [sp, #0x080]
    ldp     q8, q9, [sp, #0x0a0]
    ldp     q10, q11, [sp, #0x0c0]
    ldp     q12, q13, [sp, #0x0e0]
    ldp     q14, q15, [sp, #0x100]
    ldp     q16, q17, [sp, #0x120]
    ldp     q18, q19, [sp, #0x140]
    ldp     q20, q21, [sp, #0x160]
    ldp     q22, q23, [sp, #0x180]
    ldp     q24, q25, [sp, #0x1a0]
    ldp     q26, q27, [sp, #0x1c0]
    ldp     q28, q29, [sp, #0x1e0]
    ldp     q30, q31, [sp, #0x200]
    ldp     x10, x11, [sp, #0x00]
    msr     fpsr, x10
    msr     fpcr, x11
    ldr     x0, [sp, #0x10]
    ldr     x18, [x0, #0xc0]
o2n_unpin_trap:
    .inst   0x00000000              /* udf: back to the entry */
    /* From the entry (at 66): the trap found the count set and another thread
       pinned on this core. With the count at 0 a while, then again. The kernel
       keeps x18..x30 and sp over an SVC; the rest is loaded again at 2. */
o2n_unpin_again:
    movz    x0, #0x4240
    movk    x0, #0xf, lsl #16       /* 1000000 ns */
    svc     #0x0B                   /* SleepThread */
    ldr     x0, [sp, #0x10]
    ldr     w10, [x0, #0xc8]
    mrs     x9, tpidrro_el0
    strh    w10, [x9, #0x100]
    b       2b
    .size   o2n_unpin_tramp, . - o2n_unpin_tramp

    .bss
    .balign 16
    .global g_o2n_unpin_slots
g_o2n_unpin_slots:
    .space  UNPIN_SLOTS * UNPIN_SLOT
    .balign 16
g_o2n_unpin_stacks:
    .space  UNPIN_SLOTS * UNPIN_STACK
    .global g_o2n_unpin_count
    .balign 8
g_o2n_unpin_count:
    .space  8
    .global g_o2n_aside_count
g_o2n_aside_count:                  /* faults that waited outside the exception */
    .space  8
    .global g_o2n_aside_here
g_o2n_aside_here:                   /* 1: this exception found no slot for that */
    .space  8
    .global g_o2n_test_short
g_o2n_test_short:                   /* packtest.c: the chunk at 45 above; else 0 */
    .space  8
    .global g_o2n_pin_helpers
g_o2n_pin_helpers:                  /* 1: upstream's helpers serve pinned faults (boot.c) */
    .space  8
    .section .text.o2n_commit_entry, "ax", %progbits

    /* int o2n_safe_all_zero(const void *p, size_t n): 1 if the n bytes at p
       (8-byte aligned, n a multiple of 8) are all zero, 0 if not, -1 if a
       read faulted (the entry above resumes at the fix-up). */
    .global o2n_safe_all_zero
    .type   o2n_safe_all_zero, %function
    .balign 4
o2n_safe_all_zero:
    add     x2, x0, x1
1:  cmp     x0, x2
    b.hs    3f
o2n_safe_all_zero_load:
    ldr     x3, [x0], #8
    cbz     x3, 1b
    mov     w0, #0
    ret
3:  mov     w0, #1
    ret
o2n_safe_all_zero_fix:
    mov     w0, #-1
    ret
    .size   o2n_safe_all_zero, . - o2n_safe_all_zero

    /* int o2n_safe_copy(void *dst, const void *src, size_t n): copies n bytes
       (n a multiple of 16); 0, or -1 if a read faulted (the entry above
       resumes at the fix-up). */
    .global o2n_safe_copy
    .type   o2n_safe_copy, %function
    .balign 4
o2n_safe_copy:
    add     x3, x1, x2
1:  cmp     x1, x3
    b.hs    3f
o2n_safe_copy_load:
    ldp     x4, x5, [x1], #16
    stp     x4, x5, [x0], #16
    b       1b
3:  mov     w0, #0
    ret
o2n_safe_copy_fix:
    mov     w0, #-1
    ret
    .size   o2n_safe_copy, . - o2n_safe_copy

/* uint32_t o2n_commit_svc_map(uint64_t addr, uint64_t size) and the unmap:
   raw SVCs, safe on game threads. */
    .section .text.o2n_commit_svc, "ax", %progbits
    .global o2n_commit_svc_map
    .type   o2n_commit_svc_map, %function
    .balign 4
o2n_commit_svc_map:
    svc     #0x2C
    ret
    .size   o2n_commit_svc_map, . - o2n_commit_svc_map

    .global o2n_commit_svc_unmap
    .type   o2n_commit_svc_unmap, %function
    .balign 4
o2n_commit_svc_unmap:
    svc     #0x2D
    ret
    .size   o2n_commit_svc_unmap, . - o2n_commit_svc_unmap

/*
 * void o2n_commit_test_load(uint64_t addr, void *dump): the boot self-tests of
 * resuming. Loads known values into x1..x30 (not x18), v0..v31, NZCV, FPSR and
 * FPCR, reads the word at addr into x18 (unmapped: the entry above must bring
 * the memory in and resume), then dumps them: x0 at +0, x_n at +8n, NZCV at
 * +0x100, FPSR at +0x108, FPCR at +0x110, q_n at +0x200 + 16n.
 * void o2n_commit_test_regs(uint64_t addr): the same with the dump at addr.
 */
    .section .text.o2n_commit_test_regs, "ax", %progbits
    .global o2n_commit_test_regs
    .type   o2n_commit_test_regs, %function
    .global o2n_commit_test_load
    .type   o2n_commit_test_load, %function
    .balign 4
o2n_commit_test_regs:
    mov     x1, x0
o2n_commit_test_load:
    stp     x29, x30, [sp, #-0xc0]!
    stp     x19, x20, [sp, #0x10]
    stp     x21, x22, [sp, #0x20]
    stp     x23, x24, [sp, #0x30]
    stp     x25, x26, [sp, #0x40]
    stp     x27, x28, [sp, #0x50]
    stp     d8, d9, [sp, #0x60]
    stp     d10, d11, [sp, #0x70]
    stp     d12, d13, [sp, #0x80]
    stp     d14, d15, [sp, #0x90]
    str     x1, [sp, #0xa0]
    mrs     x2, fpsr
    mrs     x3, fpcr
    stp     x2, x3, [sp, #0xb0]

    .irp n, 0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
    mov     x1, #(0x5100 + \n)
    dup     v\n\().2d, x1
    .endr
    mov     x1, #0x9f               /* every exception flag, and QC */
    movk    x1, #0x0800, lsl #16
    msr     fpsr, x1
    mov     x1, #0x00c00000         /* round towards zero */
    msr     fpcr, x1
    mov     x1, #0x60000000         /* Z and C set */
    msr     nzcv, x1
    .irp n, 1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,19,20,21,22,23,24,25,26,27,28,29,30
    mov     x\n, #(0xa500 + \n)
    .endr

    ldr     x18, [x0]               /* first touch */

    str     x0, [sp, #0xa8]
    ldr     x0, [sp, #0xa0]
    stp     x1, x2, [x0, #0x08]
    stp     x3, x4, [x0, #0x18]
    stp     x5, x6, [x0, #0x28]
    stp     x7, x8, [x0, #0x38]
    stp     x9, x10, [x0, #0x48]
    stp     x11, x12, [x0, #0x58]
    stp     x13, x14, [x0, #0x68]
    stp     x15, x16, [x0, #0x78]
    stp     x17, x18, [x0, #0x88]
    str     x19, [x0, #0x98]
    stp     x20, x21, [x0, #0xa0]
    stp     x22, x23, [x0, #0xb0]
    stp     x24, x25, [x0, #0xc0]
    stp     x26, x27, [x0, #0xd0]
    stp     x28, x29, [x0, #0xe0]
    str     x30, [x0, #0xf0]
    ldr     x1, [sp, #0xa8]
    str     x1, [x0]
    mrs     x1, nzcv
    str     x1, [x0, #0x100]
    mrs     x1, fpsr
    mrs     x2, fpcr
    stp     x1, x2, [x0, #0x108]
    ldp     x1, x2, [sp, #0xb0]
    msr     fpsr, x1
    msr     fpcr, x2
    add     x1, x0, #0x200
    stp     q0, q1, [x1, #0x000]
    stp     q2, q3, [x1, #0x020]
    stp     q4, q5, [x1, #0x040]
    stp     q6, q7, [x1, #0x060]
    stp     q8, q9, [x1, #0x080]
    stp     q10, q11, [x1, #0x0a0]
    stp     q12, q13, [x1, #0x0c0]
    stp     q14, q15, [x1, #0x0e0]
    stp     q16, q17, [x1, #0x100]
    stp     q18, q19, [x1, #0x120]
    stp     q20, q21, [x1, #0x140]
    stp     q22, q23, [x1, #0x160]
    stp     q24, q25, [x1, #0x180]
    stp     q26, q27, [x1, #0x1a0]
    stp     q28, q29, [x1, #0x1c0]
    stp     q30, q31, [x1, #0x1e0]

    ldp     d8, d9, [sp, #0x60]
    ldp     d10, d11, [sp, #0x70]
    ldp     d12, d13, [sp, #0x80]
    ldp     d14, d15, [sp, #0x90]
    ldp     x19, x20, [sp, #0x10]
    ldp     x21, x22, [sp, #0x20]
    ldp     x23, x24, [sp, #0x30]
    ldp     x25, x26, [sp, #0x40]
    ldp     x27, x28, [sp, #0x50]
    ldp     x29, x30, [sp], #0xc0
    ret
    .size   o2n_commit_test_load, . - o2n_commit_test_load
    .size   o2n_commit_test_regs, . - o2n_commit_test_regs

    /* RAM compression's save area (o2n_zram_fault above): x0, x1, x9..x18,
       sp, fpsr, fpcr, x30, then q0..q31. */
    .section .bss.o2n_zsave, "aw", %nobits
    .balign 16
o2n_zsave:
    .space  0x280

    /* o2n_heap_map_tramp's save area: its return, the game's x30, x9..x18,
       sp, fpsr, fpcr, then q0..q31; at 0x280 x0 and x1 for 40 above. */
    .section .bss.o2n_hsave, "aw", %nobits
    .balign 16
o2n_hsave:
    .space  0x290
