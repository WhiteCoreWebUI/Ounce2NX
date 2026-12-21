# Command line

The desktop app ([gui.md](gui.md)) does all of this for you. These are the
same steps by hand, for a build from source ([building.md](building.md)).
Run `source scripts/env.sh` first in every new shell.

## Set up a game

A dump is a folder with `exefs` and `romfs` side by side, for example
`<dump>/updates/<version>/exefs` and `<dump>/updates/<version>/romfs`.

For a game that already has a profile in `games/`:

```bash
cp games/local.ini.template games/<folder>/local.ini
# edit it: exefs = <dump>/updates/<version>/exefs
```

The dump must be the update the profile names (`version` in
`games/<folder>/profile.ini`, or a folder in `versions/` for a game made
for several updates); another one is refused.

For a game without a profile:

```bash
python3 -I scripts/pack-game.py new <dump>/updates/<version>/exefs "<Name>" <folder>
```

Then build the title and copy everything:

```bash
make game PROFILE=games/<folder>                  # build/games/<Name>.nsp
python3 -I scripts/sdftp.py push-settings         # the settings app
python3 -I scripts/sdftp.py push-game games/<folder>
python3 -I scripts/sdftp.py push-romfs games/<folder>
```

Install `sdmc:/switch/ounce2nx/install/<Name>.nsp` with your NSP installer.
Without a shader pack the game runs but draws nothing.

### A dump in a NUP file

```bash
python3 -I tools/host/o2n_nup.py info <game>.nup
python3 -I tools/host/o2n_nup.py extract <game>.nup <dump> [--version <version>]
```

`extract` writes one update (the newest by default; `0` is the base game) to
`<dump>/updates/<version>/`, and the game's DLC in the file to
`<dump>/dlc/<id>/<version>/romfs`. A file with two programs gives the
Switch 2 one; `--title-id` picks another. zstd needs Python 3.14 or the
`backports.zstd` package (the extractor's Python from `make shader-tools`
has it).

### DLC

DLC dumps go in `dlc/` of the dump folder (`<dump>/dlc/<id>/<version>/romfs`,
as `extract` writes them), or in another folder that `dlc` in `local.ini`
names. To copy them:

```bash
python3 -I scripts/sdftp.py push-dlc games/<folder>
```

The IDs in `local.ini`'s `dlc_off` (separated by spaces) are not copied.
The settings app turns each DLC on or off. Use only DLC you own, dumped
from your console.

## Shader pack

The Switch 1 GPU cannot run Switch 2 shaders, so each one is translated
ahead of time into the game's shader pack. The time, disk space and memory
this takes depend on the game. Keep the outputs outside the checkout.

1. Games that load code at run time (such as Mario Tennis Fever) keep
   shaders in those modules. Start the game once on the console, wait a
   minute, close it, then:

   ```bash
   python3 -I scripts/sdftp.py pull-modules games/<folder>
   ```

   The modules land in `modules/` next to the dump's `exefs`. Fetch them
   again after a game update.

2. Extract the shaders:

   ```bash
   external/shader-venv/bin/python3 -I tools/shaders/o2n_shextract.py \
       <dump>/updates/<version>/exefs <dump>/updates/<version>/romfs <extract dir>
   ```

   With DLC, put `--romfs dlc<index>=<dump>/dlc/<id>/<version>/romfs`
   before the folders for each one (`dlc2` for an ID ending in `002`), so a
   DLC turned on later needs no new pack.

