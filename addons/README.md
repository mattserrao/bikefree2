# addons/

Third-party plugins are **installed, not committed**: they ship native binaries (`.dylib`,
`.framework`, `.so`). Install them at their pinned versions with

```sh
tools/install_addons.sh
```

| Folder | Plugin | Pin |
| --- | --- | --- |
| `gdble/` | [GDBLE](https://github.com/Fantety/GDBLE) 0.6.0 — Bluetooth LE | commit `ecae959` |
| `terrain_3d/` | [Terrain3D](https://github.com/TokisanGames/Terrain3D) 1.1.0 | release zip, sha256 `51b78bc7…` |
| `road-generator/` | [Godot Road Generator](https://github.com/TheDuckCow/godot-road-generator) 0.9.5 | commit `7cbefde` |
| `sky_3d/` | [Sky3D](https://github.com/TokisanGames/Sky3D) 2.1.0 | commit `6e151bc` |

Each installed folder gets a `.pinned` file naming its source. Our own editor plugins, if any,
go in `addons/bf_*` and are committed.
