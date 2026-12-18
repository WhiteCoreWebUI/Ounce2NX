#version 460
// Zelda: Ocarina of Time: the game's neural upscaler dispatch as an edge-following resize with sharpening,
// in one pass (src/runtime/nvn_dk.c nn_up). Same bindings and local size as
// the bilinear resize (upnn_csh.glsl), which stays for a sampler that is not
// linear and clamped.
//
// The texture's size is read here: the runtime's table of registered textures
// does not know the game's texture in about a quarter of the frames (NVN: "the
// texture registration table is full").
//
// Seven bilinear samples at most:
//  - the position and one texel right, left, below and above it: the edge's
//    direction and length as FSR 1's EASU works them out (AMD FidelityFX FSR 1,
//    MIT: LICENSE-FSR1.txt), on the samples;
//  - where there is an edge, two more samples one texel along it;
//  - the centre less the mean of the cross (sharpening), kept within the range
//    of the five samples, so there is no ringing.
layout(local_size_x = 8, local_size_y = 8) in;
layout(binding = 0) uniform sampler2D src;
layout(binding = 0, rgba8) uniform writeonly image2D dst;
layout(binding = 0, std140) uniform Par {
    vec4 map;  // xy: 1 / the image's size; z: strength along the edge (0 to 1); w: sharpening (0 to 1.5)
    uvec4 xfer; // x: output transfer mode (0 identity, 1 sqrt->linear c*c, 2 sRGB->linear, 3 sqrt->sRGB)
};

vec3 apply_xfer(vec3 c, uint mode)
{
    c = max(c, vec3(0.0));
    if (mode == 1u) {
        return c * c;
    }
    if (mode == 2u) {
        vec3 lo = c * (1.0 / 12.92);
        vec3 hi = pow(max((c + 0.055) * (1.0 / 1.055), vec3(0.04045)), vec3(2.4));
        return mix(hi, lo, lessThan(c, vec3(0.04045)));
    }
    if (mode == 3u) {
        vec3 l = c * c;
        vec3 lo = l * 12.92;
        vec3 hi = 1.055 * pow(max(l, vec3(0.0031308)), vec3(1.0 / 2.4)) - 0.055;
        return mix(hi, lo, lessThan(l, vec3(0.0031308)));
    }
    return c;
}

void main()
{
    ivec2 p = ivec2(gl_GlobalInvocationID.xy); // outside the image the store does nothing
    vec2 px = 1.0 / vec2(textureSize(src, 0));
    vec2 uv = vec2(p) * map.xy + 0.5 * map.xy;
    vec2 hi = uv + px, lo = uv - px;
    vec3 c = textureLod(src, uv, 0.0).rgb;
    vec3 r = textureLod(src, vec2(hi.x, uv.y), 0.0).rgb;
    vec3 l = textureLod(src, vec2(lo.x, uv.y), 0.0).rgb;
    vec3 d = textureLod(src, vec2(uv.x, hi.y), 0.0).rgb;
    vec3 u = textureLod(src, vec2(uv.x, lo.y), 0.0).rgb;
    vec3 mn = min(min(min(r, l), min(d, u)), c);
    vec3 mx = max(max(max(r, l), max(d, u)), c);
    vec3 o = c + map.w * (c - 0.25 * ((r + l) + (d + u)));
    if (mx.g - mn.g > 6.0 / 255.0) {
        vec2 g = vec2(r.g - l.g, d.g - u.g);
        vec2 m = vec2(max(abs(r.g - c.g), abs(c.g - l.g)), max(abs(d.g - c.g), abs(c.g - u.g)));
        vec2 e = min(abs(g) / (m + 1.0 / 1024.0), vec2(1.0));
        float len = dot(e, e) * 0.5;
        vec2 t = vec2(-g.y, g.x) * px * inversesqrt(dot(g, g) + 1.0 / 65536.0);
        vec3 a = textureLod(src, uv + t, 0.0).rgb + textureLod(src, uv - t, 0.0).rgb;
        o += (0.5 * a - c) * (map.z * len * len);
    }
    imageStore(dst, p, vec4(apply_xfer(min(max(o, mn), mx), xfer.x), 1.0));
}
