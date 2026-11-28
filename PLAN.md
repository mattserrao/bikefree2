# bikefree2 — Plan

A free indoor biking app for Apple Silicon Macs, rebuilt on Godot 4 and open-source components.
It keeps bikefree's ride logic and replaces bikefree's hand-built three.js world.

Research behind this plan: [bikefree2 — component research](https://claude.ai/artifact/7u5fsQWyNUaBjKckK6jLJn) (28 Nov 2026).

## Decisions (28 Nov 2026)

- **Engine:** Godot 4, native macOS app on Metal. Not a web app.
- **Platform:** Mac only, Apple Silicon. Target machine: MacBook Air M4.
- **No paid Apple developer account:** ad-hoc signed exports, one-time Gatekeeper "Open Anyway".
- **Worlds:** keep bikefree's real-world generation (OpenStreetMap + elevation + land cover).
- **Carried over from bikefree:** ride logic and devices (physics, shifting, ERG/SIM, workouts, FIT,
  profiles, FTMS / Zwift Ride / HR protocols), ported to GDScript.
- **Look:** realism, within the frame budget on modest hardware.
- **Repo:** new repo (this one); bikefree stays rideable until bikefree2 rides every production map.

## The frame budget (hard requirement)

60 fps on a MacBook Air M4 at the default preset, for a whole ride. Realism is scaled to fit.

| Budget | Target |
| --- | --- |
| Frame time | 16.7 ms average, no frame over 25 ms |
| Draw calls / triangles | Under 600 / 2M (bikefree's budget) |
| Render resolution | MetalFX temporal upscaling, 3D at 75% (`src/perf/frame_budget.gd`) |
| Sustained | Still 60 fps after 60 minutes (the Air has no fan) |
| Streaming | No hitch when crossing map areas |

`run/max_fps=60` caps the app so the Air doesn't run hotter than it needs to. Press **I** for the
overlay; closing it prints a summary line to the log. Every build step's gate includes this budget.

## Pinned versions

Change a pin only with a test on the M4 Air, in `tools/install_addons.sh` and here together.

| Component | Version | Licence |
| --- | --- | --- |
| Godot | 4.7.2-stable (4.8 is in beta; move when stable and the plugins support it) | MIT |
| GDBLE (Bluetooth LE) | 0.6.0 @ `ecae959` | MIT |
| Terrain3D | 1.1.0-stable (Godot 4.5–4.8) | MIT |
| Godot Road Generator | 0.9.5 @ `7cbefde` | MIT |
| Sky3D | 2.1.0 @ `6e151bc` | MIT |

Planned, not yet installed: OSM2World (buildings, LGPL, build-time only), EZ-Tree or Cosmo Tree Gen
(trees), an octahedral impostor baker, Material Maker 1.6 (materials), MPFB 2 in Blender (rider).
Data: OpenStreetMap and Overture buildings (ODbL), AWS Terrain Tiles, USGS NAIP, ESA WorldCover.

## Build order

Each step ends with something you can ride, and its gate includes the frame budget.

### 0 — Repo set-up ✅ *(branch `setup-godot-skeleton`)*
- [x] Godot 4.7.2 project: Metal driver, 60 fps cap, MetalFX upscaling, ASTC + S3TC/BPTC textures
- [x] Git LFS rules for terrain, model, texture and audio files
- [x] Pinned plugin installer (`tools/install_addons.sh`); all four load on 4.7.2
- [x] macOS export preset: universal binary (the official template has no arm64-only one), ad-hoc signing,
      `NSBluetoothAlwaysUsageDescription` in Info.plist
- [x] Headless tests and CI

### 1 — Bluetooth spike *(in progress)*
- [x] FTMS parsers and encoders ported from bikefree (`src/devices/ftms.gd`), with bikefree's test vectors
- [x] Trainer over GDBLE (`src/devices/trainer.gd`): scan, connect, Indoor Bike Data, Cycling Power
      cadence fallback, control point writes one at a time, ERG and SIM, reconnect back-off
- [x] Spike scene: live power, cadence, speed; ERG slider; SIM grade
- [x] On the M4 Air (28 Nov): the exported app starts Bluetooth, scans, finds the KICKR CORE 2 (marked ★),
      connects, and receives Indoor Bike Data (0 W / 0 rpm / 0 km/h at rest)
- [ ] Power and cadence while pedalling; ERG holds a target; SIM changes resistance
- [ ] Play from the editor: Godot.app 4.7.2's Info.plist has no `NSBluetoothAlwaysUsageDescription`, so
      expect the editor to be refused Bluetooth; test it, and if so, daily testing uses an export
- [ ] Zwift Ride handlebars and an HR strap connected at the same time as the trainer; no lag
      through GDBLE's single notification pump per device
- **Gate:** a 20-minute ERG session on the exported app with no dropouts.

### 2 — Ride core
- [ ] Port physics, virtual shifting (ERG and SIM methods), session, pacer from bikefree
- [ ] Zwift Ride handlebars (`ride.js` + the protobuf decoder) and HR (`hr.js`)
- [ ] Workouts (.zwo, .erg, .mrc), GPX, FIT export, recorder, profiles, settings (files instead of IndexedDB)
- [ ] Port bikefree's unit tests with each file
- **Gate:** a built-in workout ridden end to end; the FIT file uploads to Strava with correct data.

### 3 — First real map, small
- [ ] Map build tool: AWS Terrain Tiles → Terrain3D EXR regions (heights in metres) + NAIP colour map
- [ ] OSM ways → Road Generator RoadPoints; ride network graph
- [ ] Sky3D, one route on SKAN or one CNY area
- **Gate:** the route's profile matches bikefree's; 60 fps.

### 4 — Dress it
- [ ] WorldCover → Terrain3D control map and foliage instancer lists
- [ ] Trees with impostors; OSM2World + Overture buildings; Material Maker road and ground
- **Gate:** under 600 draw calls / 2M triangles, 60 fps sustained for 60 minutes.

### 5 — City scale
- [ ] PGH or NYC Central Park: dense junctions, landmarks, traffic and crowds on Road Generator lanes
- **Gate:** no hitch crossing areas.

### 6 — Rider, pacer, HUD
- [ ] MPFB 2 rider with cadence-driven pedalling; pacer; minimap; power bar

### 7 — QC and guard tools
- [ ] Frozen-clock shots of every map (Godot Movie Maker mode) so rebuilds stay checked

## Risks to watch

| Risk | What settles it |
| --- | --- |
| BLE in Godot on macOS (GDBLE is small; no auto-reconnect) | Step 1 on the M4 Air |
| Editor lacks Bluetooth permission | Step 1: Play vs exported app |
| Road Generator is pre-1.0 | A PGH area import in step 5, measured early |
| Plugin versions drift from Godot | The pins above; CI's plugin smoke test |
| Map size: Terrain3D tops out at 65.5 × 65.5 km | Size each map; load by region |
| Licences: OSM/Overture ODbL, OSM2World LGPL, MPFB GPL (output CC0) | Credits screen; LGPL/GPL tools stay in the build, not the app |
| Ride feel parity with bikefree | Port bikefree's tests; ride the same climb in both apps |
