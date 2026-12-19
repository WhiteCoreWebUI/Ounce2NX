/* The uncompressed alias of a block-compressed level (o2n/bcalias.h) against
 * deko3d 0.5.0's own layout code, transcribed below from source/dk_image.cpp
 * (adjustTileSize, calcLevelOffset, alignLayerSize, the block-linear part of
 * ImageInfo::fromImageView, pickTileSize), for 2D images of one sample:
 *  - the header's level offsets, sizes and layer sizes are deko3d's;
 *  - the alias (a one-level image of 1x1 texels of the block's bytes, the
 *    level's size in blocks, its block height as a custom tile size) is
 *    addressed by deko3d exactly as the compressed level: start, width in
 *    bytes, rows, tile mode, and every block's byte address;
 *  - what deko3d does without it (the compressed image with the view's
 *    format) is wider than the level, and a mipmapped alias or deko3d's own
 *    tile size pick for the alias's size can miss the level, which is why
 *    the alias is one level with its tile size set;
 *  - the BC4 and BC1 host decoders give the reference palettes.
 * Run by tests/test_bc_alias.py. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "o2n/bcalias.h"

static int g_fail;
static unsigned long g_checks, g_tall0;

#define CHECK(c)                                                                                   \
    do {                                                                                           \
        g_checks++;                                                                                \
        if (!(c)) {                                                                                \
            if (g_fail++ < 20) {                                                                   \
                printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #c);                                \
            }                                                                                      \
        }                                                                                          \
    } while (0)

/* --- deko3d 0.5.0, dk_image.cpp (2D, one sample, not sparse) --------------- */

static uint32_t dk_adjust_tile(uint32_t shift, uint32_t unit, uint32_t dimension)
{
    if (!shift) {
        return 0;
    }
    uint32_t x = unit << (shift - 1);
    if (x >= dimension) {
        while (--shift) {
            x >>= 1;
            if (x < dimension) {
                break;
            }
        }
    }
    return shift;
}

static uint32_t dk_mip(uint32_t size, uint32_t level)
{
    size >>= level;
    return size ? size : 1;
}

static uint32_t dk_blocks(uint32_t size, uint32_t block)
{
    return (size + block - 1) / block;
}

typedef struct {
    uint32_t dim[2], levels, layers, bw, bh, bpb, bpb_log2, tile_h;
    bool layered;
} DkImg;

static uint64_t dk_level_offset(const DkImg *im, uint32_t level)
{
    uint64_t offset = 0;
    for (uint32_t i = 0; i < level; i++) {
        uint32_t lw = dk_blocks(dk_mip(im->dim[0], i), im->bw);
        uint32_t lh = dk_blocks(dk_mip(im->dim[1], i), im->bh);
        uint32_t lwb = lw << im->bpb_log2;
        uint32_t th = dk_adjust_tile(im->tile_h, 8, lh);
        uint32_t wgobs = (lwb + 63) / 64, hgobs = (lh + 7) / 8;
        uint32_t wt = wgobs, ht = (hgobs + (1u << th) - 1) >> th;
        offset += (uint64_t)(wt * ht) << (9 + th);
    }
    return offset;
}

static uint64_t dk_layer_size(const DkImg *im)
{
    uint64_t n = dk_level_offset(im, im->levels);
    if (!im->layered) {
        return n;
    }
    uint32_t height = dk_blocks(im->dim[1], im->bh), th = im->tile_h;
    while (th != 0 && height <= 8u << (th - 1)) {
        --th;
    }
    uint32_t shift = th + 9;
    uint64_t gobs = n >> shift;
    return n != gobs << shift ? (gobs + 1) << shift : n;
}

/* ImageInfo::fromImageView, block-linear: what a copy or target gets. view_*:
   the view's format traits (bytes a block, block size). */
typedef struct {
    uint64_t iova;
    uint32_t horizontal, vertical, width, height, tile_h, bpb;
} DkInfo;

