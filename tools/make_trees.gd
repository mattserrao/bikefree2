extends SceneTree
## Make the trees (build step 4): procedural maple, oak and spruce meshes at two levels of detail, and
## the impostor atlas their far cards use, rendered here. Under a display (software rendering is fine):
##
##   xvfb-run -s "-screen 0 1280x800x24" godot --path . --script res://tools/make_trees.gd
##
## Writes maps/common/trees/<species>.res (TreeSpecies) and maps/common/trees/impostors.png. Budget:
## LOD0 ≈ 1–1.5k triangles, LOD1 ≈ 50, impostor 4.

const H := TreeSpecies.REF_HEIGHT
const OUT := "res://maps/common/trees"
const CELL := 512

var _rng := RandomNumberGenerator.new()


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	var made: Array[TreeSpecies] = []
	for spec in [["maple", 11], ["oak", 23], ["spruce", 37]]:
		var t := _make(spec[0], spec[1])
		t.atlas_cell = made.size()
		made.append(t)
		var err := ResourceSaver.save(t, "%s/%s.res" % [OUT, t.id], ResourceSaver.FLAG_COMPRESS)
		print("%s: LOD0 %d triangles, LOD1 %d (%s)" % [t.id, _tris(t.lod0), _tris(t.lod1), error_string(err)])
	await _render_atlas(made)
	quit()


func _tris(m: ArrayMesh) -> int:
	var n := 0
	for s in m.get_surface_count():
		n += m.surface_get_array_index_len(s) / 3 if m.surface_get_array_index_len(s) > 0 else m.surface_get_array_len(s) / 3
	return n


func _make(id: String, seed: int) -> TreeSpecies:
	_rng.seed = seed
	var t := TreeSpecies.new()
	t.id = id
	t.leaves = "conifer" if id == "spruce" else "broadleaf"
	if id == "spruce":
		t.lod0 = _conifer(true)
		_rng.seed = seed
		t.lod1 = _conifer(false)
	else:
		var oak := id == "oak"
		t.lod0 = _broadleaf(oak, true)
		_rng.seed = seed
		t.lod1 = _broadleaf(oak, false)
	return t


# --- geometry -------------------------------------------------------------------------------------

func _cylinder(st: SurfaceTool, a: Vector3, b: Vector3, ra: float, rb: float, sides: int) -> void:
	var axis := (b - a).normalized()
	var side := axis.cross(Vector3.UP if absf(axis.y) < 0.95 else Vector3.RIGHT).normalized()
	var other := axis.cross(side)
	var length := a.distance_to(b)
	for k in sides:
		var a0 := TAU * k / sides
		var a1 := TAU * (k + 1) / sides
		var d0 := side * cos(a0) + other * sin(a0)
		var d1 := side * cos(a1) + other * sin(a1)
		var u0 := float(k) / sides
		var u1 := float(k + 1) / sides
		var v1 := length / 2.0
		var quad := [[a + d0 * ra, d0, Vector2(u0, 0)], [b + d0 * rb, d0, Vector2(u0, v1)], [b + d1 * rb, d1, Vector2(u1, v1)],
			[a + d0 * ra, d0, Vector2(u0, 0)], [b + d1 * rb, d1, Vector2(u1, v1)], [a + d1 * ra, d1, Vector2(u1, 0)]]
		for q in quad:
			st.set_normal(q[1])
			st.set_uv(q[2])
			st.add_vertex(q[0])


## A leaf card: a square of side `size` at centre, facing roughly `facing`, lit as if its normal ran out
## from the crown's centre.
func _card(st: SurfaceTool, centre: Vector3, facing: Vector3, size: float, crown: Vector3) -> void:
	var n := (facing + Vector3(_rng.randf_range(-0.5, 0.5), _rng.randf_range(-0.4, 0.6), _rng.randf_range(-0.5, 0.5))).normalized()
	var right := n.cross(Vector3.UP if absf(n.y) < 0.9 else Vector3.FORWARD).normalized().rotated(n, _rng.randf_range(0, TAU))
	var up := right.cross(n)
	var shade := (centre - crown).normalized()
	var h := size / 2.0
	var corners := [centre - right * h - up * h, centre + right * h - up * h, centre + right * h + up * h, centre - right * h + up * h]
	var uvs := [Vector2(0, 1), Vector2(1, 1), Vector2(1, 0), Vector2(0, 0)]
	for i in [0, 1, 2, 0, 2, 3]:
		st.set_normal(shade)
		st.set_uv(uvs[i])
		st.add_vertex(corners[i])