3. Translate, compile and pack them:

   ```bash
   python3 -I tools/shaders/o2n_shbuild.py --profile games/<folder> \
       --pack <pack dir>/shaders.pack <extract dir> <work dir>
   ```

   This one step makes the whole pack the game needs, the desktop app's
   **Shader pack** step too: what a game needs beyond the defaults is in
   its profile's `shaders.ini`, which the build reads. For Ocarina of
   Time ([games/oot-test/shaders.ini](../games/oot-test/shaders.ini)) that is
   its task and mesh shaders in the forms the runtime draws with, a cap
   on the scratch memory the pack asks for (without it the game stops at
   boot), and fewer registers for its dearest pixel shaders. Task and mesh
   shaders go to `<work dir>/mesh/`; a rerun keeps them while nothing they
   come from changed.

   A rerun continues where it stopped. Options: `-j N` processes at once
   (default: every CPU thread but two), `--mem-gib N` memory for compiles
   (default: the free memory minus 2 GiB), `--best-of-two` builds each shader a second way
   and keeps the better one (much slower, very small gain). Shaders that
   failed are listed in `<work dir>/failed.txt`.

   After a new uam (a new version of Ounce2NX), a rerun compiles only the
   shaders the new uam changes, plus the ones that failed.
   [`tools/shaders/uam/changes.json`](../tools/shaders/uam/changes.json)
   lists, for each uam version, which shaders it can change. With
   `--fix-pack`, a rerun writes only the shaders that differ from the pack
   already there, to `shaders.fix.pack` next to it, and leaves the pack as
   it is. The fix pack holds every change since the pack was written. Once
   the changes pass a quarter of the pack, the whole pack is written again
   and the fix pack removed. Without `--fix-pack`, the whole pack is written
   and a fix pack next to it removed.

   Each build writes `shaders.uam.json` next to the pack: which uam built
   it. The desktop app uses it to tell when a pack chosen by hand needs
   building again.

4. Set `shader_pack = <pack dir>/shaders.pack` in `games/<folder>/local.ini`
   and copy it:

   ```bash
   python3 -I scripts/sdftp.py push-pack games/<folder>
   ```

A shader pack holds code made from your dump. Do not share it.

## Movies

Some games ship movies larger than the Switch 1 can decode smoothly. This
re-encodes them to at most 1280x720 (needs `ffmpeg` with libvpx):

```bash
python3 -I tools/host/o2n_movies.py --list <dump>/updates/<version>/romfs <work dir>
python3 -I tools/host/o2n_movies.py [--max 960x540] [--fps 30] \
    <dump>/updates/<version>/romfs <work dir>     # writes <work dir>/movies.pack
```

For a game that loads code at run time, fetch its modules first (as for the
shader pack). Set `movie_pack = <work dir>/movies.pack` in `local.ini`, then
run `sdftp.py push-movies games/<folder>`.

## Large games

A game with more files than the runtime lists at boot, or that needs
smaller textures and models to fit in memory, runs from one prepared image
of its RomFS instead of the loose files. Its profile then has a
`romfs.ini`; see [romfs.md](romfs.md). `push-romfs` is not used for it.

## Copying to the console

`scripts/sdftp.py` writes only under `sdmc:/switch/ounce2nx/`. It uses FTP
by default (`O2N_FTP_HOST` in `.env`). Put `--via usb` before the command for
the console's USB file transfer app (needs `gio` and gvfs-mtp), or
`--via <folder>` for a card reader. A copy that stopped can be run again.

| Command | What it does |
|---|---|
| `push-game <profile>` | the game's code, `game.ini`, shader pack, movie pack and title |
| `push-romfs <profile>` | the game's data (only what differs) |
| `push-dlc <profile>` | the game's DLC (only what differs) |
| `push-nsp <profile>` | the title only |
| `push-pack <profile>` | the shader pack only (with its fix pack; unchanged files are skipped) |
| `push-movies <profile>` | the movie pack only |
| `push-ini <profile>` | the game's `game.ini` only (after a profile change) |
| `push-settings` | the settings app |
| `pull-modules <profile>` | the modules the runtime saved |
| `pull-logs [dir] [--game <profile>]` | the logs, into `private/logs/` by default |
| `ls [path]`, `rm <path>` | list or delete under `sdmc:/switch/ounce2nx/` |
| `rm-game <profile> <part> ... [--yes]` | delete parts of a game on the card, or `all` (lists only without `--yes`) |

After a new title (`push-nsp`), install it again. Settings and save data
stay as long as the title ID stays the same.

## Copying by hand

The simplest way without Wi-Fi or USB: put the SD card in a card reader and
let the tools copy to it. In the desktop app choose **SD card folder** on
the **Console** page; on the command line put `--via <card folder>` before each
`sdftp.py` command.

To copy every file yourself, first write the game's `game.ini` (needs no
console):

