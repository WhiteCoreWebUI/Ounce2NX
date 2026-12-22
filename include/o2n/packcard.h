#pragma once
/*
 * The pack store's copy on the SD card: memory_pack_card = <MiB> (game.ini).
 *
 * Packed memory (o2n/pack.h) still takes room: 376 MiB of store before
 * EVT167's warp, and the next scene found no more. With this, the supervisor
 * writes the store's pages to a file while the game plays
 * (src/runtime/reclaim.c card_tick), each page at the same offset
 * (o2n/packstore.h). The pages stay mapped, so a chunk comes back as fast as
 * before. When memory runs short they are unmapped, hundreds of MiB at once,
 * and a chunk whose packed bytes are on the card only is read from there by
 * the thread that needs it. Its bytes are checked against the hash packing
 * took of the chunk: a block that does not read back right never reaches the
 * game.
 *
 * Packed memory on the SD card, with the runtime's thread budget (no thread
 * of its own), a fsp-srv session of its own and reads on the thread that
 * faults, is WhiteCoreWebUI's idea and was shown to work on a Switch 1 by his
 * memory_swap (commit 2e96055 of https://github.com/WhiteCoreWebUI/Ounce2NX).
 * There a chunk leaves the store as soon as it is written; here both copies
 * stay until memory is short.
 *
 * A chunk that does not compress goes there too, whole (EVT170, o2n/pack.h): in
 * the store alone it would win nothing.
 *
 * The file (O2N_PACKCARD_PATH) holds game memory, and means nothing once the
 * game has stopped: its size is all that is kept from one run to the next.
 */
#include <stdbool.h>
#include <stdint.h>

#define O2N_PACKCARD_PATH "/switch/ounce2nx/memory-pack.bin"
#define O2N_PACKCARD_CACHE_PATH "/memory-pack.bin"
#define O2N_PACKCARD_CACHE_HEADROOM_MIB 32u /* save-FS metadata room above the file size */
#define O2N_PACKCARD_CACHE_JOURNAL_MIB 128u /* journal size for FsSaveDataType_Cache */
#define O2N_PACKCARD_CACHE_COMMIT_SOFT_MIB 48u /* commit in quiet periods (!hurry && !urgent) */
#define O2N_PACKCARD_CACHE_COMMIT_HARD_MIB 112u /* force commit before 128 MiB journal fills */
#define O2N_PACKCARD_MAX_MIB 1024u /* the store's range (O2N_PACK_STORE_SIZE) */

/* memory_pack_card_storage (game.ini): where the pack store file lives. */
enum {
    O2N_PACKCARD_STORAGE_SD = 0,    /* SD card (O2N_PACKCARD_PATH), default */
    O2N_PACKCARD_STORAGE_AUTO = 1,  /* eMMC cache storage on SysNAND, SD on emuMMC or fallback */
    O2N_PACKCARD_STORAGE_CACHE = 2, /* eMMC cache storage, falling back to SD if unavailable */
};

/* memory_pack_card (boot, before packing is set up); 0: none. */
void o2n_packcard_set(uint32_t mib);
/* memory_pack_card_storage (boot, before packing is set up). */
void o2n_packcard_set_storage(uint32_t storage);
/* o2n_pack_init: makes or opens the file. Its size in bytes, 0 if there is
   none (off, or it could not be made). Deletes the file of an earlier run
   when the switch is off. */
uint64_t o2n_packcard_start(void);
/* The supervisor: size bytes at from to offset off, at a low priority among
   the card's users. 0, or fs's result. */
uint32_t o2n_packcard_write(uint64_t off, const void *from, uint32_t size);
/* Several writes as one (memory_pack_card_layout = log: pages from all over
   the store to slots one after the other): in pieces as o2n_packcard_write,
   the pause for reads before each piece after the first of all. 0, or the
   first failure (the rest is not written). */
typedef struct {
    uint64_t off;
    const void *from;
    uint32_t size;
} O2nPackcardIo;
uint32_t o2n_packcard_writev(const O2nPackcardIo *v, uint32_t n);
/* The store's writes so far, one fsFileWrite (a piece) each: how many, their
   bytes, those that began where the one before ended and their bytes, by size
   (under 128 KiB, under 512 KiB, more), their ticks and the longest.
   Supervisor. */
typedef struct {
    uint64_t ios, bytes, seq_ios, seq_bytes, small, mid, big, ticks, max_ticks;
    uint64_t commits, commit_forced, commit_ticks, commit_max_ticks, commit_read_max_ticks;
} O2nPackcardIoStats;
void o2n_packcard_io_stats(O2nPackcardIoStats *t);
/* On cache storage the file has one handle only (a second open is refused,
   2002-0007 TargetLocked) and a commit is refused while it is open for
   writing (2002-6457): for a commit the supervisor closes it. The reads
   (packcard_io.c, any thread and the exception entry) go through a gate:
   committing set, no read starts; readers, the reads in flight; the
   supervisor closes the file only with none, and sets the handle again before
   it lets them go. dead: the file did not open again, every read fails with
   O2N_PACKCARD_DEAD_RC. commit_read_max: the longest read (its wait at the
   gate included) that met a commit, in ticks. */
extern uint32_t g_o2n_packcard_committing;
extern uint32_t g_o2n_packcard_readers;
extern uint32_t g_o2n_packcard_dead;
extern uint64_t g_o2n_packcard_commit_read_max;
#define O2N_PACKCARD_DEAD_RC 0x3e8202u /* 2002-8001-like: no file to read */
/* The writes from here on go before the game's own reads of the card, not behind
   them (memory is short: what they write is what the game waits for). */
void o2n_packcard_hurry(bool on);
/* memory_pack_card_piece_kib (boot): a write goes in pieces of that many KiB,
   and before each piece it waits for the card's reads (o2n/cardq.h
   o2n_cardq_pause); 0: one write. piece: in bytes. */
void o2n_packcard_set_piece(uint32_t kib);
uint32_t o2n_packcard_piece(void);
/* The supervisor: while on (a map found no memory, or a thread waits for it),
   a piece waits only for the reads in flight, and briefly (o2n/cardq.h). */
void o2n_packcard_urgent(bool on);
/* The same wait before another write of the card on the supervisor (the log,
   its fsync, the shader lists): run_ns is what this batch waited before; the
   ns it waited now. */
uint64_t o2n_packcard_room(uint64_t run_ns);
/* One read of the file, on any thread, the exception entry's included: the
   request is built in the thread's message buffer, whose bytes the caller
   keeps (pack.c card_fetch). General registers only. */
uint32_t o2n_packcard_read(uint64_t off, void *to, uint32_t size, uint64_t *got);
