/* The pack store's file on the SD card: see o2n/packcard.h. Everything here
   runs on the boot thread or the supervisor (packcard_io.c has the read). The
   store's writes go in pieces, with room for the card's reads between them
   (o2n/cardq.h). */
#include <switch.h>

#include <stdlib.h>
#include <string.h>

#include "o2n/boot.h"
#include "o2n/cardq.h"
#include "o2n/log.h"
#include "o2n/packcard.h"
#include "o2n/romfs_io.h"

#define LEAST_MIB 64u

/* Pages that lie one after the other in the file but not in the store
   (memory_pack_card_layout = log) are copied here and go in one fsFileWrite:
   EVT219's writes of 64 to 110 KiB took some 17 ms each. Made at the start, a
   piece's size at most. */
#define GATHER_BYTES (512u << 10)
static uint8_t *g_gather;

extern O2nRomfsHandle g_o2n_packcard; /* packcard_io.c */

static uint32_t g_mib;
static Service g_proxy, g_reader; /* two sessions of one domain: writes, reads */
static FsFileSystem g_fs;
static FsFile g_file;

void o2n_packcard_set(uint32_t mib)
{
    g_mib = mib > O2N_PACKCARD_MAX_MIB ? O2N_PACKCARD_MAX_MIB : mib;
}

/* A fsp-srv session of its own (IFileSystemProxy SetCurrentProcess, 1, then
   OpenSdCardFileSystem, 18), so a chunk that comes back waits behind none of
   the game's or the runtime's reads; after WhiteCoreWebUI's swap.c. As a
   domain its objects take one session together, not three. */
static Result own_sd(void)
{
    Result rc = smGetService(&g_proxy, "fsp-srv");
    if (R_FAILED(rc)) {
        return rc;
    }
    rc = serviceConvertToDomain(&g_proxy);
    if (R_SUCCEEDED(rc)) {
        const u64 pid = 0;
        rc = serviceDispatchIn(&g_proxy, 1, pid, .in_send_pid = true);
    }
    if (R_SUCCEEDED(rc)) {
        rc = serviceDispatch(&g_proxy, 18, .out_num_objects = 1, .out_objects = &g_fs.s);
    }
    if (R_FAILED(rc)) {
        serviceClose(&g_proxy);
    }
    return rc;
}

/* Opens the file if it has the size, else makes it anew. */
static Result open_file(const char *path, s64 size, bool *made)
{
    s64 have = -1;
    *made = false;
    Result rc = fsFsOpenFile(&g_fs, path, FsOpenMode_Read | FsOpenMode_Write, &g_file);
    if (R_SUCCEEDED(rc)) {
        rc = fsFileGetSize(&g_file, &have);
        if (R_SUCCEEDED(rc) && have == size) {
            return 0;
        }
        fsFileClose(&g_file);
    }
    fsFsDeleteFile(&g_fs, path);
    rc = fsFsCreateFile(&g_fs, path, size, 0);
    if (R_FAILED(rc)) {
        return rc;
    }
    *made = true;
    rc = fsFsOpenFile(&g_fs, path, FsOpenMode_Read | FsOpenMode_Write, &g_file);
    if (R_FAILED(rc)) {
        fsFsDeleteFile(&g_fs, path);
    }
    return rc;
}

/* Before any chunk of the game trusts the card: two store pages of a pattern
   written as o2n_pack_card_write does and read back as the exception entry
   will, on the session of the reads, at the offsets and sizes packed chunks
   have (units of 512 bytes, also over a page's end). What the pattern leaves in
   the file means nothing, as all of it at boot. */
#define TEST_BYTES 0x20000u
#define TEST_UNIT 512u
static bool self_test(uint32_t *rc, uint32_t *write_us, uint32_t *read_us)
{
    static const uint32_t k_reads[][2] = {
        {0, TEST_UNIT}, {3 * TEST_UNIT, 41 * TEST_UNIT}, {0x10000 - 5 * TEST_UNIT, 48 * TEST_UNIT},
        {0x10000 + TEST_UNIT, 0xc000}, {TEST_BYTES - 7 * TEST_UNIT, 7 * TEST_UNIT}};
    uint64_t *w = aligned_alloc(0x1000, 2 * TEST_BYTES);
    *rc = 0;
    *write_us = *read_us = 0;
    if (!w) {
        return false;
    }
    const uint8_t *b = (const uint8_t *)w;
    uint8_t *r = (uint8_t *)w + TEST_BYTES;
    uint64_t v = armGetSystemTick() | 1; /* not what an earlier run left there */
    for (uint32_t i = 0; i < TEST_BYTES / 8; i++) {
        v = v * 0x5851f42d4c957f2dull + 0x14057b7ef767814full;
        w[i] = v;
    }
    u64 t = armGetSystemTick();
    *rc = o2n_packcard_write(0, w, TEST_BYTES);
    *write_us = (uint32_t)(armTicksToNs(armGetSystemTick() - t) / 1000ull);
    bool ok = !*rc;
    for (uint32_t i = 0; ok && i < sizeof(k_reads) / sizeof(k_reads[0]); i++) {
        const uint32_t at = k_reads[i][0], n = k_reads[i][1];
        uint64_t got = 0;
        memset(r, 0, n);
        t = armGetSystemTick();
        *rc = o2n_packcard_read(at, r, n, &got);
        const uint32_t us = (uint32_t)(armTicksToNs(armGetSystemTick() - t) / 1000ull);
        *read_us = us > *read_us ? us : *read_us;
        ok = !*rc && got == n && !memcmp(r, b + at, n);
    }
    free(w);
    return ok;
}

