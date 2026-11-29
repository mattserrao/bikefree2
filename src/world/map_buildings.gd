class_name MapBuildings
extends RefCounted
## Buildings from OpenStreetMap footprints (tools/dress_map.py): walls on the footprint down into the
## ground, pitched roofs on houses (their oriented box, 0.4 m eaves: gable, hip, or pyramid where the
## box is square; OSM's roof:shape when tagged), flat roofs elsewhere. Built at import
## into two MapTiles (walls, roofs) of TILE_M tiles. The wall shader draws siding or brick and the windows
## from the UVs: UV = metres along the wall and up from the base; UV2 = (wall length, window band top,
## 0 = no windows); COLOR = siding tint (alpha 0: brick).

const TILE_M := 256.0
const SINK := 0.4
const EAVE := 0.4
const SIDING := [Color(0.93, 0.92, 0.88), Color(0.86, 0.82, 0.72), Color(0.78, 0.8, 0.8), Color(0.68, 0.74, 0.8),
	Color(0.74, 0.78, 0.68), Color(0.82, 0.74, 0.6), Color(0.9, 0.86, 0.66), Color(0.6, 0.62, 0.64)]
const ROOFS := [Color(0.42, 0.42, 0.43), Color(0.36, 0.33, 0.31), Color(0.5, 0.5, 0.5), Color(0.3, 0.31, 0.33)]


static func build(list: Array) -> Dictionary:
	var walls: Array = []
	var roofs: Array = []
	for b in list:
		var wall := SurfaceTool.new()
		wall.begin(Mesh.PRIMITIVE_TRIANGLES)
		var roof := SurfaceTool.new()
		roof.begin(Mesh.PRIMITIVE_TRIANGLES)
		_building(b, wall, roof)
		for pair in [[wall, walls], [roof, roofs]]:
			var mi := MeshInstance3D.new()
			mi.mesh = pair[0].commit()
			if mi.mesh.get_surface_count() > 0:
				pair[1].append(mi)
	var out := {walls = MapTiles.merge(walls, TILE_M), roofs = MapTiles.merge(roofs, TILE_M)}
	for mi in walls + roofs:
		mi.free()
	return out


static func _footprint(b: Dictionary) -> PackedVector2Array:
	var pts := PackedVector2Array()
	if b.has("obb"):
		var cx: float = b.obb[0]
		var cz: float = b.obb[1]
		var hl: float = b.obb[2] / 2.0
		var hw: float = b.obb[3] / 2.0
		var a := Vector2(cos(b.obb[4]), sin(b.obb[4]))
		var n := Vector2(-a.y, a.x)
		var c := Vector2(cx, cz)
		pts = PackedVector2Array([c - a * hl - n * hw, c + a * hl - n * hw, c + a * hl + n * hw, c - a * hl + n * hw])
	else:
		for p in b.pts:
			pts.append(Vector2(p[0], p[1]))
	# counter-clockwise seen from above (x right, z down the screen): walls face outward
	var area := 0.0
	for i in pts.size():
		var p := pts[i]
		var q := pts[(i + 1) % pts.size()]
		area += p.x * q.y - q.x * p.y
	if area < 0.0:
		pts.reverse()
	return pts


