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
| `memory_pack` | `off`, `on`, `own` | Whether memory left alone for a while is packed (LZ4) when the process runs short. `own` packs only what the game maps itself, never the lazy heap. With this or any other `memory_pack*` key or `memory_oom_wait`, the RAM compression setting is off for the run, and so are the heap's code-memory aliases and the pinned-fault helper threads (their maps would undo the packing's). Without any of them, packing is off. |
| `memory_pack_steady` | `0`, to 1024 (MiB) | Below that much free memory, packing goes on between the reclaim passes for as long as it finds cold chunks, with at most one pause of some 2.5 ms in a frame. Without it, one stage runs every 2 s and packs 8 to 9 MiB. |
| `memory_pack_card` | `0`, 64 to 1024 (MiB) | Packed chunks are also written to `sdmc:/switch/ounce2nx/memory-pack.bin`, a file of that size, while the game plays. Chunks that do not compress go there whole, as long as an eighth of the file is free for the others; without this key they stay in memory. When less than 256 MiB is free, or a map finds no memory, the RAM copies go at once. A chunk that is needed again is read back from the card and checked against its hash. At boot a pattern is written and read back; if it comes back wrong, the card is not used. Then a few chunks go the whole way to the card and back through the exception entry (see `memory_oom_wait`). At 0 the file of an earlier run is deleted. |
| `memory_pack_card_below` | `0`, 96 to 1024 (MiB) | In play, the file of `memory_pack_card` is written, and the RAM copies go, only while less than this is free, up to 64 MiB above it. While a scene loads or a map finds no memory, the limits of `memory_pack_card` hold. At 0 the file is written ahead of need all the time; a slow write then holds up the game's own reads from the card (3.6 s in EVT174). |
| `memory_pack_burst` | `off`, `on`, `urgent`, `auto` | While the free memory falls fast below 256 MiB, a map found none, or less than 96 MiB is free, packing goes on without rests and takes a chunk as cold after 1 to 2 s instead of 5. A chunk that came back waits 6 s for each time it did, instead of 30 s or more. Its reading runs above the game's threads, on cores 1 and 2. `urgent` leaves out the third case: under 96 MiB free alone, only the steady and the graphics service's packing run, with the usual ages. A game that sits under 96 MiB in plain play then packs less memory it touches again soon (Zelda's EVT210 runs: about half of all packed chunks came back by touch), but has less free memory. `auto` keeps the first two cases and decides the third by what packing cost lately (`o2n/packpolicy.h`): while many chunks packed in the last 30 s come back, or card reads take 15% of the time or more, no burst there and the steady packing takes a chunk as cold after 10 s; otherwise a gentle burst, with the usual ages and back-offs, up to 160 MiB free, at a low priority down to 64 MiB free, and the card's copies go by `memory_pack_card_below`. For a minute after a map found no memory it is `on`. A line `memory packing policy:` every 10 s tells what it saw and did. |
| `memory_oom_wait` | `0`, to 120 (seconds) | How long a thread that finds no memory waits for some to be given back. It waits outside the exception, so it holds up no other thread's fault. At 0 it waits 2 s inside it, and then the game crashes. With this or `memory_pack_card` on, a boot self-test sends faults through that path. If it finds something wrong, both are off for the run. If a start dies in it, the file `sdmc:/switch/ounce2nx/memory-pack.test` stays, and later starts of the same build leave both off; delete the file to test again. |
| `memory_game_budget_mib` | `0`, 512 to 16384 | What the game may map itself before it is told that no memory is free. A game that keeps old scenes until little is free then drops them in time. Nothing is refused, and it starts once the game has mapped 256 MiB, after it sized its heaps. Without it, what is packed or given back looks free to the game (EVT172 ran out of memory that way). |
| `gpu_mesh_thin` | a number n from 2 to 255, then mesh shader keys (16 hex digits); lines add up, 64 keys at most | The listed mesh shaders draw one of every n of their mesh workgroups: the runtime gives 256 / n in mesh parameter 7 (bits 8-15) and the mesh wrapper (`tools/shaders/o2n_mesh.py`) runs the body only where the low byte of a hash of the workgroup (its task and its number among the task's, or its number in the draw) is below it. The others draw nothing. Sparser grass, leaves or rain for less GPU time; a shader and its depth twin need the same n, or the pre-pass leaves holes. Only modules built since EVT192 read it (`tools/shaders/o2n_shbuild.py` builds them). Zelda: EVT192. |
| `gpu_skip_shadow` | `off`, `on`, or up to 4 sizes (64 to 8192) | Leaves out every draw and mesh draw into a depth-only render target that is square and of one of the sizes given (`on`: 512 pixels or more on a side): a shadow map. The game's clears of it still run, so nothing is in shadow. Zelda's shadow maps are 1000x1000; with `on` (EVT196) its square 1600x1600 and 512 to 518 depth targets went too, and water and trees went missing, so its profile gives `1000` (EVT197). Its 256x144 and 284x160 depth passes are not square and stay. Most shadow casters use the shaders that also draw the scene, so `gpu_skip` cannot leave out their shadows alone. The log counts what was left out on each frame pacing report. Zelda: EVT196. |
| `gpu_skip` | `[@<option>]` then shader keys, 16 hex digits, up to 64 over several lines | Leaves out every draw, dispatch and (since EVT183) mesh draw whose shaders include one of these; a mesh draw is matched by its mesh or task shader. Upstream made it a diagnostic; Zelda uses it to leave out its plants (EVT183). A line with `@<option>` (an option declared above it) counts only while that option is on, so a game option row can leave work out (Zelda's Volumetric fog and Tree leaves rows). The log counts what was left out on each frame pacing report. |
| `memory_used_trim_mib` | `0`, to 64 | With lazy memory, the used and the total memory the game is told of are that much lower; the free memory it sees stays the same. Zelda stops at boot (svcBreak at sdk+0x1a5560, from its own memory check) once the used memory it is told passes about 250 MiB. Upstream 0.1.5's runtime holds 7 MiB more than before, so Zelda's profile sets 8 (EVT182). |
| `memory_reserve_mib` | `0`, to 256 | Holds that much from the first frame on. When a map finds no memory, 16 MiB of it goes back at once, before any reclaim pass. |
| `memory_backoff_ms` | `0`, to 60000 | Stops packing, and the graphics service's own reclaim passes, for that long after they find under 1 MiB. Those passes are also what makes room: with 2000, Zelda ran out of memory (EVT158). |
| `gpu_map_headroom_mib`, `gpu_map_small_headroom_mib` | `128`, 0 to 1024 | The memory left free for the game when lazy memory is mapped for the GPU, for any map and for maps of 1 MiB or less. Lower values take the room packing needs (EVT158). |
| `gpu_map_quick` | `off`, `on` | A GPU map of new lazy memory that would cut into `gpu_map_headroom_mib` is made at once when it is at most a quarter of that headroom and leaves 4 MiB free, instead of after the graphics service's own reclaim pass and 100 ms of waits, at the end of which it takes the same memory. Those waits hold the graphics service thread, so every other graphics call waits too: in Zelda's EVT210 they were most of the long frames' "pool range" and "texture init" time. |
| `gpu_map_buffer_headroom_mib` | `0`, to 1024 | A buffer whose 2 MiB window finds no room gets a block over its own 256 KiB grains while that many MiB stay free (256 blocks at most). Without it, such a buffer reads a stand-in block. |
| `gpu_pool_parts` | none, 16 to 4096 (MiB) | A lazy memory pool of at least this size whose address the game asks for gets GPU blocks only where it is used, not one over the whole pool. |
| `gpu_pool_share_kib` | `0`, 128 to 4096 (a power of two) | Pools of 64 KiB or less share one GPU block per aligned window of that size. Each block takes about 1 ms to make and some 1.5 KiB of the GPU driver's memory. |
| `gpu_cached_pools` | `uncached`, `cached` | How the CPU sees the GPU blocks over the game's CPU-cached pools. |
| `gpu_readback_cached` | `off`, `on` | A CPU-cached pool filled by one texture copy (1 MiB or more) becomes cached for the CPU once the thread that made the copy has waited for the queue. For games that make a pool for each picture they read back: Zelda packs its save picture from one (EVT168). |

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
| `caller_priority` | `current`, `own` | The priority a game thread gets back after it waited for the graphics thread, during which it runs a step higher. `current`: the one it ran at when the wait began. If that was another thread's (a lock both use), it stays for good, and low workers climb to the frame threads' priority. `own`: the one the game gave it (EVT168). |

## Mesh shaders

The Switch 1's GPU has no mesh stage: mesh and task shaders run as compute.
The first two need a pack built by `tools/shaders/o2n_meshbuild.py`.

| Key | Values | What it does |
|---|---|---|
| `gpu_mesh_task_args` | `off`, `on` | The task shader's last workgroup writes the arguments of the mesh dispatch and draw, which drops a small dispatch and a wait for each draw. With a pack from before EVT130, task-fed draws draw nothing. |
| `gpu_mesh_indexed` | `off`, `on` | Mesh triangles are drawn with an index buffer, so the vertex shader runs about once a vertex. Needs a pack built with `--indexed-vs`; other shaders stay unindexed. |
| `gpu_mesh_cond` | `off`, `on` | A task-fed mesh draw that the game's condition rejects launches no mesh workgroups; without it, only the last draw is skipped. Needs `gpu_mesh_task_args`. |
| `gpu_mesh_cond_ind` | `off`, `on`, `alternate` | The same for indirect mesh draws without a task shader: the room meshfix clamps the game's count with is pushed under the game's condition, so a rejected draw runs one mesh workgroup instead of all of them (alone and in batches). `alternate` switches with every summary. The log counts the draws held back, the ones that ran everything with it off, and of those read back, how many the condition let go. |
| `gpu_mesh_empty_skip` | `off`, `on`, `alternate` | An indirect mesh draw without a task shader that has no workgroup to run (its record's count 0, or held back by `gpu_mesh_cond_ind`) still runs one, as a dispatch of none is not known to be safe, and that one ran the whole mesh body. With this on, meshfix gives it `gpu_mesh_thin`'s byte 1, so it skips the body (255 workgroup numbers in 256, 0 to 11 among them) and writes unused primitives only. Modules built before `gpu_mesh_thin` (EVT192) run the body as before. `alternate` switches with every summary; the mesh cost lines show the steps of rejected draws. |
| `gpu_mesh_batch` | `off`, `on`, `alternate` | The compute steps of consecutive mesh draws run together, ahead of the draws: all tasks, one wait, all mesh workgroups, one wait. Without it, each draw waits for the GPU to go idle three or four times. A batch ends at anything that could write what the steps read: a barrier, a dispatch, a copy, a uniform update, new render targets, a draw that stores to memory, a condition whose counters were reported inside the batch. Task-fed draws need `gpu_mesh_task_args`. The log gives the batches' sizes, what ended them, and the GPU time of each step in and out of them (EVT168). |
| `gpu_mesh_batch_ind` | `off`, `on`, `alternate` | WhiteCoreWebUI's. With `gpu_mesh_batch`, indirect mesh draws join the batches too instead of running alone: their meshfix runs go into a step of their own after the pushes, one full wait for all of them. Each takes the mesh ring room of its largest count, so a batch holds only a few. The log counts the indirect draws batched. |
| `gpu_mesh_batch_tasks` | shader keys, 32 at most | The task shaders that launch at most one mesh workgroup a thread. Their batched draws take that much of the mesh ring, others half of it. The log names a listed one that launches more. |
| `gpu_mesh_hidden` | `off`, `on`, `alternate` | The listed mesh shaders work out light and texture coordinates only for vertices of triangles that may show a pixel, in draws that test for equal depth and write none. The runtime copies the depth buffer once for them; a hidden vertex goes outside the screen. Needs a pack with those shaders built by `o2n_meshbuild.py --skip-hidden=<list>`; others ignore it. The log counts the draws and the copies (EVT177). |
| `gpu_mesh_hidden_shaders` | shader keys, 32 at most | The mesh shaders `gpu_mesh_hidden` is for. |
| `gpu_mesh_light` | `off`, `on`, `alternate` | With `gpu_mesh_hidden`: its mesh shaders only note the vertices that are seen, and a second dispatch works out the light of those alone. The GPU runs 32 threads together, so in one step each group waits for its slowest. Needs a fix pack built with `o2n_meshbuild.py --light-step` (EVT178); **never turn it on with an older one**. `alternate` switches with every summary in the log, which tells the two apart (EVT179). |
| `tex_bind_convert` | `off`, `on` | Textures the game writes itself after setting them up, and never reports with a flush, are put in the Switch 1's byte order when a command binds them. Without it their picture comes out in stripes (found by WhiteCoreWebUI in this port's forest, EVT178). |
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
| `gpu_light_cap` | `off`, `count`, 1 to 64, `<n> alternate` | The most clustered lights a pixel takes in Zelda's light loop; lights past it go dark where more overlap. `count` changes nothing and logs how many lights the clusters hold, once a summary. |
| `gpu_ordered_dither` | `keep`, `flat` | Whether dither tables in the shaders stay, or fades switch at half opacity. |
| `gpu_fog_grid` | `off`, 50 to 90 (per cent), `alternate` | Zelda fills three-dimensional fog textures on its compute queue every frame, over a grid whose scale is in two of its constant buffers. This writes a smaller scale into both, that percentage of the game's each way; the shaders, dispatches and textures stay as they are. At 70, the fog passes work on a third of the cells. `alternate`: 70 and the game's own grid in turns. If the two buffers do not agree, the game's own grid stays. |
| `gpu_fog_light_half` | `off`, `on`, `quarter` | WhiteCoreWebUI's. The light step of Zelda's volumetric fog (four shaders: the haze is fog lit by it, and leaves, particles and the fog's full-screen draw read its grid) runs in every other frame, or in one frame of four. The frames between keep the grids of the last run; after a gap of more frames it runs at once. |
| `gpu_flow_half` | `off`, `on`, `quarter` | Zelda moves a map of low mist around the player every frame. Five of its compute passes make the mist's velocity, which is never seen itself; `on` runs them in every other frame, `quarter` in one frame of four. The passes that make the visible map run in every frame. |

## What the game is told

| Key | Values | What it does |
|---|---|---|
| `game_mode` | `console`, `handheld` | `handheld`: the game keeps its handheld settings when docked too. The runtime's own picture and the clocks still follow the console. With `handheld` it wins over the settings' **Console mode** (`console_mode`, v0.1.6), which then changes nothing for the game; `console` (or no line) leaves that setting in charge. |
| `gpu_probe_every` | `1`, to 60, above 1 also followed by `alternate` | The game draws a face of its environment map (the scene around the camera, for reflections and ambient light) in one frame of that many, so the light follows later. A whole map at a scene change stays. Needs a `cube_faces` line ([profile.md](profile.md#how-often-an-environment-map-is-drawn)). |
| `gpu_timestamps` | `ns`, `raw` | The unit of the timestamps in the game's GPU reports: nanoseconds, or the Switch 1's own 614.4 ticks a microsecond. |

## Diagnostics

| Key | Values | What it does |
|---|---|---|
| `gpu_trails` | `on`, `off`, `mesh` | GPU timestamps around every dispatch of the compute queues and after every step of a mesh draw, for the stall report. The compute part makes each dispatch run alone; `mesh` keeps only the mesh part, which waits for nothing. With the mesh part on, each summary also has the mesh cost lines: the mesh draws' GPU time a frame (alone: compute steps and draws; in batches: the batches' steps and the draws), the mesh workgroups that ran, the mesh draws under the game's condition and how many it rejected; then the eight mesh shaders that took most, each with its registers, local (spill) bytes, threads, shared memory, code size and the warps an SM can hold of it (an estimate for the Switch 1's GPU), its draws and workgroups a frame alone and in batches, the GPU time of its steps alone (and per workgroup) and of its draws. |
| `gpu_black_watch` | `off`, `on` | Reads every frame back at 16x9 in nine places, from the scene to the screen, without waiting. The log names the first place that turned dark. |
| `gpu_queue_times` | `off`, `on` | In the timed frames, GPU timestamps on every queue: the log says what filled each pass (draws, copies, waits, or another queue's turn) and what each of the compute queue's effects took. |
| `gpu_draw_timing` | `off`, `on` | One frame in 150 is timed draw by draw, and each summary lists the shader pairs and the passes by GPU time, with vertices, pixels and the draws behind a wait; mesh draws apart. Those frames run slower. |
| `gpu_bisect`, `gpu_bisect_ms` | shader keys, a phase's length | Leaves out the draws of the listed shaders in phases, to find which one draws something wrong. |
