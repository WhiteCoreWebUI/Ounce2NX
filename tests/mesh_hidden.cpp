/* The test of tools/shaders/o2n_hidden.py, its GLSL compiled as C++ (hidden_test.inc), against triangles drawn
   pixel by pixel: one that has a pixel with the depth buffer's own value is never left out. */
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>

typedef uint32_t uint;
struct vec2 {
    float x, y;
    vec2(float a) : x(a), y(a) {}
    vec2(float a, float b) : x(a), y(b) {}
};
struct ivec2 {
    int x, y;
    ivec2(vec2 v) : x((int)v.x), y((int)v.y) {}
};
struct uvec2 {
    uint x, y;
    uvec2(uint a, uint b) : x(a), y(b) {}
};
struct uvec4 {
    uint x, y, z, w;
};
struct vec4 {
    float x, y, z, w;
    vec4(float a, float b, float c, float d) : x(a), y(b), z(c), w(d) {}
};
struct vec3 {
    float x, y, z;
    vec3(float a) : x(a), y(a), z(a) {}
    vec3(float a, float b, float c) : x(a), y(b), z(c) {}
    vec2 xy() const { return vec2(x, y); }
};
static vec2 operator-(vec2 a, float b) { return vec2(a.x - b, a.y - b); }
static vec2 max(vec2 a, vec2 b) { return vec2(std::fmax(a.x, b.x), std::fmax(a.y, b.y)); }
static vec2 min(vec2 a, vec2 b) { return vec2(std::fmin(a.x, b.x), std::fmin(a.y, b.y)); }
static vec2 ceil(vec2 a) { return vec2(std::ceil(a.x), std::ceil(a.y)); }
static vec2 floor(vec2 a) { return vec2(std::floor(a.x), std::floor(a.y)); }
static vec3 operator/(vec3 a, float b) { return vec3(a.x / b, a.y / b, a.z / b); }
static vec3 operator*(vec3 a, vec3 b) { return vec3(a.x * b.x, a.y * b.y, a.z * b.z); }
static vec3 operator+(vec3 a, vec3 b) { return vec3(a.x + b.x, a.y + b.y, a.z + b.z); }
static vec3 min(vec3 a, vec3 b) { return vec3(std::fmin(a.x, b.x), std::fmin(a.y, b.y), std::fmin(a.z, b.z)); }
static vec3 max(vec3 a, vec3 b) { return vec3(std::fmax(a.x, b.x), std::fmax(a.y, b.y), std::fmax(a.z, b.z)); }
static float abs(float a) { return std::fabs(a); }
static float clamp(float a, float l, float h) { return std::fmin(std::fmax(a, l), h); }
static vec2 operator-(vec2 a, vec2 b) { return vec2(a.x - b.x, a.y - b.y); }
static vec2 operator+(vec2 a, vec2 b) { return vec2(a.x + b.x, a.y + b.y); }
static vec3 operator-(vec3 a, vec3 b) { return vec3(a.x - b.x, a.y - b.y, a.z - b.z); }
static vec4 operator-(vec4 a, vec4 b) { return vec4(a.x - b.x, a.y - b.y, a.z - b.z, a.w - b.w); }
static vec4 abs(vec4 a) { return vec4(abs(a.x), abs(a.y), abs(a.z), abs(a.w)); }
static vec4 clamp(vec4 a, float l, float h)
{
    return vec4(clamp(a.x, l, h), clamp(a.y, l, h), clamp(a.z, l, h), clamp(a.w, l, h));
}
static float uintBitsToFloat(uint u) { float f; memcpy(&f, &u, 4); return f; }
static uint bits(float f) { uint u; memcpy(&u, &f, 4); return u; }
static vec4 uintBitsToFloat(uvec4 v)
{
    return {uintBitsToFloat(v.x), uintBitsToFloat(v.y), uintBitsToFloat(v.z), uintBitsToFloat(v.w)};
}

