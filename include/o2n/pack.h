#pragma once
/*
 * Packed memory: chunks of the lazy heap kept compressed while the game
 * does not touch them.
 *
 * When the process runs short, a reclaim pass (src/runtime/reclaim.c) also
 * packs mapped 64 KiB chunks of the lazy heap outside every NVN pool: it
 * compresses a chunk (LZ4 block format) into the runtime's store while the
 * game runs, then, with the game paused, checks that the chunk is unchanged,
 * that no pool and no SVC in flight names it, marks it packed and unmaps it.
 * The store lives in the alias region below the side range, in 64 KiB pages
 * mapped as they are needed.
 *
 * A packed chunk reads its old bytes again whenever anyone needs it:
 *  - a thread touches it: the exception entry (commit_asm.s) sees the packed
 *    bit and calls o2n_pack_fault on its own stack;
 *  - an SVC is about to name it (o2n_commit_range), or the game makes an NVN
 *    pool over it (o2n_pack_restore_range);
 *  - a zero fill covers it whole: its data is dropped instead (it reads zero
 *    from then on, as the fill wants).
 * A restore maps the chunk, at once maps it away as a stack alias
 * (svcMapMemory: the chunk is then inaccessible, and another thread touching
 * it retries a permission fault until the alias is undone), writes the data
 * through the alias and unmaps the alias. Only between the map and the alias
 * (one SVC apart) could another thread read zeros there.
 *
 * A chunk that does not compress (EVT170) is kept as it is, in a store page of
 * its own, if the store has a file on the SD card (memory_pack_card): that wins
 * nothing until the page is on the card, and the whole 64 KiB then. Up to
 * EVT169 such chunks stayed in memory for good.
 *
 * Chunks that come back are left out of later passes for a while (30 s,
 * doubling, and for good after the fifth time; at once for a chunk touched
 * inside a preemption-free section of the SDK, o2n_pack_section_fault).
 */
#include "o2n/packpolicy.h"
#include <stdbool.h>
#include <stdint.h>

/* One bit per lazy chunk: packed. NULL while packing is off; the exception
   entry reads this pointer. */
extern uint64_t *g_o2n_pack_bits;
/* One bit per chunk of the give-back's covered range (o2n/giveback.h): an
   own chunk packed (its give-back bit is set too). NULL until
   o2n_pack_own_init; the exception entry reads this pointer. */
extern uint64_t *g_o2n_pack_own_bits;

/* Sets packing up for the lazy heap (64 KiB chunks only), with its store
   reserved at [store, store + store_size). False if not. */
bool o2n_pack_init(uint64_t store, uint64_t store_size);
bool o2n_pack_on(void);
/* memory_pack = own: the lazy heap is never packed, only the memory the game
   maps itself (set before o2n_pack_init). o2n_pack_lazy_on: packing is on
   and covers the lazy heap. */
void o2n_pack_lazy_off(void);
bool o2n_pack_lazy_on(void);
/* Packs the memory the game maps itself too (after own-memory reclaims are
   on: the give-back covers it). True if on. */
bool o2n_pack_own_init(void);

/* The exception entry: restores the packed chunk at chunk. 0 when it reads
   its data again (or was restored meanwhile), O2N_COMMIT_ASIDE if that takes a
   wait outside the exception, or why it could not be. */
uint32_t o2n_pack_fault(uint64_t chunk);
uint32_t o2n_pack_own_fault(uint64_t chunk);
/* o2n_unpin_tramp (commit_asm.s): brings in the memory at far that a thread
   touched inside a preemption-free section of the SDK, whose exceptions the
   entry cannot serve (the thread is pinned in them), or that found no memory
   or lies packed on the SD card, or that would wait for another thread's
   restore (o2n/commit.h oom_aside). Outside the exception, on the stack of the
   thread's slot, with the preemption disable count at 0; count is what it was,
   and is put back at the end. */
void o2n_pack_section_fault(uint64_t far, uint32_t slot, uint32_t count);
/* The gate, after the game's SynchronizePreemptionState: the calling thread has
   left its section, and gets the priority back that o2n_pack_section_fault
   raised. */
void o2n_pack_section_over(void);
/* Restores every packed chunk [addr, addr + size) touches. 0, or the first
   failure's result. Any thread. */