static DkInfo dk_info(const DkImg *im, uint32_t level, uint32_t layer, uint32_t vbpb,
                      uint32_t vbw, uint32_t vbh)
{
    DkInfo o;
    o.iova = 0;
    o.width = dk_blocks(dk_mip(im->dim[0], level), vbw);
    o.height = dk_blocks(dk_mip(im->dim[1], level), vbh);
    o.bpb = vbpb;
    o.tile_h = im->tile_h;
    if (level) {
        o.iova += dk_level_offset(im, level);
        o.tile_h = dk_adjust_tile(o.tile_h, 8, o.height);
    }
    if (layer) {
        o.iova += (uint64_t)layer * dk_layer_size(im);
    }
    uint32_t tile_w = 64 / vbpb;
    o.horizontal = (o.width + tile_w - 1) & ~(tile_w - 1);
    o.vertical = o.height;
    return o;
}

/* deko3d's tile height for a 2D image without DkImageFlags_CustomTileSize. */
static uint32_t dk_pick_tile(uint32_t rows)
{
    uint32_t gobs = (rows + rows / 2 + 7) / 8;
    return gobs >= 16 ? 4 : gobs >= 8 ? 3 : gobs >= 4 ? 2 : gobs >= 2 ? 1 : 0;
}

/* NVN's tile height for a texture without a packaged layout (src/runtime/nvn.c
   nvn_tile_h). */
static uint32_t nvn_tile(uint32_t rows)
{
    uint32_t gobs = rows * 3 / 16;
    return gobs >= 16 ? 4 : gobs >= 8 ? 3 : gobs >= 4 ? 2 : gobs >= 2 ? 1 : 0;
}

static uint32_t log2u(uint32_t v)
{
    uint32_t n = 0;
    while (v > 1) {
        v >>= 1;
        n++;
    }
    return n;
}

static uint32_t chain_levels(uint32_t w, uint32_t h)
{
    uint32_t m = w > h ? w : h, n = 1;
    while (m > 1) {
        m >>= 1;
        n++;
    }
    return n;
}

/* One image: every level against deko3d and the alias against the level. */
static void check_image(uint32_t w, uint32_t h, uint32_t levels, uint32_t layers, uint32_t bw,
                        uint32_t bh, uint32_t bpb, uint32_t tile_h, bool layered)
{
    O2nBcaChain c = {w, h, levels, layers, bw, bh, bpb, tile_h};
    DkImg im = {{w, h}, levels, layers, bw, bh, bpb, log2u(bpb), tile_h, layered};
    CHECK(o2n_bca_layer_size(&c, layered) == dk_layer_size(&im));
    for (uint32_t l = 0; l < levels; l++) {
        O2nBcaLevel lv = o2n_bca_level(&c, l);
        CHECK(lv.offset == dk_level_offset(&im, l));
        CHECK(lv.offset + lv.bytes == dk_level_offset(&im, l + 1));
        /* Level 0 of a block height taller than twice the level: deko3d
           targets it with the height as set and sizes it with the halved
           one, so no alias is made. */
        if (l == 0 && dk_adjust_tile(tile_h, 8, dk_blocks(h, bh)) != tile_h) {
            CHECK(!o2n_bca_alias_matches(&c, l));
            CHECK(dk_info(&im, 0, 0, bpb, bw, bh).tile_h == tile_h);
            g_tall0++;
            continue;
        }
        CHECK(o2n_bca_alias_matches(&c, l));
        O2nBcaChain ac = o2n_bca_alias_chain(&c, l);
        CHECK(ac.levels == 1 && ac.bw == 1 && ac.bh == 1 && ac.bpb == bpb);
        /* deko3d's view of the alias: a one-level image with the custom
           tile size, at the level's (and layer's) start. */
        DkImg ai = {{ac.width, ac.height}, 1, 1, 1, 1, bpb, log2u(bpb), ac.tile_h, false};
        CHECK(dk_level_offset(&ai, 1) <= lv.bytes); /* its storage fits the level */
        for (uint32_t layer = 0; layer < (layers < 3 ? layers : 3); layer++) {
            DkInfo want = dk_info(&im, l, layer, bpb, bw, bh);
            DkInfo got = dk_info(&ai, 0, 0, bpb, 1, 1);
            got.iova += lv.offset + (uint64_t)layer * o2n_bca_layer_size(&c, layered);
            CHECK(got.iova == want.iova);
            CHECK(got.horizontal * got.bpb == want.horizontal * want.bpb);
            CHECK(got.vertical == want.vertical);
            CHECK(got.width == want.width && got.height == want.height);
            CHECK(got.tile_h == want.tile_h);
        }
        /* Every block's bytes. */
        for (uint32_t y = 0; y < lv.h; y += (lv.h > 64 ? 7 : 1)) {
            for (uint32_t x = 0; x < lv.w; x += (lv.w > 64 ? 5 : 1)) {
                uint64_t a = lv.offset + o2n_bl_offset(x * bpb, y, lv.w * bpb, lv.tile_h);
                uint64_t b = lv.offset + o2n_bl_offset(x * bpb, y, ac.width * bpb, ac.tile_h);
                CHECK(a == b);
                CHECK(a >= lv.offset && a + bpb <= lv.offset + lv.bytes);
            }
        }
    }
}

