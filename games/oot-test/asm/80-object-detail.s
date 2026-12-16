// Ocarina of Time: the Object detail row. How near the models turn to their
// coarser levels. Source of patches/80-object-detail.ini: run
// scripts/o2n_cave.py on this file after a change (EVT200).
//
// Each model's level is picked from its distance against the start
// distance coefficient of its model info (LodStartDistCoefForConsole, the
// float at +0x44), times the model's scale (+0x50 of another object): eight
// copies of that pick, inlined by the compiler, read it with
// `ldr s<t>, [x<model>, #0x44]` and multiply it into the scale at once.
// These are the eight sites of Hookshot's Object detail slider
// (nx2/oot_gfx.py, LOD_SITES; hotoni's Graphics-Menu for the PC), which
// raises the coefficient for more detail. Here it is lowered: models take
// their coarser levels from half, a quarter or (Minimum, o2n-local) an
// eighth of the distance, which cuts
// the vertices of the depth prepass, the colour pass and the shadow and
// environment passes alike. Nothing is hidden sooner: the distance where a
// model reaches its last level (MaxLevelDistScale, Hookshot's DIST_SITES)
// is left alone.
//
// No s register is known to be free at the sites, so d16 is kept on the
// stack around the multiply. Site main+0x31d4b54 is also a branch target
// (main+0x31d4b48); the branch there now lands on the branch to the cave.
//! base = 0x0
//! option = detail:game off Object detail: Game's choice
//! option = detail:low on Object detail: Lower
//! option = detail:lowest off Object detail: Lowest
//! option = detail:minimum off Object detail: Minimum
//! note = detail:low Models turn coarser from half the distance
//! note = detail:lowest Models turn coarser from a quarter of the distance
//! note = detail:minimum Models turn coarser from an eighth of the distance (o2n-local)
//! patch = @detail:low main+0x7f0b8 0xbd404723 b:{s0_half} Models: coarser from half the distance
//! patch = @detail:lowest main+0x7f0b8 0xbd404723 b:{s0_quarter} Models: coarser from a quarter of the distance
//! patch = @detail:minimum main+0x7f0b8 0xbd404723 b:{s0_eighth} Models: coarser from an eighth of the distance
//! patch = @detail:low main+0x84dd0 0xbd404703 b:{s1_half} Models: coarser from half the distance
//! patch = @detail:lowest main+0x84dd0 0xbd404703 b:{s1_quarter} Models: coarser from a quarter of the distance
//! patch = @detail:minimum main+0x84dd0 0xbd404703 b:{s1_eighth} Models: coarser from an eighth of the distance
//! patch = @detail:low main+0x875dc 0xbd404723 b:{s2_half} Models: coarser from half the distance
//! patch = @detail:lowest main+0x875dc 0xbd404723 b:{s2_quarter} Models: coarser from a quarter of the distance
//! patch = @detail:minimum main+0x875dc 0xbd404723 b:{s2_eighth} Models: coarser from an eighth of the distance
//! patch = @detail:low main+0x1215480 0xbd4046c1 b:{s3_half} Models: coarser from half the distance
//! patch = @detail:lowest main+0x1215480 0xbd4046c1 b:{s3_quarter} Models: coarser from a quarter of the distance
//! patch = @detail:minimum main+0x1215480 0xbd4046c1 b:{s3_eighth} Models: coarser from an eighth of the distance
//! patch = @detail:low main+0x31d4b54 0xbd404503 b:{s4_half} Models: coarser from half the distance
//! patch = @detail:lowest main+0x31d4b54 0xbd404503 b:{s4_quarter} Models: coarser from a quarter of the distance
//! patch = @detail:minimum main+0x31d4b54 0xbd404503 b:{s4_eighth} Models: coarser from an eighth of the distance
//! patch = @detail:low main+0x31d50ec 0xbd404683 b:{s5_half} Models: coarser from half the distance
//! patch = @detail:lowest main+0x31d50ec 0xbd404683 b:{s5_quarter} Models: coarser from a quarter of the distance
//! patch = @detail:minimum main+0x31d50ec 0xbd404683 b:{s5_eighth} Models: coarser from an eighth of the distance
//! patch = @detail:low main+0x3628b8c 0xbd404683 b:{s6_half} Models: coarser from half the distance
//! patch = @detail:lowest main+0x3628b8c 0xbd404683 b:{s6_quarter} Models: coarser from a quarter of the distance
//! patch = @detail:minimum main+0x3628b8c 0xbd404683 b:{s6_eighth} Models: coarser from an eighth of the distance
//! patch = @detail:low main+0x369881c 0xbd4046e1 b:{s7_half} Models: coarser from half the distance
//! patch = @detail:lowest main+0x369881c 0xbd4046e1 b:{s7_quarter} Models: coarser from a quarter of the distance
//! patch = @detail:minimum main+0x369881c 0xbd4046e1 b:{s7_eighth} Models: coarser from an eighth of the distance
    .text
    .p2align 4
