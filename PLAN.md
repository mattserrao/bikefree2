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

Planned, not yet installed: OSM2World (buildings with tagged roofs, LGPL, build-time only), MPFB 2 in
Blender (rider). Step 4 chose ambientCG's CC0 photo-scanned materials over Material Maker (realism with no
GUI step), its own tree generator and impostor renderer over EZ-Tree, and its own building mesher (most
CNY houses have no roof tags, which OSM2World draws flat).
Data: OpenStreetMap (ODbL), AWS Terrain Tiles, USGS NAIP, ESA WorldCover (CC BY 4.0), ambientCG (CC0).

## Build order

Each step ends with something you can ride, and its gate includes the frame budget.

### 0 — Repo set-up ✅ *(branch `setup-godot-skeleton`)*
- [x] Godot 4.7.2 project: Metal driver, 60 fps cap, MetalFX upscaling, ASTC + S3TC/BPTC textures
- [x] Git LFS rules for terrain, model, texture and audio files
- [x] Pinned plugin installer (`tools/install_addons.sh`); all four load on 4.7.2
- [x] macOS export preset: universal binary (the official template has no arm64-only one), ad-hoc signing,
      `NSBluetoothAlwaysUsageDescription` in Info.plist
- [x] Headless tests and CI

### 1 — Bluetooth spike *(in progress: the rest needs the bike)*
- [x] FTMS parsers and encoders ported from bikefree (`src/devices/ftms.gd`), with bikefree's test vectors
- [x] Trainer over GDBLE (`src/devices/trainer.gd`): scan, connect, Indoor Bike Data, Cycling Power
      cadence fallback, control point writes one at a time, ERG and SIM, reconnect back-off
- [x] Spike scene: live power, cadence, speed; ERG slider; SIM grade
- [x] On the M4 Air (28 Nov): the exported app starts Bluetooth, scans, finds the KICKR CORE 2 (marked ★),
      connects, and receives Indoor Bike Data (0 W / 0 rpm / 0 km/h at rest)
- [x] One Bluetooth manager for all devices (`src/devices/ble_hub.gd`); Zwift Ride handlebars and the HR
      strap on a shared link with bikefree's connection generations (`ble_link.gd`, `zwift_ride.gd`,
      `heart_rate.gd`), tested on fakes. `NSAppSleepDisabled` so macOS doesn't nap the app mid-ride
- [ ] Power and cadence while pedalling; ERG holds a target; SIM changes resistance
- [ ] Play from the editor: Godot.app 4.7.2's Info.plist has no `NSBluetoothAlwaysUsageDescription`, so
      expect the editor to be refused Bluetooth; test it, and if so, daily testing uses an export
- [ ] Zwift Ride handlebars and an HR strap connected at the same time as the trainer; no lag
      through GDBLE's single notification pump per device
- **Gate:** a 20-minute ERG session on the exported app with no dropouts.

### 2 — Ride core *(done in code; the bike parts wait for a ride)*
- [x] Ported from bikefree c5acdda with their tests: physics and virtual shifting (ERG and SIM, Hill feel,
      momentum, descent floor), the session (fixed 0.25 s clock with catch-up, auto start and pause,
      laps, holds), pacer, workouts (.zwo, .erg, .mrc and the five built-ins), GPX routes, the recorder,
      FIT export, settings, profiles. `src/ride/`, `src/app/`
- [x] Storage as files instead of IndexedDB (`src/app/ride_store.gd`, `json_file.gd`): rides, the crash
      copy every 15 s, imported routes and workouts; writes go through a temp file and a rename
- [x] Demo trainer (`src/devices/demo_trainer.gd`): a rider holding a cadence, the trainer holding its
      targets, for riding without a bike (and for the tests)
- [x] The app (`scenes/app/`): devices, what to ride, settings, the ride HUD, the summary, Save and
      export .fit to ~/Downloads/bikefree2/, recover a ride that didn't finish
- [x] Headless, the step's gate as far as it goes without a bike: Quick Spin 20 ridden end to end on the
      demo trainer (`tests/test_ride_end_to_end.gd`); its .fit reads cleanly in Garmin's FIT SDK
      (`tools/check_fit.mjs`, also in CI): 1264 records, 10 laps, 1264 s, 9.96 km, avg 130 W