static func _building(b: Dictionary, wall: SurfaceTool, roof: SurfaceTool) -> void:
	var pts := _footprint(b)
	var y0: float = b.base - SINK
	var top: float = b.base + b.wall
	var brick: bool = b.get("brick", false)
	var tint: Color = SIDING[int(b.colour) % SIDING.size()]
	var col := Color(1, 1, 1, 0) if brick else Color(tint.r, tint.g, tint.b, 1)
	var windows: bool = b.kind != "shed"
	var gable: bool = b.roof == "gable"
	for i in pts.size():
		var p := pts[i]
		var q := pts[(i + 1) % pts.size()]
		var length := p.distance_to(q)
		if length < 0.05:
			continue
		var n2 := Vector2(q.y - p.y, -(q.x - p.x)).normalized()
		var n := Vector3(n2.x, 0, n2.y)
		var uv2 := Vector2(length, b.wall - 0.3 if windows else 0.0)
		var v0: float = y0 - b.base
		var quad := [[p, y0, 0.0, v0], [q, y0, length, v0], [q, top, length, b.wall], [p, y0, 0.0, v0], [q, top, length, b.wall], [p, top, 0.0, b.wall]]
		for c in quad:
			wall.set_color(col)
			wall.set_normal(n)
			wall.set_uv(Vector2(c[2], c[3]))
			wall.set_uv2(uv2)
			wall.add_vertex(Vector3(c[0].x, c[1], c[0].y))
		# a gable end: the short sides of a gabled house (edges 1 and 3 of its box) rise to the ridge
		if gable and (i == 1 or i == 3):
			var mid := (p + q) / 2.0
			var ridge: float = top + b.ridge
			for c in [[p, top, 0.0, b.wall], [q, top, length, b.wall], [mid, ridge, length / 2.0, b.wall + b.ridge]]:
				wall.set_color(col)
				wall.set_normal(n)
				wall.set_uv(Vector2(c[2], c[3]))
				wall.set_uv2(uv2)
				wall.add_vertex(Vector3(c[0].x, c[1], c[0].y))
	var rcol: Color = ROOFS[int(b.colour) % ROOFS.size()] if b.kind == "house" else Color(0.62, 0.62, 0.6)
	if gable:
		# ridge along the long side, over the middle; eaves EAVE beyond the walls
		var a := (pts[1] - pts[0]).normalized()
		var hw := pts[1].distance_to(pts[2]) / 2.0
		var mid0 := (pts[0] + pts[3]) / 2.0 - a * EAVE
		var mid1 := (pts[1] + pts[2]) / 2.0 + a * EAVE
		var drop: float = EAVE * b.ridge / hw
		var ridge: float = top + b.ridge
		var length := mid0.distance_to(mid1)
		for side in [-1.0, 1.0]:
			var out_dir: Vector2 = (pts[3] - pts[0]).normalized() * side
			var e0 := mid0 + out_dir * (hw + EAVE)
			var e1 := mid1 + out_dir * (hw + EAVE)
			var slope := Vector3(out_dir.x * (hw + EAVE), -(b.ridge + drop), out_dir.y * (hw + EAVE))
			var nrm := Vector3(a.x, 0, a.y).cross(slope).normalized()
			if nrm.y < 0.0:
				nrm = -nrm
			var run := slope.length()
			var verts := [[mid0, ridge, 0.0, 0.0], [mid1, ridge, length, 0.0], [e1, top - drop, length, run],
				[mid0, ridge, 0.0, 0.0], [e1, top - drop, length, run], [e0, top - drop, 0.0, run]]
			for c in verts:
				roof.set_color(rcol)
				roof.set_normal(nrm)
				roof.set_uv(Vector2(c[2], c[3]) / 2.0)
				roof.add_vertex(Vector3(c[0].x, c[1], c[0].y))
	elif b.roof == "hip" or b.roof == "pyramid":
		_hip_roof(pts, top, b.ridge, rcol, roof)
	else:
		var tri := Geometry2D.triangulate_polygon(pts)
		for k in tri:
			roof.set_color(rcol)
			roof.set_normal(Vector3.UP)
			roof.set_uv(pts[k] / 2.0)
			roof.add_vertex(Vector3(pts[k].x, top + 0.05, pts[k].y))


## A hipped roof on a box footprint: the ridge runs along the long side, shortened by the width at each
## end (a pyramid when the box is square), four slopes down to eaves EAVE beyond the walls.
static func _hip_roof(pts: PackedVector2Array, top: float, rise: float, col: Color, roof: SurfaceTool) -> void:
	var a := (pts[1] - pts[0]).normalized()
	var length := pts[0].distance_to(pts[1])
	var hw := pts[1].distance_to(pts[2]) / 2.0
	var c := (pts[0] + pts[2]) / 2.0
	var half_ridge := maxf(0.0, length / 2.0 - hw)
	var drop := EAVE * rise / hw
	var ridge_y := top + rise
	var r0 := Vector3(c.x - a.x * half_ridge, ridge_y, c.y - a.y * half_ridge)
	var r1 := Vector3(c.x + a.x * half_ridge, ridge_y, c.y + a.y * half_ridge)
	var e: Array[Vector3] = []
	for p in pts:
		var out := (p - c)
		var grow := out + (a * signf(out.dot(a)) + Vector2(-a.y, a.x) * signf(out.dot(Vector2(-a.y, a.x)))) * EAVE
		e.append(Vector3(c.x + grow.x, top - drop, c.y + grow.y))
	var tris := [[e[0], e[1], r1], [e[0], r1, r0], [e[1], e[2], r1], [e[2], e[3], r0], [e[2], r0, r1], [e[3], e[0], r0]]
	for t in tris:
		var n: Vector3 = (t[1] - t[0]).cross(t[2] - t[0])
		if n.length_squared() < 1e-8:
			continue
		n = n.normalized()
		if n.y < 0.0:
			n = -n
		for v in t:
			roof.set_color(col)
			roof.set_normal(n)
			roof.set_uv(Vector2(v.x + v.z, v.y * 1.6) / 2.0)
			roof.add_vertex(v)
