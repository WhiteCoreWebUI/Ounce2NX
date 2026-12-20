/* The pack store's file at boot (src/runtime/packcard.c) on cards that work, have little room or
 * do not give back what was written: only the first two may take the game's memory. */
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <switch.h>
#include <time.h>

#include "o2n/cardq.h"
#include "o2n/log.h"
#include "o2n/packcard.h"
#include "o2n/romfs_io.h"

#define CHECK(x)                                                                                   \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            printf("%s:%d: %s\n", __FILE__, __LINE__, #x);                                         \
            exit(1);                                                                               \
        }                                                                                          \
    } while (0)

enum { GOOD, STALE, FLIP, SHORT, READ_FAILS, WRITE_FAILS, SHIFT };
static int g_how;
static s64 g_size = -1; /* the file's, -1: there is none */
static s64 g_room;      /* of the card */
static bool g_no_session, g_no_clone;
static uint8_t g_data[0x20000];
static uint32_t g_writes, g_reads, g_deletes, g_makes, g_prio;
static char g_said[4096];
static uint32_t g_sleeps, g_write_at_fail; /* g_write_at_fail: the write that fails, 0: none */
static uint64_t g_write_off[64], g_write_size[64];

void o2n_log(int level, const char *fmt, ...)
{
    (void)level;
    va_list ap;
    va_start(ap, fmt);
    const size_t n = strlen(g_said);
    vsnprintf(g_said + n, sizeof(g_said) - n, fmt, ap);
    va_end(ap);
    CHECK(strlen(g_said) - n < O2N_LOG_LINE_MAX);
    strcat(g_said, "\n");
}

Result smGetService(Service *s, const char *name)
{
    CHECK(!strcmp(name, "fsp-srv"));
    *s = (Service){5, 0};
    return g_no_session ? 0x415 : 0;
}
Result serviceConvertToDomain(Service *s)
{
    s->object_id = 1;
    return 0;
}
Result serviceClone(Service *s, Service *out)
{
    *out = (Service){9, s->object_id};
    return g_no_clone ? 0x1 : 0;
}
void serviceClose(Service *s)
{
    *s = (Service){0, 0};
}
Result test_dispatch(Service *s, u32 id, TestDispatch p)
{
    CHECK(s->session == 5 && (id == 1 ? p.in_send_pid : id == 18));
    if (p.out_num_objects) {
        *p.out_objects = (Service){5, 2};
    }
    return 0;
}
static FsFileSystem g_sdmc = {{7, 3}};
FsFileSystem *fsdevGetDeviceFileSystem(const char *name)
{
    CHECK(!strcmp(name, "sdmc"));
    return &g_sdmc;
}
Result fsFsOpenFile(FsFileSystem *fs, const char *path, u32 mode, FsFile *out)
{
    CHECK(!strcmp(path, O2N_PACKCARD_PATH) && mode == 3);
    out->s = (Service){fs->s.session, 4};
    return g_size < 0 ? 0x202 : 0;
}
Result fsFsCreateFile(FsFileSystem *fs, const char *path, s64 size, u32 option)
{
    (void)fs;
    (void)path;
    CHECK(g_size < 0 && !option);
    if (size > g_room) {
        return 0x7802;
    }
    g_size = size;
    g_makes++;
    return 0;
}
Result fsFsDeleteFile(FsFileSystem *fs, const char *path)
{
    (void)fs;
    CHECK(!strcmp(path, O2N_PACKCARD_PATH));
    const bool had = g_size >= 0;
    g_size = -1;
    g_deletes += had;
    return had ? 0 : 0x202;
}
Result fsFileGetSize(FsFile *f, s64 *out)
{
    (void)f;
    *out = g_size;
    return 0;
}
Result fsFileWrite(FsFile *f, s64 off, const void *buf, u64 size, u32 option)
{
    (void)f;
    CHECK(!option && off >= 0 && off + (s64)size <= g_size && g_prio == FsPriority_Low);
    CHECK(g_o2n_cardq.writing == 1);
    if (g_writes < 64) {
        g_write_off[g_writes] = (uint64_t)off;
        g_write_size[g_writes] = size;
    }
    g_writes++;
    if (g_how == WRITE_FAILS || g_writes == g_write_at_fail) {
        return 0x1234;
    }
    if (g_how != STALE) {
        CHECK((u64)off + size <= sizeof(g_data));
        memcpy(g_data + off, buf, size);
    }
    return 0;
}
void fsFileClose(FsFile *f)
{
    (void)f;
}
void fsSetPriority(FsPriority p)
{
    g_prio = p;
}
void svcSleepThread(s64 ns)
{
    g_sleeps++;
    struct timespec ts = {0, (long)ns};
    nanosleep(&ts, NULL);
}
u64 armGetSystemTick(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (u64)ts.tv_sec * 19200000ull + (u64)ts.tv_nsec * 12 / 625;
}
u64 armTicksToNs(u64 t)
{
    return t * 625 / 12;
}