s0_half:
    str     d16, [sp, #-16]!
    fmov    s16, #0.5
    b       s0
s0_quarter:
    str     d16, [sp, #-16]!
    fmov    s16, #0.25
    b       s0
s0_eighth:
    str     d16, [sp, #-16]!
    fmov    s16, #0.125
s0:
    ldr     s3, [x25, #0x44]       // the replaced instruction
    fmul    s3, s3, s16
    ldr     d16, [sp], #16
    b       main_7f0bc
s1_half:
    str     d16, [sp, #-16]!
    fmov    s16, #0.5
    b       s1
s1_quarter:
    str     d16, [sp, #-16]!
    fmov    s16, #0.25
    b       s1
s1_eighth:
    str     d16, [sp, #-16]!
    fmov    s16, #0.125
s1:
    ldr     s3, [x24, #0x44]       // the replaced instruction
    fmul    s3, s3, s16
    ldr     d16, [sp], #16
    b       main_84dd4
s2_half:
    str     d16, [sp, #-16]!
    fmov    s16, #0.5
    b       s2
s2_quarter:
    str     d16, [sp, #-16]!
    fmov    s16, #0.25
    b       s2
s2_eighth:
    str     d16, [sp, #-16]!
    fmov    s16, #0.125
s2:
    ldr     s3, [x25, #0x44]       // the replaced instruction
    fmul    s3, s3, s16
    ldr     d16, [sp], #16
    b       main_875e0
s3_half:
    str     d16, [sp, #-16]!
    fmov    s16, #0.5
    b       s3
s3_quarter:
    str     d16, [sp, #-16]!
    fmov    s16, #0.25
    b       s3
s3_eighth:
    str     d16, [sp, #-16]!
    fmov    s16, #0.125
s3:
    ldr     s1, [x22, #0x44]       // the replaced instruction
    fmul    s1, s1, s16
    ldr     d16, [sp], #16
    b       main_1215484
s4_half:
    str     d16, [sp, #-16]!
    fmov    s16, #0.5
    b       s4
s4_quarter:
    str     d16, [sp, #-16]!
    fmov    s16, #0.25
    b       s4
s4_eighth:
    str     d16, [sp, #-16]!
    fmov    s16, #0.125
s4:
    ldr     s3, [x8, #0x44]       // the replaced instruction
    fmul    s3, s3, s16
    ldr     d16, [sp], #16
    b       main_31d4b58
s5_half:
    str     d16, [sp, #-16]!
    fmov    s16, #0.5
    b       s5
s5_quarter:
    str     d16, [sp, #-16]!
    fmov    s16, #0.25
    b       s5
s5_eighth:
    str     d16, [sp, #-16]!
    fmov    s16, #0.125
s5:
    ldr     s3, [x20, #0x44]       // the replaced instruction
    fmul    s3, s3, s16
    ldr     d16, [sp], #16
    b       main_31d50f0
s6_half:
    str     d16, [sp, #-16]!
    fmov    s16, #0.5
    b       s6
s6_quarter:
    str     d16, [sp, #-16]!
    fmov    s16, #0.25
    b       s6
s6_eighth:
    str     d16, [sp, #-16]!
    fmov    s16, #0.125
s6:
    ldr     s3, [x20, #0x44]       // the replaced instruction
    fmul    s3, s3, s16
    ldr     d16, [sp], #16
    b       main_3628b90
s7_half:
    str     d16, [sp, #-16]!
    fmov    s16, #0.5
    b       s7
s7_quarter:
    str     d16, [sp, #-16]!
    fmov    s16, #0.25
    b       s7
s7_eighth:
    str     d16, [sp, #-16]!
    fmov    s16, #0.125
s7:
    ldr     s1, [x23, #0x44]       // the replaced instruction
    fmul    s1, s1, s16
    ldr     d16, [sp], #16
    b       main_3698820
