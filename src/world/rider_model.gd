class_name RiderModel
extends Node3D
## A rider on a road bike, posed every frame: the cranks turn at the rider's cadence, the legs follow the
## pedals (two-bone IK, knees forward), hands on the hoods, wheels roll with the speed. Forward is −Z,
## the ground is y = 0.
##
## Cheap to draw: the body and cranks are one skinned mesh (a bone per part, posed on the GPU), the frame
## one static mesh, each wheel one mesh; all vertex-coloured with one material. 4 draws (+ shadows),
## ~2.5k triangles. Stands in for the MPFB 2 rider (PLAN step 6), which keeps this rig's part names.

const WHEEL_R := 0.336
const REAR_Z := 0.41
const FRONT_Z := -0.58
const BB := Vector3(0, 0.27, 0.0)           ## bottom bracket
const CRANK := 0.172
const SADDLE := Vector3(0, 0.99, 0.2)
const HOODS := Vector3(0, 0.97, -0.52)
const THIGH := 0.45
const SHIN := 0.47
const HIP_W := 0.095
const SHOULDER := Vector3(0, 1.36, -0.27)
const UPPER_ARM := 0.3
const FOREARM := 0.3

var crank_angle := 0.0
var jersey: Color
var frame_colour: Color
var helmet_colour: Color
var _skel: Skeleton3D
var _bones := {}            ## part → bone index
var _wheels: Array[Node3D] = []


func _init(p_jersey := Color(0.1, 0.25, 0.55), p_frame := Color(0.75, 0.1, 0.08), p_helmet := Color(0.95, 0.95, 0.95)) -> void:
	jersey = p_jersey
	frame_colour = p_frame
	helmet_colour = p_helmet
	_build()
	pose(0.0, 0.0, 0.0)


static func _material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.vertex_color_is_srgb = true
	m.roughness = 0.55
	return m


## Add a primitive's triangles to a SurfaceTool: transformed, coloured, and (bone ≥ 0) bound to a bone.
static func _add(st: SurfaceTool, prim: PrimitiveMesh, xf: Transform3D, colour: Color, bone := -1) -> void:
	var a := prim.get_mesh_arrays()
	var verts: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
	var norms: PackedVector3Array = a[Mesh.ARRAY_NORMAL]
	var idx: PackedInt32Array = a[Mesh.ARRAY_INDEX]
	for i in idx:
		st.set_color(colour)
		st.set_normal((xf.basis * norms[i]).normalized())
		if bone >= 0:
			st.set_bones(PackedInt32Array([bone, 0, 0, 0]))
			st.set_weights(PackedFloat32Array([1.0, 0.0, 0.0, 0.0]))
		st.add_vertex(xf * verts[i])


static func _capsule(radius: float) -> CapsuleMesh:
	var c := CapsuleMesh.new()
	c.radius = radius
	c.height = 1.0
	c.radial_segments = 10
	c.rings = 2
	return c


static func _cylinder(radius: float, sides := 6) -> CylinderMesh:
	var c := CylinderMesh.new()
	c.top_radius = radius
	c.bottom_radius = radius
	c.height = 1.0
	c.radial_segments = sides
	c.rings = 1
	return c


## The transform that stretches a unit, Y-up part from a to b.
static func span(a: Vector3, b: Vector3) -> Transform3D:
	var d := b - a
	var length := maxf(0.01, d.length())
	var y := d / length
	var x := y.cross(Vector3.FORWARD if absf(y.z) < 0.9 else Vector3.RIGHT).normalized()
	var z := x.cross(y)
	return Transform3D(Basis(x, y * length, z), (a + b) / 2.0)


