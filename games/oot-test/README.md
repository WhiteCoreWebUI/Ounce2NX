# Zelda: Ocarina of Time (experimental)

The Switch 2 game, update 131072, on a Switch 1. This page says where the
profile stands and how it is set up. The whole road, test by test and with
screenshots, is in [PROGRESS.md](PROGRESS.md).

## Where it stands

Latest tested build: **EVT184** (`0.1.134-evt184`, 2026-12-15, on upstream's 0.1.5, on the charger):
[what came out](PROGRESS.md#evt185-12-15). Rows marked
with another build were last measured in that one.

| What | State |
|---|---|
| Boot, title, movies, HD Rumble | Works |
| New save and existing save | Works |
| Menus | Works, with the right picture |
| Plants (grass, bushes, leaves) | Grass left out on purpose since EVT183, the plants and ivy since EVT202 (they were out from EVT195 to EVT199 too), for speed. The trees' leaves are drawn since EVT200 |
| Most places, on the charger (GPU at 922 MHz) | 27 to 37 ms a frame, 30 fps (EVT184); 55 to 75 before (EVT182). The Sacred Forest Meadow: 36 ms (EVT185). Kakariko in the rain: 42 ms. The graveyard: 55 to 61 ms. Lake Hylia: 66 to 69 ms, 24 of them outside the passes (EVT187). The meadow with its leaves: 47 ms |
| Picture in play | In the temples whole and clean: no black blink in 4461 frames (EVT167). A texture flickers now and then. In the Sacred Forest Meadow many leaves are missing and the sky glows through (EVT176). EVT177 brought most of them back, with defects left. EVT178 also corrects textures there; nobody has looked at that closely yet |
| Rooms of the Spirit Temple, on battery | 40 to 50 ms a frame, 20 to 24 fps (EVT167) |
| Entrance hall of the Spirit Temple, on battery | 61 ms a frame, about 16 fps (EVT167) |
| Most of the play, on battery | 35 to 43 ms a frame, about 24 to 28 fps (EVT171) |
| The slowest places so far, on battery | 64 to 86 ms a frame, mostly mesh draws. The Sacred Forest Meadow: 93 to 126 ms (EVT176), 76 to 88 since EVT179; on the charger 70 to 74 (EVT178) |
| Spirit Temple, on the charger (GPU at 922 MHz) | 35 to 45 ms a frame, 22 to 28 fps |
| Temple of Time, on the charger | 57 ms a frame on average, with stops of 0.4 to 2.6 s (EVT174). EVT175 has a fix, but has not been there yet |
| Long play through several scenes | Works: 14,280 frames with at least 102 MiB free (EVT174), 8400 before that (EVT173) |
| Doors between rooms | Work |
| Leaving the Sacred Forest Meadow | Works (EVT177, one run). EVT176 closed there |
| Warp with the ocarina | Works (EVT173 to EVT175). Not tried right after starting the game |
| Single slow frames | The two with a save picture took 115 and 123 ms in EVT169 (0.2 to 0.8 s before). More saves have to confirm it |

Times are from one Switch 1 in handheld mode, on battery, with a clock tool:
CPU 1785 MHz, GPU 614 MHz, memory 1600 MHz. Play has gone through the Desert
Colossus and the Spirit Temple. A tester plays in Kokiri Forest on another
console
([issue #1](https://github.com/arthur-moebios/Ounce2NX/issues/1)).

Set `fps_limit` to 60 in the settings app. With 30, its default, the runtime sleeps in
light places and can miss 30 fps near the limit (EVT179).

The target is a steady 20 fps on battery, then 30. Longer loading is fine if
play is smooth.

## What is left

- The warp right after the game starts, and more long runs.
- Speed: the GPU is the limit in play. 30 fps needs some 8 ms less a frame in
  the Spirit Temple on battery. The pixel shaders of the colour pass, the
  compute effects and the GPU's idle time between two frames come next. EVT176
  shortens that time, not measured there yet.
- Speed in the Sacred Forest Meadow: the light of the plants. EVT177 leaves out
  that of hidden leaves, which helped one of six shaders. EVT178's separate step
  for the visible ones brought no clear gain. EVT179 makes the shaders themselves
  lighter; only its program has run so far, with EVT178's shaders. 30 fps there needs more than that: without its
  plants the meadow still takes some 28 ms on the charger.
- Stops in the Temple of Time: the runtime wrote packed memory to the SD card
  the game reads from. EVT175 no longer does that in play.
- Loading in play: new shaders, textures and memory blocks hold the graphics
  service.
- The texture that flickers.

## How it runs on a Switch 1

Memory:

- The game asks for more memory than a Switch 1 has. It gets a 9.5 GiB lazy
  heap, backed in 64 KiB chunks as it touches them. Chunks that read all
  zero are given back when memory runs short, and cold ones are packed.
- The game drops old scenes only when little memory is left. It is told of a
  budget of 1856 MiB, so it does so in time (`memory_game_budget_mib`).
- Its GPU memory pools are mapped in parts (`gpu_pool_parts`): only where
  textures, buffers and descriptors lie.
- A texture cut rewrites its 11,589 texture files with smaller textures, from
  2710 to 603 MiB, and lowers the game's resource size table to match. The
  least free memory while a save loads went from 0 to 476 MiB.

RomFS:

- The RomFS has 186,583 files, more than the runtime lists at boot. It is
  served from one image on the SD card, about 18 GiB in five parts.
- An overlay pack (`movies.pack`) replaces byte ranges of its files: the
  re-encoded movies, the texture cut and the lowered size table. It serves
  every range or none.

Shaders:

- Mesh and task shaders, which the Switch 1's GPU has no stage for, run as
  compute. Their vertices go through a ring buffer to a normal draw.
- Shaders that read and write memory by GPU address, such as the GPU's
  culling, go through a table of the game's memory pools.
- The game's neural upscaler is replaced by a small resize that follows
  edges. The network took 31 ms a frame on the Switch 1.
- The game builds some shaders at run time. The console dumps them, and they
  are translated into a fix pack (`shaders.fix.pack`).
- Variable rate shading does not exist on the Switch 1. The translator leaves
  the shading rates that shaders write out.

GPU work:

- A submission refused because the GPU's command ring is full is sent again,
  and the ring is larger than the system library's.
- Conditional rendering, copies and compute work are put in the order the
  Switch 2's driver keeps, with as few waits as the picture allows.

## Settings

The profile's keys, each with its reason, are in
[profile.ini](profile.ini). The GPU and memory ones are explained in
[docs/engine-switches.md](../../docs/engine-switches.md).

- `render = 960x540` (`dynamic_floor = 768x432`) and `texture_size = 256`.
  Use this fork's settings app: the released 0.1.2 does not know 256, and
  saved 512 over it in EVT163.
- `memory = lazy`, `memory_pack = on` and `memory_pack_steady = 768`
- `memory_pack_card = 1024`: needs 1 GiB free on the SD card, for
  `/switch/ounce2nx/memory-pack.bin`. With less, the file gets smaller, and
  below 64 MiB there is none.
- `memory_game_budget_mib = 2048`: the game drops old scenes before the memory
  is gone.
- `game_mode = handheld`: the game's docked settings are too heavy.
- `diagnostics = off`: with it on, the game stops at boot.

### Steady 20 fps

gonplop found that a lower picture with a frame cap plays smoother than a
higher one that jumps between frame rates (fork issue #2). In the Ounce menu
and the settings app:

- Frame rate: Steady 20/30/60, the default (the game picks 60, 30 or 20 fps
  from its own frame times, as with Adaptive 20/30/60, the same patch as the
  emulators' "Adaptive FPS (Native 20-30-60)" mod; but it goes back to a
  faster rate only after 1 to 1.5 s of frames that fit it, so it no longer
  flaps between 30 and 20; Steady 20/30 also never goes above 30);
- `fps_limit = 30`, so it never goes above 30;
- `render = 480x270` with `dynamic = on` and `dynamic_floor = 426x240`.

The picture is much softer. In exchange, a lower picture leaves GPU time for
effects the profile leaves out by default (rain, plants and ivy, shadows:
the `gpu_skip` and `gpu_skip_shadow` lines in `profile.ini`).

### Optional rows

These rows of the settings app keep the game's own way by default:

- Volumetric fog: Off leaves out the fog's 15 shaders (BakedMountain92, fork
  issue #11): no haze, more fps.
- Tree leaves: Off leaves out the trees' leaves (BakedMountain92, issue #11).
- 30 FPS logic: On gives two logic steps to each displayed frame
  (zqzhuhai-commits, issue #8), so the game runs at normal speed at 30 fps.
  It is too fast at 60 fps: use it with `fps_limit = 30`.
- Texture memory: 1024 or 768 MiB for the game's texture heap instead of
  2400. On consoles it changed little (the game rarely fills more than about
  650-800 MiB); 512 MiB gave GPU errors, so that choice was removed.
- Resolution floor: the lowest size the game's own dynamic resolution may
  pick, 512x288 or 640x360 instead of 427x240, or a fixed 720x405 or 960x540
  (sizes for the 3D's largest size of 960x540 that `patches/50-output-720p.ini`
  sets). On battery the game sat at 427x240 in nearly every frame of EVT206 and
  EVT207. The runtime's `render` and `dynamic` settings do not reach Zelda's
  scene (the profile has no `scene_size` lines); this row works on the game's
  controller (`patches/55-resolution-floor.ini`). Zelda's GPU time follows
  the pixels little (EVT198), so a higher floor should cost less than it
  would in other games. Not tested on a console yet.
- Fog density: the volumetric fog's near and far density at 75, 50 or 25 %
  (BakedMountain92, issue #11: too heavy in handheld). The light, colours and
  scattering stay the game's (`asm/88-fog-density.s`). Not tested on a console
  yet. Volumetric fog Off still leaves the whole fog out.
- Model meshlets: Vertex shaders draws every model with the game's own plain
  vertex-shader path instead of mesh and task shaders, which the runtime only
  emulates (`patches/56-model-meshlets.ini`). Foliage has no such path and stays
  on mesh shaders. About 31 of the game's material set-ups have no plain twin
  and may show wrong or not at all. A test row, not tried on a console yet.

The patches in `patches/` are for this update only, and `profile.ini` pins
all four modules' build IDs. The profile's title ID is not the original
game's. Keep it: save data follows it.

## Setting it up

The desktop app does not make all of these files yet. From your own dump:

1. The RomFS image: `romfs.ini` lists the steps, and
   [docs/romfs.md](../../docs/romfs.md) says how to run them and copy the
   result.
2. The shader pack: the complete extraction and build
   ([docs/usage.md](../../docs/usage.md#shader-pack)), not selected shader
   archives. `xlate-host.json` here holds the translator's answers for this
   game, and `o2n_shbuild.py --profile games/oot-test` (and the desktop
   app's build, which passes the profile) reads it by itself:
   `QueryHostRawWindow` false keeps raw global memory on the patched uam's
   `o2nGlobal*` intrinsics and the runtime's compact table, as on this
   fork before upstream's raw window (0.1.5), which the other games use.
   The mesh shader build below needs those shaders.
3. The mesh and task shaders: `tools/shaders/o2n_meshbuild.py` with
   `--indexed-vs` and `--direct-out`.
4. The shader fix pack, from shaders the console dumps while the game runs.
   A dump of the game alone cannot make it.
5. The title, from `profile.ini` and your `local.ini`
   ([docs/profile.md](../../docs/profile.md)).

Dump, icon and pack paths belong in the ignored `local.ini`. No game data,
keys, artwork or executable bytes belong in this folder. Don't share the
packs you build: they hold game data.

## Thanks

The people and projects this profile builds on are in the
[credits](../../README.md#credits).
