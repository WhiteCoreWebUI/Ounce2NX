#pragma once
/*
 * Swap on the SD card: packed memory (o2n/pack.h) moved out of the store.
 *
 * memory_swap = <MiB> (game.ini) makes a file of that size,
 * sdmc:/switch/ounce2nx/swap.bin, in slots of O2N_SWAP_SLOT bytes (the most a
 * packed chunk takes). The spill moves each chunk packing commits from
 * the store to a free slot and frees its store units, so a packed chunk
 * holds no memory of the process any more: the store's pages go back as
 * they empty. Without it, the store's own pages are what runs out when the
 * process runs short (the reclaim's "the store refused room").
 *
 * The spill runs on the supervisor's reclaim ticks (no thread of its own:
 * the game takes the process's thread limit to the last one). A packed
 * chunk in the file reads its data again as one in the store does (a touch,
 * an SVC naming it, a pool over it), on the thread that needs it, the
 * exception entry's included: o2n_swap_read_fp saves the SIMD registers the
 * entry does not, and the read goes through a fsp-srv session of the swap's
 * own, so it waits on no lock of the runtime's file reads.
 *
 * The file holds game memory: delete it if you share the card's contents.
 */
#include <stdbool.h>
#include <stdint.h>

#define O2N_SWAP_SLOT 0xC000u
#define O2N_SWAP_MAX_MIB 4095u

extern uint8_t g_o2n_swap_rbuf[O2N_SWAP_SLOT];

/* memory_swap = <MiB> (boot, before packing is set up); 0: off. */
void o2n_swap_set(uint32_t mib);
/* o2n_pack_init: makes or opens the file. The
   number of slots, 0 if swap is off. */
uint32_t o2n_swap_start(void);
/* Supervisor (o2n_reclaim_tick): moves committed chunks to the file, a
   few ms at most. */
void o2n_swap_spill(void);
/* True once the file is open. */
bool o2n_swap_on(void);
/* Under pack.c's read lock: slot's first len bytes into g_o2n_swap_rbuf. 0
   when they are there. Any thread, the exception entry's (swap_asm.s). */
int32_t o2n_swap_read_fp(uint32_t slot, uint32_t len);
int32_t o2n_swap_read_slot(uint32_t slot, uint32_t len);
/* The counts, for pack.c's log lines. */
void o2n_swap_counts(uint64_t *reads, uint64_t *read_ms, uint64_t *read_max_us, uint64_t *writes,
                     uint64_t *write_fail);

/* pack.c, for the spill: takes the next committed chunk that is still
   in the store, copies its packed bytes to buf (padded with zeros to 512),
   and gives it a free slot. False when there is none (or no free slot). */
bool o2n_pack_spill_take(uint8_t *buf, uint32_t *len, uint32_t *slot, uint64_t *chunk,
                         uint32_t *gen);
/* After the write: if the chunk is still packed as it was taken, its data
   is now the slot's and its store units are freed; else the slot is. */
void o2n_pack_spill_done(uint64_t chunk, uint32_t gen, uint32_t slot, bool written);

#include <stddef.h>
/* A text file on the SD card written without the log (stall snapshot). */
void o2n_swap_write_text(const char *path, const char *text, size_t len);
/* Where the supervisor and every game thread are, into
   sdmc:/switch/ounce2nx/stall-snapshot.txt (boot.c; from the graphics thread
   when no frame came for long). */
void o2n_wd_snapshot(uint64_t stall_ms);
