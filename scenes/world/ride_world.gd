class_name RideWorld
extends Node3D
## The 3D world of a ride on a map: the ground (Terrain3D: NAIP colour over photo-scanned ground
## textures chosen by land cover), the roads (baked from Godot Road Generator), buildings (OSM), trees
## (three distances), the sky and sun (Sky3D), the rider and the chase camera.
##
## Built in code from maps/<id>/ (tools/build_map.py → tools/import_map.gd). Frame budget: the
## terrain clipmap is a few draw calls; roads one per visible 512 m tile, buildings two per visible
## 256 m tile (shadows only near), trees about a dozen near plus one per visible far tile; shadows
## only within 80 m of the rider.

## The chase camera (bikefree's "close" camera, js/world/pose.js): metres back, up, look-ahead.
const CAM_BACK := 3.3
const CAM_UP := 1.8
const CAM_AHEAD := 7.0
const CAM_LOOK_UP := -0.4
const CAM_FOV := 58.0
const CAM_GROUND := 1.6       ## never closer to the ground than this
const LANE_M := 1.6           ## ride this far right of the road's centre line

var world := {}
var projection: MapProjection
var terrain: Node3D
var sky: Node
var camera: Camera3D
var rider: RiderModel
var pacer: RiderModel
var grass: GrassField
var traffic: Traffic
var trees: TreeField
## Seconds for the wind, grass and water (the `world_time` shader global); QC shots freeze it.
var world_time := 0.0
var freeze_time := false
var _cam_pos := Vector3.ZERO
var _cam_look := Vector3.ZERO
var _placed := false


## Build the world for a map. Returns false if the map or a plugin is missing.
func _process(delta: float) -> void:
	if not freeze_time:
		world_time = fmod(world_time + delta, 3600.0)
	RenderingServer.global_shader_parameter_set(&"world_time", world_time)


func load_map(id: String) -> bool:
	var dir := "res://maps/%s" % id
	var w = JSON.parse_string(FileAccess.get_file_as_string(dir + "/world.json"))
	if typeof(w) != TYPE_DICTIONARY:
		push_error("No map %s (run tools/build_map.py and tools/import_map.gd)" % id)
		return false
	world = w
	projection = MapProjection.from_world(world)
	_make_camera()
	_make_sky()
	if not _make_terrain(dir):
		return false
	_make_roads(dir)
	_make_water(dir)
	_make_bridges(dir)
	_make_buildings(dir)
	_make_trees(dir)
	_make_grass()
	_make_rider()
	return true


func _make_camera() -> void:
	camera = Camera3D.new()
	camera.name = "ChaseCamera"
	camera.fov = CAM_FOV
	camera.near = 0.1
	camera.far = 6000.0
	add_child(camera)
	camera.current = true


func _make_sky() -> void:
	sky = load("res://addons/sky_3d/src/Sky3D.gd").new()
	sky.name = "Sky3D"
	add_child(sky)
	var tod = sky.get("tod")
	if tod != null:
		tod.set("game_time_enabled", false)
		tod.set("latitude", deg_to_rad(world.origin.lat))
		tod.set("longitude", deg_to_rad(world.origin.lon))
		tod.set("utc", -4.0)
		tod.set("month", 7)
		tod.set("day", 15)
		tod.set("year", 2026)
		tod.set("current_time", 15.5)
	var sun: DirectionalLight3D = sky.get("sun")
	if sun != null:
		sun.shadow_enabled = true
		sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
		sun.directional_shadow_max_distance = 80.0
	var moon: DirectionalLight3D = sky.get("moon")
	if moon != null:
		moon.shadow_enabled = false
	var env: Environment = sky.get("environment")
	if env != null:
		env.ssao_enabled = false
		env.glow_enabled = true
		env.glow_intensity = 0.3
		env.fog_enabled = true
		env.fog_density = 0.00025
		env.fog_aerial_perspective = 0.6


