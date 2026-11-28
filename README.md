# bikefree2

Zwift alternative built on open source projects, including Godot, targeting Mac Silicon users.

bikefree2 is the rewrite of [bikefree](https://github.com/mattserrao/bikefree) as a native
Godot 4 app on Metal. It keeps bikefree's ride logic (trainer control, virtual shifting,
workouts, FIT export) and replaces its hand-built three.js world with open-source components:
Terrain3D, Godot Road Generator, Sky3D, OSM2World and more. The target is realistic graphics at a
steady **60 fps on a MacBook Air M4**. See [PLAN.md](PLAN.md).

**Status:** build step 1 — the Bluetooth spike. There is no 3D world yet.

## Requirements

- Apple Silicon Mac (developed for a MacBook Air M4)
- [Godot 4.7.2](https://godotengine.org/download/archive/4.7.2-stable/) (standard build, not .NET)
- A Bluetooth FTMS smart trainer (tested target: Wahoo KICKR CORE 2)
- `git lfs install` once per machine (terrain and model files will use Git LFS)
- No paid Apple developer account

## Set up

```sh
git clone https://github.com/mattserrao/bikefree2
cd bikefree2
tools/install_addons.sh      # GDBLE, Terrain3D, Road Generator, Sky3D at pinned versions
```

Open `project.godot` in Godot 4.7.2.

## Try the Bluetooth spike

1. Quit Zwift, Zwift Companion and the Wahoo app so they don't hold the trainer.
2. Press Play (F5). The spike starts Bluetooth and scans; trainers are marked ★.
3. Pick the trainer and press **Connect**. Power, cadence and speed should update as you pedal.
4. Set an **ERG** target or a **SIM** grade and feel the resistance change.
5. Press **I** for the frame-budget overlay (fps, frame times, draw calls, triangles).

If Play from the editor crashes or never asks for Bluetooth, macOS is applying the *editor's*
Bluetooth permission. Export the app instead (next section) — that is the real test anyway.

## Export and run on your Mac (no developer account)

1. In Godot: **Editor → Manage Export Templates → Download and Install** (4.7.2).
2. **Project → Export → macOS → Export Project**, save to `build/bikefree2.zip`, and unzip it.
   The preset builds a universal app, ad-hoc signed, with the Bluetooth permission text in Info.plist.
3. Move `bikefree2.app` to Applications (not Downloads), then open it. The first time, macOS may
   block it: open **System Settings → Privacy & Security** and choose **Open Anyway**.
4. Allow Bluetooth when asked.

## Tests

```sh
godot --headless --path . --import
godot --headless --path . --script res://tests/run_tests.gd      # unit tests
godot --headless --path . --script res://tests/smoke_plugins.gd  # pinned plugins load
```

CI runs the same on every push and pull request (`.github/workflows/test.yml`).

## Layout

| Path | What |
| --- | --- |
| `src/devices/` | Bluetooth devices: `ftms.gd` (FTMS byte formats), `trainer.gd` (trainer over GDBLE) |
| `src/perf/frame_budget.gd` | 60 fps budget, MetalFX upscaling, the **I** overlay |
| `scenes/spike/` | Build step 1: the Bluetooth spike |
| `tests/` | Headless tests |
| `tools/` | Install and (later) map-build tools |
| `addons/` | Third-party plugins, installed by `tools/install_addons.sh` |

## Credits

Built with [Godot](https://godotengine.org) (MIT), [GDBLE](https://github.com/Fantety/GDBLE) (MIT),
[Terrain3D](https://github.com/TokisanGames/Terrain3D) (MIT),
[Godot Road Generator](https://github.com/TheDuckCow/godot-road-generator) (MIT) and
[Sky3D](https://github.com/TokisanGames/Sky3D) (MIT). Device protocol code is ported from bikefree;
Zwift Ride protocol details come from [BikeControl](https://github.com/jonasbark/swiftcontrol) (MIT).
Not affiliated with Zwift or Wahoo.
