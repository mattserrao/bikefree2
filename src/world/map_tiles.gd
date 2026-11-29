class_name MapTiles
extends Resource
## Map meshes baked into a few big ones (one per tile, one surface): the roads, the buildings' walls and
## roofs, each costs a handful of draw calls. Built by tools/import_map.gd (roads from Godot Road Generator's
## segments and junction discs; buildings from OSM footprints); loaded by the world.

const TILE_M := 512.0

@export var meshes: Array[ArrayMesh] = []
@export var tiles: Array[Vector2i] = []
@export var triangles := 0


## Merge mesh instances (Road Generator's segments, junction discs) into one mesh per tile, keeping
## their world transforms, normals and UVs.
static func merge(instances: Array, tile_m := TILE_M) -> MapTiles:
	var tools := {}   # Vector2i → SurfaceTool
	for mi in instances:
		var mesh: Mesh = mi.mesh
		if mesh == null:
			continue
		var xf: Transform3D = mi.global_transform if mi.is_inside_tree() else mi.transform
		var c := xf * mesh.get_aabb().get_center()
		var tile := Vector2i(floori(c.x / tile_m), floori(c.z / tile_m))
		if not tools.has(tile):
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			tools[tile] = st
		for s in mesh.get_surface_count():
			tools[tile].append_from(mesh, s, xf)
	var out := MapTiles.new()
	for tile in tools:
		var st: SurfaceTool = tools[tile]
		st.index()
		var m := st.commit()
		out.meshes.append(m)
		out.tiles.append(tile)
		out.triangles += m.surface_get_array_index_len(0) / 3 if m.get_surface_count() > 0 else 0
	return out


## A flat fan disc (a junction's surface) at centre, radius r, UVs on the road texture's plain asphalt
## (its right half), spread so the tangents the road shader's normal map needs come out right.
static func disc(centre: Vector3, r: float, sides := 16) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_normal(Vector3.UP)
	var uv := func(d: Vector3) -> Vector2: return Vector2(0.75 + 0.2 * d.x, 0.5 + 0.4 * d.z)
	for k in sides:
		var a0 := TAU * k / sides
		var a1 := TAU * (k + 1) / sides
		var d1 := Vector3(cos(a1), 0.0, sin(a1))
		var d0 := Vector3(cos(a0), 0.0, sin(a0))
		st.set_uv(uv.call(Vector3.ZERO))
		st.add_vertex(centre)
		st.set_uv(uv.call(d0))
		st.add_vertex(centre + d0 * r)   # clockwise seen from above: Godot's front face
		st.set_uv(uv.call(d1))
		st.add_vertex(centre + d1 * r)
	st.generate_tangents()
	st.index()   # indexed like the road segments: append_from drops an unindexed mesh's triangles
	return st.commit()


## Water surfaces: each body's quads ([x0, z0, x1, z1] in the map frame) at its level, per tile. UVs are
## the map's metres, for the water shader's scrolling normals.
static func water(bodies: Array, tile_m := TILE_M) -> MapTiles:
	var tools := {}
	for b in bodies:
		var y: float = b.level
		for q in b.quads:
			var a := Vector3(q[0], y, q[1])
			var c := Vector3(q[2], y, q[3])
			var tile := Vector2i(floori((a.x + c.x) / 2.0 / tile_m), floori((a.z + c.z) / 2.0 / tile_m))
			if not tools.has(tile):
				var st := SurfaceTool.new()
				st.begin(Mesh.PRIMITIVE_TRIANGLES)
				st.set_normal(Vector3.UP)
				tools[tile] = st
			var st: SurfaceTool = tools[tile]
			for v in [a, Vector3(c.x, y, a.z), c, a, c, Vector3(a.x, y, c.z)]:
				st.set_uv(Vector2(v.x, v.z))
				st.add_vertex(v)
	var out := MapTiles.new()
	for tile in tools:
		var st: SurfaceTool = tools[tile]
		st.index()
		var m := st.commit()
		out.meshes.append(m)
		out.tiles.append(tile)
		out.triangles += m.surface_get_array_index_len(0) / 3
	return out


## Beams (tools/dress_map.py bridge_beams): [ax, ay, az, bx, by, bz, side_x, side_z, w, h, r, g, b], each a
## box from a to b, w wide along the horizontal side and h deep across, vertex-coloured, per tile.
static func beams(list: Array, tile_m := TILE_M) -> MapTiles:
	var tools := {}
	for bm in list:
		var a := Vector3(bm[0], bm[1], bm[2])
		var b := Vector3(bm[3], bm[4], bm[5])
		var d := b - a
		if d.length() < 0.01:
			continue
		var side := Vector3(bm[6], 0, bm[7]).normalized()
		var up := d.normalized().cross(side).normalized()
		if up.y < 0.0:
			up = -up
		if up.length() < 0.5:
			up = Vector3.UP
		var hs: Vector3 = side * float(bm[8]) / 2.0
		var hu: Vector3 = up * float(bm[9]) / 2.0
		var col := Color(bm[10], bm[11], bm[12])
		var c := (a + b) / 2.0
		var tile := Vector2i(floori(c.x / tile_m), floori(c.z / tile_m))
		if not tools.has(tile):
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			tools[tile] = st
		var st: SurfaceTool = tools[tile]
		# the four long faces and the two ends
		var corners := func(p: Vector3) -> Array: return [p - hs - hu, p + hs - hu, p + hs + hu, p - hs + hu]
		var ca: Array = corners.call(a)
		var cb: Array = corners.call(b)
		for k in 4:
			var n: Vector3 = [-hu, hs, hu, -hs][k].normalized()
			_quad(st, ca[k], ca[(k + 1) % 4], cb[(k + 1) % 4], cb[k], n, col)
		_quad(st, ca[3], ca[2], ca[1], ca[0], -d.normalized(), col)
		_quad(st, cb[0], cb[1], cb[2], cb[3], d.normalized(), col)
	var out := MapTiles.new()
	for tile in tools:
		var st: SurfaceTool = tools[tile]
		st.index()
		var m := st.commit()
		out.meshes.append(m)
		out.tiles.append(tile)
		out.triangles += m.surface_get_array_index_len(0) / 3
	return out


## A quad as two triangles with a face normal; wound so it faces along n (Godot's front faces wind
## clockwise seen from the front).
static func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, n: Vector3, col: Color) -> void:
	var tri := [a, b, c, a, c, d]
	if (b - a).cross(c - a).dot(n) > 0.0:
		tri = [a, c, b, a, d, c]
	for v in tri:
		st.set_color(col)
		st.set_normal(n)
		st.add_vertex(v)