uint64_t o2n_packcard_start(void)
{
    char path[FS_MAX_PATH] = O2N_PACKCARD_PATH;
    if (!g_mib) {
        FsFileSystem *sd = fsdevGetDeviceFileSystem("sdmc");
        if (sd && R_SUCCEEDED(fsFsDeleteFile(sd, path))) {
            O2N_INFO("memory pack card: off; the file of an earlier run was deleted (sdmc:%s)",
                     path);
        }
        return 0;
    }
    Result rc = own_sd();
    const bool own = R_SUCCEEDED(rc);
    if (!own) {
        FsFileSystem *sd = fsdevGetDeviceFileSystem("sdmc");
        if (!sd) {
            O2N_ERR("memory pack card: off (no fsp-srv session of its own: 0x%x, and no sdmc)",
                    rc);
            return 0;
        }
        O2N_ERR("memory pack card: no fsp-srv session of its own (0x%x); it shares the runtime's",
                rc);
        g_fs = *sd;
    }
    const u64 t0 = armGetSystemTick();
    bool made = false;
    uint32_t mib = g_mib;
    /* A card with too little room: half of it, down to LEAST_MIB. */
    while (R_FAILED(rc = open_file(path, (s64)mib << 20, &made)) && mib / 2 >= LEAST_MIB) {
        O2N_ERR("memory pack card: %u MiB could not be made (0x%x); %u MiB now", mib, rc, mib / 2);
        mib /= 2;
    }
    if (R_FAILED(rc)) {
        O2N_ERR("memory pack card: off (sdmc:%s, %u MiB, could not be made or opened: 0x%x)", path,
                mib, rc);
        return 0;
    }
    /* Reads on a session of their own, or each would wait behind the write in
       flight. A clone names the same objects (libnx does the same for fs). */
    const bool two = own && R_SUCCEEDED(serviceClone(&g_proxy, &g_reader));
    g_o2n_packcard = (O2nRomfsHandle){.session = two ? g_reader.session : g_file.s.session,
                                      .object = g_file.s.object_id};
    uint32_t bad = 0, write_us = 0, read_us = 0;
    const unsigned long ms =
        (unsigned long)(armTicksToNs(armGetSystemTick() - t0) / 1000000ull);
    if (!self_test(&bad, &write_us, &read_us)) {
        O2N_ERR("memory pack card: off (a pattern written to sdmc:%s did not read back: 0x%x); "
                "packed memory stays in memory",
                path, bad);
        return 0;
    }
    O2N_INFO("memory pack card: a pattern of %u KiB went there in %u us and came back right, the "
             "longest read %u us",
             TEST_BYTES >> 10, write_us, read_us);
    O2N_INFO("memory pack card: sdmc:%s, %u MiB, %s in %lu ms; fsp-srv session: %s; the store's "
             "pages are written there while the game plays and unmapped when memory is short",
             path, mib, made ? "made" : "opened", ms,
             !own ? "the runtime's" : two ? "its own, one more for reads" : "its own");
    if (!g_gather) {
        g_gather = aligned_alloc(0x1000, GATHER_BYTES); /* none: a piece an entry */
    }
    /* The log's writes go on the store's write session too: the supervisor
       writes both, and neither then holds a session the shader pack's or the
       RomFS's reads wait for. */
    if (own) {
        (void)o2n_logfile_move(&g_fs);
    }
    return (uint64_t)mib << 20;
}

static bool g_hurry, g_urgent;
static uint32_t g_piece = O2N_CARDQ_PIECE_KIB << 10;

void o2n_packcard_hurry(bool on)
{
    g_hurry = on;
}

void o2n_packcard_urgent(bool on)
{
    g_urgent = on;
}

void o2n_packcard_set_piece(uint32_t kib)
{
    g_piece = kib << 10;
}

uint32_t o2n_packcard_piece(void)
{
    return g_piece;
}

static uint64_t ticks_ns(uint64_t ticks)
{
    return armTicksToNs(ticks);
}

/* Before a write of the card (a store piece, a log write or fsync, a list
   write): waits while reads of the card are in flight and, unless urgent,
   until they leave a quiet gap, within o2n/cardq.h's limits. run_ns: this
   run's waits before it; store: counted as the store's pauses (the frame
   pacing and SD status lines). The ns it waited. */