- [x] Explore (endless, `src/world/net_ride.gd`): the route grows 800 m ahead from the map's graph; A / W / D
      (or the Zwift Ride's left/right) pick the turn at the next junction, shown on the HUD
- [x] Maps (`src/app/map_registry.gd`): every built `maps/<id>/`; the menu's Map picker; free rides and
      workouts roll through the chosen map's route
- [x] Pacer on screen (a second rider, orange) at a chosen power on routes, its gap on the HUD
- [x] FTP test result: 95 % of the 20-minute effort, with a button to save it as the new FTP
- [x] Benchmark (`src/perf/bench.gd`): 5 or 60 minutes on the demo trainer from the menu or `--bench <min>`,
      a CSV per second and a PASS/FAIL report in ~/Downloads/bikefree2
- **Gate:** a built-in workout ridden end to end; the FIT file uploads to Strava with correct data.
  *(Left: ride one on the bike, upload the file to Strava.)*

### 3 — First real map, small *(built; the 60 fps check needs the Air)*
- [x] `tools/build_map.py`: AWS Terrain Tiles (z14, as bikefree samples) and NAIP imagery over a route's box
      plus a margin; the ground levelled under each road (sunk 0.25 m, blended back over 8 m) and cut
      away under its middle (Terrain3D holes), so no terrain LOD pokes through
- [x] `tools/import_map.gd`: Terrain3D regions (1024 × 2 m, 16-bit) and the roads from Godot Road
      Generator (208 roads, 3094 segments) baked into one mesh per 512 m tile (`MapRoads`, 77 meshes,
      187k triangles), plus a disc at each junction
- [x] Ride network graph: bikefree's OSM graph for CNY (`maps/source/cny.graph.json`) and its presets
      (`src/world/ride_graph.gd`); turning at junctions comes later
- [x] `maps/cny-howlett/`: Howlett Hill, Camillus (9.9 km loop, 178 m climb), 4.6 × 5.0 km of ground,
      69 km of roads; Sky3D sun for mid-July at the map's latitude; the ride HUD over it
- [x] Profile gate: the route matches bikefree's own (`tests/test_ride_graph.gd`, fixture from
      `tools/dump_bikefree_profile.mjs`): elevation within 0.06 m, grade within 0.01 %, position within 5 cm
- [x] Budget, counted on a software renderer (`tools/preview_world.gd`): 62–87 draw calls and
      0.22–0.36M triangles along the route (budget 600 / 2M)
- [ ] 60 fps on the M4 Air, frame time and the 60-minute sustained check (press **I** while riding)
- [ ] Ground close up: NAIP at 2 m is soft near the rider and carries the trees' and houses' tops; step 4
      dresses it (WorldCover, trees, buildings, Material Maker textures)
- **Gate:** the route's profile matches bikefree's (done); 60 fps (to measure on the Air).

### 4 — Dress it *(built; the 60 fps check needs the Air)*
- [x] Land cover: ESA WorldCover 10 m (`tools/dress_map.py`) → the Terrain3D control map: five ground
      textures (grass, forest floor, soil, gravel, pavement) blended over 6 m across class borders, pavement
      picked out of NAIP, mown verges along roads, holes under roads in the same map
- [x] Ground colour: NAIP under photo-scanned detail (the textures are neutral, mean 0.8; NAIP is lifted to
      match), shaded and browned under forest, verge green along roads. NAIP is now fetched in Web
      Mercator and resampled: asking the service for degrees misplaced it by up to ~60 m
- [x] Trees (`tools/make_trees.gd`, `src/world/tree_field.gd`): procedural maple, oak and spruce
      (LOD0 250–510 triangles, LOD1 ~40) with an impostor atlas rendered at build time; 289k trees from
      WorldCover's tree cover plus canopy picked out of NAIP in yards and hedgerows, kept 3.5 m off roads,
      off buildings and pavement. Near (60 m, shadows) and middle (300 m) are refilled round the rider in
      four frustum-culled quadrants; far cards (to 3 km) are one MultiMesh per 512 m tile. Dithered
      cross-fades by a global `rider_camera`, so the shadow pass agrees
- [x] Buildings (`src/world/map_buildings.gd`): 4,647 OSM footprints; houses gabled on their oriented
      box (3,348), flat roofs elsewhere; siding tinted per house or brick, windows drawn by the shader from
      the wall's UVs; 96k triangles in 256 m tiles
- [x] Materials: ambientCG's CC0 photo-scanned sets (`tools/make_materials.py`) instead of Material Maker
      for now: real asphalt, grass, leaf litter, soil, bark, siding, brick and shingles, with no GUI step
- [x] Budget, counted on a software renderer along Howlett Hill (forest, suburb, the mall): 234–321 draw
      calls, 0.86–1.59M triangles (budget 600 / 2M). Densest at the start, in forest
- [ ] 60 fps sustained for 60 minutes on the M4 Air
- [x] Roofs: OSM's `roof:shape` honoured (gabled, hipped, pyramidal; flat), else houses gabled or (a fifth)
      hipped, pyramid where square. OSM2World not needed for these shapes