func _commit(bark: SurfaceTool, leaves: SurfaceTool) -> ArrayMesh:
	bark.index()
	leaves.index()
	var m := bark.commit()
	leaves.commit(m)
	return m


func _broadleaf(oak: bool, detailed: bool) -> ArrayMesh:
	var bark := SurfaceTool.new()
	bark.begin(Mesh.PRIMITIVE_TRIANGLES)
	var leaves := SurfaceTool.new()
	leaves.begin(Mesh.PRIMITIVE_TRIANGLES)
	var trunk_h := H * (0.24 if oak else 0.32)
	var r0 := H * 0.024
	var crown := Vector3(0, trunk_h + (H - trunk_h) * 0.48, 0)
	var crown_r := Vector3(H * (0.36 if oak else 0.3), (H - trunk_h) * 0.5, H * (0.36 if oak else 0.3))
	var sides := 7 if detailed else 4
	var top := Vector3(0, crown.y if not detailed else trunk_h + 1.0, 0)
	_cylinder(bark, Vector3.ZERO, top, r0, r0 * 0.7, sides)
	if detailed:
		var n_main := 6 if oak else 7
		for b in n_main:
			var az := TAU * b / n_main + _rng.randf_range(-0.3, 0.3)
			var el := deg_to_rad(_rng.randf_range(18, 38) if oak else _rng.randf_range(38, 62))
			var dir := Vector3(cos(az) * cos(el), sin(el), sin(az) * cos(el))
			var start := Vector3(0, trunk_h + _rng.randf_range(0.0, 0.18) * H, 0)
			var length := H * _rng.randf_range(0.32, 0.42)
			var tip := start + dir * length
			_cylinder(bark, start, tip, r0 * 0.55, r0 * 0.12, 5)
			for s in 2:
				var f := _rng.randf_range(0.4, 0.85)
				var p := start + dir * length * f
				var d2 := (dir + Vector3(_rng.randf_range(-0.7, 0.7), _rng.randf_range(-0.1, 0.6), _rng.randf_range(-0.7, 0.7))).normalized()
				var t2 := p + d2 * length * 0.45
				_cylinder(bark, p, t2, r0 * 0.22, r0 * 0.06, 4)
				for c in 4:
					var q := p.lerp(t2, _rng.randf_range(0.3, 1.0))
					_card(leaves, q, (q - crown).normalized(), _rng.randf_range(2.4, 3.2), crown)
			for c in 4:
				var q := start.lerp(tip, _rng.randf_range(0.45, 1.0))
				_card(leaves, q, (q - crown).normalized(), _rng.randf_range(2.2, 3.0), crown)
		# fill the crown's shell so the silhouette is full
		for c in 75:
			var d := Vector3(_rng.randf_range(-1, 1), _rng.randf_range(-0.7, 1), _rng.randf_range(-1, 1)).normalized()
			var q := crown + d * crown_r * _rng.randf_range(0.55, 0.95)
			_card(leaves, q, d, _rng.randf_range(3.2, 4.2), crown)
	else:
		for c in 16:
			var d := Vector3(_rng.randf_range(-1, 1), _rng.randf_range(-0.6, 1), _rng.randf_range(-1, 1)).normalized()
			var q := crown + d * crown_r * 0.62
			_card(leaves, q, d, crown_r.x * 1.25, crown)
	return _commit(bark, leaves)


