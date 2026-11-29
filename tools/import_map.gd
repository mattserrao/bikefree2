extends SceneTree
## Import a built map area into Godot. Run after tools/build_map.py:
##
##   godot --headless --path . --script res://tools/import_map.gd -- <map id>
##
## Reads maps/<id>/build/ and writes, in maps/<id>/:
##   terrain/     Terrain3D regions: heights (16-bit), the control map (ground textures, holes under
##                roads), the colour map
##   roads.res    MapTiles: the roads (Godot Road Generator's segments, junction discs), per 512 m tile
##   walls.res, roofs.res   MapTiles: the buildings, per 256 m tile
##   trees.res    MapTrees: every tree, binned 64 m, ready for MultiMesh buffers
##   bridges.res  MapTiles: the bridges' decks, parapets, piers and superstructures (vertex colours)
##   water.res    MapTiles: the water surfaces (flat quads at each body's level), per 512 m tile
##   world.json   what the world needs at run time
## Terrain3D has no Linux arm64 library: run this on x86_64 Linux or on the Mac's own Godot.

var _id := ""


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		printerr("usage: godot --headless --path . --script res://tools/import_map.gd -- <map id>")
		quit(2)
		return
	_id = args[0]
	if not ClassDB.class_exists("Terrain3D"):
		printerr("Terrain3D isn't installed (tools/install_addons.sh terrain_3d), or has no library for this platform.")
		quit(2)
		return
	_run.call_deferred()


func _run() -> void:
	create_timer(1800).timeout.connect(func() -> void:
		printerr("Timed out")
		quit(3))
	var t0 := Time.get_ticks_msec()
	var dir := "res://maps/%s" % _id
	var area: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(dir + "/build/area.json"))
	var cfg: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(dir + "/map.json"))
	var g: Dictionary = area.grid
	var w := int(g.width)
	var h := int(g.height)
	var heights := FileAccess.get_file_as_bytes(dir + "/build/height.f32")
	if heights.size() != w * h * 4:
		printerr("height.f32 is %d bytes, expected %d" % [heights.size(), w * h * 4])
		quit(1)
		return
	var height_img := Image.create_from_data(w, h, false, Image.FORMAT_RF, heights)
	var control := FileAccess.get_file_as_bytes(dir + "/build/control.u32")
	var control_img := Image.create_from_data(w, h, false, Image.FORMAT_RF, control)   # (uint32 bits, read as float)
	var color_img := Image.load_from_file(ProjectSettings.globalize_path(dir + "/build/color.png"))
	color_img.convert(Image.FORMAT_RGBA8)
	if color_img.get_size() != Vector2i(w, h):
		color_img.resize(w, h, Image.INTERPOLATE_BILINEAR)

	var terrain: Node3D = ClassDB.instantiate("Terrain3D")
	root.add_child(terrain)
	terrain.set("region_size", int(cfg.get("regionSize", 1024)))
	terrain.set("vertex_spacing", float(g.spacing))
	terrain.set("save_16_bit", true)
	var data = terrain.get("data")
	# import_images places pixel (0, 0) at global_position, one pixel per vertex
	data.import_images([height_img, control_img, color_img], Vector3(g.x0, 0.0, g.z0), 0.0, 1.0)
	# check: the control map's bits landed (base texture id, holes) as tools/dress_map.py packed them
	var bad := 0
	for k in 200:
		var i := (k * 7919) % w
		var j := (k * 104729) % h
		var bits := control.decode_u32((j * w + i) * 4)
		var pos := Vector3(g.x0 + i * g.spacing, 0.0, g.z0 + j * g.spacing)
		if int(data.get_control_base_id(pos)) != (bits >> 27) or bool(data.get_control_hole(pos)) != bool((bits >> 2) & 1):
			bad += 1
	if bad > 0:
		printerr("Control map: %d of 200 cells read back wrong" % bad)
		quit(1)
		return
	print("  control map read back right (ground textures %s)" % ", ".join(area.ground))
	var out := dir + "/terrain"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out))
	for f in DirAccess.get_files_at(out):
		if f.ends_with(".res"):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(out + "/" + f))
	data.save_directory(out)
	print("Terrain: %d regions of %d × %.0f m → %s (%d ms)" % [data.get_region_count(), terrain.get("region_size"), g.spacing, out, Time.get_ticks_msec() - t0])

	# check: heights read back where the grid put them
	var worst := 0.0
	for k in 50:
		var i := (k * 7919) % w
		var j := (k * 104729) % h
		var want := heights.decode_float((j * w + i) * 4)
		var got: float = data.get_height(Vector3(g.x0 + i * g.spacing, 0.0, g.z0 + j * g.spacing))
		worst = maxf(worst, absf(got - want))
	print("  heights read back within %.3f m (16-bit)" % worst)
	if worst > 0.25:
		printerr("Terrain heights don't line up with the grid")
		quit(1)
		return

	# what the world needs at run time (build/ stays out of git)
	JsonFile.write(dir + "/world.json", {
		id = _id, name = cfg.name, preset = area.preset, route = area.route, origin = area.origin, kx = area.kx, ky = area.ky,
		grid = area.grid, heights = area.heights, region_size = terrain.get("region_size"), attribution = area.attribution,
		ground = area.ground, species = area.species, traffic = area.get("traffic", true), crowds = area.get("crowds", false),
	})
	t0 = Time.get_ticks_msec()
	var trees := MapTrees.from_rows(FileAccess.get_file_as_bytes(dir + "/build/trees.f32"), area.species.size())
	var terr := ResourceSaver.save(trees, dir + "/trees.res", ResourceSaver.FLAG_COMPRESS)
	print("Trees: %d in %d bins → %s/trees.res (%s, %d ms)" % [trees.count, trees.bins.size(), dir, error_string(terr), Time.get_ticks_msec() - t0])
	t0 = Time.get_ticks_msec()
	var b := MapBuildings.build(area.buildings)
	for part in ["walls", "roofs"]:
		var res: MapTiles = b[part]
		ResourceSaver.save(res, "%s/%s.res" % [dir, part], ResourceSaver.FLAG_COMPRESS)
	print("Buildings: %d → %d wall meshes, %d roof meshes, %d triangles (%d ms)" % [area.buildings.size(), b.walls.meshes.size(), b.roofs.meshes.size(), b.walls.triangles + b.roofs.triangles, Time.get_ticks_msec() - t0])
	var beams := MapTiles.beams(area.get("beams", []))
	ResourceSaver.save(beams, dir + "/bridges.res", ResourceSaver.FLAG_COMPRESS)
	print("Bridges: %d beams → %d meshes, %d triangles" % [area.get("beams", []).size(), beams.meshes.size(), beams.triangles])
	var water := MapTiles.water(area.get("water", []))
	ResourceSaver.save(water, dir + "/water.res", ResourceSaver.FLAG_COMPRESS)
	print("Water: %d bodies → %d meshes, %d triangles" % [area.get("water", []).size(), water.meshes.size(), water.triangles])
	t0 = Time.get_ticks_msec()
	terrain.queue_free()
	var roads: MapTiles = await _build_roads(area.roads)
	var err := ResourceSaver.save(roads, dir + "/roads.res", ResourceSaver.FLAG_COMPRESS)
	print("Roads: %d meshes, %d triangles → %s/roads.res (%s, %d ms)" % [roads.meshes.size(), roads.triangles, dir, error_string(err), Time.get_ticks_msec() - t0])
	quit(0 if err == OK else 1)


