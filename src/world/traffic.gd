class_name Traffic
extends Node3D
## Cars and people round the rider (open item 13): cars drive the map's roads on the right-hand lane,
## turning at random at junctions; people walk the sidewalks of a city map. Each is one MultiMesh (one draw
## each, cars cast shadows). Anyone more than DROP_M from the rider is put back on a road SPAWN_M–DROP_M
## away, out of sight, so the street stays busy wherever the ride goes without simulating the whole map.
##
## Budget: CARS × 72 + PEOPLE × 60 triangles (~12k), 2–3 draws (+ car shadows), ~0.2 ms CPU a frame.

const CARS := 48
const PEOPLE := 140
const DROP_M := 650.0
const SPAWN_M := 220.0
const CAR_KINDS := ["primary", "secondary", "tertiary", "residential"]
const COLOURS := [Color(0.82, 0.82, 0.84), Color(0.1, 0.1, 0.12), Color(0.55, 0.06, 0.06), Color(0.15, 0.25, 0.5),
	Color(0.6, 0.6, 0.62), Color(0.9, 0.9, 0.88), Color(0.25, 0.3, 0.28), Color(0.7, 0.55, 0.3)]

## One road for the movers: its centreline in the world, cumulative metres, and its ends' node ids.
class Lane:
	var id := ""
	var kind := ""
	var half_w := 3.0
	var pts := PackedVector3Array()
	var cum := PackedFloat32Array()
	var from := ""
	var to := ""
	var cars_ok := false
	var walk_ok := false

	func length() -> float:
		return cum[-1]

	## Position and forward direction at s metres along (clamped).
	func at(s: float) -> Array:
		s = clampf(s, 0.0, cum[-1])
		var lo := 0
		var hi := cum.size() - 1
		while hi - lo > 1:
			var mid := (lo + hi) / 2
			if cum[mid] <= s:
				lo = mid
			else:
				hi = mid
		var f := (s - cum[lo]) / maxf(1e-4, cum[hi] - cum[lo])
		var d := pts[hi] - pts[lo]
		return [pts[lo] + d * f, d.normalized() if d.length() > 1e-4 else Vector3.FORWARD]


## A mover: the lane it's on, which way, how far along, how fast, and its sideways offset (+ = right).
class Mover:
	var lane: Lane
	var forward := true
	var s := 0.0
	var speed := 10.0
	var side := 2.0
	var phase := 0.0

var lanes: Array[Lane] = []
var _by_node := {}          ## node id → Array[Lane]
var _cars: Array[Mover] = []
var _people: Array[Mover] = []
var _car_mm: MultiMesh
var _person_mm: MultiMesh
var _rng := RandomNumberGenerator.new()
var _rider := Vector3.ZERO
var _walk_lanes: Array[Lane] = []
var _bins := {}             ## BIN_M cell → lanes passing through it
const BIN_M := 200.0
var _car_lanes: Array[Lane] = []


## Build the lanes from the ride graph (world positions from the projection) and the movers.
func setup(graph: RideGraph, proj: MapProjection, widths: Dictionary, cars := true, people := false, seed := 7) -> void:
	_rng.seed = seed
	for e in graph.edges.values():
		var l := Lane.new()
		l.id = e.id
		l.kind = e.kind
		l.half_w = float(widths.get(e.kind, 7.0)) / 2.0
		l.from = e.from
		l.to = e.to
		var la: PackedFloat64Array = e.lat
		var lo: PackedFloat64Array = e.lon
		var el: PackedFloat64Array = e.ele
		var run := 0.0
		for i in la.size():
			var p := proj.to_world(la[i], lo[i], el[i])
			if i > 0:
				run += p.distance_to(l.pts[-1])
			l.pts.append(p)
			l.cum.append(run)
		if l.pts.size() < 2 or run < 5.0:
			continue
		lanes.append(l)
		for p in l.pts:
			var k := Vector2i(floori(p.x / BIN_M), floori(p.z / BIN_M))
			if not _bins.has(k):
				_bins[k] = []
			if not (_bins[k] as Array).has(l):
				_bins[k].append(l)
		for n in [l.from, l.to]:
			if not _by_node.has(n):
				_by_node[n] = []
			_by_node[n].append(l)
		l.cars_ok = CAR_KINDS.has(l.kind)
		l.walk_ok = l.kind != "path" and l.kind != "alley"
		if l.cars_ok:
			_car_lanes.append(l)
		if l.walk_ok:
			_walk_lanes.append(l)
	if cars and not _car_lanes.is_empty():
		_car_mm = _multimesh(car_mesh(), CARS, true)
		for i in CARS:
			var m := Mover.new()
			m.speed = _rng.randf_range(8.0, 14.0)
			_cars.append(m)
	if people and not _walk_lanes.is_empty():
		_person_mm = _multimesh(person_mesh(), PEOPLE, false)
		for i in PEOPLE:
			var m := Mover.new()
			m.speed = _rng.randf_range(1.1, 1.6)
			m.phase = _rng.randf() * TAU
			_people.append(m)


