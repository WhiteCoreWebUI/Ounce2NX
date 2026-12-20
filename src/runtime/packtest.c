/* Boot self-tests of faults, on the launcher thread before the game runs: the
   register check every one of them uses (o2n/commit_boot.h), and the way of
   packed memory to the SD card and back (o2n/pack.h). */

#include <switch.h>

#include <stdarg.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

#include "o2n/boot.h"
#include "o2n/commit.h"
#include "o2n/commit_boot.h"
#include "o2n/log.h"
#include "o2n/pack.h"
#include "o2n/util.h"

void o2n_commit_test_load(uint64_t addr, void *dump); /* commit_asm.s */

/* Appends one mismatch to buf; counts all of them. */
static void bad_reg(char *buf, size_t bufsz, unsigned *count, const char *fmt, ...)
    __attribute__((format(printf, 4, 5)));
static void bad_reg(char *buf, size_t bufsz, unsigned *count, const char *fmt, ...)
{
    size_t len = strlen(buf);
    if ((*count)++ < 8 && len + 2 < bufsz) {
        if (len) {
            buf[len++] = ';';
            buf[len++] = ' ';
            buf[len] = 0;
        }
        va_list ap;
        va_start(ap, fmt);
        vsnprintf(buf + len, bufsz - len, fmt, ap);
        va_end(ap);
    }
}

/* Every register o2n_commit_test_load loaded, against its dump at d. Returns
   NULL if all match, else buf with the first 8 mismatches and the total. */
static const char *check_regs(const uint8_t *d, uint64_t addr, char *buf, size_t bufsz)
{
    unsigned count = 0;
    buf[0] = 0;
    if (o2n_rd64(d) != addr) {
        bad_reg(buf, bufsz, &count, "x0 = 0x%lx", (unsigned long)o2n_rd64(d));
    }
    for (unsigned n = 1; n <= 30; n++) {
        uint64_t v = o2n_rd64(d + 8 * n);
        if (n != 18 && v != 0xa500u + n) {
            bad_reg(buf, bufsz, &count, "x%u = 0x%lx", n, (unsigned long)v);
        }
    }
    uint64_t nzcv = o2n_rd64(d + 0x100) & 0xF0000000u;
    if (nzcv != 0x60000000u) {
        bad_reg(buf, bufsz, &count, "NZCV = 0x%lx", (unsigned long)nzcv);
    }
    for (unsigned n = 0; n < 32; n++) {
        uint64_t lo = o2n_rd64(d + 0x200 + 16 * n), hi = o2n_rd64(d + 0x208 + 16 * n);
        if (lo != 0x5100u + n || hi != 0x5100u + n) {
            bad_reg(buf, bufsz, &count, "q%u = 0x%lx:%lx", n, (unsigned long)hi,
                    (unsigned long)lo);
        }
    }
    if (!count) {
        return NULL;
    }
    size_t len = strlen(buf);
    snprintf(buf + len, bufsz - len, " (%u wrong; expected x_n = 0xa500+n, q_n = 0x5100+n)",
             count);
    return buf;
}

static const char *check_load(uint64_t addr, void *dump, bool section, bool *pinned, char *buf,
                              size_t bufsz)
{
    volatile uint16_t *t = (volatile uint16_t *)((uint8_t *)armGetTls() + 0x100);
    if (section) {
        t[0] = 1;
    }
    o2n_commit_test_load(addr, dump);
    *pinned = false;
    if (section) {
        t[0] = 0;
        *pinned = t[1] != 0;
        if (*pinned) {
            svcSynchronizePreemptionState();
        }
    }
    return check_regs(dump, addr, buf, bufsz);
}

const char *o2n_commit_check_fault(uint64_t addr, bool section, bool *pinned, char *buf,
                                   size_t bufsz)
{
    return check_load(addr, (void *)(uintptr_t)addr, section, pinned, buf, bufsz);
}

/* ---- packed memory to the card and back

   EVT168 was the first build whose faults could wait or read the SD card outside
   the exception (commit_asm.s at 80). Its emulated tests passed; on the console
   the process died at the first such fault, with a save half loaded: the kernel
   takes SynchronizePreemptionState from a thread that is not pinned, and the
   emulated one did not. So that path now runs at every boot, on the real kernel
   and the real card, before the game does: chunks of the heap range with known
   data are packed as a stage packs them, written to the card and dropped from
   memory, then read, two of them with every register checked, one of those with
   the preemption count set; and a chunk never mapped is read whose map finds no
   memory, once in the exception and twice outside it. */
#define CHUNK 0x10000u
#define CHUNKS 6u /* of some 29 KiB each when packed */
#define PLAIN 2u  /* these two lie over the end of a page of the store: one read each, its two
                     pages' copies one after the other in the file */
