# Mario Kart World (experimental, not playable yet)

A profile for **your own dump** of Mario Kart World: the base game 1.0.0
(`versions/0`) or update 1.8.0 (`versions/917504`); the one in use is your
dump's. Nothing of the game is in this repository: the profile holds module
IDs, patch words and offsets only. Another update is refused.

It starts from the research and patches of
[kbdfh98uv/Ounce2NX-MKW](https://github.com/kbdfh98uv/Ounce2NX-MKW) (MIT):
for 1.8.0 the module IDs, the NVN2 API version of the game's SDK, the
offline GameChat camera patches and the worker budget; for 1.0.0 the notes
and patches of its PR #1 (`docs/mkw/contrib-1.0.0`: about 120 console runs
on Ounce2NX v0.1.3, every menu at 12 to 20 fps, no race yet). Thanks to
their authors.

## Offline only

The game is offline here. GameChat always answers "not chatting" with no
room, its local camera images are blank, remote streams and the chat applets
are refused, and the Switch 2 USB camera service is never opened
(`versions/917504/patches/00-offline-camera.ini`). The runtime offers no
online service for this game, and the profile has no switch to turn one on.

## Status

| Step | State |
|---|---|
| 1.0.0: module IDs and patch words | checked against a dump |
| 1.0.0: six cores told (`game_cores = 6`), 4-core job pools, worker wake, pool sync, GPU error handler, render size | ported to v0.1.5 |
| 1.8.0: module IDs | from kbdfh98uv's inventory; not yet checked against a dump here |
| NVN2 API 231.39, SDK 21 pointer setup | ported to v0.1.5 |
| Offline GameChat, blank camera images | ported to v0.1.5 |
| Worker budget (96-thread limit) | ported as is; kbdfh98uv had not run this revision on a console |
| First boot on a Switch 1 (1.0.0) | stopped at the RomFS: 205,781 files did not fit in the runtime heap when built on the console; a pack index of format 2 needs no build (not yet tried on a console) |

## Use

```bash
cp games/local.ini.template games/mario-kart-world/local.ini
# set exefs = /path/to/your/dump/exefs (its romfs beside it)
make game PROFILE=games/mario-kart-world
python3 -I scripts/sdftp.py push-game games/mario-kart-world
```

The RomFS has about 206,000 files: `push-romfs` sends it packed, in parts
below 4 GiB, with an index (format 2) that holds the RomFS metadata, so the
console reads it as it is instead of building it, which does not fit in the
runtime's memory for this game. A pack sent before with an index of format 1
gets only its new index (about 30 MB): run `push-romfs` again, the parts on
the card are checked and kept. See [docs/usage.md](../../docs/usage.md) for the shader pack and the
transfer. `local.ini`, the dump and anything made from it stay out of the
repository.
