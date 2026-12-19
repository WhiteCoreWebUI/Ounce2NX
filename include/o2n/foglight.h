/*
 * Which dispatches of the light step of Zelda's volumetric fog are left out
 * (nvn_dk.c, gpu_fog_light_half). From WhiteCoreWebUI (ae7090a).
 *
 * The fog's chain each frame: its shadow maps; the light (one of four
 * shaders) into three grids of 64x36 cells; their mask; the full grid of
 * 128x72 cells, which reads the light, the mask and the last frame's sums;
 * the sums along the view. The light step reads the shadow maps of the fog
 * and the lights and is its dearest part (+3 to 4 fps on Mariko when left
 * out entirely, which takes the haze away: unlit fog scatters nothing). The
 * light grids belong to it alone, nothing else writes them (draw dump,
 * Kokiri Forest), and drawing reads one of them directly: leaves and bushes,
 * particles, the fog's full-screen draw. So a frame without the step keeps
 * the grids of the frame before, never memory nothing wrote.
 *
 * Run in one frame of `every` (2 or 4): the choice is made at the first
 * light dispatch of a present and holds for all of that present. The step
 * is left out only in the presents right after one in which it ran, so a
 * grid older than `every` presents (a pause, a load, the fog off for a
 * while) is never read. Portable: tested on the host (tests/fog_light.c).
 */
#ifndef O2N_FOGLIGHT_H
#define O2N_FOGLIGHT_H

#include <stdbool.h>
#include <stdint.h>

typedef struct {
    uint32_t every;   /* one of this many presents runs it; below 2 counts as 2 */
    bool ran;         /* it ran, the last time at present `at` */
    bool decided;     /* `skip` holds for present `now` */
    bool skip;
    uint32_t since;   /* presents left out since `at` */
    uint64_t at, now;
    uint64_t due, left; /* dispatches since the last summary */
} O2nFogLight;

static inline bool o2n_fog_light_key(uint64_t key)
{
    return key == 0x9e6b00b050e30801ull || key == 0x6ad776ca0a3d72b4ull ||
           key == 0x856424a0069b04f8ull || key == 0xbcb82bfa39eaca53ull;
}

/* Whether this dispatch of shader key in present `present` is left out. */
static inline bool o2n_fog_light_skip(O2nFogLight *f, uint64_t key, uint64_t present)
{
    if (!o2n_fog_light_key(key)) {
        return false;
    }
    if (!f->decided || present != f->now) {
        const uint32_t every = f->every > 2u ? f->every : 2u;
        f->skip = f->ran && f->since + 1u < every && present > f->at && present - f->at < every;
        f->since = f->skip ? f->since + 1u : 0;
        if (!f->skip) {
            f->ran = true;
            f->at = present;
        }
        f->now = present;
        f->decided = true;
    }
    f->due++;
    f->left += f->skip;
    return f->skip;
}

#endif