- [x] Overture Maps footprints where OSM has none (`overture_buildings`, DuckDB over S3, cached)
- [x] Water: WorldCover water as level bodies, the ground carved under them, a depth-faded shader
- [x] Wind on far trees (the impostors sway like the near crowns); far trees are one camera-facing card
      (−260k triangles at the forest start)
- [x] Grass blades round the rider (`src/world/grass_field.gd`): one MultiMesh, ~110k triangles, a chunk
      filled at a time; never on roads, water or buildings (the control map's navigation bit)
- [x] Fixed: junction discs were dropped in the bake (unindexed mesh into an indexed one); the ground is
      no longer cut away round junctions; NAIP's violet shadows are taken out of the colour map
- **Gate:** under 600 draw calls / 2M triangles (on the software count), 60 fps sustained for 60 minutes
  (to measure on the Air).

### 5 — City scale
- [x] `maps/pgh-three-rivers/`: bikefree's Three Rivers Loop (13.1 km), 5.9 × 3.1 km of downtown, the
      shores and Mt Washington; 1,305 roads (207 km), 765 junctions, 13,273 buildings, 15 water bodies
      (the three rivers), 44 bridged stretches with decks, parapets and piers, and the 27 named bridges'
      superstructures from bikefree's pgh-bridges.json (sister suspension, arches, trusses; their colours)
- [x] Traffic and crowds (`src/world/traffic.gd`): 48 cars on the right-hand lanes turning at random at
      junctions, 140 people walking the sidewalks (city maps), kept round the rider; 2 draws, ~12k triangles
- [x] Software counts along the loop: 224–372 draw calls, 0.58–1.17M triangles
- [x] No hitch from the scripts (`tools/hitch_check.gd`, 3 min at 36 km/h): world update mean 0.69 ms,
      99th 1.46 ms, worst 2.6 ms in PGH (0.25 / 0.97 / 2.8 ms in CNY). Traffic was the hitch (93 ms) until
      its respawn stopped scanning every road
- [x] One-lane roads (paths, alleys) were laid half a lane left of their line; centred now
- [ ] On the Air: the benchmark on both maps (the GPU's share of a hitch)
- **Gate:** no hitch crossing areas.

### 6 — Rider, pacer, HUD
- [x] Rider (`src/world/rider_model.gd`): one skinned body (a bone per part) on a bike, pedalling at the
      rider's cadence (two-bone IK), wheels rolling; 4 draws. Stands in for MPFB 2, keeping its part names
- [x] Pacer (the same rig in orange), minimap (heading up, the map's roads, the route, the pacer), power
      bar (zone colours to 150 % FTP, the ERG / workout target marked)
- [ ] MPFB 2 body (needs Blender with the MPFB add-on: on the Mac)

### 7 — QC and guard tools
- [x] Frozen-clock shots of every map (`tools/qc_shots.gd`): the same spots, light and clock (the
      `world_time` shader global stands still), draw calls and triangles per shot; `--baseline` compares
      picture by picture and fails a shot when over 2 % of its pixels moved
- [x] Software renderer wrapper (`tools/sw_render.sh`) retries lavapipe's crash (see Risks)

## Risks to watch

| Risk | What settles it |
| --- | --- |
| BLE in Godot on macOS (GDBLE is small; no auto-reconnect) | Step 1 on the M4 Air |
| Editor lacks Bluetooth permission | Step 1: Play vs exported app |
| Road Generator is pre-1.0 | Used at build time only (baked to meshes). Slow to build (CNY's 208 roads: 18 s); a PGH area import in step 5, measured early |
| Software preview crashes | Lavapipe (Mesa 25.2, LLVM 20) segfaults now and then on an `llvmpipe-N` thread inside JIT'd fragment-shader code: a per-lane gather at a 32-bit offset that wrapped negative (rax 0x3fff8b40: −119,552 bytes), i.e. a texel read just outside an image with no bounds check, which Godot doesn't ask for (robustImageAccess). Not GDBLE, not our scripts, not on Metal. `tools/sw_render.sh` retries; previews and QC shots resume |
| Plugin versions drift from Godot | The pins above; CI's plugin smoke test |
| Map size: Terrain3D tops out at 65.5 × 65.5 km | Size each map; load by region |
| Licences: OSM/Overture ODbL, OSM2World LGPL, MPFB GPL (output CC0) | Credits screen; LGPL/GPL tools stay in the build, not the app |
| Ride feel parity with bikefree | Port bikefree's tests; ride the same climb in both apps |
