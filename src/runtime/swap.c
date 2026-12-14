/* Swap on the SD card: see o2n/swap.h. No thread of its own: the game uses
   the process's thread limit to the last one (a reader and a spill thread
   left a game CreateThread with 0x10801, and the game stopped). */
#include <switch.h>

#include <string.h>

#include "o2n/log.h"
#include "o2n/swap.h"

#define SWAP_PATH "/switch/ounce2nx/swap.bin"
#define SPILL_RUN 32 /* chunks a write at most (1.5 MiB) */
#define SPILL_RUNS 4 /* writes a tick at most (2 fell behind a scene load) */

static uint32_t g_mib;
static bool g_on;
static Service g_proxy;
static FsFileSystem g_fs;
static FsFile g_file;
static uint8_t g_wbuf[SPILL_RUN * O2N_SWAP_SLOT] __attribute__((aligned(64)));
static uint32_t g_wlen[SPILL_RUN], g_wslot[SPILL_RUN], g_wgen[SPILL_RUN];
static uint64_t g_wchunk[SPILL_RUN];
static uint64_t g_reads, g_read_ticks, g_read_max, g_writes, g_write_fail;

uint8_t g_o2n_swap_rbuf[O2N_SWAP_SLOT] __attribute__((aligned(64)));

void o2n_swap_set(uint32_t mib)
{
    /* o2n-local: since EVT168 upstream's memory_pack_card writes packed memory
       to the card (pack.c), and pack.c no longer spills into this file. The
       swap stays off; o2n_swap_write_text is still used (stall snapshot). */
    if (mib) {
        O2N_INFO("game.ini: memory_swap is no longer used (memory_pack_card replaces it); "
                 "no swap file");
    }
    mib = 0;
    g_mib = mib;
}

void o2n_swap_counts(uint64_t *reads, uint64_t *read_ms, uint64_t *read_max_us, uint64_t *writes,
                     uint64_t *write_fail)
{
    *reads = __atomic_load_n(&g_reads, __ATOMIC_RELAXED);
    *read_ms = armTicksToNs(__atomic_load_n(&g_read_ticks, __ATOMIC_RELAXED)) / 1000000ull;
    *read_max_us = armTicksToNs(__atomic_load_n(&g_read_max, __ATOMIC_RELAXED)) / 1000ull;
    *writes = __atomic_load_n(&g_writes, __ATOMIC_RELAXED);
    *write_fail = __atomic_load_n(&g_write_fail, __ATOMIC_RELAXED);
}

/* A fsp-srv session of the swap's own: IFileSystemProxy SetCurrentProcess
   (1), then OpenSdCardFileSystem (18). */
static Result own_sd(void)
{
    Result rc = smGetService(&g_proxy, "fsp-srv");
    if (R_FAILED(rc)) {
        return rc;
    }
    u64 pad = 0;
    rc = serviceDispatchIn(&g_proxy, 1, pad, .in_send_pid = true);
    if (R_SUCCEEDED(rc)) {
        rc = serviceDispatch(&g_proxy, 18, .out_num_objects = 1, .out_objects = &g_fs.s);
    }
    if (R_FAILED(rc)) {
        serviceClose(&g_proxy);
    }
    return rc;
}

/* Through o2n_swap_read_fp only (swap_asm.s: the SIMD registers saved),
   under pack.c's read lock, on whatever thread restores the chunk, the
   exception entry's included. The thread's IPC buffer (TLS +0..+0x100) is
   put back after: the game may have been writing a request there. */
int32_t o2n_swap_read_slot(uint32_t slot, uint32_t len)
{
    uint8_t *tls = (uint8_t *)armGetTls();
    uint64_t save[0x100 / 8];
    memcpy(save, tls, sizeof(save));
    u64 t0 = armGetSystemTick();
    u64 got = 0;
    Result rc = fsFileRead(&g_file, (s64)slot * O2N_SWAP_SLOT, g_o2n_swap_rbuf, len,
                           FsReadOption_None, &got);
    u64 dt = armGetSystemTick() - t0;
    memcpy(tls, save, sizeof(save));
    g_read_ticks += dt;
    if (dt > g_read_max) {
        g_read_max = dt;
    }
    g_reads++;
    return R_FAILED(rc) ? (int32_t)rc : got == len ? 0 : -1;
}

/* A tick's spill: runs of committed chunks in consecutive slots, each run one
   write (an SD card write takes milliseconds however small: one a chunk
   moved 70 chunks in a whole run). */
