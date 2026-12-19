/* Rendering into a block-compressed texture through an uncompressed view.
 *
 * A game can encode BC textures on the GPU: it binds a BC4 texture as a
 * render target through a view of an uncompressed format whose texel is as
 * large as a block (RGBA16_Uint for BC1/BC4's 8 bytes, RGBA32_Uint for the
 * 16 of BC2/3/5/6H/7), draws one texel per block, and samples the texture
 * as BC afterwards. deko3d cannot take such a view: ImageInfo::fromImageView
 * sizes the target in the view format's blocks from the image's texel size
 * (a 64x64 BC4 image becomes a 64x64 target of 8-byte texels, four times as
 * wide in memory and of the wrong block height), so the runtime makes the
 * target an alias image instead (src/runtime/nvn_dk.c target_view,
 * third_party/deko3d/o2n_dk_alias.cpp):
 *
 *  - a 2D image of the view's format, one level, one layer;
 *  - as large as the targeted level in blocks (texels / block size, rounded
 *    up);
 *  - with the block height deko3d gives that level in the chain
 *    (adjustTileSize of the chain's, by the level's rows of blocks), set
 *    with DkImageFlags_CustomTileSize: deko3d's own pick from the alias's
 *    size can differ from the one the chain's packaged or NVN block height
 *    shrinks to;
 *  - at the level's offset in the chain (plus the layer's).
 *
 * Rows of blocks and texels are then the same bytes: the same width in
 * bytes (a GOB row is 64 bytes either way), the same rows, the same block
 * height, the same start. A mipmapped alias would not do: its levels halve
 * texels, the chain's halve texels before they are cut into blocks (a
 * 20-texel BC level 1 is 3 blocks wide, 20 / 4 = 5 halved is 2). The level
 * math is deko3d 0.5.0's (dk_image.cpp calcLevelOffset, alignLayerSize) for
 * 2D images of one sample; the runtime checks it against deko3d's own
 * functions each time it makes an alias. Host-tested
 * (tests/bc_alias.c).
 *
 * Also host decoders of BC4 (unorm) and BC1 blocks, for the boot self-test
 * (src/runtime/nvn_selftest.c bca_test) and the host test.
 *
 * Portable: it builds on the PC as is, in C and C++.
 */
#pragma once

#include <stdbool.h>
#include <stdint.h>

#include "o2n/blocklinear.h"

/* A block-linear 2D chain (deko3d's image, from the texture_size cut on). */
typedef struct {
    uint32_t width, height; /* level 0, in texels */
    uint32_t levels, layers;
    uint32_t bw, bh, bpb;   /* block size in texels, bytes a block (a power of two) */
    uint32_t tile_h;        /* the chain's block height, log2 GOBs (deko3d m_tileH) */
} O2nBcaChain;

/* One level of a chain, or the alias of it. */
typedef struct {
    uint32_t w, h;       /* blocks across and down */
    uint32_t row_bytes;  /* w * bpb, rounded up to a GOB's 64 */
    uint32_t tile_h;     /* the level's block height (log2 GOBs) */
    uint64_t offset;     /* where it starts in its layer */
    uint64_t bytes;      /* what it takes, whole blocks of GOBs */
} O2nBcaLevel;

/* What o2n_dk_image_alias made (the runtime's log lines). */
typedef struct {
    uint32_t w, h, tile_h;
    uint64_t offset; /* from the image's start: level and layer */
    uint64_t bytes;
} O2nBcaAlias;

/* Blocks along a side of `size` texels at `level`. */
static inline uint32_t o2n_bca_side(uint32_t size, uint32_t level, uint32_t block)
{
    uint32_t s = level < 32 ? size >> level : 0;
    s = s ? s : 1;
    return (s + block - 1) / block;
}

/* Level `level` of chain c (deko3d calcLevelOffset: each level by its own
   blocks, the chain's block height halved while the level is no taller
   than half a block). */
static inline O2nBcaLevel o2n_bca_level(const O2nBcaChain *c, uint32_t level)
{
    O2nBcaLevel l = {0, 0, 0, 0, 0, 0};
    for (uint32_t i = 0; i <= level; i++) {
        uint32_t w = o2n_bca_side(c->width, i, c->bw), h = o2n_bca_side(c->height, i, c->bh);
        uint32_t t = o2n_bl_level_tile_h(c->tile_h, h);
        uint64_t n = o2n_bl_size(w * c->bpb, h, t);
        if (i == level) {
            l.w = w;
            l.h = h;
            l.row_bytes = (w * c->bpb + 63u) & ~63u;
            l.tile_h = t;
            l.bytes = n;
        } else {
            l.offset += n;
        }
    }
    return l;
}

/* A layer's bytes (deko3d: calcLevelOffset of all levels, for an array
   rounded up to a block of the chain's block height as level 0's rows
   shrink it, alignLayerSize). */
static inline uint64_t o2n_bca_layer_size(const O2nBcaChain *c, bool layered)
{
    O2nBcaLevel last = o2n_bca_level(c, c->levels ? c->levels - 1 : 0);
    uint64_t n = last.offset + last.bytes;
    if (!layered) {
        return n;
    }
    uint32_t t = o2n_bl_level_tile_h(c->tile_h, o2n_bca_side(c->height, 0, c->bh));
    uint64_t unit = 1ull << (9 + t);
    return (n + unit - 1) / unit * unit;
}

