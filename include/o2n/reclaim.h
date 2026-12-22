#pragma once

/*
 * Memory reclaim: when the process runs short, all-zero pages of the game's
 * lazy heap are given back to the system (src/runtime/reclaim.c). A page the
 * game touches again is mapped afresh and reads zero, as before.
 *
 * A pass first finds runs of zero pages while the game runs, then pauses the
 * game's threads for a few milliseconds at a time and, for each run that no
 * SVC in flight names (o2n_gate_inflight) and that lies outside every NVN
 * memory pool, makes it read-only, checks it again and unmaps it
 * (o2n_commit_reclaim). Pages the kernel or a device holds (IPC, transfer
 * memory, device mappings) fail the kernel's checks and are kept.
 */

#include <stdbool.h>
#include <stdint.h>

#include "o2n/commit.h"

/* Allocates the pass's bookkeeping and turns partial-chunk reclaims on.
   Launcher thread, after the lazy heap is set up. Returns false (and logs)
   if it cannot; reclaims are then off. */
bool o2n_reclaim_init(void);

/* With lazy memory: passes also give back all-zero 64 KiB chunks of the
   memory the game maps itself (o2n_gb_reclaim), after a boot self-test; a
   game that maps nothing itself is not touched by it. Launcher thread,
   after o2n_reclaim_init. */
void o2n_reclaim_own(void);

/* Supervisor thread, every poll: a pass when the free memory is below the
   reclaim mark (and the last pass is not too recent). */
void o2n_reclaim_tick(void);
/* Whether a pass for a failed map (oom_want, o2n/commit.h) may run now: the
   last one was 20 ms ago and gave memory back, or 100 ms ago. With
   memory_wait_wake the supervisor runs its tick at once when it may. */
bool o2n_reclaim_oom_ready(void);

/* A pass now, for at least want bytes, from any runtime thread (the NVN
   service before it refuses GPU memory). failed: a map has failed or is
   refused without enough, so data finalized pools left that the game used
   again may go too (last). Returns the bytes given back. Rate limited;
   never on a game thread. */
uint64_t o2n_reclaim_now(uint64_t want, bool failed);

/* memory_backoff_ms (o2n/config.h): 0 for none. Boot, before the game. */
void o2n_reclaim_set_backoff(uint32_t ms);
/* memory_pack_steady (o2n/config.h): 0 for none. Boot, before the game. */
void o2n_reclaim_set_steady(uint32_t mib);
/* memory_pack_burst (o2n/config.h): 0 off, 1 on, 2 urgent. Boot, before the
   game. */
void o2n_reclaim_set_burst(uint32_t mode);

/* memory_pack_card_below (o2n/cardwhen.h), boot. */
void o2n_reclaim_set_card_below(uint32_t mib);

/* Times the game's threads were paused for a reclaim so far (any thread). */
uint64_t o2n_reclaim_pauses(void);
/* Nanoseconds the game's threads were held for reclaim batches so far. */
uint64_t o2n_reclaim_pause_ns(void);
/* Passes so far in the urgent form (not the background one), and of those
   the ones made for a thread waiting for memory or a failed map. */
uint64_t o2n_reclaim_urgent_passes(void);
/* reclaim_urgent_below_mib (o2n/config.h). */
void o2n_reclaim_set_urgent_below(uint32_t mib);
uint64_t o2n_reclaim_waited_passes(void);
/* Whether the free memory has read under the reclaim mark at a tick since
   boot. */
bool o2n_reclaim_ran_short(void);
/* Bytes the passes gave back so far (any thread; log figures). */
uint64_t o2n_reclaim_bytes(void);

/* The status line (supervisor). Also the least free memory seen at a tick
   since the last status line, when under the reclaim mark (always at the
   final one), and the least since boot. */
void o2n_reclaim_log_status(bool final);

/* The runtime heap (O2N_LAUNCHER_HEAP) for a log line: what it took from
   the system, what is in use and free in it. With largest, also the
   largest block one allocation gets now, found by taking blocks of the
   heap's free size for a moment: for failure lines only, as another
   thread's allocation can fail meanwhile. */
void o2n_heap_text(char *buf, size_t cap, bool largest);
/* Whether page-aligned blocks of a and b bytes, then margin bytes more,
   can all be taken now, in that order (a size of 0 is skipped); nothing
   is kept. */
bool o2n_heap_room(uint64_t a, uint64_t b, uint64_t margin);

/* The reclaim's checks for a give-back in a pause (RAM compression's
   self-test uses them too). */
const O2nReclaimOps *o2n_reclaim_ops(void);

/* Taken around anything that pauses the game's threads (the reclaim and
   the stall report), so one never resumes a thread the other paused. */
void o2n_pause_lock(void);
/* The same without waiting: false if it is taken. */
bool o2n_pause_trylock(void);
void o2n_pause_unlock(void);
/* Pauses a game thread (handle, and its place from o2n_gate_threads_at), under
   the pause lock. The kernel pauses a thread that is pinned in one of the
   SDK's preemption-free sections only once the section ends, and makes the
   caller wait for that: for good, if the section waits for the caller in
   turn (a thread that faulted in one waits for the exception slot, which a
   paused thread or the caller itself may hold; another spins for the first
   one's lock). So the section's end is waited for here first, wait_ns at most.
   A thread found with the count set at every try for two seconds, and never
   pinned, does not run: it waits in the kernel with the count left set. It is
   paused the plain way then, which does not wait for a thread that is not
   pinned; without that, one such thread would refuse every reclaim pass for
   the rest of the run. 0; O2N_PAUSE_SECTION if the section did not end, with
   nothing asked; or the kernel's result. */
#define O2N_PAUSE_SECTION 0xfffffffeu
uint32_t o2n_pause_thread(uint32_t handle, uint8_t at, uint64_t wait_ns);
/* Whether the pause lock is taken (the supervisor watchdog's report). */
bool o2n_pause_lock_taken(void);
/* Around a read of the game's memory that may fault (o2n_safe_copy,
   o2n_safe_all_zero), from a runtime thread a reclaim pass or a packing stage
   has below the game's threads: the thread at the supervisor's own priority
   for the read, then as before (the value read_up returns goes to read_down;
   -1, nothing changed, at any other priority). A fault waits in the kernel
   for the user exception slot (KProcess::EnterUserException) and the thread
   that holds it inherits the waiter's priority, no more. Run 233 (MKW): the
   supervisor's pack read at 0x3B faulted while a game thread at 45, held to
   core 2, was in the exception entry; a thread at 44 spinning on core 2 left
   it no CPU, so the supervisor stood still until the run ended. At 24 the
   holder runs at 24 and leaves the entry within microseconds. */
int o2n_reclaim_read_up(void);
void o2n_reclaim_read_down(int was);