void o2n_swap_spill(void)
{
    if (!g_on) {
        return;
    }
    for (int r = 0; r < SPILL_RUNS; r++) {
        uint32_t n = 0;
        while (n < SPILL_RUN) {
            if (!o2n_pack_spill_take(g_wbuf + (size_t)n * O2N_SWAP_SLOT, &g_wlen[n], &g_wslot[n],
                                     &g_wchunk[n], &g_wgen[n])) {
                break;
            }
            /* The bytes past the chunk's to the slot's end: zeros, so a whole
               run goes in one write. */
            memset(g_wbuf + (size_t)n * O2N_SWAP_SLOT + ((g_wlen[n] + 511u) & ~511u), 0,
                   O2N_SWAP_SLOT - ((g_wlen[n] + 511u) & ~511u));
            n++;
            if (n > 1 && g_wslot[n - 1] != g_wslot[n - 2] + 1) {
                break; /* the last one starts the next run's place: written alone below */
            }
        }
        if (!n) {
            return;
        }
        /* The run: items 0..m-1 in consecutive slots; a last one out of
           line goes in a write of its own. */
        uint32_t m = n;
        if (n > 1 && g_wslot[n - 1] != g_wslot[n - 2] + 1) {
            m = n - 1;
        }
        for (uint32_t part = 0; part < 2; part++) {
            uint32_t from = part ? m : 0, to = part ? n : m;
            if (from >= to) {
                continue;
            }
            size_t bytes = (size_t)(to - from - 1) * O2N_SWAP_SLOT +
                           ((g_wlen[to - 1] + 511u) & ~511u);
            Result rc = fsFileWrite(&g_file, (s64)g_wslot[from] * O2N_SWAP_SLOT,
                                    g_wbuf + (size_t)from * O2N_SWAP_SLOT, bytes,
                                    FsWriteOption_None);
            if (R_SUCCEEDED(rc)) {
                g_writes++;
            } else if (g_write_fail++ < 4) {
                O2N_ERR("memory swap: write of slots %u..%u failed: 0x%x", g_wslot[from],
                        g_wslot[to - 1], rc);
            }
            for (uint32_t k = from; k < to; k++) {
                o2n_pack_spill_done(g_wchunk[k], g_wgen[k], g_wslot[k], R_SUCCEEDED(rc));
            }
        }
        if (n < SPILL_RUN) {
            return; /* the queue is empty */
        }
    }
}

bool o2n_swap_on(void)
{
    return g_on;
}

uint32_t o2n_swap_start(void)
{
    if (!g_mib) {
        return 0;
    }
    s64 size = (s64)g_mib << 20;
    size -= size % O2N_SWAP_SLOT;
    uint32_t slots = (uint32_t)(size / O2N_SWAP_SLOT);
    Result rc = own_sd();
    bool own = R_SUCCEEDED(rc);
    if (!own) {
        FsFileSystem *sd = fsdevGetDeviceFileSystem("sdmc");
        if (!sd) {
            O2N_ERR("memory swap: off (no fsp-srv session of its own: 0x%x, and no sdmc)", rc);
            return 0;
        }
        O2N_ERR("memory swap: no fsp-srv session of its own (0x%x); it shares the runtime's", rc);
        g_fs = *sd;
    }
    char path[FS_MAX_PATH];
    strcpy(path, SWAP_PATH);
    u64 t0 = armGetSystemTick();
    bool made = false;
    s64 have = -1;
    rc = fsFsOpenFile(&g_fs, path, FsOpenMode_Read | FsOpenMode_Write, &g_file);
    if (R_SUCCEEDED(rc)) {
        if (R_FAILED(fsFileGetSize(&g_file, &have)) || have != size) {
            fsFileClose(&g_file);
            rc = MAKERESULT(Module_Libnx, LibnxError_BadInput);
        }
    }
    if (R_FAILED(rc)) {
        fsFsDeleteFile(&g_fs, path);
        rc = fsFsCreateFile(&g_fs, path, size, 0);
        if (R_SUCCEEDED(rc)) {
            made = true;
            rc = fsFsOpenFile(&g_fs, path, FsOpenMode_Read | FsOpenMode_Write, &g_file);
        }
    }
    if (R_FAILED(rc)) {
        O2N_ERR("memory swap: off (sdmc:%s, %lu MiB, could not be made or opened: 0x%x)", path,
                (unsigned long)(size >> 20), rc);
        return 0;
    }
    u64 ms = armTicksToNs(armGetSystemTick() - t0) / 1000000ull;
    g_on = true;
    O2N_INFO("memory swap: on; sdmc:%s, %lu MiB (%s in %lu ms), %u slots of %u KiB; packed "
             "chunks move there from the store on the supervisor's ticks, and are read back "
             "on the thread that needs them (fsp-srv session: %s)",
             path, (unsigned long)(size >> 20), made ? "made" : "opened", (unsigned long)ms,
             slots, O2N_SWAP_SLOT >> 10, own ? "its own" : "the runtime's");
    return slots;
}

/* A text file written without the log (o2n/swap.h o2n_swap_write_text): the
   stall snapshot, when the supervisor and the log file are stuck. On the swap
   file's fsp-srv session (opened here if the swap is off). */
void o2n_swap_write_text(const char *path, const char *text, size_t len)
{
    static bool opened;
    if (!g_fs.s.session && !opened) {
        opened = true;
        if (R_FAILED(own_sd())) {
            return;
        }
    }
    if (!g_fs.s.session) {
        return;
    }
    char p[FS_MAX_PATH];
    strncpy(p, path, sizeof(p) - 1);
    p[sizeof(p) - 1] = 0;
    fsFsDeleteFile(&g_fs, p);
    if (R_FAILED(fsFsCreateFile(&g_fs, p, (s64)len, 0))) {
        return;
    }
    FsFile f;
    if (R_FAILED(fsFsOpenFile(&g_fs, p, FsOpenMode_Write, &f))) {
        return;
    }
    fsFileWrite(&f, 0, text, len, FsWriteOption_Flush);
    fsFileClose(&f);
}
