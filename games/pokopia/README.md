# Pokopia

The Switch 2 game, update 655360, on a Switch 1. In progress: expect
frame-rate drops and some visual errors.

The engine reserves 7.8 GiB in five arenas. The game gets a 9.5 GiB heap that
is mapped only where it is touched.

## Settings

The defaults are a tested play setup. Change them in the **Ounce2NX** app in
the homebrew menu.

| Setting | Choices | Default |
|---|---|---|
| Render resolution | see the settings app | 960x540 |
| Lowest resolution | see the settings app | 704x396 |
| Texture size | see the settings app | 512 |
| Shadow map | 2048 (the game's), 1024, 512, Off | Off |
| Shadow distance | Game's choice, 3/4, 1/2 | 1/2 |
| Upscaling | FSR 1, Bilinear, Bilinear + sharpening | Bilinear + sharpening |
| Smoother saving | On, Off | On |
| Ambient occlusion | Game's choice, Off | Off |
| Audio filters | Game's code, Faster | Faster |

## Files

- [profile.ini](profile.ini): title, update and settings defaults
- `patches/`: patches for this update only, and the settings' rows, each with
  a comment
- `asm/`: the source of longer patches
- `custom_shaders/`: replacement shaders

How to set a game up is in the [README](../../README.md#getting-started), and
what each file may hold in [docs/profile.md](../../docs/profile.md).
