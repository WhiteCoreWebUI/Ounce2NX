/* A smaller fog grid for a game whose fog volumes follow a scale in its
 * constants (nvn_dk.c, gpu_fog_grid).
 *
 * The game keeps its fog in 3D textures of 128x72x96 cells and works on a part
 * of them, from the first cell on: ceil(scale * 128) by ceil(scale * 72) by
 * ceil(scale * 96) cells, with the scale in two of its uniform buffers. The
 * compute shaders that fill the volumes read it from one (the fog buffer),
 * every shader that samples them from the other (the environment buffer). The
 * compute shaders return at once for cells outside that part, whatever the
 * game's dispatch covers. So a smaller scale in both buffers is all it takes
 * to fill, and to read, fewer cells: the game's shaders, dispatches and
 * textures stay as they are. The two must agree, or the fog is read from the
 * wrong place.
 *
 * Here is the part that needs no console: which scale belongs in the two
 * buffers, for what they hold. Each scale written is kept with the game's own,
 * so a buffer the game did not write again is neither made smaller twice nor
 * lost: the game's scale can be put back at any time, and it does no harm to
 * ask for the same buffers twice in a frame.
 *
 * Portable: it builds on the PC as is. Service thread only.
 */
#pragma once

#include <stdbool.h>
#include <stdint.h>
#include <string.h>

#define O2N_FOG_PAIRS 8u
#define O2N_FOG_MIN_CELLS 16u

enum { O2N_FOG_IN_FOG, O2N_FOG_IN_ENV, O2N_FOG_SIDES };

typedef struct {
    float game[3], ours[3];
} O2nFogPair;

typedef struct {
    O2nFogPair pair[O2N_FOG_SIDES][O2N_FOG_PAIRS];
    uint32_t next[O2N_FOG_SIDES], n[O2N_FOG_SIDES];
    /* What the volumes hold: the cells of the game's own scale when they were
       last filled, and the percentage they were filled at (0: the game's). */
    uint32_t cells[3], percent;
} O2nFogGrid;

typedef enum {
    O2N_FOG_FULL,   /* the game's own scale in both */
    O2N_FOG_SMALL,  /* the smaller one in both */
    O2N_FOG_DIFFER, /* the two do not belong together: the game's own in each */
} O2nFogResult;

static inline const float *o2n_fog_dims(void)
{
    static const float dims[3] = {128.0f, 72.0f, 96.0f};
    return dims;
}

/* The cells the game's shaders make of scale v; false when it is none. */
static inline bool o2n_fog_cells(const float v[3], uint32_t cells[3])
{
    const float *dims = o2n_fog_dims();
    for (uint32_t i = 0; i < 3; i++) {
        if (!(v[i] > 0.0f && v[i] <= 1.0f)) {
            return false;
        }
        cells[i] = (uint32_t)__builtin_ceilf(v[i] * dims[i]);
    }
    return true;
}

/* out: the scale of a grid percent as large each way as v's, in even numbers
   of cells (the game's first two passes work on a grid half as large). The
   shaders that sample multiply by the scale with no rounding, so it is the
   cells over the texture's size, to the bit that gives those cells back. */
static inline void o2n_fog_smaller(const float v[3], const uint32_t cells[3], uint32_t percent,
                                   float out[3])
{
    const float *dims = o2n_fog_dims();
    for (uint32_t i = 0; i < 3; i++) {
        const uint32_t want = (cells[i] * percent / 100u) & ~1u;
        out[i] = v[i];
        if (!percent || want < O2N_FOG_MIN_CELLS || want >= cells[i]) {
            continue;
        }
        float f = (float)want / dims[i];
        while (__builtin_ceilf(f * dims[i]) > (float)want) {
            uint32_t bits;
            memcpy(&bits, &f, sizeof(bits));
            bits--;
            memcpy(&f, &bits, sizeof(bits));
        }
        out[i] = f;
    }
}