uint32_t o2n_pack_restore_range(uint64_t addr, uint64_t size);
/* Restores the packed chunk at chunk (o2n_commit_range's hook). */
uint32_t o2n_pack_restore_one(uint64_t chunk);
/* A zero fill covers the chunk at chunk whole: its packed data is dropped. */
void o2n_pack_discard(uint64_t chunk);
/* The game unmaps [addr, addr + size) of its own memory: the packed chunks
   it covers whole are dropped, those it covers in part restored. */
uint32_t o2n_pack_unmap_ahead(uint64_t addr, uint64_t size);

/* Reclaim pass helpers (supervisor thread). Reads the chunk at chunk; a
   chunk whose bytes stayed the same for O2N_PACK_COLD_SECONDS since an
   earlier read is compressed into the store. 1 with *hash set if it is
   ready to pack, 0 if not now, -1 if the store refused room (stop). */
#define O2N_PACK_COLD_SECONDS 5u
/* With the swap file (o2n/swap.h) chunks go cold sooner: a scene load outran
   the packing at 5 s (most chunks were not cold yet when memory ran out). */
#define O2N_PACK_COLD_SECONDS_SWAP 3u
int o2n_pack_prepare(uint64_t chunk, uint64_t *hash);
/* With the game paused: if the chunk still hashes to hash, packs it (marks,
   unmaps). True if it is packed now. Otherwise its prepared data is freed. */
bool o2n_pack_commit(uint64_t chunk, uint64_t hash);
/* Around such a pause, from before the first thread is paused: holds the pack
   lock, so no paused thread does. False (nothing to end) without
   memory_pack_card. */
bool o2n_pack_batch_begin(void);
void o2n_pack_batch_end(void);
/* True if the packed chunk at chunk lies in the store as it is: no memory won
   until its page is on the card. */
bool o2n_pack_is_raw(uint64_t chunk);
/* Why the mapped chunk at chunk (outside every pool) is not packed now, for the
   census of what stays in memory (reclaim.c). Takes no lock. */
typedef enum {
    O2N_PACK_WHY_NEW,      /* never read, or not since it came back */
    O2N_PACK_WHY_WARM,     /* read lately: not cold yet, or it changes */
    O2N_PACK_WHY_BACKOFF,  /* came back up to four times: later again */
    O2N_PACK_WHY_GIVEN_UP, /* came back five times: in bursts only */
    O2N_PACK_WHY_SECTION,  /* came back inside a preemption-free section */
    O2N_PACK_WHY_REJECTED, /* does not compress, and the card had no room yet */
    O2N_PACK_WHY_OTHER,    /* changed before its pause, not plain memory, ... */
    O2N_PACK_WHY_N
} O2nPackWhy;
O2nPackWhy o2n_pack_why(uint64_t chunk);
/* Frees a prepared chunk's data that was not committed. */
void o2n_pack_cancel(uint64_t chunk);
/* memory_pack_windows (o2n/winrel.h): veto(chunk) is asked under the pack
   lock right before a chunk is marked packed and unmapped; true leaves it
   (a chunk an NVN pool's GPU block is about to map again). NULL: none.
   o2n_pack_fence takes the pack lock and drops it: a commit under way has
   unmapped its chunk by then, and a later one asks the veto. Boot sets the
   veto; the graphics service calls the fence. */
void o2n_pack_set_veto(bool (*veto)(uint64_t chunk));
void o2n_pack_fence(void);
/* Commits the veto refused so far (no lock: a count for the log). */
uint64_t o2n_pack_vetoed(void);
/* memory_pack_burst (src/runtime/reclaim.c pack_burst): while on, a chunk is cold
   after O2N_PACK_BURST_SECONDS, and one that came back may be packed again
   sooner, one given up for good too (not one that does not compress, nor
   one that came back inside a preemption-free section).
   o2n_pack_seen: whether an earlier read of the chunk is that old, so the next
   one may pack it. Supervisor. */
#define O2N_PACK_BURST_SECONDS 2u /* of whole seconds: 1 to 2 s */
void o2n_pack_set_burst(bool on);
/* The hot guard of bursts (o2n/packpolicy.h): while on, a burst leaves a
   chunk that came back hot for O2N_PACK_HOT_HOLD_S. On at boot. Supervisor. */
void o2n_pack_set_hot_guard(bool on);
/* The cold age outside bursts, O2N_PACK_COLD_SECONDS unless
   memory_pack_burst = auto raises it while packed chunks keep coming back
   (o2n/packpolicy.h). Supervisor. */