# --- roads: Godot Road Generator, then baked ------------------------------------------------------

## Lanes and shoulders by road kind (widths from bikefree's graph: primary 12 m … path 3.2 m).
const KINDS := {
	"primary": [2, 3.6, 1.8], "secondary": [2, 3.4, 1.2], "tertiary": [2, 3.2, 0.9],
	"residential": [2, 3.0, 0.5], "alley": [1, 3.5, 0.5], "path": [1, 2.8, 0.2], "plaza": [1, 5.0, 0.5],
}
const RP_STEP_M := 20.0       ## a RoadPoint about this often (more where the road bends)
const BEND_DEG := 6.0         ## …and wherever the heading has turned this much since the last one
const END_TRIM_M := 0.35      ## a road stops this far inside its junction's disc

var RP: GDScript = load("res://addons/road-generator/nodes/road_point.gd")


func _build_roads(roads: Array) -> MapTiles:
	var mgr: Node3D = load("res://addons/road-generator/nodes/road_manager.gd").new()
	mgr.name = "Roads"
	root.add_child(mgr)
	await process_frame
	# junction radius: half the widest road meeting there
	var ends := {}   # "x,z" (0.5 m grid) → max half width
	for r in roads:
		var hw := _half_width(r.kind)
		for p in [r.pts[0], r.pts[-1]]:
			var key := _key(p)
			ends[key] = maxf(ends.get(key, 0.0), hw)
	var counts := {}
	for r in roads:
		for p in [r.pts[0], r.pts[-1]]:
			counts[_key(p)] = counts.get(_key(p), 0) + 1
	var discs: Array = []
	for r in roads:
		var pts := _trimmed(r.pts, ends, counts)
		if pts.size() < 2:
			continue
		var rc: Node3D = load("res://addons/road-generator/nodes/road_container.gd").new()
		rc.name = String(r.id)
		mgr.add_child(rc)
		rc._auto_refresh = false
		var made: Array = []
		var spec: Array = KINDS.get(r.kind, KINDS.residential)
		for i in pts.size():
			var rp: Node3D = RP.new()
			rp.name = "p%d" % i
			rc.add_child(rp)
			var a: Vector3 = pts[maxi(0, i - 1)]
			var b: Vector3 = pts[mini(pts.size() - 1, i + 1)]
			rp.global_position = pts[i]
			if spec[0] == 1:   # a one-lane road is laid half a lane left of its point: centre it on the line
				rp.global_position += (b - a).cross(Vector3.UP).normalized() * spec[1] / 2.0
			rp.global_basis = Basis.looking_at(-(b - a).normalized(), Vector3.UP)
			var td: Array[int] = []
			td.assign([RP.LaneDir.REVERSE, RP.LaneDir.FORWARD] if spec[0] == 2 else [RP.LaneDir.BOTH])
			rp.traffic_dir = td
			rp.lane_width = spec[1]
			rp.shoulder_width_l = spec[2]
			rp.shoulder_width_r = spec[2]
			rp.gutter_profile = Vector2(0.3, -0.06)
			var dp := pts[i].distance_to(a) if i > 0 else INF
			var dn := pts[i].distance_to(b) if i < pts.size() - 1 else INF
			var mag := minf(dp, dn) / 3.0
			rp.prior_mag = mag if is_finite(mag) else 2.0
			rp.next_mag = mag if is_finite(mag) else 2.0
			made.append(rp)
		for i in made.size() - 1:
			made[i].connect_roadpoint(RP.PointInit.NEXT, made[i + 1], RP.PointInit.PRIOR)
		rc._auto_refresh = true
	await process_frame
	var instances: Array = []
	for rc in mgr.get_children():
		rc.rebuild_segments(true)
	await process_frame
	await process_frame
	for rc in mgr.get_children():
		for seg in rc.get_segments():
			for c in seg.get_children():
				if c is MeshInstance3D and c.mesh != null:
					instances.append(c)
	# a disc at every junction where two or more roads meet
	for key in counts:
		if counts[key] < 2:
			continue
		var p := _find_end(roads, key)
		var mi := MeshInstance3D.new()
		mi.mesh = MapTiles.disc(p + Vector3(0, 0.03, 0), ends[key] + 0.4)
		root.add_child(mi)
		instances.append(mi)
	print("  Road Generator: %d containers, %d segments, %d junction discs" % [mgr.get_child_count(), instances.size() - discs.size(), counts.values().filter(func(n): return n >= 2).size()])
	return MapTiles.merge(instances)