/* The log moves to the store's own session (src/runtime/logfile.c). */
static int g_moves;
static void *g_moved_to;
bool o2n_logfile_move(void *fs)
{
    g_moves++;
    g_moved_to = fs;
    return true;
}

static uint32_t g_want_session;
uint32_t o2n_romfs_file_read(const O2nRomfsHandle *h, uint64_t off, uint64_t addr, uint64_t size,
                             uint64_t *got)
{
    CHECK(h->session == g_want_session && h->object == 4 && !h->nparts);
    CHECK(off % 512 == 0 && size % 512 == 0 && size && size <= 0x10000 &&
          off + size <= sizeof(g_data));
    g_reads++;
    *got = g_how == SHORT ? size - 512 : size;
    if (g_how == READ_FAILS && g_reads == 3) {
        return 0x4321;
    }
    const uint64_t at = g_how == SHIFT && off ? off - 512 : off;
    memcpy((void *)(uintptr_t)addr, g_data + at, size);
    if (g_how == FLIP && g_reads == 4) {
        ((uint8_t *)(uintptr_t)addr)[size - 1] ^= 1;
    }
    return 0;
}

static uint64_t start(int how, uint32_t mib, uint32_t session)
{
    g_how = how;
    g_writes = g_reads = g_deletes = g_makes = 0;
    g_said[0] = 0;
    g_moves = 0;
    g_want_session = session;
    o2n_packcard_set(mib);
    const uint64_t n = o2n_packcard_start();
    CHECK(g_prio == FsPriority_Normal);
    return n;
}