void o2n_pack_set_steady_cold(uint32_t s);
bool o2n_pack_seen(uint64_t chunk);

/* The store's copy on the SD card (o2n/packcard.h). write: one run of pages
   that are not on it yet, at most O2N_PACK_CARD_RUN; in steady play full pages
   that took nothing for a while, with urgent any settled one. The bytes
   written, 0 if there was nothing to write or it failed. drop: unmaps pages
   that are on it, want bytes if there are that many: the bytes. Supervisor;
   drop also the graphics service. */
#define O2N_PACK_CARD_RUN (512u << 10)
/* While o2n_pack_card_hurry is on (a scene loads, or next to nothing is free):
   longer writes, which cards take faster, not behind the game's reads. A read of
   a packed chunk may wait behind one, so not while the game plays. */
#define O2N_PACK_CARD_RUN_HURRY (2048u << 10)
void o2n_pack_card_hurry(bool on);
/* memory_pack_card_layout, memory_pack_card_read, memory_pack_card_readahead
   (boot, before o2n_pack_init; o2n/packstore.h, o2n/cardlog.h): where pages go
   in the file (log: one after the other at a write head; scatter: each at its
   own offset, as up to EVT219); whether a chunk on the card comes back with
   its whole pages, which stay in memory (with a copy on the card) for the
   chunks next to it, while memory allows (page), or alone (blob); and how many
   pages next to those, in the store and in the file, come with them; and
   whether warm chunks get pages of their own that go to the card last. */
#define O2N_PACK_LAYOUT_SCATTER 0u
#define O2N_PACK_LAYOUT_LOG 1u
#define O2N_PACK_READ_BLOB 0u
#define O2N_PACK_READ_PAGE 1u
#define O2N_PACK_READAHEAD_MAX 15u
void o2n_pack_card_layout(uint32_t layout, uint32_t read, uint32_t ahead, bool warm);
/* While it is on nothing is written ahead of need (memory_pack_card_below): a
   chunk that does not compress stays where it is, as it wins nothing in memory. */
void o2n_pack_card_rest(bool on);
bool o2n_pack_card_on(void);
uint64_t o2n_pack_card_write(bool urgent);
uint64_t o2n_pack_card_drop(uint64_t want);

/* The boot self-test (src/runtime/packtest.c), launcher thread, before the game
   runs and with the lazy heap empty: chunks packed, written to the card and
   dropped from memory, touched with every register checked, in and out of a
   preemption-free section; and a wait for memory outside the exception.
   Everything is given back. If it finds something wrong, memory_pack_card and
   memory_oom_wait are off for the run. Nothing with both switches off. build: the
   runtime's build ID. */
void o2n_pack_selftest(const char *build);
/* True if the last start of this build died in that test (it leaves a file until
   it is through): boot.c then turns both switches off. */
bool o2n_pack_selftest_died(const char *build);
/* What the test needs of pack.c. begin: a chunk may be packed at its second
   read, pages go to the card at once, store pages that run empty are unmapped,
   and a chunk the card does not give back right comes back wrong after a few
   tries. end: all of that as it was, the n chunks at chunk and every count as
   if nothing had been; false if the store still holds memory. */
typedef struct {
    uint64_t wrote, reads, read_max_us, aside, unpinned;
    uint32_t bad_reads, write_rc, read_rc, no_alias;
} O2nPackTest;
void o2n_pack_test_begin(void);
bool o2n_pack_test_on_card(uint64_t chunk);
bool o2n_pack_test_end(uint64_t chunk, uint32_t n, O2nPackTest *t);
/* No card and no wait outside the exception from here on (nothing is packed). */
void o2n_pack_aside_off(void);

/* Maps the store's empty pages again up to their count (o2n/packstore.h), at
   a stage's start and in each pause once it has unmapped its chunks: nobody
   can take that memory first then. */
