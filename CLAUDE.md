# bikefree2 — notes for Claude

- **Plan first:** read PLAN.md. Work follows its build order; tick its boxes as steps land.
- **60 fps is a hard requirement** on a MacBook Air M4 at the default preset (16.7 ms frames, none over
  25 ms, under 600 draw calls / 2M triangles). Say what a change costs against that budget.
- **Engine and plugins are pinned** (Godot 4.7.2; versions in PLAN.md and `tools/install_addons.sh`).
  Don't upgrade one without the other and a note in PLAN.md.
- **Plugins are installed, not committed** (`addons/*` is ignored). Never commit plugin binaries.
- **Large binaries go through Git LFS** (`.gitattributes`): terrain, models, textures, audio.
- **Porting from bikefree:** note the bikefree commit in the file header (`c5acdda` for the current
  ports) and bring its tests across in `tests/`.
- **GDBLE quirks:** `BleDevice` overrides `Object.is_connected()` and `disconnect()`; wire its signals
  with `Signal(obj, "name")`. Look GDBLE classes up through `ClassDB` so the project opens without it.
- **Tests:** `godot --headless --path . --import`, then
  `godot --headless --path . --script res://tests/run_tests.gd`. New test files are `tests/test_*.gd`
  with `test_*(t)` methods using `t.eq()` / `t.ok()`.
- **Maps:** `tools/build_map.py --map <id>` then `tools/import_map.gd -- <id>` (x86_64 Linux or the Mac;
  Terrain3D has no Linux arm64 library). `maps/*/build/` is a cache, not committed. Check a map's look
  and its draw calls with `tools/sw_render.sh --script res://tools/preview_world.gd -- <id> <metres>`,
  and every map against a baseline with `tools/qc_shots.gd` (lavapipe; it crashes now and then and the
  wrapper retries; Metal is what counts).
- **Time in shaders:** use the `world_time` global, not `TIME`, so QC shots can freeze it.
- **No bike?** The demo trainer (`src/devices/demo_trainer.gd`) rides for you; tests use it too.
- **Style:** GDScript with static types where the type is known; tabs; short doc comments (`##`).