func _build() -> void:
	var mat := _material()
	var black := Color(0.04, 0.04, 0.05)
	var metal := Color(0.62, 0.62, 0.64)
	# the frame: one static mesh
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var head_top := Vector3(0, 0.86, -0.5)
	var head_bot := Vector3(0, 0.7, -0.53)
	var seat_top := Vector3(0, 0.88, 0.16)
	var rear := Vector3(0, WHEEL_R, REAR_Z)
	var front := Vector3(0, WHEEL_R, FRONT_Z)
	var stay := Vector3(0.05, 0, 0)
	var tubes := [
		[BB, head_bot, 0.022, frame_colour], [seat_top, head_top, 0.018, frame_colour], [BB, seat_top, 0.018, frame_colour],
		[BB + Vector3(0.03, 0, 0), rear + stay, 0.011, frame_colour], [BB - Vector3(0.03, 0, 0), rear - stay, 0.011, frame_colour],
		[seat_top, rear + stay, 0.009, frame_colour], [seat_top, rear - stay, 0.009, frame_colour],
		[head_bot, front + Vector3(0.04, 0, 0), 0.012, frame_colour], [head_bot, front - Vector3(0.04, 0, 0), 0.012, frame_colour],
		[head_top, Vector3(0, 0.93, -0.58), 0.014, black], [Vector3(-0.21, 0.93, -0.58), Vector3(0.21, 0.93, -0.58), 0.013, black],
		[seat_top, SADDLE - Vector3(0, 0.03, 0), 0.012, black],
		[SADDLE + Vector3(0, -0.02, 0.1), SADDLE + Vector3(0, -0.02, -0.14), 0.035, black]]
	for t in tubes:
		_add(st, _cylinder(t[2]), span(t[0], t[1]), t[3])
	var frame := MeshInstance3D.new()
	frame.name = "Frame"
	frame.mesh = st.commit()
	frame.material_override = mat
	add_child(frame)
	# the wheels: tyre and spokes, one mesh each
	for z in [REAR_Z, FRONT_Z]:
		var ws := SurfaceTool.new()
		ws.begin(Mesh.PRIMITIVE_TRIANGLES)
		var tor := TorusMesh.new()
		tor.inner_radius = WHEEL_R - 0.028
		tor.outer_radius = WHEEL_R
		tor.rings = 28
		tor.ring_segments = 6
		_add(ws, tor, Transform3D(Basis(Vector3.BACK, PI / 2.0), Vector3.ZERO), black)
		for k in 3:
			var sp := BoxMesh.new()
			sp.size = Vector3(0.006, WHEEL_R * 1.9, 0.01)
			_add(ws, sp, Transform3D(Basis(Vector3.RIGHT, k * PI / 3.0), Vector3.ZERO), metal)
		var w := MeshInstance3D.new()
		w.mesh = ws.commit()
		w.material_override = mat
		w.position = Vector3(0, WHEEL_R, z)
		add_child(w)
		_wheels.append(w)
	# the body and cranks: one skinned mesh, a bone per part
	_skel = Skeleton3D.new()
	_skel.name = "Skeleton"
	add_child(_skel)
	var skin := Color(0.85, 0.66, 0.52)
	var shorts := Color(0.05, 0.05, 0.06)
	var shoe := Color(0.92, 0.92, 0.9)
	var parts: Array = [["hips", _capsule(0.13), shorts], ["torso", _capsule(0.13), jersey]]
	for side in ["l", "r"]:
		parts += [["thigh_" + side, _capsule(0.075), shorts], ["shin_" + side, _capsule(0.055), skin],
			["foot_" + side, _capsule(0.045), shoe], ["upper_arm_" + side, _capsule(0.05), jersey],
			["forearm_" + side, _capsule(0.04), skin], ["crank_" + side, _cylinder(0.011, 5), metal]]
	var bs := SurfaceTool.new()
	bs.begin(Mesh.PRIMITIVE_TRIANGLES)
	for p in parts:
		var b := _skel.add_bone(p[0])
		_bones[p[0]] = b
		_add(bs, p[1], Transform3D.IDENTITY, p[2], b)
	var head_b := _skel.add_bone("head")
	_bones["head"] = head_b
	var sph := SphereMesh.new()
	sph.radius = 0.11
	sph.height = 0.22
	sph.radial_segments = 12
	sph.rings = 6
	_add(bs, sph, Transform3D.IDENTITY, skin, head_b)
	var hel := SphereMesh.new()
	hel.radius = 0.135
	hel.height = 0.2
	hel.is_hemisphere = true
	hel.radial_segments = 12
	hel.rings = 4
	_add(bs, hel, Transform3D(Basis(Vector3.RIGHT, deg_to_rad(-20)), Vector3(0, 0.03, 0)), helmet_colour, head_b)
	var body := MeshInstance3D.new()
	body.name = "Body"
	body.mesh = bs.commit()
	body.material_override = mat
	_skel.add_child(body)
	body.skeleton = NodePath("..")
	body.skin = _skel.create_skin_from_rest_transforms()
	# a skinned mesh's bounds come from its rest pose: give it room for the whole rider
	body.custom_aabb = AABB(Vector3(-0.6, -0.2, -1.0), Vector3(1.2, 2.0, 2.0))