/* The game's own scale for what a buffer holds. */
static inline void o2n_fog_game(const O2nFogGrid *g, uint32_t side, const float held[3],
                                float out[3])
{
    const float *from = held;
    for (uint32_t i = 0; i < g->n[side]; i++) {
        if (!memcmp(g->pair[side][i].ours, held, sizeof(g->pair[side][i].ours))) {
            from = g->pair[side][i].game;
            break;
        }
    }
    float v[3];
    memcpy(v, from, sizeof(v));
    memcpy(out, v, sizeof(v));
}

static inline void o2n_fog_keep(O2nFogGrid *g, uint32_t side, const float game[3],
                                const float ours[3])
{
    if (!memcmp(game, ours, sizeof(g->pair[0][0].game))) {
        return;
    }
    for (uint32_t i = 0; i < g->n[side]; i++) {
        if (!memcmp(g->pair[side][i].ours, ours, sizeof(g->pair[side][i].ours))) {
            memcpy(g->pair[side][i].game, game, sizeof(g->pair[side][i].game));
            return;
        }
    }
    const uint32_t at = g->next[side]++ % O2N_FOG_PAIRS;
    memcpy(g->pair[side][at].game, game, sizeof(g->pair[side][at].game));
    memcpy(g->pair[side][at].ours, ours, sizeof(g->pair[side][at].ours));
    if (g->n[side] < O2N_FOG_PAIRS) {
        g->n[side]++;
    }
}

static inline bool o2n_fog_near(float a, float b)
{
    const float d = a - b, m = b < 0.0f ? -b : b;
    return (d < 0.0f ? -d : d) <= m * 0.001f;
}

/* The volumes are about to be filled. range_f and range_e: the near and far
   ends and the power of the depth slices in the fog and the environment
   buffer, which say that the two belong to the same fog. f and e: the scales
   the two hold, and on return the ones they are to hold. */
static inline O2nFogResult o2n_fog_fill(O2nFogGrid *g, const float range_f[3],
                                        const float range_e[3], float f[3], float e[3],
                                        uint32_t percent)
{
    float gf[3], ge[3];
    uint32_t cf[3] = {0}, ce[3] = {0};
    o2n_fog_game(g, O2N_FOG_IN_FOG, f, gf);
    o2n_fog_game(g, O2N_FOG_IN_ENV, e, ge);
    bool ok = o2n_fog_cells(gf, cf) && o2n_fog_cells(ge, ce) && !memcmp(cf, ce, sizeof(cf));
    for (uint32_t i = 0; i < 3 && ok; i++) {
        ok = o2n_fog_near(range_f[i], range_e[i]);
    }
    memcpy(f, gf, sizeof(gf));
    memcpy(e, ge, sizeof(ge));
    memcpy(g->cells, cf, sizeof(cf));
    g->percent = ok ? percent : 0;
    if (!ok) {
        return O2N_FOG_DIFFER;
    }
    if (!percent) {
        return O2N_FOG_FULL;
    }
    o2n_fog_smaller(gf, cf, percent, f);
    o2n_fog_smaller(ge, ce, percent, e);
    o2n_fog_keep(g, O2N_FOG_IN_FOG, gf, f);
    o2n_fog_keep(g, O2N_FOG_IN_ENV, ge, e);
    return O2N_FOG_SMALL;
}

/* An environment buffer bound without the volumes being filled for it (a frame
   that reuses them): e becomes the scale of the grid they hold. True when it
   changed. */
static inline bool o2n_fog_follow(O2nFogGrid *g, float e[3])
{
    float ge[3], want[3];
    uint32_t c[3];
    o2n_fog_game(g, O2N_FOG_IN_ENV, e, ge);
    memcpy(want, ge, sizeof(want));
    if (g->percent && o2n_fog_cells(ge, c) && !memcmp(c, g->cells, sizeof(c))) {
        o2n_fog_smaller(ge, c, g->percent, want);
        o2n_fog_keep(g, O2N_FOG_IN_ENV, ge, want);
    }
    if (!memcmp(want, e, sizeof(want))) {
        return false;
    }
    memcpy(e, want, sizeof(want));
    return true;
}
