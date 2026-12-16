# Mario Kart World (experimental, not playable yet)

A profile for **your own dump** of Mario Kart World, update 1.8.0
(`917504`). Nothing of the game is in this repository: the profile holds
module IDs, patch words and offsets only. Another update is refused.

It starts from the research and patches of
[kbdfh98uv/Ounce2NX-MKW](https://github.com/kbdfh98uv/Ounce2NX-MKW) (MIT):
the module IDs, the NVN2 API version of the game's SDK, the offline GameChat
camera patches and the worker budget. Thanks to its author.

## Offline only

The game is offline here. GameChat always answers "not chatting" with no
room, its local camera images are blank, remote streams and the chat applets
are refused, and the Switch 2 USB camera service is never opened
(`versions/917504/patches/00-offline-camera.ini`). The runtime offers no
online service for this game, and the profile has no switch to turn one on.

## Status

| Step | State |
|---|---|
| Profile and module IDs | from kbdfh98uv's 1.8.0 inventory; not yet checked against a dump here |
| NVN2 API 231.39, SDK 21 pointer setup | ported to v0.1.5 |
| Offline GameChat, blank camera images | ported to v0.1.5 |
| Worker budget (96-thread limit) | ported as is; kbdfh98uv had not run this revision on a console |
| First boot on a Switch 1 | not yet |

## Use

```bash
cp games/local.ini.template games/mario-kart-world/local.ini
# set exefs = /path/to/your/dump/updates/917504/exefs (its romfs beside it)
make game PROFILE=games/mario-kart-world
python3 -I scripts/sdftp.py push-game games/mario-kart-world
```

See [docs/usage.md](../../docs/usage.md) for the shader pack and the
transfer. `local.ini`, the dump and anything made from it stay out of the
repository.
