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
static uint32_t g_storage;
static bool g_on_cache, g_cache_ready, g_cache_disabled;
static uint64_t g_cache_dirty;
static Service g_proxy, g_reader; /* two sessions of one domain: writes, reads */
static FsFileSystem g_fs, g_sd_log_fs;
static FsFile g_file;
/* On cache storage g_file is the one handle (a second open is refused,
   2002-0007), and a commit is refused while it is open for writing (2002-6457):
   it closes for each commit behind the reads' gate (o2n/packcard.h) and opens
   again. g_two: the reads have a session of their own. */
static bool g_wfile_open, g_two;

void o2n_packcard_set(uint32_t mib)
{
    g_mib = mib > O2N_PACKCARD_MAX_MIB ? O2N_PACKCARD_MAX_MIB : mib;
}

void o2n_packcard_set_storage(uint32_t storage)
{
    g_storage = storage <= O2N_PACKCARD_STORAGE_CACHE ? storage : O2N_PACKCARD_STORAGE_SD;
}

/* Atmosphere Exosphere ConfigItem_EmummcType (65007): 0 = SysNAND, non-zero = emuMMC. */
#define O2N_SPL_EXOSPHERE_EMUMMC_TYPE ((SplConfigItem)65007)

static bool is_emummc(u64 *type_out)
{
    *type_out = 0;
    if (R_FAILED(splInitialize())) {
        return false;
    }
    u64 v = 0;
    Result rc = splGetConfig(O2N_SPL_EXOSPHERE_EMUMMC_TYPE, &v);
    splExit();
    if (R_SUCCEEDED(rc)) {
        *type_out = v;
        return v != 0;
    }
    return false;
}

/* Opens a dedicated fsp-srv domain session (SetCurrentProcess, cmd 1). */
static Result open_proxy(void)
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
    if (R_FAILED(rc)) {
        serviceClose(&g_proxy);
    }
    return rc;
}

/* A fsp-srv session of its own (IFileSystemProxy SetCurrentProcess, 1, then
   OpenSdCardFileSystem, 18), so a chunk that comes back waits behind none of
   the game's or the runtime's reads; after WhiteCoreWebUI's swap.c. As a
   domain its objects take one session together, not three. */
static Result own_sd(void)
{
    Result rc = open_proxy();
    if (R_FAILED(rc)) {
        return rc;
    }
    rc = serviceDispatch(&g_proxy, 18, .out_num_objects = 1, .out_objects = &g_fs.s);
    if (R_FAILED(rc)) {
        serviceClose(&g_proxy);
    }
    return rc;
}

/* OpenSaveDataFileSystem (fsp-srv cmd 51) for this title's cache storage on
   the User (eMMC) space, on g_proxy's domain. */
static Result open_cache_fs(u64 pid)
{
    struct {
        u8 space_id;
        u8 pad[7];
        FsSaveDataAttribute attr;
    } in;
    memset(&in, 0, sizeof(in));
    in.space_id = FsSaveDataSpaceId_User;
    in.attr.application_id = pid;
    in.attr.save_data_type = FsSaveDataType_Cache;
    return serviceDispatchIn(&g_proxy, 51, in, .out_num_objects = 1, .out_objects = &g_fs.s);
}

/* Creates this title's cache storage on User space (eMMC on SysNAND) with a
   128 MiB journal, halving mib down to LEAST_MIB if space is tight. */
