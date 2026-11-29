extends SceneTree
## The CPU side of "no hitch crossing areas" (PLAN step 5): ride a map's route headless at a steady speed
## and time the world's own work each frame (camera, trees refilled, grass chunks, traffic). Prints the
## mean, the 99th percentile and the worst frame, and where along the route the worst ones were.
##
##   godot --headless --path . --script res://tools/hitch_check.gd -- <map> [km/h=36] [minutes=5]
##
## The GPU's share is the Mac's to measure (the benchmark); this is what the scripts cost on this machine.

func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var id := args[0] if args.size() > 0 else "cny-howlett"
	var kmh := args[1].to_float() if args.size() > 1 else 36.0
	var minutes := args[2].to_float() if args.size() > 2 else 5.0
	var m := MapRegistry.entry(id)
	var w := RideWorld.new()
	root.add_child(w)
	if not w.load_map(id):
		quit(1)
		return
	var g := RideGraph.load_file(m.graph)
	w.add_traffic(g)
	var route := g.preset_route(w.world.preset)
	var dt := 1.0 / 60.0
	var v := kmh / 3.6
	var frames := int(minutes * 60.0 * 60.0)
	var times := PackedFloat32Array()
	var worst: Array = []
	var s := 0.0
	for f in frames:
		var t0 := Time.get_ticks_usec()
		w.update_ride(route, fposmod(s, route.total), v, dt, 88.0)
		var us := float(Time.get_ticks_usec() - t0)
		times.append(us)
		worst.append([us, s])
		s += v * dt
		if f % 600 == 0:
			await process_frame   # let the engine breathe (loads, frees)
	var sorted := times.duplicate()
	sorted.sort()
	worst.sort_custom(func(a, b) -> bool: return a[0] > b[0])
	var mean := 0.0
	for x in times:
		mean += x
	mean /= times.size()
	print("%s: %d frames at %d km/h over %.1f km: world update mean %.2f ms, 99th %.2f ms, worst %.2f ms" % [id, frames, roundi(kmh), s / 1000.0, mean / 1000.0, sorted[int(sorted.size() * 0.99)] / 1000.0, sorted[-1] / 1000.0])
	print("  worst at: " + ", ".join(worst.slice(0, 5).map(func(x) -> String: return "%.1f ms @ %d m" % [x[0] / 1000.0, roundi(fposmod(x[1], route.total))])))
	quit()
