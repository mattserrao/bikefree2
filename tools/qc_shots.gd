extends SceneTree
## QC shots: every map, the same spots along its route, the same light and a frozen clock (wind, grass and
## water stand still), so two runs can be compared picture by picture (PLAN step 7).
##
##   tools/sw_render.sh --script res://tools/qc_shots.gd -- [--maps a,b] [--spots 6] [--out dir] [--baseline dir]
##
## Writes <out>/<map>-<k>.png and <out>/qc.json (draw calls and triangles per shot). With --baseline, compares
## each shot with the baseline's: prints the share of pixels that moved and writes <out>/<map>-<k>-diff.png;
## exits 1 when a shot moved more than MOVED_MAX (or a map lost a shot). Shots already in <out> are kept
## (so a run the software renderer crashed resumes where it stopped).

const MOVED_MAX := 0.02          ## share of pixels allowed to change by more than PIXEL_TOL
const PIXEL_TOL := 0.08          ## per channel, 0–1
const CLOCK := 12.0              ## world_time for every shot (s)

var _out := "user://qc/latest"
var _baseline := ""


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var maps: Array = MapRegistry.list().map(func(m: Dictionary) -> String: return m.id)
	var spots := 6
	var i := 0
	while i < args.size():
		match args[i]:
			"--maps": maps = Array(args[i + 1].split(","))
			"--spots": spots = args[i + 1].to_int()
			"--out": _out = args[i + 1]
			"--baseline": _baseline = args[i + 1]
		i += 2
	DirAccess.make_dir_recursive_absolute(_out)
	var report: Dictionary = JsonFile.read(_out.path_join("qc.json"), {})
	for id in maps:
		var m := MapRegistry.entry(id)
		if m.is_empty():
			printerr("qc: no map %s" % id)
			continue
		await _shoot(m, spots, report)
	JsonFile.write(_out.path_join("qc.json"), report)
	var bad := 0
	if _baseline != "":
		bad = _compare(report)
	print("qc: %d shots in %s%s" % [report.size(), ProjectSettings.globalize_path(_out), ("; %d differ from the baseline" % bad) if _baseline != "" else ""])
	quit(1 if bad > 0 else 0)


func _shoot(m: Dictionary, spots: int, report: Dictionary) -> void:
	var todo: Array[int] = []
	for k in spots:
		if not FileAccess.file_exists(_out.path_join("%s-%d.png" % [m.id, k])):
			todo.append(k)
	if todo.is_empty():
		return
	var w := RideWorld.new()
	root.add_child(w)
	if not w.load_map(m.id):
		w.queue_free()
		return
	w.freeze_time = true
	w.world_time = CLOCK
	var g := RideGraph.load_file(m.graph)
	var route := g.preset_route(w.world.preset)
	w.add_traffic(g)
	for k in todo:
		var s := route.total * (k + 0.5) / spots
		w._placed = false
		w.rider.crank_angle = 0.0
		for f in 40:
			w.update_ride(route, s, 8.0, 1.0 / 60.0, 88.0)
			await process_frame
		var name := "%s-%d" % [m.id, k]
		root.get_viewport().get_texture().get_image().save_png(_out.path_join(name + ".png"))
		report[name] = {map = m.id, metres = roundi(s),
			draws = RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
			triangles = RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)}
		JsonFile.write(_out.path_join("qc.json"), report)
		print("qc: %s at %d m: %d draw calls, %d triangles" % [name, roundi(s), report[name].draws, report[name].triangles])
	w.queue_free()
	await process_frame


## Compare every shot with the baseline's: returns how many moved too much (or are missing here).
func _compare(report: Dictionary) -> int:
	var bad := 0
	var base: Dictionary = JsonFile.read(_baseline.path_join("qc.json"), {})
	for name in base:
		var a_path := _out.path_join(name + ".png")
		if not FileAccess.file_exists(a_path):
			print("qc: %s missing" % name)
			bad += 1
			continue
		var r := diff(Image.load_from_file(ProjectSettings.globalize_path(_baseline.path_join(name + ".png"))), Image.load_from_file(ProjectSettings.globalize_path(a_path)))
		r.image.save_png(_out.path_join(name + "-diff.png"))
		var was: Dictionary = base[name]
		var now: Dictionary = report.get(name, {})
		var flag := "  << moved" if r.moved > MOVED_MAX else ""
		print("qc: %-22s %5.1f %% moved   draws %d → %d   triangles %d → %d%s" % [name, r.moved * 100.0, was.get("draws", 0), now.get("draws", 0), was.get("triangles", 0), now.get("triangles", 0), flag])
		if r.moved > MOVED_MAX:
			bad += 1
	return bad


## The share of pixels that differ by more than PIXEL_TOL in any channel, and a picture of where (red).
static func diff(a: Image, b: Image) -> Dictionary:
	if a.get_size() != b.get_size():
		b = b.duplicate()
		b.resize(a.get_width(), a.get_height())
	a.convert(Image.FORMAT_RGB8)
	b.convert(Image.FORMAT_RGB8)
	var out := Image.create(a.get_width(), a.get_height(), false, Image.FORMAT_RGB8)
	var pa := a.get_data()
	var pb := b.get_data()
	var po := PackedByteArray()
	po.resize(pa.size())
	var tol := int(PIXEL_TOL * 255.0)
	var moved := 0
	for p in range(0, pa.size(), 3):
		var d := maxi(absi(pa[p] - pb[p]), maxi(absi(pa[p + 1] - pb[p + 1]), absi(pa[p + 2] - pb[p + 2])))
		var grey := (pa[p] + pa[p + 1] + pa[p + 2]) / 9   # the baseline, dimmed
		if d > tol:
			moved += 1
			po[p] = 255
			po[p + 1] = grey
			po[p + 2] = grey
		else:
			po[p] = grey
			po[p + 1] = grey
			po[p + 2] = grey
	out.set_data(a.get_width(), a.get_height(), false, Image.FORMAT_RGB8, po)
	return {moved = float(moved) / float(pa.size() / 3), image = out}