/* The alias of level `level`: a one-level chain of 1x1 blocks of the same
   bytes, the level's size in blocks and its block height. */
static inline O2nBcaChain o2n_bca_alias_chain(const O2nBcaChain *c, uint32_t level)
{
    O2nBcaLevel l = o2n_bca_level(c, level);
    O2nBcaChain a = {l.w, l.h, 1, 1, 1, 1, c->bpb, l.tile_h};
    return a;
}

/* Whether the alias of `level` lies on exactly the level's bytes: the same
   row bytes, rows, block height and size. deko3d addresses level 0 of an
   image (targets, copies) with the chain's block height as set, but sizes
   it with the halved one (calcLevelOffset); where the two differ (a block
   height taller than twice level 0, which NVN's own rule never picks, only
   a packaged layout can ask for) there is no one alias for both, and none
   is made. An alias's own level 0 keeps its block height as set (it is
   already the level's). */
static inline bool o2n_bca_alias_matches(const O2nBcaChain *c, uint32_t level)
{
    if (level == 0 &&
        o2n_bl_level_tile_h(c->tile_h, o2n_bca_side(c->height, 0, c->bh)) != c->tile_h) {
        return false;
    }
    O2nBcaLevel l = o2n_bca_level(c, level);
    O2nBcaChain ac = o2n_bca_alias_chain(c, level);
    O2nBcaLevel a = o2n_bca_level(&ac, 0);
    return a.w == l.w && a.h == l.h && a.row_bytes == l.row_bytes && a.tile_h == l.tile_h &&
           ac.tile_h == l.tile_h && a.bytes == l.bytes && a.offset == 0;
}

/* --- host decoders --------------------------------------------------------- */

/* BC4 unorm: two endpoints, then 16 3-bit indices (texel 0 in the low bits).
   r0 > r1: six values between them; else four, then 0 and 255. Between
   values are rounded to nearest; a GPU may decode them with more precision
   (the self-test allows one step there). */
static inline void o2n_bc4_palette(uint8_t r0, uint8_t r1, uint8_t pal[8])
{
    pal[0] = r0;
    pal[1] = r1;
    if (r0 > r1) {
        for (uint32_t i = 1; i <= 6; i++) {
            pal[1 + i] = (uint8_t)(((7u - i) * r0 + i * r1 + 3u) / 7u);
        }
    } else {
        for (uint32_t i = 1; i <= 4; i++) {
            pal[1 + i] = (uint8_t)(((5u - i) * r0 + i * r1 + 2u) / 5u);
        }
        pal[6] = 0;
        pal[7] = 255;
    }
}

static inline void o2n_bc4_decode(const uint8_t b[8], uint8_t out[16])
{
    uint8_t pal[8];
    o2n_bc4_palette(b[0], b[1], pal);
    uint64_t bits = 0;
    for (uint32_t i = 0; i < 6; i++) {
        bits |= (uint64_t)b[2 + i] << (8 * i);
    }
    for (uint32_t t = 0; t < 16; t++) {
        out[t] = pal[(bits >> (3 * t)) & 7u];
    }
}

static inline uint32_t o2n_bc1_565(uint32_t c)
{
    uint32_t r = c >> 11 & 31u, g = c >> 5 & 63u, b = c & 31u;
    r = r << 3 | r >> 2;
    g = g << 2 | g >> 4;
    b = b << 3 | b >> 2;
    return 0xFF000000u | b << 16 | g << 8 | r;
}

static inline uint32_t o2n_bc1_mix(uint32_t a, uint32_t b, uint32_t wa, uint32_t wb, uint32_t d)
{
    uint32_t out = 0xFF000000u;
    for (uint32_t s = 0; s < 24; s += 8) {
        uint32_t x = a >> s & 0xFFu, y = b >> s & 0xFFu;
        out |= ((wa * x + wb * y + d / 2) / d) << s;
    }
    return out;
}

/* BC1: two RGB565 colours, then 16 2-bit indices; texels as RGBA8 words
   (red in the low byte). c0 > c1: two colours between at thirds; else the
   middle one and transparent black. */
static inline void o2n_bc1_decode(const uint8_t b[8], uint32_t out[16])
{
    uint32_t c0 = (uint32_t)b[0] | (uint32_t)b[1] << 8, c1 = (uint32_t)b[2] | (uint32_t)b[3] << 8;
    uint32_t pal[4] = {o2n_bc1_565(c0), o2n_bc1_565(c1), 0, 0};
    if (c0 > c1) {
        pal[2] = o2n_bc1_mix(pal[0], pal[1], 2, 1, 3);
        pal[3] = o2n_bc1_mix(pal[0], pal[1], 1, 2, 3);
    } else {
        pal[2] = o2n_bc1_mix(pal[0], pal[1], 1, 1, 2);
        pal[3] = 0;
    }
    uint32_t bits = (uint32_t)b[4] | (uint32_t)b[5] << 8 | (uint32_t)b[6] << 16 |
                    (uint32_t)b[7] << 24;
    for (uint32_t t = 0; t < 16; t++) {
        out[t] = pal[bits >> (2 * t) & 3u];
    }
}