func _multimesh(mesh: Mesh, n: int, shadows: bool) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = mesh
	mm.instance_count = n
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.custom_aabb = AABB(Vector3(-1e5, -1e4, -1e5), Vector3(2e5, 2e4, 2e5))
	var mat := ShaderMaterial.new()
	mat.shader = load("res://scenes/world/movers.gdshader")
	var pal := PackedVector3Array()
	for c in COLOURS:
		var l: Color = c.srgb_to_linear()
		pal.append(Vector3(l.r, l.g, l.b))
	mat.set_shader_parameter("palette", pal)
	mmi.material_override = mat
	add_child(mmi)
	return mm


## Move everyone on by delta and put back anyone who's wandered off; `rider` is the rider's position.
func step(delta: float, rider: Vector3) -> void:
	_rider = rider
	for i in _cars.size():
		_move(_cars[i], delta, _car_lanes, true)
		_place(_car_mm, i, _cars[i], 0.0)
	for i in _people.size():
		_move(_people[i], delta, _walk_lanes, false)
		_place(_person_mm, i, _people[i], _people[i].phase)


func _move(m: Mover, delta: float, pool: Array[Lane], car: bool) -> void:
	if m.lane == null or _far(m):
		_respawn(m, pool, car)
		return
	m.s += m.speed * delta
	if m.s >= m.lane.length():
		# on to the next road at the node it reached (any but straight back, unless it's a dead end)
		var node := m.lane.to if m.forward else m.lane.from
		var next: Array = (_by_node.get(node, []) as Array).filter(func(l: Lane) -> bool: return l != m.lane and (l.cars_ok if car else l.walk_ok))
		if next.is_empty():
			m.forward = not m.forward
			m.s = 0.0
			return
		var l: Lane = next[_rng.randi() % next.size()]
		m.s -= m.lane.length()
		m.lane = l
		m.forward = l.from == node
		m.side = _side_for(l, car)


func _far(m: Mover) -> bool:
	var p: Vector3 = m.lane.at(m.s if m.forward else m.lane.length() - m.s)[0]
	return Vector2(p.x - _rider.x, p.z - _rider.z).length() > DROP_M


## Put a mover on a road between SPAWN_M and DROP_M from the rider (a road from the bins round the rider;
## the nearest place on it if nothing's in that ring).
func _respawn(m: Mover, pool: Array[Lane], car: bool) -> void:
	var seen := {}
	var c := Vector2i(floori(_rider.x / BIN_M), floori(_rider.z / BIN_M))
	var r := ceili(DROP_M * 0.9 / BIN_M)
	for dz in range(-r, r + 1):
		for dx in range(-r, r + 1):
			for l: Lane in _bins.get(c + Vector2i(dx, dz), []):
				if l.cars_ok if car else l.walk_ok:
					seen[l] = true
	var near: Array = seen.keys()
	if near.is_empty():
		near = pool
	for t in 16:
		var l: Lane = near[_rng.randi() % near.size()]
		var s := _rng.randf() * l.length()
		var p: Vector3 = l.at(s)[0]
		var d := Vector2(p.x - _rider.x, p.z - _rider.z).length()
		if d < DROP_M * 0.9 and (d > SPAWN_M or t >= 12):
			m.lane = l
			m.forward = _rng.randf() < 0.5
			m.s = s if m.forward else l.length() - s
			m.side = _side_for(l, car)
			return
	# the nearest point of the roads round the rider
	var best := INF
	for l in near:
		for i in l.pts.size():
			var d := Vector2(l.pts[i].x - _rider.x, l.pts[i].z - _rider.z).length()
			if d < best:
				best = d
				m.lane = l
				m.s = l.cum[i]
	m.forward = true
	m.side = _side_for(m.lane, car)