```bash
python3 -I scripts/sdftp.py write-ini games/<folder> build/game.ini
```

Then copy these to the SD card. `<folder>` is the `folder` key in the
game's `profile.ini`; `<version>` is the dump's update number, such as
`655360` (a base game dump goes into `base/` instead of
`updates/<version>/`).

| On the PC | On the SD card |
|---|---|
| `build/Ounce2NX.nro` | `/switch/ounce2nx/Ounce2NX.nro` |
| `build/games/<Name>.nsp` | `/switch/ounce2nx/install/<Name>.nsp` |
| `build/game.ini` (written above) | `/switch/ounce2nx/games/<folder>/game.ini` |
| from `<dump>/updates/<version>/exefs/`: `main`, `main.npdm`, `rtld`, `sdk` and `subsdk0` to `subsdk9` (those there) | `/switch/ounce2nx/games/<folder>/updates/<version>/exefs/` |
| everything in `<dump>/updates/<version>/romfs/` | `/switch/ounce2nx/games/<folder>/updates/<version>/romfs/` |
| a DLC: everything in `<dump>/dlc/<id>/<version>/romfs/` | `/switch/ounce2nx/games/<folder>/dlc/<id>/romfs/` |
| `shaders.pack` and its parts `shaders.1.pack`, `shaders.2.pack`, ... | `/switch/ounce2nx/games/<folder>/` |
| `movies.pack` (if you made one) | `/switch/ounce2nx/games/<folder>/movies.pack` |

A pack built by the desktop app is in `packs/<folder>/` of the output folder
you chose, or else in the game's work folder (the Shader pack step names
it). Titles are in `titles/` of the output folder, or else `build/games/`.
The AppImage's checkout, with `build/` and `scripts/`, is in
`~/.local/share/ounce2nx/checkouts/`.

FAT32 cannot store a file of 4 GiB or more. Put such a RomFS file on the
card as a folder `<name>.o2n-parts` holding parts `0`, `1`, ... of
4294901760 bytes each (the last one shorter), at most 10 parts with the
command below. The game sees them as one file:

```bash
mkdir "<name>.o2n-parts"
split -b 4294901760 -d -a 1 "<name>" "<name>.o2n-parts/"
```

Then install `/switch/ounce2nx/install/<Name>.nsp` with your NSP installer.

The other direction, also by hand:

- Game modules (for the shader pack): copy
  `/switch/ounce2nx/games/<folder>/modules/*.nro` from the card into
  `<dump>/updates/<version>/modules/`.