#define SECTION 4u
#define WHOLE 5u /* this one does not compress: kept as it is */
#define SHORT 2u /* maps outside the exception that find no memory either */
#define MARK O2N_SD_ROOT "/memory-pack.test"

extern uint64_t g_o2n_test_short; /* commit_asm.s: the entry's map of this chunk fails once */
extern uint64_t g_o2n_aside_count, g_o2n_unpin_count;

/* The mark: a file with the build's ID, there while the test runs. */
bool o2n_pack_selftest_died(const char *build)
{
    char had[40] = "";
    FILE *f = fopen(MARK, "r");
    if (!f) {
        return false;
    }
    const size_t n = fread(had, 1, sizeof(had) - 1, f);
    fclose(f);
    had[n] = 0;
    if (strcmp(had, build)) {
        return false; /* another build's: this one is tested */
    }
    O2N_ERR("memory: an earlier start of this build (%s) ended in the packed memory self-test: "
            "memory_pack_card and memory_oom_wait are off, and the test is left out (delete %s to "
            "test again)",
            build, MARK);
    return true;
}

static bool mark(const char *build)
{
    FILE *f = fopen(MARK, "w");
    if (!f) {
        return false;
    }
    bool ok = fputs(build, f) >= 0 && !fflush(f) && !fsync(fileno(f));
    return !fclose(f) && ok;
}

/* Word i of test chunk k: three of eight are new ones each time, all of WHOLE's. */
static uint64_t word(uint64_t seed, uint32_t k, uint32_t i)
{
    const uint64_t v = (seed + k * CHUNK + i) * 0x9e3779b97f4a7c15ull;
    return i % 8 < 3 || k == WHOLE ? v ^ v >> 29 : k;
}

/* Reads the word at addr, which must be want, with every register checked. */
static const char *read_word(uint64_t addr, uint64_t want, bool section, char *why, size_t n)
{
    static uint64_t d[0x400 / 8] __attribute__((aligned(16)));
    bool pinned;
    const char *bad = check_load(addr, d, section, &pinned, why, n);
    if (!bad && d[18] != want) {
        snprintf(why, n, "read 0x%lx, not 0x%lx", (unsigned long)d[18], (unsigned long)want);
        bad = why;
    }
    if (!bad && (d[33] != 0x0800009f || d[34] != 0x00c00000)) {
        snprintf(why, n, "FPSR = 0x%lx, FPCR = 0x%lx", (unsigned long)d[33], (unsigned long)d[34]);
        bad = why;
    }
    return bad;
}

static const char *card_and_back(const char **step, char *why, size_t n)
{
    const uint64_t base = g_o2n_commit.base, seed = armGetSystemTick();
    *step = "packing";
    o2n_pack_test_begin();
    for (uint32_t k = 0; k < CHUNKS; k++) {
        const uint64_t at = base + k * CHUNK;
        for (uint32_t i = 0; i < CHUNK / 8; i++) {
            ((volatile uint64_t *)(uintptr_t)at)[i] = word(seed, k, i);
        }
        uint64_t hash = 0;
        (void)o2n_pack_prepare(at, &hash); /* noted */
        if (o2n_pack_prepare(at, &hash) != 1 || !o2n_pack_commit(at, hash)) {
            return "a chunk could not be packed";
        }
        if (o2n_pack_is_raw(at) != (k == WHOLE)) {
            return "a chunk was not packed as it should be";
        }
    }
    *step = "writing to the card";
    while (o2n_pack_card_write(true)) {
    }
    (void)o2n_pack_card_drop(CHUNKS * CHUNK);
    for (uint32_t k = 0; k < CHUNKS; k++) {
        if (!o2n_pack_test_on_card(base + k * CHUNK)) {
            return "packed bytes are still in memory";
        }
    }
    static const uint8_t k_order[CHUNKS] = {PLAIN, SECTION, 0, WHOLE, 1, 3};
    const uint64_t aside0 = g_o2n_aside_count, unpin0 = g_o2n_unpin_count;
    for (uint32_t j = 0; j < CHUNKS; j++) {
        const uint32_t k = k_order[j];
        const uint64_t at = base + k * CHUNK;
        *step = k == PLAIN     ? "a chunk back from the card"
                : k == SECTION ? "the same with the preemption count set"
                               : "more chunks back from the card";
        const char *bad = k == PLAIN || k == SECTION
                              ? read_word(at, word(seed, k, 0), k == SECTION, why, n)
                              : NULL;
        if (bad) {
            return bad;
        }
        for (uint32_t i = 0; i < CHUNK / 8; i++) {
            const uint64_t v = ((volatile uint64_t *)(uintptr_t)at)[i];
            if (v != word(seed, k, i)) {
                snprintf(why, n, "chunk %u reads 0x%lx at +0x%x, not 0x%lx", k, (unsigned long)v,
                         i * 8, (unsigned long)word(seed, k, i));
                return why;
            }
        }
    }
    return g_o2n_aside_count - aside0 < CHUNKS - 1 || g_o2n_unpin_count == unpin0
               ? "a read did not wait outside the exception"
               : NULL;
}