func _half_width(kind: String) -> float:
	var spec: Array = KINDS.get(kind, KINDS.residential)
	return spec[0] * spec[1] / 2.0 + spec[2]


func _key(p: Array) -> String:
	return "%d,%d" % [roundi(p[0] * 2.0), roundi(p[2] * 2.0)]


func _find_end(roads: Array, key: String) -> Vector3:
	for r in roads:
		for p in [r.pts[0], r.pts[-1]]:
			if _key(p) == key:
				return Vector3(p[0], p[1], p[2])
	return Vector3.ZERO


## The road's points for RoadPoints: thinned to RP_STEP_M (kept where it bends), and pulled back
## inside the disc at each end where it meets other roads.
func _trimmed(raw: Array, ends: Dictionary, counts: Dictionary) -> Array[Vector3]:
	var pts: Array[Vector3] = []
	for p in raw:
		pts.append(Vector3(p[0], p[1], p[2]))
	for side in [0, 1]:
		var key := _key(raw[0] if side == 0 else raw[-1])
		if counts.get(key, 0) < 2:
			continue
		var cut: float = ends[key] - END_TRIM_M
		if side == 1:
			pts.reverse()
		var c := pts[0]
		while pts.size() > 2 and pts[1].distance_to(c) <= cut:
			pts.remove_at(0)
		var d := pts[1] - c
		var hd := Vector2(d.x, d.z).length()
		if hd > cut:
			pts[0] = c + d * (cut / hd)
		if side == 1:
			pts.reverse()
	var out: Array[Vector3] = [pts[0]]
	var last_dir := Vector3.ZERO
	var run := 0.0
	for i in range(1, pts.size() - 1):
		run += pts[i].distance_to(pts[i - 1])
		var dir := (pts[i + 1] - pts[i]).normalized()
		var bent := last_dir != Vector3.ZERO and rad_to_deg(acos(clampf(dir.dot(last_dir), -1.0, 1.0))) >= BEND_DEG
		if run >= RP_STEP_M or bent:
			out.append(pts[i])
			last_dir = dir
			run = 0.0
		elif last_dir == Vector3.ZERO:
			last_dir = dir
	out.append(pts[-1])
	return out