- Logs: `/switch/ounce2nx/games/<folder>/logs/` (each game's own).

## Settings app

Start **Ounce2NX** from the homebrew menu. It lists the games; each has
**Graphics**, **Game options**, **Console**, **Extras**,
**Troubleshooting**, **Version and DLC** and **Details**. A change applies
at the game's next start. It does not start games: each game starts from
the home screen.

**Game options** holds each game's own rows, such as **Texture detail**
(how sharp textures are, lower leaves more memory free) and the sizes of
its shadow maps.

**Settings per mode**, at the top of **Graphics**, gives handheld,
charging and docked their own settings, as sys-clk's profiles do. With it
on, **Settings for** picks **Handheld**, **Handheld (charging)**,
**Handheld (USB charger)**, **Handheld (official charger)** or **Docked**,
and the FPS limit, resolution, upscaling, texture size and game option rows
show and change that profile's settings. Its note says what a profile
without settings of its own uses instead. The game switches when the
console is docked or a charger goes in or out; a row whose choice cannot
switch while the game runs says "Applies at the next start in handheld
mode" (or on a USB charger, and so on). The other rows hold for every
profile. Turning it off drops all of them
([Settings per mode](#settings-per-mode-handheld-charging-and-docked)).

**Console** has **Console mode**, the mode the game is told: **Handheld**
(the default), **Docked** or **Auto** (the console's own). With Handheld, a
docked console shows the game as in handheld mode, scaled to the TV.
**Language** picks the language the game is told: **Game's default** or
one of the system's languages, such as **English (US) - en-US** or
**Portuguese (Brazil) - pt-BR**. Game's default is the language the game's
profile sets (`language` in its `game.ini`), else the console's own. The
note under the row says which language is in effect and where it comes
from (game.ini or the console). It holds for every mode and applies at the
next start.
**Performance profile** picks the clocks in handheld mode, shown by the
system's name and number, such as
**Cpu1020MhzGpu460MhzEmc1600Mhz (0x92220007)**.

**Version and DLC** shows when the SD card holds more than one version of
the game, or a DLC. **Game version** picks the version that starts. Back up
your save first: a save played on a newer version may not load on an older
one. Each DLC row turns that DLC on or off.

**System** shows the last run's result and **HOME menu cache**: after a new
icon, name or version, press **Check cache**, empty the cache and restart
the console. **Delete logs** deletes the logs of every game.

**Reset to defaults** on a game's page sets all of its settings back to
their defaults: it deletes the game's `settings.ini`, so the game starts as
after a fresh install.

**Remove** at the bottom of a game's page deletes the game's files on the
SD card. **Remove files** lets you pick parts: game data, each version of
the game other than the one that starts, each DLC, game code, shader pack,
shader fix pack, movie pack, logs, settings, and the title file in
`install/`. **Uninstall game** deletes all of them. Then delete the
installed title in System Settings > Data Management.

The settings are saved per game in
`sdmc:/switch/ounce2nx/games/<folder>/settings.ini`
(`config/settings.ini.example`):

| Setting | Values | Meaning |
|---|---|---|
| `render` | `1280x720` or a smaller 16:9 size | the size the game draws at |
| `upscaling` | `none` or one of the game's methods | how a smaller picture is brought to 1280x720 |
| `fps_limit` | `off`, `20` to `60` | the highest frame rate (default 30) |
| `dynamic` | `off`, `on` | lower the resolution when the game cannot hold the limit |
| `dynamic_floor` | a size below `render` | how far dynamic resolution may go |
| `texture_size` | `full`, `2048`, `1024`, `512`, `256`, `128` | the largest texture size; smaller saves memory |
| `fourth_core` | `off`, `service`, `on` | use the console's fourth core: `service` for Ounce2NX's graphics thread, `on` also for game threads that ask for it |
| `ram_compression` | `off`, `on` | when memory runs short, pack away memory the game is not using |
| `console_mode` | `handheld`, `docked`, `auto` | the mode the game is told (default `handheld`) |
| `language` | `game` or a language code: `ja`, `en-US`, `fr`, `de`, `it`, `es`, `zh-CN`, `ko`, `nl`, `pt`, `ru`, `zh-TW`, `en-GB`, `fr-CA`, `es-419`, `zh-Hans`, `zh-Hant`, `pt-BR` | the language the game is told, over `game.ini`'s `language`; `game` or no line: `game.ini`'s, else the console's. A bad value is logged and ignored |
| `performance_profile` | `0x92220007`, `0x92220008`, `0x00020004`, `0x00010000` | the clocks in handheld mode (default `0x92220007`) |
| `option` | `<name> on` or `<name> off` | one of the game's options |
| `overlay` | `off`, `on` | a status strip at the bottom of the screen |
| `video_capture` | `off`, `on` | allow video recording (sets 96 MiB aside) |
| `log_level` | `off`, `error`, `info`, `debug`, `trace` | how much goes into the log (default `info`) |
| `diagnostics` | `off`, `on` | rendering dumps; slow, leave off to play |

### Settings per mode (handheld, charging and docked)

After the settings above, `settings.ini` can have sections named after
sys-clk's profiles: `[handheld]`, `[handheld_charging]`,
`[handheld_charging_usb]`, `[handheld_charging_official]` and `[docked]`.
Their lines override the settings above while the console is in that
profile: lighter settings in handheld, more on a charger, everything on
when docked. Every line after a section header belongs to that section, so
the sections come last. The settings app writes them (**Settings per
mode**) with only what differs from what the profile falls back to, and
keeps them when it saves the file.

The console's profile is picked as sys-clk does: docked in the dock;
otherwise by the charger the system reports: the official charger (enough
power) is `handheld_charging_official`, a lower-power USB-PD charger is
`handheld_charging_usb`, no charger (or one the console cannot use) is
`handheld`. Docked is the console's real mode, whatever `console_mode`
tells the game. A setting a profile's section does not have falls back, as
in sys-clk: `handheld_charging_usb` and `handheld_charging_official` to
`handheld_charging`, that to `handheld`, and `handheld` and `docked` to
the settings above. So `[handheld_charging]` holds for both chargers, and
`[handheld]` also holds while charging unless a charging section changes
it.

A section takes `fps_limit`, `render`, `dynamic`, `dynamic_floor`,
`upscaling`, `texture_size` and `option` lines, with the same values as
above (`language` holds for every profile, so it stays above the
sections). Any other line in a section, a value it does not take, or a section
with another name is written to the log and skipped; the game still starts.
An `option` line for one choice of a group (`fog:off`) replaces the choices
below it for the whole group in that profile.

The game starts with the settings of the profile the console is in. When
the profile changes while the game runs, Ounce2NX switches what it can at
once, between two frames. It sees a dock change when the game asks the
system for the mode again, as games do after it, and a charger change
within about a second (it asks the system once a second, off the graphics
path). If it cannot ask about the charger, the log says so once and only
handheld and docked apply. What switches at once:

- options whose only effect is leaving shaders out (`gpu_skip`), such as
  Zelda's fog and tree leaves;
- `fps_limit`, in games without a present gate, frame steps or
  resolution sites;
- the upscaler, between none and the one the game started with;
- `render`, `dynamic_floor` and `dynamic` in games whose resolution
  Ounce2NX moves itself (live resolution sites), when nothing else about
  the picture changes (`dynamic` only if the game started with it on).

The rest (options that change the game's code, such as Zelda's texture
memory, `texture_size`, resolution sizes written into the game at start)
takes effect at the next start in that profile. The log has one line for
each switch, naming the profile and the charger, with what changed and what
waits for the next start:

```text
mode profile: docked (console docked, official charger (enough power)): [docked] over the base settings; live: gpu_skip 20 shader(s) (was 37), option fog:game, option leaves:game, fps_limit 60; at the next start in this profile: texture_size full
```

Zelda (options only), handheld lighter, leaves back on a charger, docked
everything on:

```ini
render = 960x540
fps_limit = 30
option = fog:game on
option = fog:off off
option = leaves:game on
option = leaves:off off

[handheld]
option = fog:off on
option = leaves:off on
texture_size = 512

[handheld_charging]
option = leaves:off off

[docked]
fps_limit = 60
```

On the official charger this gives fog off and leaves on (from
`[handheld_charging]`), and 512 textures (from `[handheld]`, for the next
start).

Pokopia (resolution sites), a smaller picture and a lower floor in
handheld:

```ini
render = 1280x720
dynamic = on
dynamic_floor = 640x360

[handheld]
render = 960x540
dynamic_floor = 512x288
```

Pokopia writes its sizes into the game's code at start, so a dock change
switches them at the next start; the log says so.

An older Ounce2NX ignores the section headers and reads their lines as
normal settings (the last one wins), so update the runtime and the settings
app together.

## Logs

Logs are on by default. **Log detail** in the game's **Troubleshooting**
settings turns them off or up. Settings saved by an older version keep
them off until it is set to **Normal**. To fetch them:

```bash
python3 -I scripts/sdftp.py pull-logs --game <profile>
```

Each game keeps its logs in `games/<folder>/logs/` on the SD card.
`last.log` is the latest start, `prev.log` the one before.

## ZBIC executables and shader dictionaries

The shader extractor reads ZBIC-compressed NSO segments. On first use it
builds the vendored host decoder with `cc` (Linux or WSL; `build-essential`).
`sdftp.py` prepares a standard uncompressed NSO copy under
`build/prepared-exefs/` before sending it to the console. Segment sizes and
hashes are checked, and the original dump is never changed.

Games with Zstandard shader dictionaries need their original
`romfs/Pack/ZsDic.pack.zs` alongside the rest of RomFS. The extractor loads
those dictionaries and selects the one named by each frame's dictionary ID.
