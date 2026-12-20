// From the Mario Kart World 1.0.0 notes in kbdfh98uv/Ounce2NX-MKW (MIT, PR #1,
// docs/mkw/contrib-1.0.0), tested there on a Switch 1 with Ounce2NX v0.1.3.
// Mario Kart World: a job pool's sync that waits for good on a worker that
// never finishes. Source of patches/30-pool-sync.ini: run
// scripts/o2n_cave.py on this file after a change.
//
// A thread that hands a batch to a pool (main+0x1ca878) wakes the pool's
// workers, runs the batch's jobs itself (main+0x15a4a0), then waits on each
// woken worker's done event, W+0x200 (main+0x15a4dc). A worker sets it
// when it leaves its loop (main+0x663a4), which it does on its stop flag
// (W+0xe8 bit 1) or the pool's (job manager +0xec bit 1). In run 13 the
// batch was over, yet the pool's core 0 worker kept sleeping and checking
// for jobs with neither flag set, and the thread that synced (itself a
// worker of another pool, inside one of its jobs) waited on it for good.
//
// The wait becomes 1 ms waits (105 ms until MKW run 106: idle workers that
// never woke cost 105 ms each sync, about four a frame, so every frame took
// 421 ms with the CPU and GPU idle); after each that times out, a worker that is
// asleep with no job ([W+0xe0], its sleep mark, which the batch's kick
// cleared: it ran since and found nothing to do) gets its stop flag and a
// wake. A worker that is not asleep is running a job or has not run yet; it
// is waited for again. (Run 15, with 21 ms and no sleep check, crashed in a
// load on an array a job had not made yet.) The sync thread only gets here once its own
// loop has left, so the batch's jobs are all taken: a worker that is still
// running one finishes it first, as it checks its flags only at the top of
// its loop.
//
// Leaf of the cave: a small stack frame, caller-saved registers only.

//! base = 0x0
//! patch = main+0x15a4dc 0x949b4c29 bl:{sync_wait} pool sync: wait on a worker, stop it if it lingers

    .text
    .global sync_wait

// x0: the worker's done event (W+0x200). Returns when it is signalled.
    .p2align 4
sync_wait:
    stp     x29, x30, [sp, #-0x20]!
    mov     x29, sp
    str     x0, [sp, #0x10]
1:  ldr     x0, [sp, #0x10]
    movz    x1, #0xf, lsl #16       // 1 ms (983040 ns; TimeSpan, ns)
    bl      main_282d570            // nn::os::TimedWaitLightEvent
    tbnz    w0, #0, 3f
    ldr     x8, [sp, #0x10]
    sub     x9, x8, #0x200 - 0xe0   // W+0xe0: its sleep mark
    ldr     x9, [x9]
    cbz     x9, 1b
    sub     x8, x8, #0x200 - 0xe8   // W+0xe8: the worker's flags
2:  ldxr    w9, [x8]
    orr     w9, w9, #2              // bit 1: stop
    stxr    w10, w9, [x8]
    cbnz    w10, 2b
    ldr     x0, [sp, #0x10]
    sub     x0, x0, #0x200 - 0x1a8  // W+0x1a8: the event it sleeps on
    bl      main_282d550            // nn::os::SignalLightEvent
    b       1b
3:  ldp     x29, x30, [sp], #0x20
    ret