func _side_for(l: Lane, car: bool) -> float:
	if car:
		return clampf(l.half_w * 0.5, 1.9, 2.8)   # the right-hand lane, clear of the rider and pacer near the centreline
	return (l.half_w + 1.6) * (1.0 if _rng.randf() < 0.5 else -1.0)


func _place(mm: MultiMesh, i: int, m: Mover, phase: float) -> void:
	if m.lane == null:
		return
	var s := m.s if m.forward else m.lane.length() - m.s
	var r: Array = m.lane.at(s)
	var fwd: Vector3 = r[1] if m.forward else -r[1]
	var flat := Vector3(fwd.x, 0, fwd.z).normalized()
	var right := flat.cross(Vector3.UP)
	var pos: Vector3 = r[0] + right * m.side
	var basis := Basis.looking_at(fwd, Vector3.UP)
	mm.set_instance_transform(i, Transform3D(basis, pos))
	mm.set_instance_custom_data(i, Color(phase, m.speed, float(i % COLOURS.size()), 0))


## Movers on screen (for tests).
func car_count() -> int:
	return _cars.size()


func person_count() -> int:
	return _people.size()


func car(i: int) -> Mover:
	return _cars[i]


## A car: body and cabin boxes, wheels as dark blocks; forward −Z; the body takes the mover's colour
## (vertex alpha 1; movers.gdshader), glass and tyres keep theirs (alpha 0). 72 triangles.
static func car_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_box(st, Vector3(0, 0.62, 0), Vector3(1.8, 0.7, 4.4), Color(1, 1, 1, 1))
	_box(st, Vector3(0, 1.22, 0.25), Vector3(1.6, 0.55, 2.3), Color(0.12, 0.14, 0.17, 0))
	for x in [-0.8, 0.8]:
		for z in [-1.4, 1.4]:
			_box(st, Vector3(x, 0.33, z), Vector3(0.26, 0.66, 0.66), Color(0.05, 0.05, 0.05, 0))
	st.index()
	return st.commit()


## A person: legs, body and head; legs swing in the shader (vertex alpha 0.5 left, 0.25 right). 60 triangles.
static func person_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_box(st, Vector3(-0.1, 0.45, 0), Vector3(0.14, 0.9, 0.16), Color(0.2, 0.22, 0.3, 0.5))
	_box(st, Vector3(0.1, 0.45, 0), Vector3(0.14, 0.9, 0.16), Color(0.2, 0.22, 0.3, 0.25))
	_box(st, Vector3(0, 1.2, 0), Vector3(0.42, 0.62, 0.24), Color(1, 1, 1, 1))
	_box(st, Vector3(0, 1.64, 0), Vector3(0.2, 0.24, 0.22), Color(0.8, 0.62, 0.5, 0))
	_box(st, Vector3(0, 1.2, 0), Vector3(0.56, 0.5, 0.12), Color(1, 1, 1, 1))   # arms
	st.index()
	return st.commit()


static func _box(st: SurfaceTool, c: Vector3, s: Vector3, col: Color) -> void:
	var h := s / 2.0
	var faces := [[Vector3.RIGHT, Vector3.UP, Vector3.BACK], [Vector3.LEFT, Vector3.UP, Vector3.FORWARD],
		[Vector3.UP, Vector3.BACK, Vector3.RIGHT], [Vector3.DOWN, Vector3.FORWARD, Vector3.RIGHT],
		[Vector3.BACK, Vector3.UP, Vector3.LEFT], [Vector3.FORWARD, Vector3.UP, Vector3.RIGHT]]
	for f in faces:
		var n: Vector3 = f[0]
		var u: Vector3 = f[1]
		var v: Vector3 = f[2]
		var o := c + n * h
		var du := u * h
		var dv := v * h
		var quad := [o - du - dv, o + du - dv, o + du + dv, o - du + dv]
		var tri := [quad[0], quad[1], quad[2], quad[0], quad[2], quad[3]]
		if (quad[1] - quad[0]).cross(quad[2] - quad[0]).dot(n) > 0.0:
			tri = [quad[0], quad[2], quad[1], quad[0], quad[3], quad[2]]
		for p in tri:
			st.set_color(col)
			st.set_normal(n)
			st.add_vertex(p)