static void check_layouts(void)
{
    static const uint32_t blocks[][3] = {
        {4, 4, 8}, {4, 4, 16}, {5, 4, 16}, {6, 6, 16}, {8, 8, 16}, {12, 12, 16}, {10, 5, 16},
    };
    for (uint32_t b = 0; b < sizeof(blocks) / sizeof(blocks[0]); b++) {
        for (uint32_t w = 1; w <= 300; w += (w < 40 ? 1 : 13)) {
            for (uint32_t h = 1; h <= 300; h += (h < 40 ? 3 : 17)) {
                uint32_t full = chain_levels(w, h);
                for (uint32_t t = 0; t <= 5; t++) {
                    check_image(w, h, full, 1, blocks[b][0], blocks[b][1], blocks[b][2], t,
                                false);
                    check_image(w, h, full > 2 ? 2 : full, 1, blocks[b][0], blocks[b][1],
                                blocks[b][2], t, false);
                }
                if (w % 3 == 0) {
                    check_image(w, h, full, 6, blocks[b][0], blocks[b][1], blocks[b][2],
                                nvn_tile(dk_blocks(h, blocks[b][1])), true);
                }
            }
        }
    }
    /* Larger ones, by NVN's tile rule. */
    static const uint32_t big[][2] = {{4096, 4096}, {2048, 1024}, {1000, 1000}, {1920, 1080}};
    for (uint32_t i = 0; i < 4; i++) {
        uint32_t w = big[i][0], h = big[i][1];
        check_image(w, h, chain_levels(w, h), 1, 4, 4, 8, nvn_tile(h / 4), false);
        check_image(w, h, chain_levels(w, h), 1, 4, 4, 16, nvn_tile(h / 4), false);
    }
}

/* The case from the log: a 64x64 BC4 texture targeted as RGBA16_Uint. */
static void check_bc4_64(void)
{
    uint32_t t = nvn_tile(16); /* 16 rows of blocks: 2 GOBs */
    DkImg im = {{64, 64}, 7, 1, 4, 4, 8, 3, t, false};
    O2nBcaChain c = {64, 64, 7, 1, 4, 4, 8, t};
    /* What deko3d targets without the alias: 64x64 texels of 8 bytes. */
    DkInfo naive = dk_info(&im, 0, 0, 8, 1, 1);
    DkInfo level = dk_info(&im, 0, 0, 8, 4, 4);
    CHECK(naive.width == 64 && naive.height == 64);
    CHECK(level.width == 16 && level.height == 16);
    CHECK(naive.horizontal * 8 == 4 * level.horizontal * 8); /* four times as wide */
    O2nBcaChain ac = o2n_bca_alias_chain(&c, 0);
    CHECK(ac.width == 16 && ac.height == 16 && ac.tile_h == 1);
    CHECK(o2n_bca_level(&c, 0).bytes == 2048);
    printf("64x64 BC4 level 0: deko3d's own target %ux%u texels (%u bytes a row), the level "
           "%ux%u blocks (%u bytes a row), alias %ux%u, block height %u GOBs\n",
           naive.width, naive.height, naive.horizontal * 8, level.width, level.height,
           level.horizontal * 8, ac.width, ac.height, 1u << ac.tile_h);
}