static uint32_t g_shorts;

static uint32_t short_map(uint64_t addr, uint64_t size)
{
    if (g_shorts) {
        g_shorts--;
        return O2N_COMMIT_RC_LIMIT;
    }
    return o2n_commit_svc_map(addr, size);
}

static const char *wait_aside(const char **step, char *why, size_t n)
{
    O2nCommit *c = &g_o2n_commit;
    const uint64_t at = c->base + CHUNKS * CHUNK, aside0 = g_o2n_aside_count;
    *step = "a wait for memory";
    c->map = short_map;
    g_shorts = SHORT;
    g_o2n_test_short = at;
    const char *bad = read_word(at, 0, false, why, n);
    const bool waited = !g_o2n_test_short && !g_shorts && g_o2n_aside_count != aside0;
    g_o2n_test_short = 0;
    g_shorts = 0;
    c->map = o2n_commit_svc_map;
    return bad ? bad : waited ? NULL : "it did not wait outside the exception";
}

static uint64_t used_bytes(void)
{
    u64 v = 0;
    svcGetInfo(&v, InfoType_UsedMemorySize, CUR_PROCESS_HANDLE, 0);
    return v;
}

void o2n_pack_selftest(const char *build)
{
    O2nCommit *c = &g_o2n_commit;
    if (!c->oom_aside) {
        return;
    }
    if (c->limit || !c->enabled || c->shift != 16) {
        O2N_INFO("memory: packed memory self-test: skipped (lazy chunks of %u KiB, limit 0x%lx)",
                 1u << (c->shift - 10), (unsigned long)c->limit);
        return;
    }
    const u64 t0 = armGetSystemTick();
    const uint64_t used = used_bytes();
    const bool card = o2n_pack_card_on();
    char why[160];
    const char *step = "its mark " MARK, *bad = "could not be written";
    O2nPackTest t = {0};
    uint32_t rc = 0;
    bool empty = true;
    if (mark(build)) {
        o2n_summary_write("Stopped in the packed memory self-test at boot (a chunk from the SD "
                          "card, or a wait for memory, did not resume). The next start leaves both "
                          "out. See last.log.");
        O2N_INFO("memory: packed memory self-test on 0x%lx (if the log ends here, a fault that "
                 "waits outside the exception does not resume; the next start leaves "
                 "memory_pack_card and memory_oom_wait off)",
                 (unsigned long)c->base);
        o2n_logfile_pump();
        __atomic_store_n(&c->limit, (CHUNKS + 1) * CHUNK, __ATOMIC_RELEASE);
        bad = card ? card_and_back(&step, why, sizeof(why)) : NULL;
        bad = bad ? bad : wait_aside(&step, why, sizeof(why));
        for (uint32_t k = 0; k < CHUNKS; k++) { /* what did not come back */
            o2n_pack_cancel(c->base + k * CHUNK);
            o2n_pack_discard(c->base + k * CHUNK);
        }
        __atomic_store_n(&c->limit, 0, __ATOMIC_RELEASE);
        rc = o2n_commit_release(c, o2n_commit_svc_unmap);
        c->oom_want = 0;
        c->oom_waits = 0;
        empty = o2n_pack_test_end(c->base, CHUNKS, &t);
    }
    if (bad) {
        o2n_pack_aside_off();
    }
    const uint64_t now = used_bytes();
    O2N_INFO_LONG("memory: packed memory self-test: %s%s%s%s; card: %lu KiB written (0x%x), "
                  "%lu reads, the longest %lu us (%u bad, 0x%x), %u without the alias; %lu faults "
                  "waited outside the exception, %lu in a section; given back: 0x%x, store %s, "
                  "%ld KiB more in use than before; %lu ms -> %s",
                  bad ? step : card ? "chunks to the card and back" : "no card",
                  bad ? ": " : ", a wait for memory", bad ? bad : "",
                  bad ? "" : ", every register and byte right", (unsigned long)(t.wrote >> 10),
                  t.write_rc, (unsigned long)t.reads, (unsigned long)t.read_max_us, t.bad_reads,
                  t.read_rc, t.no_alias, (unsigned long)t.aside, (unsigned long)t.unpinned, rc,
                  empty ? "empty" : "NOT empty", (long)(now - used) / 1024,
                  (unsigned long)(armTicksToNs(armGetSystemTick() - t0) / 1000000ull),
                  bad ? "FAILED" : "ok");
    if (bad) {
        O2N_ERR("memory: the packed memory self-test failed: memory_pack_card and memory_oom_wait "
                "are off for this run");
    }
    o2n_logfile_pump();
    remove(MARK); /* the process came through it */
}
