/* o2n/foggrid.h on the host: the smaller fog grid's scales as the game's
 * shaders round them, the pair of buffers over many frames, and the cases where
 * the game's own grid must stay (tests/test_fog_grid.py). */
#include <math.h>
#include <stdio.h>

#include "o2n/foggrid.h"

static int g_fail;
#define CHECK(c)                                                                                   \
    do {                                                                                           \
        if (!(c)) {                                                                                \
            printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #c);                                    \
            g_fail++;                                                                              \
        }                                                                                          \
    } while (0)

static const float k_full[3] = {128.0f, 72.0f, 96.0f}, k_half[3] = {64.0f, 36.0f, 48.0f};

static void cells(const float s[3], const float dims[3], uint32_t c[3])
{
    for (int i = 0; i < 3; i++) {
        c[i] = (uint32_t)ceilf(s[i] * dims[i]);
    }
}

int main(void)
{
    /* Every scale the game could ask for along each side, every percentage:
       the grid is even, not larger than the game's, about the percentage of
       it, and half of it is the first passes' grid. */
    for (int a = 0; a < 3; a++) {
        for (uint32_t n = 1; n <= (uint32_t)k_full[a]; n++) {
            for (uint32_t p = 50; p <= 90; p++) {
                float v[3] = {0.5625f, 0.5625f, 0.5625f}, out[3];
                v[a] = ((float)n - 0.25f) / k_full[a];
                uint32_t c[3], o[3], h[3];
                CHECK(o2n_fog_cells(v, c) && c[a] == n);
                o2n_fog_smaller(v, c, p, out);
                cells(out, k_full, o);
                cells(out, k_half, h);
                const uint32_t want = (n * p / 100u) & ~1u;
                if (want >= O2N_FOG_MIN_CELLS && want < n) {
                    CHECK(o[a] == want && h[a] * 2u == want);
                } else {
                    CHECK(o[a] == n);
                }
            }
        }
    }

    /* Handheld play (EVT167: 72x40x54), 300 frames with two buffers of each
       kind, all written anew by the game each time; 70, then the game's own,
       then 70 again. The two sides agree at every bind. */
    const float game[3] = {0.5625f, 0.5555556f, 0.5625f}, range[3] = {0.1f, 200.0f, 2.0f};
    O2nFogGrid g;
    memset(&g, 0, sizeof(g));
    float fog[2][3], env[2][3];
    for (uint32_t n = 0; n < 300; n++) {
        const uint32_t percent = n / 100u == 1u ? 0u : 70u, b = n & 1u;
        memcpy(fog[b], game, sizeof(game));
        memcpy(env[b], game, sizeof(game));
        const O2nFogResult r = o2n_fog_fill(&g, range, range, fog[b], env[b], percent);
        CHECK(r == (percent ? O2N_FOG_SMALL : O2N_FOG_FULL));
        CHECK(!o2n_fog_follow(&g, env[b])); /* a bind after the fill changes nothing */
        uint32_t c[3];
        cells(env[b], k_full, c);
        CHECK(!memcmp(fog[b], env[b], sizeof(game)));
        CHECK(percent ? c[0] == 50 && c[1] == 28 && c[2] == 36 : c[0] == 72 && c[1] == 40 && c[2] == 54);
    }

    /* Buffers the game writes once: never smaller twice, and the game's own
       scale comes back to the bit. */
    memset(&g, 0, sizeof(g));
    float f[3], e[3], e2[3];
    memcpy(f, game, sizeof(game));
    memcpy(e, game, sizeof(game));
    memcpy(e2, game, sizeof(game));
    for (uint32_t n = 0; n < 50; n++) {
        CHECK(o2n_fog_fill(&g, range, range, f, e, 70) == O2N_FOG_SMALL);
        CHECK(o2n_fog_follow(&g, e2) == (n == 0)); /* an environment buffer bound later only */
        CHECK(!memcmp(e2, e, sizeof(e)));
    }
    uint32_t c[3];
    cells(f, k_full, c);
    CHECK(c[0] == 50 && c[1] == 28 && c[2] == 36);
    CHECK(o2n_fog_fill(&g, range, range, f, e, 0) == O2N_FOG_FULL);
    CHECK(!memcmp(f, game, sizeof(f)) && !memcmp(e, game, sizeof(e)));
    CHECK(o2n_fog_follow(&g, e2) && !memcmp(e2, game, sizeof(e2)));

    /* Buffers that do not belong together: another range, another grid, no
       scale. Both keep the game's, and later binds too. */
    const float other[3] = {0.1f, 300.0f, 2.0f}, large[3] = {1.0f, 1.0f, 1.0f};
    const float none[3] = {0.0f, 0.0f, 0.0f}, nan3[3] = {NAN, NAN, NAN};
    const float *bad_env[3] = {large, none, nan3};
    memcpy(f, game, sizeof(f));
    memcpy(e, game, sizeof(e));
    CHECK(o2n_fog_fill(&g, range, other, f, e, 70) == O2N_FOG_DIFFER);
    CHECK(!memcmp(f, game, sizeof(f)) && !memcmp(e, game, sizeof(e)) && !g.percent);
    for (uint32_t i = 0; i < 3; i++) {
        memcpy(f, game, sizeof(f));
        memcpy(e, bad_env[i], sizeof(e));
        CHECK(o2n_fog_fill(&g, range, range, f, e, 70) == O2N_FOG_DIFFER);
        CHECK(!memcmp(f, game, sizeof(f)) && !memcmp(e, bad_env[i], sizeof(e)));
        CHECK(!o2n_fog_follow(&g, e));
    }
    /* An environment of another grid bound while the volumes are small (a menu,
       a cube map's view) stays as it is. */
    memcpy(f, game, sizeof(f));
    memcpy(e, game, sizeof(e));
    CHECK(o2n_fog_fill(&g, range, range, f, e, 70) == O2N_FOG_SMALL);
    memcpy(e2, large, sizeof(e2));
    CHECK(!o2n_fog_follow(&g, e2) && !memcmp(e2, large, sizeof(e2)));

    /* A grid that follows a dynamic resolution, a new one every frame. */
    memset(&g, 0, sizeof(g));
    for (uint32_t n = 0; n < 200; n++) {
        for (int i = 0; i < 3; i++) {
            f[i] = e[i] = 0.4f + 0.003f * (float)n;
        }
        memcpy(e2, f, sizeof(e2));
        CHECK(o2n_fog_fill(&g, range, range, f, e, 70) == O2N_FOG_SMALL);
        o2n_fog_follow(&g, e2);
        CHECK(!memcmp(f, e, sizeof(f)) && !memcmp(f, e2, sizeof(f)));
    }
    printf(g_fail ? "fog grid: %d checks failed\n" : "fog grid passed\n", g_fail);
    return g_fail != 0;
}