void o2n_pack_store_fill(void);
/* True if the chunk may be packed now (not packed, not backed off). */
bool o2n_pack_candidate(uint64_t chunk);
/* o2n-local: below a little free memory with the swap on, young chunks are packed too. */
void o2n_pack_set_urgent(bool on);
/* The service thread gives back shader code (o2n_gb_drop, o2n_commit_drop)
   while the game runs; a pack pause reads chunks that must not go away
   meanwhile (a fault then would wait for the exception slot a paused game
   thread may hold). So a drop runs between o2n_pack_drop_enter (false: a
   pack pause is on, drop nothing now) and o2n_pack_drop_leave, and a pack
   pause waits for drops under way (o2n_pack_pause_begin, false if they
   last) before it pauses the game. */
bool o2n_pack_drop_enter(void);
void o2n_pack_drop_leave(void);
bool o2n_pack_pause_begin(void);
void o2n_pack_pause_end(void);
/* The pack lock's state and the pausing and dropping counts (watchdog). */
void o2n_pack_locks(uint32_t *lock, uint32_t *pausing, uint32_t *droppers);

/* Diagnostics. */
void o2n_pack_log(bool final);
/* Bytes packed now of the lazy heap and of the game's own memory, and what
   the store takes (no lock: they may be one chunk apart). */
void o2n_pack_bytes(uint64_t *lazy, uint64_t *own, uint64_t *store);
/* Totals for the frame pacing lines (nvn_dk.c), read without the lock: chunks
   restored (faults and ranges), the ticks restores kept the game paused,
   reads from the card and their ticks, and the ticks of writes to it. The
   longest card read since the last call (ticks), taken: one reader. */
typedef struct {
    uint64_t restores, held_ticks, card_reads, card_read_ticks, card_write_ticks;
    /* Restores on the graphics service thread (its replay of a submit reads
       the game's memory) and their ticks, the waits for the lock and the
       card included. */
    uint64_t svc_restores, svc_restore_ticks;
    /* Chunks packed, and those that came back within O2N_PACK_YOUNG_S of
       their packing (memory_pack_burst = auto, o2n/packpolicy.h). */
    uint64_t packs, young_backs;
    /* memory_pack_card_read = page: runs of pages read back whole, chunks
       that came from them with no read of their own; chunks back from the
       card, of them within O2N_PACK_YOUNG_S of their packing, and the seconds
       all chunks back within that time had been packed; chunks packed warm. */
    uint64_t card_runs, card_hits, card_backs, card_young_backs, young_packed_s, warm_packs;
} O2nPackFrameTotals;
void o2n_pack_frame_totals(O2nPackFrameTotals *t);
/* Restores by how long their chunks had been packed, and the hot guard's
   count (o2n/packpolicy.h). No lock: counts for the log. */
void o2n_pack_gap_totals(O2nPackGapTotals *t);
/* The store's file on the card so far (memory_pack_card), for the SD status
   line: bytes written (of them ahead of need: not with memory short), writes,
   their ticks, the longest; bytes read back,
   reads; bytes of packed chunks freed while their page was in memory only, in
   memory with a copy on the card (a write never needed for them), on the card
   only; pages written that gave their copy up and took blobs again. No lock:
   a count for the log. */
typedef struct {
    uint64_t wrote, wrote_ahead, writes, write_ticks, write_max, read_bytes, reads, read_ticks;
    uint64_t freed_ram, freed_both, freed_card, reopened;
} O2nPackCardStats;
void o2n_pack_card_stats(O2nPackCardStats *t);
uint64_t o2n_pack_take_card_read_max(void);
/* The crash log: what packing did to the chunk at addr (nothing outside the
   packable spaces). Safe in the exception handler: takes no lock. */
void o2n_pack_crash_note(const char *name, uint64_t addr);
/* One reclaim pass's packing stage (rate-limited). */
void o2n_pack_log_stage(uint64_t ns, uint64_t scanned, uint64_t read, uint32_t ready,
                        uint64_t packed_bytes, uint32_t pauses, bool store_full);

/* Restores the chunks pinned threads faulted on (the supervisor's tick). */
void o2n_pack_pinned_tick(void);
void o2n_pack_pinned_counts(uint32_t *reqs, uint32_t *done, uint32_t *full);

/* Counters for the stall snapshot (no lock). */
int o2n_pack_snap_counts(char *out, unsigned size);

#include <switch.h>
/* A paused thread inside an SDK preemption-free section (pack.c). */
bool o2n_thread_in_section(Handle h);
/* false: the thread is pinned by the kernel now; pausing it could wait for good. */
bool o2n_thread_may_pause(Handle h);
void o2n_thread_tls_note(Handle h, uint64_t tls);