static const uint LO = 0xffffe000u, HI = 5u; /* the copy crosses 4 GiB */
static uint W, H, PITCH;
static std::vector<float> g_depth;
static uint o2n_mp[28];
static int g_errors;
static uvec4 o2nGlobalLoad4(uvec2 a)
{
    const uint64_t at = ((uint64_t)a.y << 32 | a.x) - ((uint64_t)HI << 32 | LO);
    if (at % 16 || at / 4 + 4 > g_depth.size()) {
        printf("a load outside the copy or not aligned: 0x%lx\n", (unsigned long)at);
        g_errors++;
        return {0, 0, 0, 0};
    }
    const float *d = &g_depth[at / 4];
    return {bits(d[0]), bits(d[1]), bits(d[2]), bits(d[3])};
}

#include "hidden_test.inc"

static double rnd(double l, double h) { return l + (h - l) * (rand() / (RAND_MAX + 1.0)); }

struct Tri {
    float c[3][4];
    std::vector<std::pair<uint, float>> px; /* the pixels it covers and its depth there */
};

static void draw(Tri &t)
{
    double s[3][3];
    for (int i = 0; i < 3; i++) {
        for (int k = 0; k < 3; k++) {
            s[i][k] = (double)t.c[i][k] / t.c[i][3] * uintBitsToFloat(o2n_mp[22 + 2 * k]) +
                      uintBitsToFloat(o2n_mp[23 + 2 * k]);
        }
    }
    const double area = (s[1][0] - s[0][0]) * (s[2][1] - s[0][1]) - (s[2][0] - s[0][0]) * (s[1][1] - s[0][1]);
    if (std::fabs(area) < 1e-9) {
        return;
    }
    for (uint y = 0; y < H; y++) {
        for (uint x = 0; x < W; x++) {
            double b[3];
            bool in = true;
            for (int i = 0; i < 3; i++) {
                const double *p = s[(i + 1) % 3], *q = s[(i + 2) % 3];
                b[i] = ((q[0] - p[0]) * (y + 0.5 - p[1]) - (x + 0.5 - p[0]) * (q[1] - p[1])) / area;
                in = in && b[i] >= 0;
            }
            if (in) {
                const double z = b[0] * s[0][2] + b[1] * s[1][2] + b[2] * s[2][2];
                t.px.push_back({y * PITCH + x, (float)std::min(std::max(z, 0.0), 1.0)});
            }
        }
    }
}

static bool seen_own(const Tri &t)
{
    o2n_lo = vec3(1e9f);
    o2n_hi = vec3(-1e9f);
    o2n_bad = false;
    o2n_sn = 0;
    for (int i = 0; i < 3; i++) {
        o2n_box(bits(t.c[i][0]), bits(t.c[i][1]), bits(t.c[i][2]), bits(t.c[i][3]));
    }
    return o2n_seen();
}

/* A thread with the four vertices of two triangles that share an edge, in any order: a leaf's blade. */
static bool seen_quad(const Tri &t, const float *d)
{
    const float *v[4] = {t.c[0], t.c[1], t.c[2], d};
    o2n_lo = vec3(1e9f);
    o2n_hi = vec3(-1e9f);
    o2n_bad = false;
    o2n_sn = 0;
    const int first = rand() % 4, step = rand() % 2 ? 1 : 3;
    for (int i = 0; i < 4; i++) {
        const float *c = v[(first + i * step) % 4];
        o2n_box(bits(c[0]), bits(c[1]), bits(c[2]), bits(c[3]));
    }
    return o2n_seen();
}

