/* The pack store's reads from the SD card (o2n/packcard.h), on the thread that
   needs the chunk, the exception entry's included: no libnx or libc call,
   general registers only (app/Makefile GAME_THREAD_OBJS). */
#include "o2n/packcard.h"
#include "o2n/romfs_io.h"

O2nRomfsHandle g_o2n_packcard; /* packcard.c, at boot */

uint32_t o2n_packcard_read(uint64_t off, void *to, uint32_t size, uint64_t *got)
{
    return o2n_romfs_file_read(&g_o2n_packcard, off, (uint64_t)(uintptr_t)to, size, got);
}
