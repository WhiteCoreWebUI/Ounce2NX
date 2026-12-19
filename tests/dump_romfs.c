/* Which RomFS o2n_dump_discover picks: a romfs folder, or the packed RomFS
 * (romfs.o2n-pack) or RomFS image (romfs.o2n-image) beside a romfs folder
 * that is missing. Built on the host with src/common/dump.c (tests/test_dump_romfs.py). */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

#include "o2n/dump.h"

static int g_fail;

#define CHECK(c)                                                                                   \
    do {                                                                                           \
        if (!(c)) {                                                                                \
            printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #c);                                    \
            g_fail++;                                                                              \
        }                                                                                          \
    } while (0)

static void mk(const char *root, const char *rel)
{
    char p[1024];
    snprintf(p, sizeof(p), "%s/%s", root, rel);
    if (mkdir(p, 0755) != 0) {
        printf("cannot make %s\n", p);
        exit(2);
    }
}

static void touch(const char *root, const char *rel)
{
    char p[1024];
    snprintf(p, sizeof(p), "%s/%s", root, rel);
    FILE *f = fopen(p, "w");
    if (!f) {
        printf("cannot write %s\n", p);
        exit(2);
    }
    fclose(f);
}

/* games/<name>/updates/131072/exefs (rtld, main, main.npdm) plus the given RomFS folder. */
static void game(const char *root, const char *name, const char *romfs)
{
    char g[256];
    snprintf(g, sizeof(g), "%s", name);
    mk(root, g);
    const char *subs[] = {"updates", "updates/131072", "updates/131072/exefs"};
    for (unsigned i = 0; i < 3; i++) {
        char p[512];
        snprintf(p, sizeof(p), "%s/%s", g, subs[i]);
        mk(root, p);
    }
    char p[512];
    const char *files[] = {"rtld", "main", "main.npdm"};
    for (unsigned i = 0; i < 3; i++) {
        snprintf(p, sizeof(p), "%s/updates/131072/exefs/%s", g, files[i]);
        touch(root, p);
    }
    if (romfs) {
        snprintf(p, sizeof(p), "%s/updates/131072/%s", g, romfs);
        mk(root, p);
    }
}

static void expect(const char *root, const char *name, int has_romfs)
{
    char dir[512], want[600], err[256];
    O2nDump d;
    snprintf(dir, sizeof(dir), "%s/%s", root, name);
    CHECK(o2n_dump_discover(dir, &d, err, sizeof(err)) == 0);
    snprintf(want, sizeof(want), "%s/updates/131072/romfs", dir);
    if (has_romfs) {
        CHECK(strcmp(d.romfs, want) == 0);
        CHECK(d.romfs_version == 131072);
    } else {
        CHECK(d.romfs[0] == 0);
    }
}

int main(int argc, char **argv)
{
    if (argc != 2) {
        return 2;
    }
    const char *root = argv[1];
    game(root, "folder", "romfs");
    game(root, "pack", "romfs.o2n-pack");
    game(root, "image", "romfs.o2n-image");
    game(root, "none", NULL);
    game(root, "other", "romfs.o2n-other");
    expect(root, "folder", 1);
    expect(root, "pack", 1);
    expect(root, "image", 1);
    expect(root, "none", 0);
    expect(root, "other", 0);
    if (g_fail) {
        printf("%d check(s) failed\n", g_fail);
        return 1;
    }
    printf("dump romfs passed\n");
    return 0;
}
