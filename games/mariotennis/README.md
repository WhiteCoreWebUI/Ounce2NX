# Mario Tennis Fever

The Switch 2 game, update 1.1.1 (327680), on a Switch 1. In progress: expect
frame-rate drops and some visual errors.

Textures are drawn at up to 512 pixels: the last trial tower level ran out of
memory with the game's own 2048x2048 ones.

## Settings

The defaults are a tested play setup. Change them in the **Ounce2NX** app in
the homebrew menu.

| Setting | Choices | Default |
|---|---|---|
| Render resolution | see the settings app | 960x540 |
| Lowest resolution | see the settings app | 704x396 |
| Texture size | see the settings app | 512 |
| Large shadow map | 7168 (the game's), 3584, 1792, 896, 448, Off | 896 |
| Nearby shadow map | 1024 (the game's), 768, 512, Off | Off |
| Anti-aliasing | Game's choice, Forced FXAA, Off | Forced FXAA |
| Upscaling | FSR 1, Bilinear, Bilinear + sharpening | Bilinear + sharpening |

## Files

- [profile.ini](profile.ini): title, update and settings defaults
- `patches/`: patches for this update only, and the settings' rows, each with
  a comment

How to set a game up is in the [README](../../README.md#getting-started), and
what each file may hold in [docs/profile.md](../../docs/profile.md).
