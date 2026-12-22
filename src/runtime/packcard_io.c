/* The pack store's reads from the SD card (o2n/packcard.h), on the thread that
   needs the chunk, the exception entry's included: no libnx or libc call but
   the kernel's (svc stubs),
   general registers only (app/Makefile GAME_THREAD_OBJS). armGetSystemTick
   reads the counter register inline. */
#include <switch.h>

#include "o2n/cardq.h"
#include "o2n/packcard.h"
#include "o2n/romfs_io.h"

O2nRomfsHandle g_o2n_packcard; /* packcard.c, at boot */
O2nCardQ g_o2n_cardq;
uint32_t g_o2n_packcard_committing;
uint32_t g_o2n_packcard_readers;
uint32_t g_o2n_packcard_dead;
uint64_t g_o2n_packcard_commit_read_max;

/* In at the gate (o2n/packcard.h): true once counted among the readers with
   no commit holding the file. The count goes up before the gate is looked at
   and the supervisor sets the gate before it looks at the count (both
   sequentially consistent), so one of the two sees the other. */
static bool gate_in(bool *waited)
{
    for (;;) {
        if (!__atomic_load_n(&g_o2n_packcard_committing, __ATOMIC_SEQ_CST)) {
            __atomic_add_fetch(&g_o2n_packcard_readers, 1u, __ATOMIC_SEQ_CST);
            if (!__atomic_load_n(&g_o2n_packcard_committing, __ATOMIC_SEQ_CST)) {
                return true;
            }
            __atomic_sub_fetch(&g_o2n_packcard_readers, 1u, __ATOMIC_RELEASE);
        }
        *waited = true;
        svcSleepThread(100000); /* 0.1 ms: a commit takes milliseconds */
    }
}

uint32_t o2n_packcard_read(uint64_t off, void *to, uint32_t size, uint64_t *got)
{
    const u64 t0 = armGetSystemTick();
    bool waited = false;
    gate_in(&waited);
    if (__atomic_load_n(&g_o2n_packcard_dead, __ATOMIC_ACQUIRE)) {
        __atomic_sub_fetch(&g_o2n_packcard_readers, 1u, __ATOMIC_RELEASE);
        *got = 0;
        return O2N_PACKCARD_DEAD_RC;
    }
    const O2nRomfsHandle h = g_o2n_packcard; /* set again only with no reader in */
    const uint32_t behind = o2n_cardq_begin(&g_o2n_cardq, t0);
    const uint32_t rc = o2n_romfs_file_read(&h, off, (uint64_t)(uintptr_t)to, size, got);
    __atomic_sub_fetch(&g_o2n_packcard_readers, 1u, __ATOMIC_RELEASE);
    const u64 t1 = armGetSystemTick();
    o2n_cardq_end_at(&g_o2n_cardq, O2N_CARDQ_PACK, behind, t0, t1);
    if (waited) {
        o2n_cardq_max(&g_o2n_packcard_commit_read_max, t1 - t0);
    }
    return rc;
}