func _make_terrain(dir: String) -> bool:
	if not ClassDB.class_exists("Terrain3D"):
		push_error("Terrain3D isn't installed (tools/install_addons.sh terrain_3d)")
		return false
	terrain = ClassDB.instantiate("Terrain3D")
	terrain.name = "Terrain3D"
	terrain.set("region_size", int(world.region_size))
	terrain.set("vertex_spacing", float(world.grid.spacing))
	terrain.set("collision_mode", 0)   # no physics: the ride follows the route, not the ground
	terrain.set("mesh_lods", 7)
	terrain.set("mesh_size", 48)
	terrain.set("cast_shadows", GeometryInstance3D.SHADOW_CASTING_SETTING_ON)
	var mat = ClassDB.instantiate("Terrain3DMaterial")
	mat.set("world_background", 0)          # nothing outside the regions
	mat.set("auto_shader_enabled", false)
	mat.set("macro_variation_enabled", false)
	terrain.set("material", mat)
	# the ground textures, in the control map's order (tools/dress_map.py GROUND)
	var assets = ClassDB.instantiate("Terrain3DAssets")
	var scales := {grass = 0.2, forest = 0.16, soil = 0.16, gravel = 0.25, paved = 0.25}
	var names: Array = world.get("ground", ["grass"])
	for i in names.size():
		var ground = ClassDB.instantiate("Terrain3DTextureAsset")
		ground.set("name", names[i])
		ground.set("albedo_texture", load("res://maps/common/ground_%s_albedo_h.png" % names[i]))
		ground.set("normal_texture", load("res://maps/common/ground_%s_normal_r.png" % names[i]))
		ground.set("uv_scale", scales.get(names[i], 0.2))
		ground.set("normal_depth", 0.8)
		ground.set("detiling_rotation", 0.35)
		ground.set("detiling_shift", 0.25)
		assets.set_texture_asset(i, ground)
	terrain.set("assets", assets)
	add_child(terrain)
	terrain.set("data_directory", dir + "/terrain")
	terrain.set("clipmap_target", camera)
	return true


func _make_roads(dir: String) -> void:
	var roads: MapTiles = load(dir + "/roads.res")
	if roads == null:
		return
	var mat := ShaderMaterial.new()
	mat.shader = load("res://scenes/world/road.gdshader")
	mat.set_shader_parameter("atlas", load("res://addons/road-generator/resources/road_texture.png"))
	mat.set_shader_parameter("asphalt", load("res://maps/common/asphalt_albedo.png"))
	mat.set_shader_parameter("asphalt_normal", load("res://maps/common/asphalt_normal_r.png"))
	_add_tiles("Roads", roads, mat, false)


## Cars on the map's roads, and people on a city's sidewalks (world.json traffic / crowds), from its graph.
func add_traffic(graph: RideGraph) -> void:
	if traffic != null:
		traffic.queue_free()
		traffic = null
	if not world.get("traffic", true) and not world.get("crowds", false):
		return
	traffic = Traffic.new()
	traffic.name = "Traffic"
	add_child(traffic)
	traffic.setup(graph, projection, graph.json.get("widths", {}), world.get("traffic", true), world.get("crowds", false))


## Bridges under and over the bridged roads (MapTiles.beams, vertex-coloured). Older maps have none.
func _make_bridges(dir: String) -> void:
	if not ResourceLoader.exists(dir + "/bridges.res"):
		return
	var b: MapTiles = load(dir + "/bridges.res")
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.roughness = 0.75
	mat.metallic = 0.2
	_add_tiles("Bridges", b, mat, true, 3000.0)


## Rivers and ponds (MapTiles.water, water.gdshader). Older maps have none.
func _make_water(dir: String) -> void:
	if not ResourceLoader.exists(dir + "/water.res"):
		return
	var water: MapTiles = load(dir + "/water.res")
	if water.meshes.is_empty():
		return
	var mat := ShaderMaterial.new()
	mat.shader = load("res://scenes/world/water.gdshader")
	for k in 2:
		var n := FastNoiseLite.new()
		n.seed = 7 + k
		n.frequency = 0.03 if k == 0 else 0.05
		n.fractal_octaves = 3
		var tex := NoiseTexture2D.new()
		tex.width = 256
		tex.height = 256
		tex.seamless = true
		tex.as_normal_map = true
		tex.bump_strength = 6.0
		tex.generate_mipmaps = true
		tex.noise = n
		mat.set_shader_parameter("ripple_a" if k == 0 else "ripple_b", tex)
	_add_tiles("Water", water, mat, false)


func _add_tiles(node_name: String, tiles: MapTiles, mat: Material, shadows: bool, range_end := 0.0) -> void:
	var holder := Node3D.new()
	holder.name = node_name
	add_child(holder)
	for m in tiles.meshes:
		var mi := MeshInstance3D.new()
		mi.mesh = m
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visibility_range_end = range_end
		holder.add_child(mi)


func _make_buildings(dir: String) -> void:
	var walls: MapTiles = load(dir + "/walls.res") if ResourceLoader.exists(dir + "/walls.res") else null
	var roofs: MapTiles = load(dir + "/roofs.res") if ResourceLoader.exists(dir + "/roofs.res") else null
	if walls == null or roofs == null:
		return
	var wm := ShaderMaterial.new()
	wm.shader = load("res://scenes/world/building_wall.gdshader")
	for k in ["siding", "brick"]:
		wm.set_shader_parameter(k, load("res://maps/common/%s_albedo.png" % k))
		wm.set_shader_parameter(k + "_normal", load("res://maps/common/%s_normal_r.png" % k))
	var rm := ShaderMaterial.new()
	rm.shader = load("res://scenes/world/building_roof.gdshader")
	rm.set_shader_parameter("shingles", load("res://maps/common/roof_albedo.png"))
	rm.set_shader_parameter("shingles_normal", load("res://maps/common/roof_normal_r.png"))
	_add_tiles("Walls", walls, wm, true, 2500.0)
	_add_tiles("Roofs", roofs, rm, true, 2500.0)


