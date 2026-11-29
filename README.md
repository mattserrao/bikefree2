# bikefree2

Zwift alternative built on open source projects, including Godot, targeting Mac Silicon users.

bikefree2 is the rewrite of [bikefree](https://github.com/mattserrao/bikefree) as a native
Godot 4 app on Metal. It keeps bikefree's ride logic (trainer control, virtual shifting,
workouts, FIT export) and replaces its hand-built three.js world with open-source components:
Terrain3D, Godot Road Generator, Sky3D, OSM2World and more. The target is realistic graphics at a
steady **60 fps on a MacBook Air M4**. See [PLAN.md](PLAN.md).

**Status:** build steps 2–4 — the ride core and the first real map (Howlett Hill, Camillus NY), dressed
with land-cover ground textures, 289k trees and 4,647 buildings.
You can ride routes and workouts with a smart trainer, or with the demo trainer without a bike,
and export .fit files. See PLAN.md for what's done and what's measured.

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

## Ride

1. Quit Zwift, Zwift Companion and the Wahoo app so they don't hold the trainer.
2. Open the app (or press Play, F5). It starts Bluetooth and scans. Pick your trainer, heart-rate
   strap and Zwift Ride and press **Connect**; next time they connect by themselves.
   No bike handy? Turn on **Demo trainer**: a rider at 85 rpm with the trainer holding its targets.
3. Choose the map (Howlett Hill, Camillus NY or Three Rivers, Pittsburgh), what to ride (its route,
   exploring its roads, the demo GPX route, a free ride or a workout; free rides and workouts roll
   through the map), a pacer, your shifting (ERG virtual gears or SIM), Hill feel, units, weight and
   FTP, and press **Ride**. Pedal to start.
4. While riding: **← →** shift, **↑ ↓** grade (free ride) or workout intensity, **A / W / D** turn
   left / go straight / turn right at the next junction when exploring, **Space** pause, **L** lap,
   **Tab** next workout step, **Esc** finish, **I** the frame-budget overlay.
5. Finish with **Esc**: **Save and export .fit** writes the file to `~/Downloads/bikefree2/`, ready
   for Strava or Garmin Connect. Saved rides are listed on the menu with **Export .fit**.

To check the 60 fps budget, press **Benchmark 5 min** (or 60 min) on the menu, or run the app with
`-- --bench 60`: it rides the map's route on the demo trainer and writes a per-second CSV and a
PASS/FAIL report to `~/Downloads/bikefree2/`.

If Play from the editor never asks for Bluetooth, macOS is applying the *editor's* Bluetooth
permission. Export the app instead (next section). The step-1 spike is still in `scenes/spike/`.

## Export and run on your Mac (no developer account)

1. In Godot: **Editor → Manage Export Templates → Download and Install** (4.7.2).
2. **Project → Export → macOS → Export Project**, save to `build/bikefree2.zip`, and unzip it.
   (Or download the `bikefree2-macos` artifact from the latest **macOS app** run on GitHub Actions.)
   The preset builds a universal app, ad-hoc signed, with the Bluetooth permission text in Info.plist.
3. Move `bikefree2.app` to Applications (not Downloads), then open it. The first time, macOS may
   block it: open **System Settings → Privacy & Security** and choose **Open Anyway**.
4. Allow Bluetooth when asked.

## Maps

A map is an area round one ride, built from open data and committed (Terrain3D regions and baked
roads go through Git LFS). Each `maps/<id>/map.json` says what to build (`cny-howlett`,
`pgh-three-rivers`); then:

```sh
python3 tools/make_materials.py                     # once: ambientCG textures → maps/common/
xvfb-run -s "-screen 0 1280x800x24" godot --path . --script res://tools/make_trees.gd   # once: trees + impostors
python3 tools/build_map.py --map cny-howlett        # heights, imagery, land cover, roads, buildings, trees
godot --headless --path . --script res://tools/import_map.gd -- cny-howlett   # → Terrain3D, roads, buildings, trees
```

`build_map.py` needs numpy, scipy, Pillow and rasterio, and duckdb for Overture's footprints
(`pip install numpy scipy pillow rasterio duckdb`).

