// Ocarina of Time: the Frame rate row (EVT204; the steady choices after EVT221). Source of
// patches/90-adaptive-fps.ini: run scripts/o2n_cave.py on this file after a change.
//
// The game's interval controller is the object at framework+0x270, run once a frame by
// main+0x3b4ef60 (from main+0x4dbd94; the framework is x1). Its fields, as its constructor
// (main+0xe37700, defaults main+0xe37890) sets them:
//   +0x0 least interval 1, +0x4 most 3, +0x8 bias -0.05 and +0xc bias 0.02 (60 Hz frames),
//   +0x10 late frames before a longer interval 2, +0x14 fitting frames before a shorter one 6,
//   +0x48 the interval now, +0x4c the next shorter one, +0x50 late frames so far,
//   +0x54 fitting frames still to go, +0x58 the frame rate (60 / interval), +0x60 bit 0: fixed.
// The framework times each frame from its start (+0x108): +0x148 to the end of the game's
// calc, +0x150 to the end of its GPU wait (main+0x346c77c, main+0x346cbbc). The controller
// takes u = max(calc x 60 - 0.05, gpu x 60 + 0.02) (times in s, u in 60 Hz frames) and the
// interval the frame asks for, floor(u) + 1 between the least and the most:
// - a longer one after 3 frames in a row that ask for more than now (+0x50 against +0x10):
//   then +0x4c = that interval - 1 and +0x54 = 6;
// - a shorter one (+0x4c, one step at a time) when +0x54 is 0; +0x54 counts down on each
//   frame that asks for less than now, in a row or not, and is set to 6 again on each step.
// The interval goes to the window (main+0x346c5c0) and its frame rate (+0x58) is the logic
// step: main+0x6e6cc4 takes 60 / +0x58 steps a frame (the 30 FPS logic row's word).
//
// The game uses all this only while bit 0 of +0x60 is clear; it sets that bit itself (a
// fixed interval). fps:adaptive turns the test (tbnz w8, #0 at main+0x3b4ef90) into a nop, so
// the interval always follows the frame times. That flaps: in EVT221 (battery) the game changed
// its interval 97 times in about 3300 presents, mostly between 30 and 20 fps. A frame of 33.0 ms
// or more asks for 20 fps and three of them in a row drop it there; six frames under 33 ms,
// scattered among slower ones, bring it back to 30, where the next three slow frames drop it
// again.
//
// fps:steady keeps the drop as it is (three late frames) and makes the way back slower: a
// frame fits the shorter interval when u < (interval - 1) x 0.9375, that is gpu under 30.9 ms
// and calc under 32.1 ms for 30 fps (gpu under 15.3 ms for 60). +0x54 counts from 30: one
// down for a frame that fits, six back up (to 30 at most) for one that does not; at 0 the
// game steps down. So the way back takes 30 frames at least (1.5 s at 20 fps, 1 s at 30), and
// only while fewer than one frame in seven misses. Run against the game's own code over
// simulated frame times (mixed scenes of 25 to 37 ms on average): 13 interval changes in
// 12000 frames instead of 417. The four places that set +0x54 to +0x14 (6) set 30 instead,
// and the count (main+0x3b4f038..0x3b4f050) is done here. Outside the controller's own
// functions (main+0x3b4ef60..0x3b4f440, its constructor) no code was seen to use +0x54.
// fps:steady30 is the same, but never shorter than 2 (at most 30 fps): the least interval is
// raised to 2 where the controller reads it, and no step down starts from 2.
//
// Registers at main+0x3b4f038: x20 the controller, w9 the interval before this frame, w21
// the interval now (longer if this frame raised it), w10 the interval the frame asks for,
// s0 = u (no float register is set between main+0x3b4eff0 and here). w11, w12, s1 and s2 are
// set again before they are read, on both ways back (main+0x3b4f054, the frame rate;
// main+0x3b4f0ac, the game's step down). Neither hook is a branch target. The controller runs
// on the framework's thread, as before; the count is the game's own field, read and written by
// this function as the game does.
//! base = 0x180
//! option = fps:game off Frame rate: Game's choice
//! option = fps:adaptive off Frame rate: Adaptive 20/30/60
//! option = fps:steady on Frame rate: Steady 20/30/60
//! option = fps:steady30 off Frame rate: Steady 20/30
//! note = fps:adaptive The game picks 60, 30 or 20 fps from its frame times
//! note = fps:steady Adaptive, but back to a faster rate only after 1-1.5 s of fast frames
//! note = fps:steady30 Steady, at most 30 fps
//! patch = @fps:adaptive main+0x3b4ef90 0x37000728 0xd503201f frame interval follows the frame times
//! patch = @fps:steady main+0x3b4ef90 0x37000728 0xd503201f frame interval follows the frame times
//! patch = @fps:steady30 main+0x3b4ef90 0x37000728 0xd503201f frame interval follows the frame times
//! patch = @fps:steady main+0x3b4f038 0xb940568b b:{steady} Frame rate: shorter interval only after a run of fast frames
//! patch = @fps:steady30 main+0x3b4f038 0xb940568b b:{steady30} Frame rate: as steady, never shorter than 2
//! patch = @fps:steady30 main+0x3b4efd8 0x29402e88 b:{least30} Frame rate: the least interval 2 (30 fps)
//! patch = @fps:steady main+0x3b4f12c 0xb940168c 0x528003cc Frame rate: count from 30 after a longer interval
//! patch = @fps:steady30 main+0x3b4f12c 0xb940168c 0x528003cc Frame rate: count from 30 after a longer interval
//! patch = @fps:steady main+0x3b4f114 0xb9401688 0x528003c8 Frame rate: count from 30 after a shorter interval
//! patch = @fps:steady30 main+0x3b4f114 0xb9401688 0x528003c8 Frame rate: count from 30 after a shorter interval
//! patch = @fps:steady main+0x3b4f318 0xb9401509 0x528003c9 Frame rate: count from 30 when a fixed interval ends
//! patch = @fps:steady30 main+0x3b4f318 0xb9401509 0x528003c9 Frame rate: count from 30 when a fixed interval ends
//! patch = @fps:steady main+0x3b4f34c 0xb9401668 0x528003c8 Frame rate: count from 30 when a fixed interval ends
//! patch = @fps:steady30 main+0x3b4f34c 0xb9401668 0x528003c8 Frame rate: count from 30 when a fixed interval ends
    .equ    FRAMES, 30              // the mov words in the patches above say 30 too
    .equ    MISS, 6                 // what a frame that does not fit adds
    .text
    .p2align 4
steady30:
    cmp     w21, #2
    b.gt    steady
    b       main_3b4f054            // at 30 fps or slower: no step down
steady:
    ldr     w11, [x20, #84]         // the replaced instruction: fitting frames to go
    sub     w12, w21, #1            // the shorter interval
    scvtf   s1, w12
    fmov    s2, #0.9375
    fmul    s1, s1, s2              // its frames less the margin
    fcmp    s0, s1
    b.mi    fits                    // u under it (an unordered compare is no fit)
    add     w11, w11, #MISS         // no fit: count back up, to FRAMES at most
    mov     w12, #FRAMES
    cmp     w11, w12
    csel    w11, w12, w11, gt
    str     w11, [x20, #84]
    b       main_3b4f054
fits:
    cbz     w11, down               // counted out (or no step left): the game's step down
    sub     w11, w11, #1
    str     w11, [x20, #84]
    cbnz    w11, same
down:
    b       main_3b4f0ac            // sets +0x54 again (mov w8, #30) when it steps
same:
    b       main_3b4f054
least30:
    ldp     w8, w11, [x20]          // the replaced instruction: least, most
    mov     w12, #2
    cmp     w8, w12
    csel    w8, w12, w8, lt         // at least 2 (30 fps)
    b       main_3b4efdc
