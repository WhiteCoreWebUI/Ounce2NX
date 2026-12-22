/* The log file (src/runtime/logfile.c) on the host: lines gather in memory and
 * go out by the rule of o2n/logflush.h, at once when forced, in order and whole
 * when the buffer fills inside one drain, and on the pack store's session after
 * o2n_logfile_move. The clock and that session are played here; the first file
 * is a real one under "sdmc:" in a scratch folder. Built by tests/test_logfile.py. */
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include <switch.h>

#include "o2n/boot.h"
#include "o2n/cardq.h"
#include "o2n/log.h"
#include "o2n/logflush.h"
#include "o2n/util.h"

#define CHECK(x)                                                                                   \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            printf("%s:%d: %s\n", __FILE__, __LINE__, #x);                                         \
            exit(1);                                                                               \
        }                                                                                          \
    } while (0)

O2nCardQ g_o2n_cardq;

/* The clock: ticks of 19.2 MHz, moved by the test. */
static u64 g_now = 1000;
u64 armGetSystemTick(void)
{
    return g_now;
}
u64 armTicksToNs(u64 t)
{
    return t * 625 / 12;
}
static void wait_ms(u64 ms)
{
    g_now += ms * 19200;
}

static FsPriority g_prio;
void fsSetPriority(FsPriority p)
{
    g_prio = p;
}

/* The pack store's session: a file in memory. */
static char g_own[1 << 22];
static s64 g_own_size;
static int g_own_writes, g_own_flushes, g_own_opens;
static bool g_own_refuses;
Result fsFsOpenFile(FsFileSystem *fs, const char *path, u32 mode, FsFile *out)
{
    CHECK(fs && !strcmp(path, "/last.log") && mode == (FsOpenMode_Write | FsOpenMode_Append));
    if (g_own_refuses) {
        return 0x202;
    }
    g_own_opens++;
    FILE *f = fopen("sdmc:/last.log", "rb");
    CHECK(f);
    g_own_size = (s64)fread(g_own, 1, sizeof(g_own), f);
    fclose(f);
    out->s = (Service){9, 4};
    return 0;
}
Result fsFileGetSize(FsFile *f, s64 *out)
{
    CHECK(f->s.session == 9);
    *out = g_own_size;
    return 0;
}
Result fsFileWrite(FsFile *f, s64 off, const void *buf, u64 size, u32 option)
{
    CHECK(f->s.session == 9 && option == FsWriteOption_None && off == g_own_size);
    CHECK(g_prio == FsPriority_Low && g_o2n_cardq.file_writing);
    CHECK((u64)off + size <= sizeof(g_own));
    memcpy(g_own + off, buf, size);
    g_own_size += (s64)size;
    g_own_writes++;
    return 0;
}
Result fsFileFlush(FsFile *f)
{
    CHECK(f->s.session == 9 && g_prio == FsPriority_Low);
    g_own_flushes++;
    return 0;
}
void fsFileClose(FsFile *f)
{
    CHECK(f->s.session == 9);
}

/* The ring: lines the test queued, handed out by o2n_log_drain. */
static char g_q[4096][96];
static size_t g_qn, g_qtaken;
static char g_said[4096];
static void queue(const char *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(g_q[g_qn++ % 4096], sizeof(g_q[0]), fmt, ap);
    va_end(ap);
}
size_t o2n_log_drain(O2nLogSink sink, void *ctx)
{
    size_t n = 0;
    for (; g_qtaken < g_qn; g_qtaken++, n++) {
        const char *l = g_q[g_qtaken % 4096];
        sink(ctx, l, strlen(l));
    }
    return n;
}
uint64_t o2n_log_dropped(void)
{
    return 0;
}

/* o2n-local: logfile.c reports the stuck lines the drain skipped. */
uint64_t o2n_log_stuck_skipped(void)
{
    return 0;
}
void o2n_log(int level, const char *fmt, ...)
{
    (void)level;
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(g_said, sizeof(g_said), fmt, ap);
    va_end(ap);
    queue("%.90s", g_said);
}
size_t o2n_strlcpy(char *dst, const char *src, size_t dstsz)
{
    snprintf(dst, dstsz, "%s", src);
    return strlen(src);
}

static long file_size(void)
{
    struct stat st;
    return stat("sdmc:/last.log", &st) ? -1 : (long)st.st_size;
}

/* The room function: counts its calls and what the pump waited before each;
   each wait "takes" 1000 ns. */
static int g_rooms;
static uint64_t g_room_run;
static uint64_t room_fn(uint64_t run_ns)
{
    CHECK(!g_o2n_cardq.file_writing);
    g_rooms++;
    g_room_run += run_ns;
    return 1000;
}

static int g_mirrored;
static void mirror(const char *line, size_t len)
{
    (void)line;
    (void)len;
    g_mirrored++;
}

/* Lines n0 to n1 - 1 appear in order in text, each once and whole. */
static void lines_in(const char *text, size_t size, int n0, int n1)
{
    const char *at = text, *end = text + size;
    for (int i = n0; i < n1; i++) {
        char want[96];
        int k = snprintf(want, sizeof(want), "I line %06d %s\n", i,
                         "with some text to fill the log the way frame pacing lines do");
        const char *p = memmem(at, (size_t)(end - at), want, (size_t)k);
        CHECK(p);
        at = p + k;
    }
}

static char g_text[1 << 22];
static size_t read_all(void)
{
    FILE *f = fopen("sdmc:/last.log", "rb");
    CHECK(f);
    size_t n = fread(g_text, 1, sizeof(g_text), f);
    fclose(f);
    return n;
}

