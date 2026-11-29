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
