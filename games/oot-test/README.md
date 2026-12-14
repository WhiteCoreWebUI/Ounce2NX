# Zelda: Ocarina of Time (experimental)

The Switch 2 game, update 131072, on a Switch 1. This page says where the
profile stands and how it is set up. The whole road, test by test and with
screenshots, is in [PROGRESS.md](PROGRESS.md).

## Where it stands

Latest test build: **EVT167** (`0.1.117-evt167`, 2026-12-13).

| What | State |
|---|---|
| Boot, title, movies, HD Rumble | Works |
| New save and existing save | Works |
| Menus | Works, with the right picture |
| Picture in play | Whole and clean: no black blink in 4461 frames. A texture flickers now and then |
| Rooms of the Spirit Temple, on battery | 40 to 50 ms a frame (20 to 24 fps) |
| Entrance hall of the Spirit Temple, on battery | 61 ms a frame (about 16 fps) |
| Doors between rooms | Work |
| Warp with the ocarina | **Runs out of memory** in its loading screen |
| Single frames | A few keep the GPU busy for 0.2 to 0.8 s, cause unknown |

Times are from one Switch 1 in handheld mode, on battery, with a clock tool:
CPU 1785 MHz, GPU 614 MHz, memory 1600 MHz. Play has gone through the Desert
Colossus and the Spirit Temple. A tester plays in Kokiri Forest on another
console
([issue #1](https://github.com/arthur-moebios/Ounce2NX/issues/1)).

The target is a steady 20 fps on battery, then 30. Longer loading is fine if
play is smooth.

## What is left

- Memory for the warp: the next scene loads while the old one still stands.
  In EVT167 the game mapped some 570 MiB more in 23 seconds.
- Speed: frames are limited by the GPU. In a room's frame of 55 ms, the
  largest passes are the colour pass (12 ms), the depth prepass (10 ms) and
  a 128x128 pass (7 ms). Mesh draws take 16 ms in all, inside those passes.
- The single slow frames, and the texture that flickers.

## How it runs on a Switch 1

Memory:

- The game asks for more memory than a Switch 1 has. It gets a 9.5 GiB lazy
  heap, backed in 64 KiB chunks as it touches them. Chunks that read all
  zero are given back when memory runs short, and cold ones are packed.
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
- `game_mode = handheld`: the game's docked settings are too heavy.
- `diagnostics = off`: with it on, the game stops at boot.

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
   archives.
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