## Grass blades round the rider, where the ground is mostly grass (GrassField).
func _make_grass() -> void:
	if terrain == null:
		return
	var grass_id: int = world.get("ground", []).find("grass")
	if grass_id < 0:
		return
	var data = terrain.get("data")
	grass = GrassField.new()
	grass.name = "Grass"
	add_child(grass)
	grass.setup(func(x: float, z: float) -> float:
		var p := Vector3(x, 0, z)
		var tid: Vector3 = data.get_texture_id(p)
		var on_grass := (int(tid.x) == grass_id and tid.z < 0.5) or (int(tid.y) == grass_id and tid.z >= 0.5)
		# the navigation bit marks roads, water and buildings: no blades (tools/dress_map.py control_map)
		return data.get_height(p) if on_grass and not data.get_control_navigation(p) else NAN)


func _make_trees(dir: String) -> void:
	if not ResourceLoader.exists(dir + "/trees.res"):
		return
	var sp: Array[TreeSpecies] = []
	for id in world.get("species", []):
		sp.append(load("res://maps/common/trees/%s.res" % id))
	trees = TreeField.new()
	trees.name = "Trees"
	add_child(trees)
	trees.setup(load(dir + "/trees.res"), sp)


## The rider (and the pacer, in other colours, hidden until it's on): RiderModel.
func _make_rider() -> void:
	rider = RiderModel.new()
	rider.name = "Rider"
	add_child(rider)
	pacer = RiderModel.new(Color(0.95, 0.55, 0.1), Color(0.15, 0.15, 0.18), Color(0.1, 0.1, 0.1))
	pacer.name = "Pacer"
	pacer.visible = false
	add_child(pacer)


## Where the rider is on the route (metres along it), on the right of the road. Returns the pose.
func pose_at(route: RideRoute, pos_m: float) -> Transform3D:
	var a := route.at(pos_m - 4.0)
	var b := route.at(pos_m + 4.0)
	var c := route.at(pos_m)
	var pa := projection.to_world(a.lat, a.lon, a.ele)
	var pb := projection.to_world(b.lat, b.lon, b.ele)
	var p := projection.to_world(c.lat, c.lon, c.ele)
	var fwd := pb - pa
	if fwd.length() < 0.01:
		fwd = Vector3.FORWARD
	fwd = fwd.normalized()
	var right := fwd.cross(Vector3.UP).normalized()
	var basis := Basis.looking_at(fwd, Vector3.UP)
	return Transform3D(basis, p + right * LANE_M)


## Place the pacer for this frame (pos_m NAN: hidden).
func update_pacer(route: RideRoute, pos_m: float, speed_mps: float, cadence_rpm: float, delta: float) -> void:
	if pacer == null:
		return
	pacer.visible = route != null and not is_nan(pos_m)
	if pacer.visible:
		var xf := pose_at(route, pos_m)
		pacer.global_transform = Transform3D(xf.basis, xf.origin + xf.basis.x * 0.6)   # a little right of you, clear of the oncoming lane
		pacer.pose(delta, speed_mps, cadence_rpm)


## Place the rider and the camera for this frame.
func update_ride(route: RideRoute, pos_m: float, speed_mps: float, delta: float, cadence_rpm := 85.0) -> void:
	if route == null or rider == null:
		return
	var xf := pose_at(route, pos_m)
	rider.global_transform = xf
	rider.pose(delta, speed_mps, cadence_rpm if speed_mps > 0.3 else 0.0)
	var fwd := -xf.basis.z
	var flat := Vector3(fwd.x, 0, fwd.z).normalized()
	var want := xf.origin - flat * CAM_BACK + Vector3.UP * CAM_UP
	var look := xf.origin + flat * CAM_AHEAD + Vector3.UP * (CAM_UP + CAM_LOOK_UP + fwd.y * CAM_AHEAD)
	if terrain != null:
		var g: float = terrain.get("data").get_height(want)
		if is_finite(g):
			want.y = maxf(want.y, g + CAM_GROUND)
	if not _placed:
		_cam_pos = want
		_cam_look = look
		_placed = true
	else:
		var k := 1.0 - exp(-delta * 6.0)
		_cam_pos = _cam_pos.lerp(want, k)
		_cam_look = _cam_look.lerp(look, k)
	camera.global_position = _cam_pos
	camera.look_at(_cam_look, Vector3.UP)
	if trees != null:
		trees.follow(_cam_pos)
	if grass != null:
		grass.update(_cam_pos)
	if traffic != null:
		traffic.step(delta, xf.origin)


## The map's attribution line, for the screen.
func attribution() -> String:
	return world.get("attribution", "")
