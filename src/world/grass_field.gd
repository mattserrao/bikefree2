class_name GrassField
extends MultiMeshInstance3D
## Grass blades round the rider (build step 4): clumps on the grass ground within ~RING chunks of the
## camera, one MultiMesh (one draw, no shadows cast). The ground is a 7 × 7 grid of CHUNK_M chunks that
## follows the camera; a chunk that comes into the grid is filled from `sample` (the ground height where
## grass grows, NAN where it doesn't), at most FILLS_PER_FRAME a frame so crossing a chunk never hitches.
## The shader sways the blades and sinks them into the ground towards FAR_M.
##
## Budget: 49 chunks × PER_CHUNK clumps × 9 triangles ≈ 110k triangles, 1 draw; ~0.3 ms CPU a chunk fill.

const CHUNK_M := 8.0
const RING := 3                   ## chunks each side of the camera's
const PER_CHUNK := 250
const FAR_M := 26.0
const FILLS_PER_FRAME := 2

var sample: Callable              ## func(x: float, z: float) -> float: ground height, or NAN for no grass
var _slots := {}                  ## chunk → slot
var _free: Array[int] = []
var _queue: Array[Vector2i] = []
var _centre := Vector2i(1 << 30, 0)


func setup(p_sample: Callable) -> void:
	sample = p_sample
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = clump_mesh()
	var n := (2 * RING + 1) * (2 * RING + 1)
	mm.instance_count = n * PER_CHUNK
	var zero := Transform3D(Basis.from_scale(Vector3.ZERO), Vector3.ZERO)
	for i in mm.instance_count:
		mm.set_instance_transform(i, zero)
	multimesh = mm
	for s in n:
		_free.append(s)
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := ShaderMaterial.new()
	mat.shader = load("res://scenes/world/grass.gdshader")
	mat.set_shader_parameter("far_m", FAR_M)
	material_override = mat
	# the instances move with the camera: bounds wide enough never to be culled wrongly
	custom_aabb = AABB(Vector3(-1e5, -1e4, -1e5), Vector3(2e5, 2e4, 2e5))


## Three blades, each two segments, leaning out from the clump's centre: 9 triangles.
static func clump_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in 3:
		var a := TAU * k / 3.0 + 0.4
		var out := Vector3(cos(a), 0, sin(a))
		var side := Vector3(-out.z, 0, out.x)
		var h := 0.38 + 0.08 * k
		var w := 0.035
		var base := out * 0.05
		var mid := base + out * 0.06 + Vector3.UP * h * 0.55
		var tip := base + out * 0.16 + Vector3.UP * h
		var verts := [base - side * w, base + side * w, mid + side * w * 0.7, base - side * w, mid + side * w * 0.7, mid - side * w * 0.7,
			mid - side * w * 0.7, mid + side * w * 0.7, tip]
		var uvs := [0.0, 0.0, 0.55, 0.0, 0.55, 0.55, 0.55, 0.55, 1.0]
		var nrm := (Vector3.UP * 0.6 + out).normalized()
		for i in verts.size():
			st.set_normal(nrm)
			st.set_uv(Vector2(0.5, 1.0 - uvs[i]))
			st.add_vertex(verts[i])
	return st.commit()


## Follow the camera: chunks that left the grid give up their slots, new ones queue (nearest first),
## and a few are filled this frame.
func update(cam: Vector3) -> void:
	if multimesh == null:
		return
	var c := Vector2i(floori(cam.x / CHUNK_M), floori(cam.z / CHUNK_M))
	if c != _centre:
		_centre = c
		for k in _slots.keys():
			if absi(k.x - c.x) > RING or absi(k.y - c.y) > RING:
				_clear(_slots[k])
				_free.append(_slots[k])
				_slots.erase(k)
		_queue = _queue.filter(func(k: Vector2i) -> bool: return absi(k.x - c.x) <= RING and absi(k.y - c.y) <= RING)
		for dz in range(-RING, RING + 1):
			for dx in range(-RING, RING + 1):
				var k := c + Vector2i(dx, dz)
				if not _slots.has(k) and not _queue.has(k):
					_queue.append(k)
		_queue.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return (a - c).length_squared() < (b - c).length_squared())
	for i in FILLS_PER_FRAME:
		if _queue.is_empty() or _free.is_empty():
			break
		var k: Vector2i = _queue.pop_front()
		var slot: int = _free.pop_back()
		_slots[k] = slot
		_fill(k, slot)


## Chunks filled or waiting (for tests).
func pending() -> int:
	return _queue.size()


func filled() -> int:
	return _slots.size()


func _clear(slot: int) -> void:
	var zero := Transform3D(Basis.from_scale(Vector3.ZERO), Vector3.ZERO)
	for i in PER_CHUNK:
		multimesh.set_instance_transform(slot * PER_CHUNK + i, zero)


func _fill(k: Vector2i, slot: int) -> void:
	var zero := Transform3D(Basis.from_scale(Vector3.ZERO), Vector3.ZERO)
	var b := blades(k, sample)
	for i in PER_CHUNK:
		var idx := slot * PER_CHUNK + i
		var xf = b[i]
		if xf == null:
			multimesh.set_instance_transform(idx, zero)
		else:
			multimesh.set_instance_transform(idx, xf)
			multimesh.set_instance_custom_data(idx, Color(fposmod(xf.origin.x * 7.31 + xf.origin.z * 3.17, 1.0), 0, 0, 0))


## A chunk's PER_CHUNK clumps (the same every time it's filled): a transform each, or null where
## `sample` says no grass.
static func blades(k: Vector2i, p_sample: Callable) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(k)
	var out := []
	for i in PER_CHUNK:
		var x := (k.x + rng.randf()) * CHUNK_M
		var z := (k.y + rng.randf()) * CHUNK_M
		var yaw := rng.randf() * TAU
		var s := rng.randf_range(0.7, 1.35)
		var sy := s * rng.randf_range(0.8, 1.2)
		var h: float = p_sample.call(x, z)
		out.append(null if is_nan(h) else Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3(s, sy, s)), Vector3(x, h - 0.02, z)))
	return out