func _set_part(part: String, xf: Transform3D) -> void:
	var b: int = _bones[part]
	_skel.set_bone_pose_position(b, xf.origin)
	_skel.set_bone_pose_rotation(b, xf.basis.orthonormalized().get_rotation_quaternion())
	_skel.set_bone_pose_scale(b, xf.basis.get_scale())


func _span(part: String, a: Vector3, b: Vector3) -> void:
	_set_part(part, span(a, b))


## Two-bone IK: the middle joint for a root, an end, the two lengths, and a pole the joint bends toward.
static func ik(root: Vector3, end: Vector3, a: float, b: float, pole: Vector3) -> Vector3:
	var d := end - root
	var dist := clampf(d.length(), absf(a - b) + 0.001, a + b - 0.001)
	var dir := d.normalized()
	var x := (dist * dist + a * a - b * b) / (2.0 * dist)
	var h := sqrt(maxf(0.0, a * a - x * x))
	var bend := (pole - dir * pole.dot(dir)).normalized()
	return root + dir * x + bend * h


## Where a bone-driven part sits now (for tests).
func part_origin(part: String) -> Vector3:
	return _skel.get_bone_pose_position(_bones[part])


## Pose for this frame: crank angle advanced by cadence, wheels by speed.
func pose(delta: float, speed_mps: float, cadence_rpm: float) -> void:
	crank_angle = fmod(crank_angle + cadence_rpm / 60.0 * TAU * delta, TAU)
	for w in _wheels:
		w.rotate_object_local(Vector3.RIGHT, -speed_mps * delta / WHEEL_R)
	var hip := SADDLE + Vector3(0, 0.05, 0.02)
	_span("hips", hip + Vector3(-0.07, 0, 0), hip + Vector3(0.07, 0, 0))
	_span("torso", hip + Vector3(0, 0.08, -0.02), SHOULDER)
	var neck := SHOULDER + Vector3(0, 0.05, -0.06)
	_set_part("head", Transform3D(Basis.IDENTITY, neck + Vector3(0, 0.1, -0.1)))
	for k in 2:
		var side := "l" if k == 0 else "r"
		var sx := -1.0 if k == 0 else 1.0
		var ang := crank_angle + (PI if k == 0 else 0.0)
		var pedal := BB + Vector3(sx * 0.1, CRANK * sin(ang), -CRANK * cos(ang))
		_span("crank_" + side, BB + Vector3(sx * 0.07, 0, 0), pedal)
		var h := hip + Vector3(sx * HIP_W, 0, 0)
		var ankle := pedal + Vector3(0, 0.07, 0.03)
		var knee := ik(h, ankle, THIGH, SHIN, Vector3(0, 0.4, -1.0))
		_span("thigh_" + side, h, knee)
		_span("shin_" + side, knee, ankle)
		_span("foot_" + side, ankle + Vector3(0, -0.03, 0.06), pedal + Vector3(0, 0.0, -0.09))
		var sh := SHOULDER + Vector3(sx * 0.17, 0, 0)
		var hand := HOODS + Vector3(sx * 0.2, 0.02, 0.0)
		var elbow := ik(sh, hand, UPPER_ARM, FOREARM, Vector3(sx * 0.3, -0.4, 0.6))
		_span("upper_arm_" + side, sh, elbow)
		_span("forearm_" + side, elbow, hand)
