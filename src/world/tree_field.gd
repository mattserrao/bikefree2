class_name TreeField
extends Node3D
## A map's trees on screen (build step 4). Three distances, each a MultiMesh:
##   near (LOD0, under NEAR_M): each species' detailed tree, with shadows;
##   middle (LOD1, to MID_M): each species' light tree;
##   far (impostors, to FAR_M): two crossed cards from the atlas, every species in one MultiMesh per
##   IMPOSTOR_TILE_M tile, built once.
## Near and middle hold only the trees round the rider, in four quadrants each (frustum-culled apart),
## refilled from the map's 64 m bins when the rider has moved REFILL_M. The shaders cross-fade the distances (dithered) by the global
## `rider_camera`, so shadows agree with what's drawn.
## Budget at CNY's densest (60 % forest): ~12 draws near/middle (+ shadows), one per visible far tile.

const NEAR_M := 60.0
const MID_M := 300.0
const FAR_M := 3000.0
const FADE_M := 15.0
const REFILL_M := 10.0
const IMPOSTOR_TILE_M := 512.0

var trees: MapTrees
var species: Array[TreeSpecies] = []
var _near: Array = []   # per species: 4 MultiMeshes (quadrants)
var _mid: Array = []
var _centre := Vector3(INF, 0, INF)


func setup(p_trees: MapTrees, p_species: Array[TreeSpecies]) -> void:
	trees = p_trees
	species = p_species
	if not RenderingServer.global_shader_parameter_get_list().has(&"rider_camera"):
		RenderingServer.global_shader_parameter_add(&"rider_camera", RenderingServer.GLOBAL_VAR_TYPE_VEC3, Vector3.ZERO)
	var bark_tex: Texture2D = load("res://maps/common/bark_albedo.png")
	var bark_nrm: Texture2D = load("res://maps/common/bark_normal_r.png")
	for t in species:
		var leaf_tex: Texture2D = load("res://maps/common/leaves_%s.png" % t.leaves)
		for lod in 2:
			var near := lod == 0
			var lo := 0.0 if near else NEAR_M
			var hi := NEAR_M if near else MID_M
			var mesh: ArrayMesh = (t.lod0 if near else t.lod1).duplicate()
			var bark := _material("res://scenes/world/trees/tree_bark.gdshader", lo, hi)
			bark.set_shader_parameter("bark", bark_tex)
			bark.set_shader_parameter("bark_normal", bark_nrm)
			var leaf := _material("res://scenes/world/trees/tree_leaves.gdshader", lo, hi)
			leaf.set_shader_parameter("leaves", leaf_tex)
			if t.leaves == "conifer":
				leaf.set_shader_parameter("tint_b", Color(0.8, 0.9, 0.85))
				leaf.set_shader_parameter("sway", 0.05)
			mesh.surface_set_material(0, bark)
			mesh.surface_set_material(1, leaf)
			var quads: Array[MultiMesh] = []
			for q in 4:
				var mm := MultiMesh.new()
				mm.transform_format = MultiMesh.TRANSFORM_3D
				mm.use_custom_data = true
				mm.mesh = mesh
				var mmi := MultiMeshInstance3D.new()
				mmi.name = "%s_lod%d_%d" % [t.id, lod, q]
				mmi.multimesh = mm
				mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if near else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				add_child(mmi)
				quads.append(mm)
			(_near if near else _mid).append(quads)
	_make_impostors()


func _material(shader: String, near: float, far: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load(shader)
	m.set_shader_parameter("lod_near", near)
	m.set_shader_parameter("lod_far", far)
	m.set_shader_parameter("fade_m", FADE_M)
	return m


func _make_impostors() -> void:
	var h := TreeSpecies.REF_HEIGHT
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var x := 0.51 * h
	for axis in [Vector3.RIGHT, Vector3.BACK]:
		var n: Vector3 = axis.cross(Vector3.UP)
		var c := [[-x, -0.01 * h, 0.0, 1.0], [x, -0.01 * h, 1.0, 1.0], [x, 1.01 * h, 1.0, 0.0], [-x, 1.01 * h, 0.0, 0.0]]
		for k in [0, 1, 2, 0, 2, 3]:
			st.set_normal(n)
			st.set_uv(Vector2(c[k][2], c[k][3]))
			st.add_vertex(axis * c[k][0] + Vector3.UP * c[k][1])
	var quad := st.commit()
	var mat := _material("res://scenes/world/trees/tree_impostor.gdshader", MID_M - FADE_M, FAR_M)
	mat.set_shader_parameter("atlas", load("res://maps/common/trees/impostors.png"))
	mat.set_shader_parameter("cells", float(species.size()))
	quad.surface_set_material(0, mat)
	# group the bins into tiles
	var tiles := {}
	for key in trees.bins:
		var tile := Vector2i(floori(key.x * MapTrees.BIN_M / IMPOSTOR_TILE_M), floori(key.y * MapTrees.BIN_M / IMPOSTOR_TILE_M))
		if not tiles.has(tile):
			tiles[tile] = PackedFloat32Array()
		for buf in trees.bins[key]:
			tiles[tile].append_array(buf)
	for tile in tiles:
		var buf: PackedFloat32Array = tiles[tile]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.mesh = quad
		mm.instance_count = buf.size() / MapTrees.STRIDE
		mm.buffer = buf
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "far_%d_%d" % [tile.x, tile.y]
		mmi.multimesh = mm
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.visibility_range_end = FAR_M + IMPOSTOR_TILE_M
		add_child(mmi)


## Call every frame with the camera's position.
func follow(cam: Vector3) -> void:
	RenderingServer.global_shader_parameter_set(&"rider_camera", cam)
	if Vector2(cam.x - _centre.x, cam.z - _centre.z).length() < REFILL_M:
		return
	_centre = cam
	for sp in species.size():
		var near := trees.gather(cam.x, cam.z, NEAR_M + FADE_M * 0.5 + REFILL_M, sp)
		var mid := trees.gather(cam.x, cam.z, MID_M + FADE_M * 0.5 + REFILL_M, sp)
		for q in 4:
			_fill(_near[sp][q], near[q])
			_fill(_mid[sp][q], mid[q])


func _fill(mm: MultiMesh, buf: PackedFloat32Array) -> void:
	var n := buf.size() / MapTrees.STRIDE
	if mm.instance_count != n:
		mm.instance_count = n
	if n > 0:
		mm.buffer = buf
