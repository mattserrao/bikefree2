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
		var xf: Transform3D = mi.global_transform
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


## A flat fan disc (a junction's surface) at centre, radius r, UVs on the road texture's plain asphalt.
static func disc(centre: Vector3, r: float, sides := 16) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_normal(Vector3.UP)
	var uv := Vector2(0.75, 0.5)   # the texture's right half is plain asphalt
	for k in sides:
		var a0 := TAU * k / sides
		var a1 := TAU * (k + 1) / sides
		st.set_uv(uv)
		st.add_vertex(centre)
		st.set_uv(uv)
		st.add_vertex(centre + Vector3(cos(a1), 0.0, sin(a1)) * r)
		st.set_uv(uv)
		st.add_vertex(centre + Vector3(cos(a0), 0.0, sin(a0)) * r)
	return st.commit()