int main()
{
    uint quads = 0, qkept = 0;
    uint shown = 0, kept = 0, hidden = 0, none = 0, groups = 0, out = 0, verts = 0;
    srand(11);
    for (uint round = 0; round < 3000; round++) {
        W = 1 + rand() % 70;
        H = 1 + rand() % 50;
        PITCH = (W + 63) & ~63u;
        g_depth.assign((size_t)PITCH * H, 0.0f);
        /* The game's viewport: the origin in the upper left, depth from -1 to 1; and others. */
        const bool gl = rand() % 2;
        const float tf[6] = {0.5f * W, 0.5f * W, rand() % 2 ? -0.5f * H : 0.5f * H, 0.5f * H, gl ? 0.5f : 1.0f,
                             gl ? 0.5f : 0.0f};
        o2n_mp[16] = 0x4C454146u;
        o2n_mp[17] = LO;
        o2n_mp[18] = HI;
        o2n_mp[19] = PITCH;
        o2n_mp[20] = W;
        o2n_mp[21] = H;
        for (int i = 0; i < 6; i++) {
            o2n_mp[22 + i] = bits(tf[i]);
        }
        for (float &d : g_depth) {
            d = (float)rnd(0, 1);
        }
        const uint nv = 8 + rand() % 56, nt = 1 + rand() % 42;
        float v[64][4];
        const double size = pow(10, rnd(-2.5, 0.2)), cx = rnd(-1.1, 1.1), cy = rnd(-1.1, 1.1), cz = rnd(gl ? -1 : 0, 1);
        for (uint i = 0; i < nv; i++) {
            const double w = rnd(0.5, 1) * pow(10, rnd(-1, 4));
            v[i][0] = (float)((cx + rnd(-size, size)) * w);
            v[i][1] = (float)((cy + rnd(-size, size)) * w);
            v[i][2] = (float)((cz + rnd(-size, size) * rnd(0, 0.2)) * w);
            v[i][3] = (float)w;
        }
        std::vector<Tri> tri(nt);
        std::vector<uint> ix(nt * 3);
        for (uint t = 0; t < nt; t++) {
            for (int k = 0; k < 3; k++) {
                ix[t * 3 + k] = rand() % nv;
                memcpy(tri[t].c[k], v[ix[t * 3 + k]], 16);
            }
            draw(tri[t]);
            /* Some triangles are the front one at one of their pixels. */
            if (!tri[t].px.empty() && rand() % 3 == 0) {
                const auto &p = tri[t].px[rand() % tri[t].px.size()];
                g_depth[p.first] = p.second;
            }
        }
        /* A workgroup of 32 threads, as the translated shaders run it. */
        memset(o2n_sv, 0, sizeof(o2n_sv));
        for (uint i = 0; i < nv; i++) {
            for (int k = 0; k < 4; k++) {
                o2n_sp[i * 4 + k] = bits(v[i][k]);
            }
        }
        for (uint i = 0; i < nt * 3; i++) {
            o2n_si[i] = ix[i];
        }
        for (uint l = 0; l < 32; l++) {
            o2n_tris(l, nt);
        }
        for (uint t = 0; t < nt; t++) {
            bool shows = false;
            for (const auto &p : tri[t].px) {
                shows = shows || g_depth[p.first] == p.second;
            }
            const bool own = seen_own(tri[t]);
            const bool all = o2n_sv[ix[t * 3]] && o2n_sv[ix[t * 3 + 1]] && o2n_sv[ix[t * 3 + 2]];
            if (shows && (!own || !all)) {
                if (g_errors++ < 5) {
                    printf("round %u: a triangle with a pixel is left out (own %d, all %d)\n", round, own, all);
                }
            }
            /* The triangle and a neighbour of it that shares two of its vertices. */
            const float *d = v[rand() % nv];
            Tri n2 = {};
            memcpy(n2.c[0], tri[t].c[1], 16);
            memcpy(n2.c[1], tri[t].c[2], 16);
            memcpy(n2.c[2], d, 16);
            draw(n2);
            bool shows4 = shows;
            for (const auto &p : n2.px) {
                shows4 = shows4 || g_depth[p.first] == p.second;
            }
            const bool quad = seen_quad(tri[t], d);
            if (shows4 && !quad && g_errors++ < 5) {
                printf("round %u: two triangles with a pixel are left out\n", round);
            }
            quads += shows4;
            qkept += quad;
            shown += shows;
            kept += own;
            hidden += !own;
            none += !own && tri[t].px.empty();
        }
        for (uint i = 0; i < nv; i++) {
            verts++;
            out += !o2n_sv[i];
        }
        groups++;
    }
    printf("%u triangles show a pixel, %u are tested as seen, %u left out (%u cover none); of %u vertices %u left out\n",
           shown, kept, hidden, none, verts, out);
    printf("%u pairs of triangles show a pixel, %u are tested as seen\n", quads, qkept);
    /* The plane and the shape itself count, not the box alone, which keeps more. Triangles of 16 pixels or more a
       side, slivers and those that reach behind the eye are always kept. */
    if (kept > shown * 3) {
        printf("too many are kept\n");
        g_errors++;
    }
    if (shown < 5000 || hidden < 5000 || out < verts / 20) {
        printf("too few of a kind\n");
        g_errors++;
    }
    if (!g_errors) {
        printf("hidden test passed\n");
    }
    return g_errors != 0;
}