int main(void)
{
    g_room = 4096ll << 20;
    CHECK(start(GOOD, 0, 0) == 0 && !g_said[0] && !g_deletes); /* off: says and does nothing */
    CHECK(start(GOOD, 512, 9) == 512ull << 20 && g_makes == 1 && g_writes == 1 && g_reads == 5);
    CHECK(g_moves == 1 && g_moved_to && g_moved_to != &g_sdmc); /* its own session */
    CHECK(strstr(g_said, "came back right") && strstr(g_said, "made in"));
    CHECK(start(GOOD, 512, 9) == 512ull << 20 && !g_makes && strstr(g_said, "opened in"));
    CHECK(start(GOOD, 256, 9) == 256ull << 20 && g_makes == 1 && g_deletes == 1);
    CHECK(start(GOOD, 4000, 9) == 1024ull << 20);
    /* A good run first: what it left in the file must not pass for this run's. */
    for (int how = STALE; how <= SHIFT; how++) {
        CHECK(start(how, 512, 9) == 0 && strstr(g_said, "memory pack card: off"));
        CHECK(start(GOOD, 512, 9) == 512ull << 20);
    }
    g_no_clone = true;
    CHECK(start(GOOD, 512, 5) == 512ull << 20);
    g_no_session = true;
    CHECK(start(GOOD, 512, 7) == 512ull << 20 && strstr(g_said, "the runtime's"));
    CHECK(!g_moves); /* the log stays where it is */
    g_room = 200ll << 20;
    CHECK(start(GOOD, 1024, 7) == 128ull << 20);
    g_room = 10ll << 20;
    CHECK(start(GOOD, 512, 7) == 0 && strstr(g_said, "could not be made"));
    g_room = 4096ll << 20;
    CHECK(start(GOOD, 64, 7) == 64ull << 20);
    CHECK(start(GOOD, 0, 7) == 0 && g_deletes == 1 && strstr(g_said, "deleted"));
    /* A store write in pieces (o2n/cardq.h): offsets and bytes in order, no
       pause without readers, a hold before each piece with a read in flight
       (short when urgent), a quiet gap after a read (not when urgent), and the
       first failed piece ends the write. */
    CHECK(start(GOOD, 64, 7) == 64ull << 20);
    static uint8_t run[0x20000];
    for (uint32_t i = 0; i < sizeof(run); i++) {
        run[i] = (uint8_t)(i * 7 + 3);
    }
    CHECK(o2n_packcard_piece() == O2N_CARDQ_PIECE_KIB << 10);
    o2n_packcard_set_piece(32);
    g_writes = g_sleeps = 0;
    memset(&g_o2n_cardq, 0, sizeof(g_o2n_cardq));
    CHECK(o2n_packcard_write(0, run, sizeof(run)) == 0 && g_writes == 4 && !g_sleeps);
    for (uint32_t i = 0; i < 4; i++) {
        CHECK(g_write_off[i] == i * 0x8000u && g_write_size[i] == 0x8000u);
    }
    CHECK(!memcmp(g_data, run, sizeof(run)) && g_prio == FsPriority_Normal);
    CHECK(g_o2n_cardq.pieces == 4 && !g_o2n_cardq.pauses && !g_o2n_cardq.writing);
    CHECK(g_o2n_cardq.store_end && g_o2n_cardq.store_end <= armGetSystemTick());
    g_o2n_cardq.readers = 1; /* a read that does not end: every piece, the first too, holds */
    g_writes = g_sleeps = 0;
    u64 t0 = armGetSystemTick();
    CHECK(o2n_packcard_write(0, run, sizeof(run)) == 0 && g_writes == 4);
    u64 ms = armTicksToNs(armGetSystemTick() - t0) / 1000000u;
    CHECK(g_o2n_cardq.pauses == 4 && g_o2n_cardq.pause_cut == 4 && g_sleeps >= 4);
    CHECK(ms >= 4 * (O2N_CARDQ_HOLD_NS / 1000000u) && ms < 2000);
    o2n_packcard_urgent(true); /* a thread waits for memory: a short hold */
    g_writes = g_sleeps = 0;
    t0 = armGetSystemTick();
    CHECK(o2n_packcard_write(0, run, sizeof(run)) == 0 && g_writes == 4 && g_sleeps >= 4);
    ms = armTicksToNs(armGetSystemTick() - t0) / 1000000u;
    CHECK(ms >= 4 * (O2N_CARDQ_URGENT_HOLD_NS / 1000000u) && ms < 4 * (O2N_CARDQ_HOLD_NS / 1000000u));
    g_o2n_cardq.readers = 0;
    /* Urgent with a read that just ended: no quiet gap. */
    g_o2n_cardq.read_last = armGetSystemTick();
    g_writes = g_sleeps = 0;
    CHECK(o2n_packcard_write(0, run, sizeof(run)) == 0 && g_writes == 4 && !g_sleeps);
    o2n_packcard_urgent(false);
    /* Not urgent: a read that ended now makes the first piece wait for the
       quiet gap; the gap then holds and the rest go at once. */
    g_o2n_cardq.pauses = 0;
    g_o2n_cardq.read_last = armGetSystemTick();
    g_writes = g_sleeps = 0;
    CHECK(o2n_packcard_write(0, run, sizeof(run)) == 0 && g_writes == 4 && g_sleeps >= 1);
    CHECK(g_o2n_cardq.pauses == 1);
    /* The room before another write of the card (the log, the lists). */
    g_o2n_cardq.read_last = armGetSystemTick();
    CHECK(o2n_packcard_room(0) >= O2N_CARDQ_QUIET_NS / 2);
    CHECK(o2n_packcard_room(0) == 0);
    g_writes = 0;
    g_write_at_fail = 2;
    CHECK(o2n_packcard_write(0, run, sizeof(run)) == 0x1234 && g_writes == 2);
    g_write_at_fail = 0;
    o2n_packcard_set_piece(0); /* off: one write */
    g_writes = 0;
    CHECK(o2n_packcard_write(0, run, sizeof(run)) == 0 && g_writes == 1);
    /* Several writes as one (memory_pack_card_layout = log): entries that go on
       in the file go in one piece of the gather buffer, whatever memory they
       come from; a jump starts a new piece. */
    static uint8_t page[4][0x8000];
    for (uint32_t k = 0; k < 4; k++) {
        memset(page[k], 0x40 + (int)k, sizeof(page[k]));
    }
    const O2nPackcardIo v[4] = {{0x0, page[2], 0x8000},
                                {0x8000, page[0], 0x8000},
                                {0x10000, page[3], 0x4000},
                                {0x18000, page[1], 0x4000}};
    O2nPackcardIoStats io0, io1;
    o2n_packcard_io_stats(&io0);
    o2n_packcard_set_piece(128);
    g_writes = 0;
    memset(g_data, 0, sizeof(g_data));
    CHECK(o2n_packcard_writev(v, 4) == 0 && g_writes == 2);
    CHECK(g_write_off[0] == 0 && g_write_size[0] == 0x14000 && g_write_off[1] == 0x18000 &&
          g_write_size[1] == 0x4000);
    for (uint32_t k = 0; k < 4; k++) {
        CHECK(!memcmp(g_data + v[k].off, v[k].from, v[k].size));
    }
    CHECK(g_data[0x14000] == 0); /* nothing between */
    o2n_packcard_io_stats(&io1);
    CHECK(io1.ios == io0.ios + 2 && io1.bytes == io0.bytes + 0x18000 && io1.small == io0.small + 2);
    /* With pieces off too; then a write where the one before ended counts so. */
    o2n_packcard_set_piece(0);
    g_writes = 0;
    CHECK(o2n_packcard_writev(v, 4) == 0 && g_writes == 2 && g_write_size[0] == 0x14000);
    const O2nPackcardIo next = {0x1c000, page[0], 0x4000};
    CHECK(o2n_packcard_writev(&next, 1) == 0 && g_writes == 3);
    o2n_packcard_io_stats(&io0);
    CHECK(io0.seq_ios == io1.seq_ios + 1 && io0.seq_bytes == io1.seq_bytes + 0x4000);
    printf("packcard: ok\n");
    return 0;
}
