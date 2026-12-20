// Mario Kart World 1.0.0: the Baked lighting row. Source of
// patches/50-baked-lighting.ini: run scripts/o2n_cave.py on this file after
// a change.
//
// The course's baked lighting is three sparse texture arrays of 8192x8192,
// 68 layers, 12 levels (ASTC 8x8 sRGB twice, BC6H once; virtual pools
// 1748-1756 in the logs). The world is a 16x16 grid of cells; each cell
// near the camera takes one of the 68 layers. The bake manager
// (main+0xa63ca0) passes { layers 68, sharp cells 5 } to two places:
//
//  - each tile cache (main+0xa65018) sizes its physical pool (main+0x5221a8,
//    pools 1751, 1753, 1755: 130, 513 and 130 MiB) as
//      sharp cells x (64 KiB tiles of levels 0-2 of one layer: 8192 to 2048)
//      + 68 layers x (tiles of levels 3 on, 1024 and smaller) + mip tails,
//    that is 5 x 336 + 408, 5 x 1344 + 1496 and 5 x 336 + 408 tiles, maps the
//    small levels of all 68 layers once, and keeps the rest as 5 slots;
//  - the slot manager (main+0xa65ad4) makes a free queue of those 5 slots
//    per cache and a request list of 4 x 5 entries.
//
// A cell the streamer wants sharp (state 2, main+0xa35358) is put on the
// request list (main+0xa35900; dropped when the list is full). The update
// (main+0x558270) starts the three loads of the first request when no load
// is running; when they are in, each cache takes a slot from its queue
// (main+0xa86788) and maps it over levels 0-2 of the cell's layer. A cell
// that leaves the sharp range gives its slots back (main+0xa35a94). The
// renderer clamps each cell's level to what it has (main+0x558160: 0 with
// a slot, 3 with only the small levels, 11 with neither), so a cell
// without a slot is drawn from its 1024 level, as cells farther away are.
//
// The row changes the 5 in the bake manager's two constants (both
// `movk x8, #5, lsl #32` of the same pair), so the pools, the queues and
// the request list all follow. Each slot left out is 2016 tiles, 126 MiB.
// The take (main+0xa86788) does not check its queue: from an empty queue it
// takes the slot last handed out, which another cell is using. With fewer
// slots than cells in the sharp range that would show one cell's lighting
// in another, so the update starts a request's loads only while the first
// cache has a free slot (all three take and give back together): the
// other requests wait on the list until a cell gives its slots back.

//! base = 0x100
//! option = bake:game off Baked lighting: Game's choice (5 sharp cells)
//! option = bake:3 off Baked lighting: 3 sharp cells
//! option = bake:2 on Baked lighting: 2 sharp cells
//! option = bake:1 off Baked lighting: 1 sharp cell
//! option = bake:0 off Baked lighting: No sharp cells
//! note = bake:game The game's lighting pools: 773 MiB
//! note = bake:3 Untested: 252 MiB less; more cells near you use the 1024 level
//! note = bake:2 Untested: 378 MiB less; more cells near you use the 1024 level
//! note = bake:1 Untested: 504 MiB less; only the cell taken first is sharp
//! note = bake:0 Untested: 630 MiB less; all lighting from the 1024 level
//! patch = @bake:3 main+0xa63ca8 0xf2c000a8 0xf2c00068 baked lighting: 3 sharp cells (tile caches)
//! patch = @bake:3 main+0xa63cec 0xf2c000a8 0xf2c00068 baked lighting: 3 sharp cells (slot manager)
//! patch = @bake:3 main+0x5582d0 0xb9402a68 b:{gate} baked lighting: start a load only with a free slot
//! patch = @bake:2 main+0xa63ca8 0xf2c000a8 0xf2c00048 baked lighting: 2 sharp cells (tile caches)
//! patch = @bake:2 main+0xa63cec 0xf2c000a8 0xf2c00048 baked lighting: 2 sharp cells (slot manager)
//! patch = @bake:2 main+0x5582d0 0xb9402a68 b:{gate} baked lighting: start a load only with a free slot
//! patch = @bake:1 main+0xa63ca8 0xf2c000a8 0xf2c00028 baked lighting: 1 sharp cell (tile caches)
//! patch = @bake:1 main+0xa63cec 0xf2c000a8 0xf2c00028 baked lighting: 1 sharp cell (slot manager)
//! patch = @bake:1 main+0x5582d0 0xb9402a68 b:{gate} baked lighting: start a load only with a free slot
//! patch = @bake:0 main+0xa63ca8 0xf2c000a8 0xf2c00008 baked lighting: no sharp cells (tile caches)
//! patch = @bake:0 main+0xa63cec 0xf2c000a8 0xf2c00008 baked lighting: no sharp cells (slot manager)
//! patch = @bake:0 main+0x5582d0 0xb9402a68 b:{gate} baked lighting: start a load only with a free slot

    .text
    .global gate

// In place of `ldr w8, [x19, #40]; cbnz w8, main+0x558ac8` (main+0x5582d0),
// reached when no load is running. x19: the slot manager. w8 and the flags
// are free on both ways out.
    .p2align 4
gate:
    ldr     w8, [x19, #40]          // requests on the list
    cbz     w8, 1f
    ldr     w8, [x19, #248]         // free slots in the first cache's queue
    cmp     w8, #1
    b.lt    1f
    b       main_558ac8             // start the first request's loads
1:  b       main_5582d8             // nothing to start this time
