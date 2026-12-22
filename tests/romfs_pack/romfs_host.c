/* Host checks of src/common/romfs.c against a packed RomFS index (built
   with tests/romfs_pack/test_romfs_pack.py; link with -Wl,--wrap=malloc,--wrap=calloc,
   --wrap=free so the allocations are counted):

     romfs_host check <index>    a format 2 index's metadata and header are
                                 the ones o2n_romfs_build makes from its
                                 entries, its data offsets the pack's
     romfs_host measure <index>  the runtime heap the console needs for it:
                                 the entries' reader and build of
                                 src/runtime/romfs_boot.c (pack_read,
                                 o2n_romfs_build, the per-file tables after),
                                 and the header-only path of a format 2 pack

   The heap counts are the bytes asked for and newlib's chunks for them on
   AArch64 (8 bytes of header, 16-byte aligned, 32 at least). */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "o2n/romfs.h"
#include "o2n/romfs_io.h"
#include "o2n/util.h"

/* --- counting allocator --- */
void *__real_malloc(size_t n);
void *__real_calloc(size_t n, size_t m);
void __real_free(void *p);

static size_t g_now, g_peak, g_chunk_now, g_chunk_peak;
static void *volatile g_keep[8]; /* allocations the measure keeps (not elided) */
static int g_count = 0;

static size_t chunk_of(size_t n)
{
    size_t c = (n + 8 + 15) & ~(size_t)15;
    return c < 32 ? 32 : c;
}

static void *track(char *p, size_t n)
{
    if (!p) {
        return NULL;
    }
    memcpy(p, &n, sizeof(n));
    if (g_count) {
        g_now += n;
        g_chunk_now += chunk_of(n);
        g_peak = g_now > g_peak ? g_now : g_peak;
        g_chunk_peak = g_chunk_now > g_chunk_peak ? g_chunk_now : g_chunk_peak;
    }
    return p + 16;
}

void *__wrap_malloc(size_t n)
{
    return track((char *)__real_malloc(n + 16), n);
}

void *__wrap_calloc(size_t n, size_t m)
{
    return track((char *)__real_calloc(n * m + 16, 1), n * m);
}

void __wrap_free(void *q)
{
    if (!q) {
        return;
    }
    char *p = (char *)q - 16;
    size_t n;
    memcpy(&n, p, sizeof(n));
    if (g_count) {
        g_now -= n;
        g_chunk_now -= chunk_of(n);
    }
    __real_free(p);
}

static void mark(const char *what)
{
    printf("  %-58s now %9zu B (%6.2f MiB in chunks), peak %6.2f MiB in chunks\n", what, g_now,
           g_chunk_now / 1048576.0, g_chunk_peak / 1048576.0);
}

/* The first *len bytes of path (all of it if *len is 0); *len its size. */
static uint8_t *slurp_n(const char *path, size_t *len, size_t *file_size)
{
    FILE *f = fopen(path, "rb");
    if (!f) {
        return NULL;
    }
    fseek(f, 0, SEEK_END);
    *file_size = (size_t)ftell(f);
    if (!*len || *len > *file_size) {
        *len = *file_size;
    }
    fseek(f, 0, SEEK_SET);
    uint8_t *d = (uint8_t *)malloc(*len ? *len : 1);
    if (d && fread(d, 1, *len, f) != *len) {
        free(d);
        d = NULL;
    }
    fclose(f);
    return d;
}

static uint8_t *slurp(const char *path, size_t *len)
{
    size_t size;
    *len = 0;
    return slurp_n(path, len, &size);
}

/* As pack_read in src/runtime/romfs_boot.c (no romfs_hide): d holds the
   index of file_size bytes up to its entries' end at least. */
static int read_entries(const uint8_t *d, size_t len, size_t file_size, O2nRomfsPackIndex *ix,
                        O2nRomfsEntry **e, uint8_t **nparts, uint64_t **bases, uint32_t *n)
{
    char err[160] = "";
    if (o2n_romfs_pack_open(d, len, file_size, ix, err, sizeof(err)) != 0) {
        fprintf(stderr, "pack_open: %s\n", err);
        return -1;
    }
    uint32_t cap = ix->count ? ix->count : 1;
    *e = (O2nRomfsEntry *)calloc(cap, sizeof(O2nRomfsEntry));
    *nparts = (uint8_t *)calloc(cap, 1);
    *bases = (uint64_t *)calloc(cap, sizeof(uint64_t));
    *n = 0;
    O2nRomfsPackItem it;
    int r;
    while ((r = o2n_romfs_pack_next(d, len, ix, &it, err, sizeof(err))) == 1) {
        char *path = (char *)malloc(it.path_len + 1);
        memcpy(path, it.path, it.path_len);
        path[it.path_len] = 0;
        (*e)[*n].path = path;
        (*e)[*n].size = it.size;
        (*e)[*n].dir = it.dir;
        (*bases)[(*n)++] = it.offset;
    }
    if (r != 0) {
        fprintf(stderr, "pack_next: %s\n", err);
        return -1;
    }
    return 0;
}

