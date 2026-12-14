# Engine switches

Keys that change how the runtime drives the GPU and the memory, for one
game. They go into the game's profile ([profile.md](profile.md)), and from
there to `game.ini` on the console. A value the runtime does not know stops
the boot with the line's number.

The first value in each list is the default. A game that needs none of these
has none in its profile. `alternate` switches with every frame pacing
summary in the log (600 frames), to measure both ways in one run.

The code's own notes are in `include/o2n/config.h`. "EVT" numbers are Zelda's
test builds ([PROGRESS.md](../games/oot-test/PROGRESS.md)).

## Memory

| Key | Values | What it does |
|---|---|---|
| `memory` | `lazy`, `real` | `lazy`: the game sees a large heap, mapped in chunks as it touches them. `lazy_heap_mib` sets its size (512 to 30720) and `lazy_chunk_kib` the chunk (4 to 2048, a power of two). `real`: it gets as much memory as is free. |
| `memory_pack` | `on`, `off`, `own` | Whether memory left alone for a while is packed (LZ4) when the process runs short. `own` packs only what the game maps itself, never the lazy heap. |
| `memory_pack_steady` | `0`, to 1024 (MiB) | Below that much free memory, packing goes on between the reclaim passes for as long as it finds cold chunks, with at most one pause of some 2.5 ms in a frame. Without it, one stage runs every 2 s and packs 8 to 9 MiB. |
| `memory_reserve_mib` | `0`, to 256 | Holds that much from the first frame on. When a map finds no memory, 16 MiB of it goes back at once, before any reclaim pass. |
| `memory_backoff_ms` | `0`, to 60000 | Stops packing, and the graphics service's own reclaim passes, for that long after they find under 1 MiB. Those passes are also what makes room: with 2000, Zelda ran out of memory (EVT158). |
| `gpu_map_headroom_mib`, `gpu_map_small_headroom_mib` | `128`, 0 to 1024 | The memory left free for the game when lazy memory is mapped for the GPU, for any map and for maps of 1 MiB or less. Lower values take the room packing needs (EVT158). |
| `gpu_map_buffer_headroom_mib` | `0`, to 1024 | A buffer whose 2 MiB window finds no room gets a block over its own 256 KiB grains while that many MiB stay free (256 blocks at most). Without it, such a buffer reads a stand-in block. |
| `gpu_pool_parts` | none, 16 to 4096 (MiB) | A lazy memory pool of at least this size whose address the game asks for gets GPU blocks only where it is used, not one over the whole pool. |
| `gpu_pool_share_kib` | `0`, 128 to 4096 (a power of two) | Pools of 64 KiB or less share one GPU block per aligned window of that size. Each block takes about 1 ms to make and some 1.5 KiB of the GPU driver's memory. |
| `gpu_cached_pools` | `uncached`, `cached` | How the CPU sees the GPU blocks over the game's CPU-cached pools. |

## Order of the GPU's work

The Switch 2's driver orders some work that deko3d lets overlap. Each of
these waits costs time.

| Key | Values | What it does |
|---|---|---|
| `gpu_compute_wait` | `off`, `on`, `alternate`, `draws` | A draw, dispatch, event signal or fence waits for the compute work before it when no barrier of the game's did. `draws` leaves dispatches out: `on` took Zelda's frames from about 50 to 110 ms (EVT135). |
| `gpu_cond_wait` | `off`, `on`, `needed`, `stores` | The first draw or clear under a condition of the game's (conditional rendering) waits for the work before it, so the counters it compares have landed. `needed`: only when they may have been written since the last full wait. `stores`: also after draws whose shaders store to memory. |
| `gpu_copy_sync` | `off`, `on` | Each run of copies on the copy engine is fenced against the 3D engine. Without it, a copy can land late, under a draw that reads it (EVT141). |
| `gpu_barrier_l2` | `off`, `on`, `alternate` | Whether a game barrier that invalidates texture or shader caches also flushes the GPU's L2 cache. |
| `gpu_async_submit` | `on`, `off` | Whether the game's submits return once queued, or wait until the graphics thread has run them. |