static void put(int n0, int n1)
{
    for (int i = n0; i < n1; i++) {
        queue("I line %06d %s", i, "with some text to fill the log the way frame pacing lines do");
    }
}

int main(int argc, char **argv)
{
    CHECK(argc == 2 && chdir(argv[1]) == 0);
    CHECK(mkdir("sdmc:", 0777) == 0);
    CHECK(o2n_logfile_open("sdmc:/last.log"));
    o2n_logfile_set_mirror(mirror);
    O2nLogFileStats st;

    /* Lines wait for log_write_ms; a write, no fsync before log_sync_ms. */
    o2n_logfile_set_rule(2000, 5000);
    put(0, 10);
    CHECK(!o2n_logfile_tick() && file_size() == 0 && g_mirrored == 10);
    wait_ms(1900);
    CHECK(!o2n_logfile_tick() && file_size() == 0);
    wait_ms(100);
    CHECK(o2n_logfile_tick());
    lines_in(g_text, read_all(), 0, 10);
    o2n_logfile_stats(&st);
    CHECK(st.writes == 1 && !st.syncs && g_prio == FsPriority_Normal);
    CHECK(!g_o2n_cardq.file_writing && g_o2n_cardq.file_end == g_now);
    wait_ms(3000);
    CHECK(!o2n_logfile_tick()); /* no lines: nothing written, but the fsync's time came */
    o2n_logfile_stats(&st);
    CHECK(st.writes == 1 && st.syncs == 1);

    /* HOME (o2n_logfile_request_sync): the next round writes and flushes at once. */
    put(10, 15);
    CHECK(o2n_logfile_tick()); /* 3 s since the last write */
    put(15, 20);
    CHECK(!o2n_logfile_tick());
    o2n_logfile_request_sync();
    CHECK(o2n_logfile_tick());
    lines_in(g_text, read_all(), 0, 20);
    o2n_logfile_stats(&st);
    CHECK(st.writes == 3 && st.syncs == 2 && st.forced == 1);

    /* 64 KiB waiting: written at once. More than the buffer in one drain: written
       as it fills, in order, nothing cut. */
    put(20, 920); /* about 72 KiB */
    CHECK(o2n_logfile_tick());
    put(920, 4020); /* about 250 KiB in one drain */
    CHECK(o2n_logfile_tick());
    lines_in(g_text, read_all(), 0, 4020);
    o2n_logfile_stats(&st);
    CHECK(st.writes >= 5 && st.bytes == (uint64_t)file_size());

    /* A forced pump (a stop, a crash): everything written and flushed. */
    put(4020, 4030);
    o2n_logfile_pump();
    lines_in(g_text, read_all(), 0, 4030);
    o2n_logfile_stats(&st);
    const uint64_t syncs = st.syncs;
    CHECK(st.bytes == (uint64_t)file_size() && st.forced == 2);

    /* log_write_ms 0: each round with lines writes and flushes, as before. */
    o2n_logfile_set_rule(0, 5000);
    put(4030, 4031);
    CHECK(o2n_logfile_tick());
    o2n_logfile_stats(&st);
    CHECK(st.syncs == syncs + 1);
    o2n_logfile_set_rule(2000, 5000);

    /* Moved to the pack store's session: what was written stays, and the next
       lines follow it there, at the low priority, counted as a file write. */
    const long before = file_size();
    static FsFileSystem own = {{9, 1}};
    put(4031, 4040);
    CHECK(o2n_logfile_move(&own) && g_own_opens == 1);
    CHECK(g_own_size >= before && strstr(g_said, "pack store's fsp-srv session"));
    lines_in(g_own, (size_t)g_own_size, 0, 4040);
    put(4040, 4100);
    wait_ms(2000);
    CHECK(o2n_logfile_tick() && g_own_writes == 1);
    o2n_logfile_pump();
    CHECK(g_own_flushes >= 1);
    lines_in(g_own, (size_t)g_own_size, 0, 4100);

    /* The card's reads first (o2n_logfile_set_room): a write goes in pieces of
       64 KiB and each piece and each fsync waits first, outside any write; a
       forced pump does not wait. */
    o2n_logfile_set_room(room_fn);
    const int w0 = g_own_writes, f0 = g_own_flushes;
    put(4100, 5100); /* about 80 KiB */
    wait_ms(5000);
    CHECK(o2n_logfile_tick());
    CHECK(g_own_writes - w0 == 2 && g_own_flushes - f0 == 1);
    CHECK(g_rooms == (g_own_writes - w0) + (g_own_flushes - f0));
    CHECK(g_room_run == 3 * 1000); /* each wait saw what the pump waited before */
    put(5100, 5110);
    g_rooms = 0;
    o2n_logfile_pump();
    CHECK(!g_rooms);
    lines_in(g_own, (size_t)g_own_size, 0, 5110);
    o2n_logfile_set_room(NULL);
    o2n_logfile_close();

    /* A session that refuses: the log stays on fsdev, appended. */
    CHECK(o2n_logfile_open("sdmc:/last.log"));
    g_own_refuses = true;
    put(5000, 5010);
    CHECK(!o2n_logfile_move(&own) && strstr(g_said, "not moved"));
    put(5010, 5020);
    o2n_logfile_pump();
    lines_in(g_text, read_all(), 5000, 5020);
    o2n_logfile_close();
    printf("logfile: ok\n");
    return 0;
}
