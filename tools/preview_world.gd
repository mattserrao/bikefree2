extends SceneTree
## Render frames of a map's ride to PNG, for checking the world without the Mac:
##
##   xvfb-run -s "-screen 0 1440x900x24" godot --path . --script res://tools/preview_world.gd -- <map> <metres> [<metres> …] [--top [m]] [--out dir]
##
## --top looks straight down on the rider from m metres up (default 1200).
##
## Writes <out>/<map>-<metres>.png (default out: user://previews) and prints draw calls,
## triangles and the frame time of each view (on a software renderer the time means nothing).

func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var map_id := args[0] if args.size() > 0 else "cny-howlett"
	var out := "user://previews"
	var spots: Array[float] = []
	var top := args.has("--top")
	var top_m := 1200.0
	var i := 1
	while i < args.size():
		if args[i] == "--top":
			if i + 1 < args.size() and args[i + 1].is_valid_float() and args[i + 1].to_float() >= 20.0 and args.find("--top") == i:
				top_m = args[i + 1].to_float()
				i += 1
			i += 1
			continue
		if args[i] == "--out":
			out = args[i + 1]
			i += 2
			continue
		spots.append(args[i].to_float())
		i += 1
	if spots.is_empty():
		spots = [0.0, 2500.0, 5000.0]
	DirAccess.make_dir_recursive_absolute(out)
	var w := RideWorld.new()
	root.add_child(w)
	if not w.load_map(map_id):
		quit(1)
		return
	var g := RideGraph.load_file(MapRegistry.entry(map_id).graph)
	var route := g.preset_route(w.world.preset)
	w.add_traffic(g)
	for s in spots:
		w._placed = false
		for f in 40:
			w.update_ride(route, s, 8.0, 1.0 / 60.0, 88.0)
			w.update_pacer(route, s + 7.0, 8.0, 86.0, 1.0 / 60.0)
			if top:   # straight down from 1.2 km over the rider
				w.camera.global_position = w.rider.global_position + Vector3(0, top_m, 0)
				w.camera.look_at(w.rider.global_position, Vector3.FORWARD)
			await process_frame
		var img := root.get_viewport().get_texture().get_image()
		var path := "%s/%s-%d%s.png" % [out, map_id, int(s), "-top" if top else ""]
		img.save_png(path)
		var draws := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)
		var tris := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)
		print("%s: %d draw calls, %d triangles" % [path, draws, tris])
	quit()
