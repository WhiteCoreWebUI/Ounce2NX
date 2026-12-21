/* The pack store's reads from the SD card (o2n/packcard.h), on the thread that
   needs the chunk, the exception entry's included: no libnx or libc call,
   general registers only (app/Makefile GAME_THREAD_OBJS). armGetSystemTick
   reads the counter register inline. */
#include <switch.h>

#include "o2n/cardq.h"
#include "o2n/packcard.h"
#include "o2n/romfs_io.h"

O2nRomfsHandle g_o2n_packcard; /* packcard.c, at boot */
O2nCardQ g_o2n_cardq;
uint32_t g_o2n_packcard_committing;
uint64_t g_o2n_packcard_commit_read_max;

uint32_t o2n_packcard_read(uint64_t off, void *to, uint32_t size, uint64_t *got)
{
    const u64 t0 = armGetSystemTick();
    const uint32_t c0 = __atomic_load_n(&g_o2n_packcard_committing, __ATOMIC_ACQUIRE);
    const uint32_t behind = o2n_cardq_begin(&g_o2n_cardq, t0);
    const uint32_t rc =
        o2n_romfs_file_read(&g_o2n_packcard, off, (uint64_t)(uintptr_t)to, size, got);
    const u64 dt = armGetSystemTick() - t0;
    o2n_cardq_end(&g_o2n_cardq, O2N_CARDQ_PACK, behind, dt);
    if (c0 || __atomic_load_n(&g_o2n_packcard_committing, __ATOMIC_ACQUIRE)) {
        o2n_cardq_max(&g_o2n_packcard_commit_read_max, dt);
    }
    return rc;
}