/* Why the alias is one level with its tile size set. */
static void check_alternatives(void)
{
    /* A mipmapped alias: a 20-texel BC level 1 is 3 blocks wide, an alias
       chain from 5 blocks has 2 at level 1. */
    O2nBcaChain c = {20, 20, 2, 1, 4, 4, 8, 0};
    O2nBcaLevel l1 = o2n_bca_level(&c, 1);
    CHECK(l1.w == 3);
    CHECK(dk_mip(dk_blocks(20, 4), 1) == 2);
    /* deko3d's own pick for the alias's rows against the level's block
       height: a 40-texel-tall BC texture has 10 rows of blocks, NVN gives
       it 1 GOB, deko3d would give an alias of 10 rows 2 GOBs. */
    uint32_t rows = 10, nvn = nvn_tile(rows);
    O2nBcaChain d = {64, 40, 1, 1, 4, 4, 8, nvn};
    CHECK(o2n_bca_level(&d, 0).tile_h == 0);
    CHECK(dk_pick_tile(rows) == 1);
    /* Over a sweep, how often each would miss. */
    uint32_t pick_miss = 0, chain_miss = 0, n = 0;
    for (uint32_t w = 4; w <= 512; w += 4) {
        for (uint32_t h = 4; h <= 512; h += 4) {
            O2nBcaChain e = {w, h, chain_levels(w, h), 1, 4, 4, 8, nvn_tile(dk_blocks(h, 4))};
            for (uint32_t l = 0; l < e.levels; l++) {
                O2nBcaLevel lv = o2n_bca_level(&e, l);
                n++;
                pick_miss += dk_pick_tile(lv.h) != lv.tile_h;
                chain_miss += dk_mip(dk_blocks(w, 4), l) != lv.w ||
                              dk_mip(dk_blocks(h, 4), l) != lv.h;
            }
        }
    }
    CHECK(pick_miss > 0 && chain_miss > 0);
    printf("of %u BC levels (4..512 texels a side, NVN's tile rule): deko3d's own tile pick "
           "for an alias of the level's size misses %u, a mipmapped alias's level size %u\n",
           n, pick_miss, chain_miss);
}

static void check_decoders(void)
{
    uint8_t pal[8];
    static const uint8_t p7[8] = {255, 0, 219, 182, 146, 109, 73, 36};
    o2n_bc4_palette(255, 0, pal);
    CHECK(!memcmp(pal, p7, 8));
    static const uint8_t p5[8] = {0, 255, 51, 102, 153, 204, 0, 255};
    o2n_bc4_palette(0, 255, pal);
    CHECK(!memcmp(pal, p5, 8));
    /* Indices: texel i gets index i % 8. */
    uint8_t b[8] = {255, 0};
    uint64_t bits = 0;
    for (uint32_t i = 0; i < 16; i++) {
        bits |= (uint64_t)(i & 7) << (3 * i);
    }
    for (uint32_t i = 0; i < 6; i++) {
        b[2 + i] = (uint8_t)(bits >> (8 * i));
    }
    uint8_t t[16];
    o2n_bc4_decode(b, t);
    for (uint32_t i = 0; i < 16; i++) {
        CHECK(t[i] == p7[i & 7]);
    }
    /* BC1: red and blue, four colours; texel i gets index i % 4. */
    uint8_t c[8] = {0x00, 0xF8, 0x1F, 0x00, 0xE4, 0xE4, 0xE4, 0xE4};
    uint32_t px[16];
    o2n_bc1_decode(c, px);
    static const uint32_t q[4] = {0xFF0000FFu, 0xFFFF0000u, 0xFF5500AAu, 0xFFAA0055u};
    for (uint32_t i = 0; i < 16; i++) {
        CHECK(px[i] == q[i & 3]);
    }
    /* c0 <= c1: the middle colour and transparent black. */
    uint8_t d[8] = {0x1F, 0x00, 0x00, 0xF8, 0xE4, 0xE4, 0xE4, 0xE4};
    o2n_bc1_decode(d, px);
    CHECK(px[0] == 0xFFFF0000u && px[1] == 0xFF0000FFu && px[2] == 0xFF800080u && px[3] == 0);
}

int main(void)
{
    check_decoders();
    check_bc4_64();
    check_alternatives();
    check_layouts();
    if (g_fail) {
        printf("%d of %lu checks failed\n", g_fail, g_checks);
        return 1;
    }
    printf("bc alias passed (%lu checks; %lu level-0 cases of a block height taller than "
           "twice the level left without an alias)\n",
           g_checks, g_tall0);
    return 0;
}
