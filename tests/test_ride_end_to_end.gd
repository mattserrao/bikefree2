extends RefCounted
## The step-2 gate, headless: a built-in workout ridden end to end on the demo trainer (the rider
## at 88 rpm, the trainer holding each step's target), saved, and exported as .fit. The file is
## written to user://e2e/ for tools/check_fit.mjs, which reads it with Garmin's own SDK.

const OUT := "user://e2e/quick-spin-20.fit"


func test_quick_spin_20_end_to_end(t) -> void:
	var ms := [1e6]
	var wall0 := 1795000000000.0
	var tr := DemoTrainer.new()
	tr.cadence_rpm = 88.0
	tr.now_ms = func() -> float: return ms[0]
	var settings := Settings.DEFAULTS.duplicate()
	settings.ftp = 220
	var s := Session.new()
	s.now_ms = func() -> float: return ms[0]
	s.wall_ms = func() -> float: return wall0 + ms[0]
	s.clock_running = false
	s.setup(tr, settings)
	var w := Workout.built_in("builtin-openers-20")
	s.set_workout(w)
	var segments := [0]
	s.segment_changed.connect(func() -> void: segments[0] += 1)
	var finished := [false]
	s.workout_finished.connect(func() -> void: finished[0] = true)
	# ride it at 60 fps frames
	var targets_ok := true
	var frames := 0
	while not finished[0] and frames < 60 * 60 * 30:
		ms[0] += 1000.0 / 60.0
		s.clock(ms[0])
		frames += 1
		var wt := s.workout_target()
		if wt >= 0 and s.target.get("source") == "workout":
			targets_ok = targets_ok and tr.erg == wt
	t.ok(finished[0], "finished after %d frames" % frames)
	t.ok(targets_ok, "the trainer always held the step's target")
	t.eq(segments[0], w.segments.size() - 1, "every step reached")
	t.near(s.workout_t, w.duration, 0.3, "workout time")
	# a few seconds more after the workout, then finish
	for i in 240:
		ms[0] += 1000.0 / 60.0
		s.clock(ms[0])
	var ride := s.finish()
	t.ok(absi(ride.summary.timer_s - int(w.duration) - 4) <= 1, "timer %d s for a %d s workout" % [ride.summary.timer_s, w.duration])
	t.ok(ride.laps.size() >= w.segments.size(), "a lap per step (%d laps)" % ride.laps.size())
	t.ok(ride.summary.avg_power > 100 and ride.summary.avg_power < 220, "avg power %f" % ride.summary.avg_power)
	t.ok(ride.summary.distance_m > 5000, "distance %f m" % ride.summary.distance_m)
	t.ok(ride.summary.avg_hr != null, "heart rate recorded")
	# saved and exported
	var store := RideStore.new("user://e2e/rides")
	t.eq(store.save_finished_ride(ride), OK)
	var back := store.get_ride(ride.id)
	t.eq(back.samples.size(), ride.samples.size(), "saved in full")
	var fit := Recorder.ride_to_fit(back, -5 * 3600)
	DirAccess.make_dir_recursive_absolute(OUT.get_base_dir())
	var f := FileAccess.open(OUT, FileAccess.WRITE)
	f.store_buffer(fit)
	f.close()
	var dec: Dictionary = load("res://tests/test_fit.gd").decode(fit)
	t.ok(dec.ok and dec.crc_ok, "the FIT file reads back")
	t.eq(dec.messages[20].size(), ride.samples.size(), "a record per second")
	t.eq(dec.messages[19].size(), ride.laps.size(), "laps")
	JsonFile.write("user://e2e/expected.json", {records = ride.samples.size(), laps = ride.laps.size(), timer_s = ride.summary.timer_s,
		distance_m = ride.summary.distance_m, avg_power = roundi(ride.summary.avg_power), name = ride.name})
	s.free()
	tr.free()