## Mesh shaders

The Switch 1's GPU has no mesh stage: mesh and task shaders run as compute.
The first two need a pack built by `tools/shaders/o2n_meshbuild.py`.

| Key | Values | What it does |
|---|---|---|
| `gpu_mesh_task_args` | `off`, `on` | The task shader's last workgroup writes the arguments of the mesh dispatch and draw, which drops a small dispatch and a wait for each draw. With a pack from before EVT130, task-fed draws draw nothing. |
| `gpu_mesh_indexed` | `off`, `on` | Mesh triangles are drawn with an index buffer, so the vertex shader runs about once a vertex. Needs a pack built with `--indexed-vs`; other shaders stay unindexed. |
| `gpu_mesh_cond` | `off`, `on` | A task-fed mesh draw that the game's condition rejects launches no mesh workgroups; without it, only the last draw is skipped. Needs `gpu_mesh_task_args`. |
| `gpu_mesh_cull` | `off`, `on` | A small shader after each mesh dispatch drops primitives with a vertex at an all-zero or not finite position. The log counts them for each mesh shader. |

## Draws, clears and caches

| Key | Values | What it does |
|---|---|---|
| `gpu_zcull` | `on`, `off` | The GPU's coarse depth culling by screen tile. It does not see what the copy engine writes into a depth target (EVT129). |
| `gpu_depth_equal` | `equal`, `lequal` | The test of draws that test depth equal without writing it. `lequal` drew geometry the game keeps out (EVT144). |
| `gpu_clear_skip` | `on`, `off`, `alternate` | Leaves out a clear that repeats the last one exactly. |
| `gpu_clear_known` | `off`, `probe`, `on` | A clear under a condition on a flag that the same submit already reported 0 is known not to run. `on` sends nothing for it. `probe` leaves the clear out and still sends its condition, so `gpu_black_watch` can tell whether the GPU would have run it. |
| `gpu_bind_cache` | `off`, `on`, `alternate` | A draw sends only the bindings that changed. |
| `gpu_data_invalidate` | `off`, `on`, `alternate` | The runtime's own shader cache invalidations keep the instruction cache, unless shader code was uploaded since the queue's last full one. |
| `gpu_tiled_cache` | `off`, `on`, `alternate` | Whether the game's tiled cache calls reach the GPU. |
| `gpu_max_anisotropy` | none, `1`, `2`, `4`, `8`, `16` | The most anisotropic filtering a sampler gets. It can follow an option: `@<option> 4`. |
| `gpu_ordered_dither` | `keep`, `flat` | Whether dither tables in the shaders stay, or fades switch at half opacity. |

## What the game is told

| Key | Values | What it does |
|---|---|---|
| `game_mode` | `console`, `handheld` | `handheld`: the game keeps its handheld settings when docked too. The runtime's own picture and the clocks still follow the console. |
| `gpu_timestamps` | `ns`, `raw` | The unit of the timestamps in the game's GPU reports: nanoseconds, or the Switch 1's own 614.4 ticks a microsecond. |

## Diagnostics

| Key | Values | What it does |
|---|---|---|
| `gpu_trails` | `on`, `off`, `mesh` | GPU timestamps around every dispatch of the compute queues and after every step of a mesh draw, for the stall report. The compute part makes each dispatch run alone; `mesh` keeps only the mesh part, which waits for nothing. |
| `gpu_black_watch` | `off`, `on` | Reads every frame back at 16x9 in nine places, from the scene to the screen, without waiting. The log names the first place that turned dark. |
| `gpu_bisect`, `gpu_bisect_ms` | shader keys, a phase's length | Leaves out the draws of the listed shaders in phases, to find which one draws something wrong. |
