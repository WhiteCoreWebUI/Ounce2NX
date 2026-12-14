# Fast Fusion

The Switch 2 game, update 262144, on a Switch 1. In progress: expect
frame-rate drops and some visual errors.

Textures are drawn at up to 512 pixels: the first start of a race ran out of
memory with the game's own.

## Settings

The defaults are a tested play setup. Change them in the **Ounce2NX** app in
the homebrew menu.

| Setting | Choices | Default |
|---|---|---|
| Render resolution | see the settings app | 960x540 |
| Lowest resolution | see the settings app | 704x396 |
| Texture size | see the settings app | 512 |
| Large shadow map | 8192 (the game's), 4096, 2048, 1024, 512, Off | Off |
| Ambient occlusion | Game's choice, Off | Off |
| Screen reflections | Game's choice, Half resolution, Off | Off |
| Motion blur | Game's choice, Off | Game's choice |
| Level of detail | Game's choice, Lower, Lowest | Lower |
| Volumetric fog | Game's choice, Lower | Lower |
| Anisotropic filtering | Game's choice, Off | Off |
| Indirect lighting | Game's choice, Half resolution | Half resolution |
| Anti-aliasing | Forced FXAA, Off | Forced FXAA |
| Upscaling | FSR 1, Bilinear, Bilinear + sharpening | Bilinear + sharpening |

## Files

- [profile.ini](profile.ini): title, update and settings defaults
- `patches/`: patches for this update only, and the settings' rows, each with
  a comment
- `asm/`: the source of longer patches

How to set a game up is in the [README](../../README.md#getting-started), and
what each file may hold in [docs/profile.md](../../docs/profile.md).