static int check(const char *path)
{
    size_t len;
    uint8_t *d = slurp(path, &len);
    if (!d) {
        fprintf(stderr, "cannot read %s\n", path);
        return 1;
    }
    O2nRomfsPackIndex ix;
    O2nRomfsEntry *e;
    uint8_t *np;
    uint64_t *bases;
    uint32_t n;
    if (read_entries(d, len, len, &ix, &e, &np, &bases, &n) != 0) {
        return 1;
    }
    if (ix.version != 2) {
        fprintf(stderr, "format %u, not 2\n", ix.version);
        return 1;
    }
    /* The header alone opens it too, and gives the same index. */
    O2nRomfsPackIndex hx;
    char err[160] = "";
    size_t hl = len < O2N_ROMFS_PACK_HEADER_MAX ? len : O2N_ROMFS_PACK_HEADER_MAX;
    if (o2n_romfs_pack_open(d, hl, len, &hx, err, sizeof(err)) != 0 ||
        hx.meta_offset != ix.meta_offset || hx.dirs != ix.dirs || hx.files != ix.files) {
        fprintf(stderr, "header-only open: %s\n", err);
        return 1;
    }
    O2nRomfsImage built, packed;
    if (o2n_romfs_build(e, n, &built, err, sizeof(err)) != 0) {
        fprintf(stderr, "build: %s\n", err);
        return 1;
    }
    O2nRomfsFile two[2];
    o2n_romfs_pack_image(&hx, two, &packed);
    int bad = 0;
    /* The pack's data is at least 16 bytes long (o2n_romfs_pack.py layout),
       so a smaller tree's tables start later; the table sizes match. */
    bool same_end = built.data_end == packed.data_end;
    bool sizes_same = true;
    for (int k = 0x10; k <= 0x40; k += 0x10) {
        sizes_same &= o2n_rd64(built.header + k) == o2n_rd64(packed.header + k);
    }
    if (!sizes_same || (same_end ? memcmp(built.header, packed.header, O2N_ROMFS_HEADER_SIZE) != 0 ||
                                       built.meta_offset != packed.meta_offset ||
                                       built.size != packed.size
                                 : built.data_end > packed.data_end ||
                                       packed.data_end != O2N_ROMFS_PARTITION + 16)) {
        fprintf(stderr, "header differs (meta at 0x%lx / 0x%lx, size 0x%lx / 0x%lx)\n",
                (unsigned long)built.meta_offset, (unsigned long)packed.meta_offset,
                (unsigned long)built.size, (unsigned long)packed.size);
        bad = 1;
    }
    if (built.meta_size != packed.meta_size || built.meta_size != len - ix.meta_offset ||
        memcmp(built.meta, d + ix.meta_offset, built.meta_size) != 0) {
        fprintf(stderr, "metadata differs\n");
        bad = 1;
    }
    if (built.dir_count != ix.dirs || built.file_count != ix.files) {
        fprintf(stderr, "counts differ\n");
        bad = 1;
    }
    for (uint32_t i = 0; i < built.file_count; i++) {
        const O2nRomfsFile *f = &built.files[i];
        if (f->offset - O2N_ROMFS_PARTITION != bases[f->entry]) {
            fprintf(stderr, "%s: data at 0x%lx built, 0x%lx in the pack\n", e[f->entry].path,
                    (unsigned long)(f->offset - O2N_ROMFS_PARTITION),
                    (unsigned long)bases[f->entry]);
            bad = 1;
            break;
        }
    }
    /* Spans of the served image: header, padding, data (entry 0),
       padding, metadata (entry 1), the end. */
    O2nRomfsSpan s;
    if (!o2n_romfs_span(&packed, 0, 0x1000, &s) || s.kind != O2N_ROMFS_SPAN_MEM ||
        s.len != O2N_ROMFS_HEADER_SIZE ||
        !o2n_romfs_span(&packed, 0x50, 0x1000, &s) || s.kind != O2N_ROMFS_SPAN_ZERO ||
        s.len != 0x200 - 0x50 ||
        !o2n_romfs_span(&packed, 0x20f, 1ull << 40, &s) || s.kind != O2N_ROMFS_SPAN_FILE ||
        s.file != 0 || s.file_off != 0xf || s.len != ix.data_size - 0xf ||
        !o2n_romfs_span(&packed, packed.meta_offset + 4, 1ull << 40, &s) ||
        s.kind != O2N_ROMFS_SPAN_FILE || s.file != 1 || s.file_off != 4 ||
        s.len != packed.meta_size - 4 || o2n_romfs_span(&packed, packed.size, 1, &s)) {
        fprintf(stderr, "spans of the served image are wrong\n");
        bad = 1;
    }
    if (packed.data_end < packed.meta_offset &&
        (!o2n_romfs_span(&packed, packed.data_end, 0x1000, &s) ||
         s.kind != O2N_ROMFS_SPAN_ZERO || s.len != packed.meta_offset - packed.data_end)) {
        fprintf(stderr, "the padding before the metadata is wrong\n");
        bad = 1;
    }
    if (!bad) {
        printf("ok: %u entries, %u files, %u directories, metadata 0x%x bytes\n", n,
               built.file_count, built.dir_count, built.meta_size);
    }
    return bad;
}