func _conifer(detailed: bool) -> ArrayMesh:
	var bark := SurfaceTool.new()
	bark.begin(Mesh.PRIMITIVE_TRIANGLES)
	var leaves := SurfaceTool.new()
	leaves.begin(Mesh.PRIMITIVE_TRIANGLES)
	var r0 := H * 0.018
	_cylinder(bark, Vector3.ZERO, Vector3(0, H, 0), r0, r0 * 0.1, 6 if detailed else 4)
	var base := H * 0.1
	var whorls := 12 if detailed else 6
	for w in whorls:
		var f := float(w) / (whorls - 1)
		var y := base + (H * 0.97 - base) * f
		var reach := (H * 0.27) * (1.0 - f) + 0.5
		var crown := Vector3(0, y, 0)
		var n_br := 5 if detailed else 3
		for b in n_br:
			var az := TAU * b / n_br + w * 0.7 + _rng.randf_range(-0.2, 0.2)
			var dir := Vector3(cos(az), -0.25, sin(az)).normalized()
			if detailed:
				var tip := crown + dir * reach
				for c in 2:
					var q := crown.lerp(tip, 0.35 + 0.4 * c)
					var face := Vector3(dir.x, 0.5, dir.z) if c == 0 else Vector3(dir.x * 0.3, 1.0, dir.z * 0.3)
					_card(leaves, q, face, maxf(1.3, reach * 0.85), crown - Vector3(0, 1.5, 0))
			else:
				var q := crown + dir * reach * 0.5
				_card(leaves, q, dir, reach * 1.4 + 0.8, crown - Vector3(0, 1.5, 0))
	return _commit(bark, leaves)


# --- the impostor atlas ---------------------------------------------------------------------------

func _render_atlas(species: Array[TreeSpecies]) -> void:
	var vp := SubViewport.new()
	vp.size = Vector2i(CELL, CELL)
	vp.transparent_bg = true
	vp.own_world_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_CLEAR_COLOR
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.75, 0.78, 0.8)
	env.environment.ambient_light_energy = 0.9
	vp.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-35, 20, 0)
	sun.light_energy = 0.55
	vp.add_child(sun)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = H * 1.02
	cam.position = Vector3(0, H * 0.5, 60)
	vp.add_child(cam)
	cam.current = true
	var atlas := Image.create(CELL * species.size(), CELL, false, Image.FORMAT_RGBA8)
	for t in species:
		var mi := MeshInstance3D.new()
		mi.mesh = t.lod0
		var bark := StandardMaterial3D.new()
		bark.albedo_texture = load("res://maps/common/bark_albedo.png")
		var leaf := StandardMaterial3D.new()
		leaf.albedo_texture = load("res://maps/common/leaves_%s.png" % t.leaves)
		leaf.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		leaf.alpha_scissor_threshold = 0.45
		leaf.cull_mode = BaseMaterial3D.CULL_DISABLED
		mi.set_surface_override_material(0, bark)
		mi.set_surface_override_material(1, leaf)
		vp.add_child(mi)
		for f in 4:
			await process_frame
		await RenderingServer.frame_post_draw
		var img := vp.get_texture().get_image()
		img.convert(Image.FORMAT_RGBA8)
		_bleed(img)
		atlas.blit_rect(img, Rect2i(0, 0, CELL, CELL), Vector2i(CELL * t.atlas_cell, 0))
		mi.queue_free()
		await process_frame
	atlas.save_png(OUT + "/impostors.png")
	print("impostors: %d × %d → %s/impostors.png" % [atlas.get_width(), atlas.get_height(), OUT])


## Spread colour into transparent pixels (alpha stays 0), so mipmaps don't fringe the cards with black.
func _bleed(img: Image) -> void:
	var w := img.get_width()
	var h := img.get_height()
	for pass_i in 6:
		var src := img.duplicate()
		for y in h:
			for x in w:
				if src.get_pixel(x, y).a > 0.0:
					continue
				var acc := Color(0, 0, 0, 0)
				var n := 0
				for o in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
					var q: Vector2i = Vector2i(x, y) + o
					if q.x >= 0 and q.y >= 0 and q.x < w and q.y < h:
						var c: Color = src.get_pixel(q.x, q.y)
						if c.a > 0.0 or (c.r + c.g + c.b) > 0.0:
							acc += Color(c.r, c.g, c.b, 0)
							n += 1
				if n > 0:
					img.set_pixel(x, y, Color(acc.r / n, acc.g / n, acc.b / n, 0.0))