`import_map.gd` needs Terrain3D's library for the machine (x86_64 Linux or the Mac; there is no
Linux arm64 build). To look at a map without the Mac, render views along its route (software Vulkan
under Xvfb; it also prints draw calls and triangles):

```sh
tools/sw_render.sh --script res://tools/preview_world.gd -- cny-howlett 300 2600 --out /tmp/previews
tools/sw_render.sh --script res://tools/qc_shots.gd -- --out /tmp/qc-new --baseline /tmp/qc-old   # every map, frozen clock
```

(`sw_render.sh` runs Godot under Xvfb on Mesa lavapipe and retries when lavapipe crashes; set
`GODOT` to the Godot binary.)

Sources: OpenStreetMap (© OpenStreetMap contributors, ODbL): roads by way of bikefree's ride graph, and
building footprints; Overture Maps buildings where OSM has none (ODbL); AWS Terrain Tiles (USGS
3DEP); USDA NAIP imagery (USGS The National Map); ESA WorldCover 2021 (CC BY 4.0); ambientCG
materials (CC0). The attribution shows on the menu.

## Tests

```sh
godot --headless --path . --import
godot --headless --path . --script res://tests/run_tests.gd      # unit tests
godot --headless --path . --script res://tests/smoke_plugins.gd  # pinned plugins load
(cd tools/fit && npm install) && node tools/check_fit.mjs \
  ~/.local/share/godot/app_userdata/bikefree2/e2e/quick-spin-20.fit \
  ~/.local/share/godot/app_userdata/bikefree2/e2e/expected.json  # the test ride's .fit, read by Garmin's SDK
```

(On a Mac the user data folder is `~/Library/Application Support/Godot/app_userdata/bikefree2/`.)
CI runs the same on every push and pull request (`.github/workflows/test.yml`).

## Layout

| Path | What |
| --- | --- |
| `src/devices/` | Bluetooth: the hub, the trainer (FTMS), heart rate, Zwift Ride, the demo trainer |
| `src/ride/` | Ride logic ported from bikefree: physics, session, workouts, GPX, recorder, FIT, pacer |
| `src/app/` | Settings, profiles, saved rides (JSON files in the user data folder), the map registry |
| `src/world/` | Map frame, ride graph, explore rides, baked roads, buildings, trees, grass, traffic, rider |
| `src/ui/` | HUD widgets: power bar, minimap |
| `src/perf/` | 60 fps budget, MetalFX upscaling, the **I** overlay; the benchmark |
| `scenes/app/` | The app: menu, ride HUD, summary |
| `scenes/world/` | The 3D ride world: Terrain3D, roads, Sky3D, rider, chase camera |
| `scenes/spike/` | Build step 1: the Bluetooth spike |
| `maps/` | Map data: `source/` graphs, one folder per map, `common/` textures |
| `routes/` | GPX routes |
| `tests/` | Headless tests (`fakes/`, `fixtures/`) |
| `tools/` | Plugin install, map build and import, previews, FIT check |
| `addons/` | Third-party plugins, installed by `tools/install_addons.sh` |

## Credits

Built with [Godot](https://godotengine.org) (MIT), [GDBLE](https://github.com/Fantety/GDBLE) (MIT),
[Terrain3D](https://github.com/TokisanGames/Terrain3D) (MIT),
[Godot Road Generator](https://github.com/TheDuckCow/godot-road-generator) (MIT) and
[Sky3D](https://github.com/TokisanGames/Sky3D) (MIT). Device protocol code is ported from bikefree;
Zwift Ride protocol details come from [BikeControl](https://github.com/jonasbark/swiftcontrol) (MIT).
Map data: © OpenStreetMap contributors (ODbL); Overture Maps Foundation (ODbL); AWS Terrain Tiles (USGS 3DEP); USDA NAIP imagery;
ESA WorldCover 2021 (© ESA WorldCover project, CC BY 4.0). Materials: [ambientCG](https://ambientcg.com) (CC0).
.fit files are checked with Garmin's [FIT SDK](https://developer.garmin.com/fit/) (in tools only).
Not affiliated with Zwift or Wahoo.