static uint64_t make_room(bool urgent, uint64_t run_ns, bool store)
{
    O2nCardQ *q = &g_o2n_cardq;
    const u64 t0 = armGetSystemTick();
    uint64_t waited = 0, step;
    uint32_t readers;
    bool paused = false;
    for (;;) {
        readers = __atomic_load_n(&q->readers, __ATOMIC_ACQUIRE);
        const u64 now = armGetSystemTick();
        waited = armTicksToNs(now - t0);
        step = o2n_cardq_pause(readers, o2n_cardq_idle_ns(q, now, ticks_ns), urgent, waited,
                               run_ns + waited);
        if (!step) {
            break;
        }
        svcSleepThread((s64)step);
        paused = true;
    }
    if (paused && store) {
        __atomic_add_fetch(&q->pauses, 1u, __ATOMIC_RELAXED);
        __atomic_add_fetch(&q->pause_ticks, armGetSystemTick() - t0, __ATOMIC_RELAXED);
        __atomic_add_fetch(&q->pause_cut, readers != 0, __ATOMIC_RELAXED);
    }
    return paused ? waited : 0;
}

uint64_t o2n_packcard_room(uint64_t run_ns)
{
    return make_room(g_urgent, run_ns, false);
}

/* The store's writes so far, by fsFileWrite (supervisor only). */
static O2nPackcardIoStats g_io;
static uint64_t g_io_end = ~0ull; /* where the last one ended */

void o2n_packcard_io_stats(O2nPackcardIoStats *t)
{
    *t = g_io;
}

static void count_io(uint64_t at, uint32_t n, u64 ticks)
{
    g_io.ios++;
    g_io.bytes += n;
    g_io.ticks += ticks;
    g_io.max_ticks = ticks > g_io.max_ticks ? ticks : g_io.max_ticks;
    if (at == g_io_end) {
        g_io.seq_ios++;
        g_io.seq_bytes += n;
    }
    g_io.small += n < (128u << 10);
    g_io.mid += n >= (128u << 10) && n < (512u << 10);
    g_io.big += n >= (512u << 10);
    g_io_end = at + n;
}

uint32_t o2n_packcard_writev(const O2nPackcardIo *v, uint32_t nv)
{
    O2nCardQ *q = &g_o2n_cardq;
    fsSetPriority(g_hurry ? FsPriority_Normal : FsPriority_Low);
    Result rc = 0;
    uint64_t run_ns = 0;
    uint32_t k = 0, done = 0; /* the next byte: entry k, done bytes in */
    while (k < nv && R_SUCCEEDED(rc)) {
        /* Every piece, the first too: in play a run is often one piece. */
        run_ns += make_room(g_urgent, run_ns, true);
        const uint64_t at = v[k].off + done;
        uint32_t n = o2n_cardq_piece(v[k].size - done, g_piece);
        const u8 *from = (const u8 *)v[k].from + done;
        const uint32_t room = g_piece && g_piece < GATHER_BYTES ? g_piece : GATHER_BYTES;
        if (g_gather && n < room && n == v[k].size - done && k + 1 < nv &&
            v[k + 1].off == at + n) {
            /* Entries that go on in the file: one piece of the gather buffer. */
            uint32_t fill = 0;
            while (k < nv && fill < room && v[k].off + done == at + fill) {
                const uint32_t m = v[k].size - done < room - fill ? v[k].size - done : room - fill;
                memcpy(g_gather + fill, (const u8 *)v[k].from + done, m);
                fill += m;
                done += m;
                if (done == v[k].size) {
                    k++;
                    done = 0;
                }
            }
            n = fill;
            from = g_gather;
        } else {
            done += n;
            if (done == v[k].size) {
                k++;
                done = 0;
            }
        }
        const u64 t0 = armGetSystemTick();
        __atomic_store_n(&q->write_t0, t0, __ATOMIC_RELAXED);
        __atomic_store_n(&q->writing, 1u, __ATOMIC_RELEASE);
        rc = fsFileWrite(&g_file, (s64)at, from, n, FsWriteOption_None);
        const u64 t1 = armGetSystemTick();
        __atomic_store_n(&q->store_end, t1, __ATOMIC_RELAXED);
        __atomic_store_n(&q->writing, 0u, __ATOMIC_RELEASE);
        __atomic_add_fetch(&q->pieces, 1u, __ATOMIC_RELAXED);
        __atomic_add_fetch(&q->piece_ticks, t1 - t0, __ATOMIC_RELAXED);
        count_io(at, n, t1 - t0);
    }
    fsSetPriority(FsPriority_Normal);
    return rc;
}

uint32_t o2n_packcard_write(uint64_t off, const void *from, uint32_t size)
{
    const O2nPackcardIo v = {off, from, size};
    return o2n_packcard_writev(&v, 1);
}