static int measure(const char *path)
{
    size_t len, size;
    printf("format 1 or 2 index read and built on the console (src/runtime/romfs_boot.c):\n");
    /* pack_read reads the header, then the index up to its entries' end. */
    char err[160] = "";
    O2nRomfsPackIndex ix;
    len = O2N_ROMFS_PACK_HEADER_MAX;
    uint8_t *head = slurp_n(path, &len, &size);
    if (!head || o2n_romfs_pack_open(head, len, size, &ix, err, sizeof(err)) != 0) {
        fprintf(stderr, "pack_open: %s\n", err);
        return 1;
    }
    free(head);
    g_count = 1;
    len = (size_t)ix.end;
    uint8_t *d = slurp_n(path, &len, &size);
    mark("index read up to the entries' end (pack_read)");
    O2nRomfsEntry *e;
    uint8_t *np;
    uint64_t *bases;
    uint32_t n;
    if (!d || read_entries(d, len, size, &ix, &e, &np, &bases, &n) != 0) {
        return 1;
    }
    mark("entries, paths, bases (pack_read)");
    free(d);
    mark("index freed (pack_read returns)");
    O2nRomfsImage img;
    if (o2n_romfs_build(e, n, &img, err, sizeof(err)) != 0) {
        fprintf(stderr, "build: %s\n", err);
        return 1;
    }
    mark("o2n_romfs_build done (its peak is the peak column)");
    g_keep[0] = calloc(n, sizeof(O2nRomfsHandle));
    g_keep[1] = calloc(n, sizeof(char *));
    g_keep[2] = calloc(n, sizeof(O2nRomfsFileStat));
    mark("g_handles, g_names, g_fstat");
    free(bases);
    free(e);
    free(np);
    mark("kept while the game runs (image, paths as names, tables)");
    printf("  sizes: O2nRomfsEntry %zu, O2nRomfsHandle %zu, O2nRomfsFile %zu, "
           "O2nRomfsFileStat %zu B; %u entries, %u files, %u directories, metadata %u B\n",
           sizeof(O2nRomfsEntry), sizeof(O2nRomfsHandle), sizeof(O2nRomfsFile),
           sizeof(O2nRomfsFileStat), n, img.file_count, img.dir_count, img.meta_size);
    g_now = g_peak = g_chunk_now = g_chunk_peak = 0;
    printf("format 2 index served as it is (pack_direct):\n");
    FILE *f = fopen(path, "rb");
    uint8_t hb[O2N_ROMFS_PACK_HEADER_MAX];
    size_t got = fread(hb, 1, sizeof(hb), f);
    fclose(f);
    O2nRomfsPackIndex hx;
    if (o2n_romfs_pack_open(hb, got, size, &hx, err, sizeof(err)) != 0 || hx.version != 2) {
        printf("  not a format 2 index (%s)\n", err);
        return 0;
    }
    g_keep[3] = calloc(hx.parts, 0x20 /* FsFile, at most */);
    g_keep[4] = calloc(hx.parts, sizeof(O2nRomfsHandle));
    g_keep[5] = calloc(hx.parts, sizeof(uint64_t));
    mark("parts' files, handles, sizes (the rest is static)");
    return 0;
}

int main(int argc, char **argv)
{
    if (argc == 3 && strcmp(argv[1], "check") == 0) {
        return check(argv[2]);
    }
    if (argc == 3 && strcmp(argv[1], "measure") == 0) {
        return measure(argv[2]);
    }
    fprintf(stderr, "usage: romfs_host check|measure <index>\n");
    return 2;
}
