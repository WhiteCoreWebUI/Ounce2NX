// Ocarina of Time: the Fog density row (fork issue #11, BakedMountain92: presets for the
// volumetric fog, too heavy in handheld). Source of patches/88-fog-density.ini: run
// scripts/o2n_cave.py on this file after a change.
//
// The fog's two layers (Fog1, Fog2) are filled each frame from the environment's blended
// parameters by main+0x3ba300, once a layer (w20 = 0 or 1), through the getter main+0x3ba5b0
// (environment, parameter id, layer). The ids are the game's own list of environment
// parameters: 32 VolumeFog_NearDensity, 35 VolumeFog_FarDensity, 123 VolumeFog_DensityScale.
// The environment palettes set them (Pack/EnvPalette.pack.zs: VolumeFogParams1/2's NearDensity
// and FarDensity, VFDensityScale1/2 from 0.1 to 2.0); the 188 VolumeFogAreaParam files have the
// same fields, and may reach the fog this way or another (not traced). The layer keeps
// NearDensity at +88 and FarDensity at +100. Where the GPU reads them was not traced either.
// Here both are multiplied by 0.75, 0.5 or 0.25 as they are stored, so the medium is that much
// thinner near and far; the colours, scattering and light rates stay the game's.
//
// The stores are main+0x3ba448 (str s0, [x19, #88]) and main+0x3ba484 (str s0, [x19, #100]).
// Between each and the next call only w1, w2 and x0 are set: s1 is free (the function keeps no
// float across its calls). Neither store is a branch target.
//! base = 0x180
//! option = fogden:game on Fog density: Game's
//! option = fogden:75 off Fog density: 75%
//! option = fogden:50 off Fog density: 50%
//! option = fogden:25 off Fog density: 25%
//! note = fogden:75 Untested: the volumetric fog's near and far density at 75%
//! note = fogden:50 Untested: the volumetric fog's near and far density at half
//! note = fogden:25 Untested: the volumetric fog's near and far density at a quarter
//! patch = @fogden:75 main+0x3ba448 0xbd005a60 b:{near_75} Fog: near density at 75%
//! patch = @fogden:50 main+0x3ba448 0xbd005a60 b:{near_50} Fog: near density at 50%
//! patch = @fogden:25 main+0x3ba448 0xbd005a60 b:{near_25} Fog: near density at 25%
//! patch = @fogden:75 main+0x3ba484 0xbd006660 b:{far_75} Fog: far density at 75%
//! patch = @fogden:50 main+0x3ba484 0xbd006660 b:{far_50} Fog: far density at 50%
//! patch = @fogden:25 main+0x3ba484 0xbd006660 b:{far_25} Fog: far density at 25%
    .text
    .p2align 4
near_75:
    fmov    s1, #0.75
    b       near
near_50:
    fmov    s1, #0.5
    b       near
near_25:
    fmov    s1, #0.25
near:
    fmul    s0, s0, s1
    str     s0, [x19, #88]         // the replaced instruction
    b       main_3ba44c
far_75:
    fmov    s1, #0.75
    b       far
far_50:
    fmov    s1, #0.5
    b       far
far_25:
    fmov    s1, #0.25
far:
    fmul    s0, s0, s1
    str     s0, [x19, #100]        // the replaced instruction
    b       main_3ba488