static Result create_cache_fs(u64 pid, uint32_t mib)
{
    FsSaveDataAttribute attr;
    FsSaveDataCreationInfo crt;
    FsSaveDataMetaInfo meta;
    memset(&attr, 0, sizeof(attr));
    memset(&crt, 0, sizeof(crt));
    memset(&meta, 0, sizeof(meta));
    attr.application_id = pid;
    attr.save_data_type = FsSaveDataType_Cache;
    crt.journal_size = (s64)O2N_PACKCARD_CACHE_JOURNAL_MIB << 20;
    crt.available_size = 0x4000;
    crt.owner_id = pid;
    crt.save_data_space_id = FsSaveDataSpaceId_User;
    Result rc = 0;
    while (mib >= LEAST_MIB) {
        crt.save_data_size = ((s64)mib + (s64)O2N_PACKCARD_CACHE_HEADROOM_MIB) << 20;
        rc = fsCreateSaveDataFileSystem(&attr, &crt, &meta);
        if (R_SUCCEEDED(rc)) {
            O2N_INFO("memory pack card: created cache storage (%u + %u MiB, %u MiB journal) for "
                     "%016lx",
                     mib, O2N_PACKCARD_CACHE_HEADROOM_MIB, O2N_PACKCARD_CACHE_JOURNAL_MIB,
                     (unsigned long)pid);
            return 0;
        }
        if (mib / 2 < LEAST_MIB) {
            break;
        }
        O2N_ERR("memory pack card: cache storage %u MiB could not be created (0x%x, 2%03u-%04u); "
                "trying %u MiB",
                mib, rc, R_MODULE(rc), R_DESCRIPTION(rc), mib / 2);
        mib /= 2;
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

static Result cache_commit(const char *why);

/* Tries to host the pack store file in this title's per-application cache
   storage (SysNAND eMMC). Returns true and sets *size_out on success; returns
   false cleanly (closing all opened handles) to fall back to the SD card. */
static bool try_start_cache(uint64_t *size_out)
{
    if (g_storage == O2N_PACKCARD_STORAGE_AUTO) {
        u64 emu_type = 0;
        if (is_emummc(&emu_type)) {
            O2N_INFO("memory pack card: emuMMC detected (type %lu); using SD card instead of "
                     "cache storage",
                     (unsigned long)emu_type);
            return false;
        }
    }
    u64 pid = 0;
    Result rc = svcGetInfo(&pid, InfoType_ProgramId, CUR_PROCESS_HANDLE, 0);
    if (R_FAILED(rc) || !pid) {
        O2N_ERR("memory pack card: cache storage skipped (ProgramId unavailable: 0x%x); "
                "falling back to SD card",
                rc);
        return false;
    }
    rc = open_proxy();
    if (R_FAILED(rc)) {
        O2N_ERR("memory pack card: cache storage skipped (no fsp-srv session: 0x%x); "
                "falling back to SD card",
                rc);
        return false;
    }
    rc = open_cache_fs(pid);
    if (R_FAILED(rc)) {
        Result crc = create_cache_fs(pid, g_mib);
        if (R_SUCCEEDED(crc)) {
            rc = open_cache_fs(pid);
        } else {
            rc = crc;
        }
    }
    if (R_FAILED(rc)) {
        O2N_ERR("memory pack card: cache storage unavailable for %016lx (0x%x, 2%03u-%04u); "
                "falling back to SD card",
                (unsigned long)pid, rc, R_MODULE(rc), R_DESCRIPTION(rc));
        serviceClose(&g_proxy);
        return false;
    }
    const u64 t0 = armGetSystemTick();
    bool made = false;
    uint32_t mib = g_mib;
    while (R_FAILED(rc = open_file(O2N_PACKCARD_CACHE_PATH, (s64)mib << 20, &made)) &&
           mib / 2 >= LEAST_MIB) {
        O2N_ERR("memory pack card: cache:/ %u MiB could not be made (0x%x); %u MiB now", mib, rc,
                mib / 2);
        mib /= 2;
    }
    if (R_FAILED(rc)) {
        O2N_ERR("memory pack card: cache:%s (%u MiB) could not be made or opened (0x%x); "
                "falling back to SD card",
                O2N_PACKCARD_CACHE_PATH, mib, rc);
        serviceClose(&g_fs.s);
        serviceClose(&g_proxy);
        return false;
    }
    g_wfile_open = true;
    g_two = false;
    __atomic_store_n(&g_o2n_packcard_dead, 0u, __ATOMIC_RELAXED);
    g_cache_disabled = false;
    g_cache_dirty = 0;
    /* Commit the file's making so the whole journal is free. */
    rc = cache_commit("initial");
    if (R_FAILED(rc)) {
        O2N_ERR("memory pack card: cache:%s initial commit failed (0x%x, 2%03u-%04u); "
                "falling back to SD card",
                O2N_PACKCARD_CACHE_PATH, rc, R_MODULE(rc), R_DESCRIPTION(rc));
        if (g_wfile_open) {
            fsFileClose(&g_file);
            g_wfile_open = false;
        }
        g_cache_disabled = false;
        __atomic_store_n(&g_o2n_packcard_dead, 0u, __ATOMIC_RELAXED);
        serviceClose(&g_fs.s);
        serviceClose(&g_proxy);
        return false;
    }
    const bool two = R_SUCCEEDED(serviceClone(&g_proxy, &g_reader));
    g_two = two;
    g_o2n_packcard = (O2nRomfsHandle){.session = two ? g_reader.session : g_file.s.session,
                                      .object = g_file.s.object_id};
    g_on_cache = true;
    g_cache_ready = false;
    g_cache_disabled = false;
    g_cache_dirty = 0;
    __atomic_store_n(&g_o2n_packcard_committing, 0u, __ATOMIC_RELAXED);
    __atomic_store_n(&g_o2n_packcard_commit_read_max, 0ull, __ATOMIC_RELAXED);
    uint32_t bad = 0, write_us = 0, read_us = 0;
    const unsigned long ms =
        (unsigned long)(armTicksToNs(armGetSystemTick() - t0) / 1000000ull);
    bool ok = self_test(&bad, &write_us, &read_us);
    if (ok) {
        /* One commit as in play (writes' handle closed and opened again),
           before any chunk of the game trusts it. */
        const Result crc = cache_commit("self-test");
        if (R_FAILED(crc) || g_cache_disabled) {
            bad = crc ? crc : 1;
            ok = false;
        }
    }
    if (!ok) {
        O2N_ERR("memory pack card: cache:%s self-test failed (0x%x); falling back to SD card",
                O2N_PACKCARD_CACHE_PATH, bad);
        g_on_cache = false;
        g_cache_ready = false;
        g_cache_disabled = false;
        g_o2n_packcard = (O2nRomfsHandle){0};
        if (g_wfile_open) {
            fsFileClose(&g_file);
            g_wfile_open = false;
        }
        __atomic_store_n(&g_o2n_packcard_dead, 0u, __ATOMIC_RELAXED);
        serviceClose(&g_fs.s);
        if (two) {
            serviceClose(&g_reader);
        }
        serviceClose(&g_proxy);
        return false;
    }
    g_cache_ready = true;
    O2N_INFO("memory pack card: a pattern of %u KiB went there in %u us and came back right, the "
             "longest read %u us",
             TEST_BYTES >> 10, write_us, read_us);
    O2N_INFO("memory pack card: cache:%s (eMMC), %u MiB, %s in %lu ms; fsp-srv session: %s; "
             "pages go to cache storage while the game plays",
             O2N_PACKCARD_CACHE_PATH, mib, made ? "made" : "opened", ms,
             two ? "its own, one more for reads" : "its own");
    if (!g_gather) {
        g_gather = aligned_alloc(0x1000, GATHER_BYTES); /* none: a piece an entry */
    }
    /* Keep the SD log on g_proxy's domain (off the runtime's RomFS session)
       and remove any stale SD pack file left by an earlier run. */
    if (R_SUCCEEDED(serviceDispatch(&g_proxy, 18, .out_num_objects = 1,
                                    .out_objects = &g_sd_log_fs.s))) {
        if (R_SUCCEEDED(fsFsDeleteFile(&g_sd_log_fs, O2N_PACKCARD_PATH))) {
            O2N_INFO("memory pack card: removed stale SD file (sdmc:%s)", O2N_PACKCARD_PATH);
        }
        (void)o2n_logfile_move(&g_sd_log_fs);
    }
    *size_out = (uint64_t)mib << 20;
    return true;
}

uint64_t o2n_packcard_start(void)
{
    char path[FS_MAX_PATH] = O2N_PACKCARD_PATH;
    g_on_cache = false;
    g_cache_ready = false;
    g_cache_disabled = false;
    g_cache_dirty = 0;
    __atomic_store_n(&g_o2n_packcard_dead, 0u, __ATOMIC_RELAXED);
    if (!g_mib) {
        FsFileSystem *sd = fsdevGetDeviceFileSystem("sdmc");
        if (sd && R_SUCCEEDED(fsFsDeleteFile(sd, path))) {
            O2N_INFO("memory pack card: off; the file of an earlier run was deleted (sdmc:%s)",
                     path);
        }
        return 0;
    }
    if (g_storage != O2N_PACKCARD_STORAGE_SD) {
        uint64_t cache_sz = 0;
        if (try_start_cache(&cache_sz)) {
            return cache_sz;
        }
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
    t->commit_read_max_ticks = __atomic_load_n(&g_o2n_packcard_commit_read_max, __ATOMIC_RELAXED);
}

/* Commits the cache storage journal on the supervisor (writer) thread,
   measuring commit duration and concurrent read latency. */
static Result cache_commit(const char *why)
{
    const uint64_t dirty_mib = g_cache_dirty >> 20;
    const u64 t0 = armGetSystemTick();
    /* The gate shut, the reads in flight done: the file closes for the commit
       (2002-6457 else) and opens again, its handle set before the reads go on.
       One that does not open again after a few tries ends the card for the
       run: no more writes, and reads fail (their chunks count as lost). */
    __atomic_store_n(&g_o2n_packcard_committing, 1u, __ATOMIC_SEQ_CST);
    while (__atomic_load_n(&g_o2n_packcard_readers, __ATOMIC_SEQ_CST)) {
        svcSleepThread(50000);
    }
    const u64 t_in = armGetSystemTick();
    if (g_wfile_open) {
        fsFileClose(&g_file);
        g_wfile_open = false;
    }
    Result rc = fsFsCommit(&g_fs);
    Result orc = 0;
    for (int i = 0; i < 4; i++) {
        orc = fsFsOpenFile(&g_fs, O2N_PACKCARD_CACHE_PATH, FsOpenMode_Read | FsOpenMode_Write,
                           &g_file);
        if (R_SUCCEEDED(orc)) {
            break;
        }
        svcSleepThread(1000000);
    }
    g_wfile_open = R_SUCCEEDED(orc);
    if (g_wfile_open) {
        g_o2n_packcard = (O2nRomfsHandle){.session = g_two ? g_reader.session : g_file.s.session,
                                          .object = g_file.s.object_id};
    } else {
        __atomic_store_n(&g_o2n_packcard_dead, 1u, __ATOMIC_RELEASE);
    }
    __atomic_store_n(&g_o2n_packcard_committing, 0u, __ATOMIC_RELEASE);
    const u64 dt = armGetSystemTick() - t0;
    const unsigned long drain_us = (unsigned long)(armTicksToNs(t_in - t0) / 1000ull);
    if (!g_wfile_open) {
        g_cache_disabled = true;
        O2N_ERR("memory pack card: cache:%s did not open again after a commit (0x%x, 2%03u-%04u); "
                "the card is gone for this run: no more writes, its chunks are lost",
                O2N_PACKCARD_CACHE_PATH, orc, R_MODULE(orc), R_DESCRIPTION(orc));
        if (R_SUCCEEDED(rc)) {
            rc = orc;
        }
    }
    g_io.commits++;
    g_io.commit_ticks += dt;
    if (dt > g_io.commit_max_ticks) {
        g_io.commit_max_ticks = dt;
    }
    if (why[0] == 'f' || why[0] == 'r') { /* forced, retry-6706 */
        g_io.commit_forced++;
    }
    if (R_SUCCEEDED(rc)) {
        g_cache_dirty = 0;
    }
    const unsigned long ms = (unsigned long)(armTicksToNs(dt) / 1000000ull);
    const unsigned long max_ms = (unsigned long)(armTicksToNs(g_io.commit_max_ticks) / 1000000ull);
    const unsigned long rmax_ms = (unsigned long)(armTicksToNs(
        __atomic_load_n(&g_o2n_packcard_commit_read_max, __ATOMIC_RELAXED)) / 1000000ull);
    O2N_INFO("memory pack card: cache commit #%lu (%s, %lu MiB) in %lu ms (reads drained in %lu "
             "us; max %lu ms, the longest read held at the gate %lu ms, rc 0x%x)",
             (unsigned long)g_io.commits, why, (unsigned long)dirty_mib, ms, drain_us, max_ms,
             rmax_ms, rc);
    return rc;
}

static bool is_journal_full(Result rc)
{
    return R_MODULE(rc) == 2u && R_DESCRIPTION(rc) == 6706u;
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
    if (g_on_cache && g_cache_disabled) {
        return 0x346402u;
    }
    O2nCardQ *q = &g_o2n_cardq;
    fsSetPriority(g_hurry ? FsPriority_Normal : FsPriority_Low);
    Result rc = 0;
    uint64_t run_ns = 0;
    uint32_t k = 0, done = 0; /* the next byte: entry k, done bytes in */
    while (k < nv && R_SUCCEEDED(rc)) {
        /* Every piece, the first too: in play a run is often one piece. On
           cache storage (eMMC, o2n-local) no room is made: SD reads do not
           wait behind these writes. */
        if (!g_on_cache) {
            run_ns += make_room(g_urgent, run_ns, true);
        }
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
        if (g_on_cache && g_cache_ready &&
            g_cache_dirty + n >= ((uint64_t)O2N_PACKCARD_CACHE_COMMIT_HARD_MIB << 20)) {
            (void)cache_commit("forced");
            if (g_cache_disabled) {
                rc = 0x346402u;
                break;
            }
        }
        const u64 t0 = armGetSystemTick();
        __atomic_store_n(&q->write_t0, t0, __ATOMIC_RELAXED);
        if (!g_on_cache) {
            __atomic_store_n(&q->writing, 1u, __ATOMIC_RELEASE);
        }
        rc = fsFileWrite(&g_file, (s64)at, from, n, FsWriteOption_None);
        if (g_on_cache && g_cache_ready && R_FAILED(rc) && is_journal_full(rc)) {
            if (R_SUCCEEDED(cache_commit("retry-6706")) && !g_cache_disabled) {
                rc = fsFileWrite(&g_file, (s64)at, from, n, FsWriteOption_None);
            }
        }
        const u64 t1 = armGetSystemTick();
        if (!g_on_cache) {
            __atomic_store_n(&q->store_end, t1, __ATOMIC_RELAXED);
            __atomic_store_n(&q->writing, 0u, __ATOMIC_RELEASE);
        }
        __atomic_add_fetch(&q->pieces, 1u, __ATOMIC_RELAXED);
        __atomic_add_fetch(&q->piece_ticks, t1 - t0, __ATOMIC_RELAXED);
        count_io(at, n, t1 - t0);
        if (g_on_cache) {
            if (R_SUCCEEDED(rc)) {
                g_cache_dirty += n;
            } else if (g_cache_ready) {
                g_cache_disabled = true;
                O2N_ERR("memory pack card: cache write failed (0x%x, 2%03u-%04u); disabling "
                        "further cache writes for this run",
                        rc, R_MODULE(rc), R_DESCRIPTION(rc));
            }
        }
    }
    if (g_on_cache && g_cache_ready && R_SUCCEEDED(rc) && !g_hurry && !g_urgent &&
        g_cache_dirty >= ((uint64_t)O2N_PACKCARD_CACHE_COMMIT_SOFT_MIB << 20)) {
        (void)cache_commit("quiet");
    }
    fsSetPriority(FsPriority_Normal);
    return rc;
}

uint32_t o2n_packcard_write(uint64_t off, const void *from, uint32_t size)
{
    const O2nPackcardIo v = {off, from, size};
    return o2n_packcard_writev(&v, 1);
}
