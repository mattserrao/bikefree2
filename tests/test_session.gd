extends RefCounted
## The session's clock and recording. Ported from bikefree test/session-sampling.test.mjs and
## test/session-clock.test.mjs at commit c5acdda (the browser Worker timer has no Godot part):
## one sample per 4 running steps, so an hour is 3600 samples however the frames jitter; a pause
## carries its part-second over; one tick signal per clock call; the summary holds auto start;
## a gap the trainer's data streamed through is caught up, a gap without data is capped.


class FakeTrainer extends RefCounted:
	signal data_changed(data: Dictionary)
	signal reconnected
	var demo := false
	var data := {power_w = 200.0, cadence_rpm = 90.0, speed_kph = 30.0}
	var last_data_ms := INF
	var erg := -1
	var sim := NAN
	func is_live() -> bool: return true
	func is_busy() -> bool: return false
	func is_reconnecting() -> bool: return false
	func set_erg_watts(w: float) -> void: erg = int(w)
	func set_grade(g: float, _a := 0.0, _b := 0.0, _c := 0.0) -> void: sim = g
	func poll_demo() -> void: pass


class Clock extends RefCounted:
	var ms := 1000.0
	var wall0 := 1795000000000.0


func _session(watts := 200.0) -> Array:
	var tr := FakeTrainer.new()
	tr.data.power_w = watts
	var c := Clock.new()
	var s := Session.new()
	s.now_ms = func() -> float: return c.ms
	s.wall_ms = func() -> float: return c.wall0 + c.ms
	s.clock_running = false
	s.setup(tr, {rider_kg = 75.0, bike_kg = 9.0, ftp = 200, difficulty = 100.0, start_gear = 12})
	return [s, c, tr]


## Advance the clock and run it, like a frame `ms` after the last.
func _advance(s: Session, c: Clock, ms: float) -> int:
	c.ms += ms
	return s.clock(c.ms)


func _ride(s: Session, c: Clock, ms: float, period: float, jitter: float) -> void:
	var el := 0.0
	var seed := 12345
	while el < ms:
		seed = (seed * 1103515245 + 12345) % 2147483648
		var d := period + (seed / 2147483648.0 * 2.0 - 1.0) * jitter
		_advance(s, c, d)
		el += d


func test_an_hour_with_jitter_is_3600_samples(t) -> void:
	for period in [Session.TICK_MS, 1000.0, 16.7]:
		var p := _session(200)
		var s: Session = p[0]
		_ride(s, p[1], 3600 * 1000.0, period, 4.0)
		var r := s.finish()
		t.ok(absi(r.samples.size() - 3600) <= 1, "%s ms frames: %d samples" % [period, r.samples.size()])
		t.ok(absi(r.summary.timer_s - 3600) <= 1, "timer %d s" % r.summary.timer_s)
		t.near(r.summary.kj, 720.0, 1.0, "kJ")
		t.near(r.summary.avg_speed, r.summary.distance_m / 3600.0, 0.01, "average speed")
		var ok := true
		for i in range(1, r.samples.size()):
			ok = ok and r.samples[i][0] > r.samples[i - 1][0]
		t.ok(ok, "samples in time order")
		t.near((r.samples[-1][0] - r.samples[0][0]) / 1000.0, 3599.0, 2.0, "first to last sample")
		s.free()


func test_a_pause_carries_its_part_second(t) -> void:
	var p := _session(150)
	var s: Session = p[0]
	var c: Clock = p[1]
	for k in 20:
		_advance(s, c, Session.TICK_MS * 7)
		s.pause()
		_advance(s, c, Session.TICK_MS * 3)
		s.start()
	_advance(s, c, Session.TICK_MS * 4)
	t.eq(s.finish().samples.size(), (20 * 7 + 4) / 4)
	s.free()


func test_one_tick_signal_per_clock_call(t) -> void:
	var p := _session(200)
	var s: Session = p[0]
	var c: Clock = p[1]
	var ticks: Array = []
	s.ticked.connect(func(steps: int, run_steps: int, dt: float) -> void: ticks.append([steps, run_steps, dt]))
	_advance(s, c, 1000)
	t.eq(ticks.size(), 1)
	t.eq(ticks[0][0], 4)
	t.eq(ticks[0][2], 0.25)
	t.ok(ticks[0][1] >= 3 and ticks[0][1] <= 4, "run steps %d" % ticks[0][1])
	s.pause()
	_advance(s, c, 2000)
	t.eq(ticks[1].slice(0, 2), [8, 0])
	_advance(s, c, 10)
	t.eq(ticks.size(), 2, "too soon for a step: no signal")
	s.free()


func test_summary_holds_auto_start_and_resume(t) -> void:
	var p := _session(200)
	var s: Session = p[0]
	var c: Clock = p[1]
	var tr: FakeTrainer = p[2]
	_advance(s, c, 1000)
	t.ok(s.running)
	tr.data.power_w = 0.0
	tr.data.cadence_rpm = 0.0
	s.demo_speed_mps = 0.0
	for i in 10:
		if not s.running:
			break
		s._last_active_at = -1e9
		_advance(s, c, 1000)
	t.ok(s.auto_paused and not s.running, "auto-paused")
	s.hold_resume = true
	s.demo_speed_mps = -1.0
	tr.data.power_w = 200.0
	tr.data.cadence_rpm = 90.0
	_advance(s, c, 2000)
	t.ok(not s.running, "not resumed behind the summary")
	var n := s.recorder.samples.size()
	_advance(s, c, 2000)
	t.eq(s.recorder.samples.size(), n)
	s.hold_resume = false
	_advance(s, c, 500)
	t.ok(s.running, "resumed")
	s.free()


func test_hold_resume_holds_the_first_start(t) -> void:
	var p := _session(200)
	var s: Session = p[0]
	s.hold_resume = true
	_advance(s, p[1], 2000)
	t.ok(not s.running and not s.has_ride())
	s.free()


## Trainer notifications every 250 ms for `ms` (the frames stalled meanwhile).
func _data(s: Session, c: Clock, ms: float, note_only := false) -> void:
	var e := 0.0
	while e < ms:
		c.ms += Session.TICK_MS
		if note_only:
			s._in_clock = true
		s._on_trainer_data(c.ms)
		if note_only:
			s._in_clock = false
		e += Session.TICK_MS


func test_stall_with_streaming_data_loses_nothing(t) -> void:
	var a := _session()
	var b := _session()
	var ref: Session = a[0]
	var s: Session = b[0]
	for i in 40:
		_advance(ref, a[1], Session.TICK_MS)
		_advance(s, b[1], Session.TICK_MS)
	for i in 240:
		_advance(ref, a[1], Session.TICK_MS)
	_data(s, b[1], 60000)
	_advance(s, b[1], Session.TICK_MS)
	_advance(ref, a[1], Session.TICK_MS)
	t.near(s.distance_m, ref.distance_m, 0.5, "distance")
	t.eq(s.recorder.samples.size(), ref.recorder.samples.size())
	ref.free()
	s.free()


func test_gap_streamed_all_through_is_caught_up(t) -> void:
	var a := _session()
	var b := _session()
	var ref: Session = a[0]
	var s: Session = b[0]
	_data(s, b[1], 2000)
	_data(ref, a[1], 2000)
	_data(s, b[1], 60000, true)
	t.eq(s.clock(b[1].ms), 240)
	for i in 240:
		_advance(ref, a[1], Session.TICK_MS)
	t.near(s.distance_m, ref.distance_m, 0.5)
	ref.free()
	s.free()


func test_gap_without_data_is_capped(t) -> void:
	var p := _session()
	var s: Session = p[0]
	var c: Clock = p[1]
	_data(s, c, 2000)
	var d0 := s.distance_m
	c.ms += 60000
	t.eq(s.clock(c.ms), int(Session.MAX_CATCHUP_MS / Session.TICK_MS))
	t.ok(s.distance_m - d0 < 25, "%f m in a capped gap" % (s.distance_m - d0))
	s.free()


func test_a_dropout_does_not_lift_the_cap(t) -> void:
	var p := _session()
	var s: Session = p[0]
	var c: Clock = p[1]
	_data(s, c, 2000)
	c.ms += 30000
	s._in_clock = true
	s._on_trainer_data(c.ms)
	s._in_clock = false
	c.ms += 30000
	s._in_clock = true
	s._on_trainer_data(c.ms)
	s._in_clock = false
	t.eq(s.clock(c.ms), int(Session.MAX_CATCHUP_MS / Session.TICK_MS))
	s.free()


func test_workout_target_and_finish(t) -> void:
	var p := _session(200)
	var s: Session = p[0]
	var c: Clock = p[1]
	var tr: FakeTrainer = p[2]
	s.set_workout(Workout.parse("<workout_file><name>W</name><workout><SteadyState Duration=\"10\" Power=\"0.6\"/><FreeRide Duration=\"5\"/></workout></workout_file>"))
	var done := [false]
	s.workout_finished.connect(func() -> void: done[0] = true)
	_advance(s, c, 1000)
	t.eq(s.target.source, "workout")
	t.eq(tr.erg, 120, "60 % of 200 W")
	for i in 38:
		_advance(s, c, Session.TICK_MS)
	t.eq(s.segment().kind, "free")
	t.eq(s.target.source, "gear", "free step: shifting again")
	for i in 24:
		_advance(s, c, Session.TICK_MS)
	t.ok(done[0] and s.workout_done, "finished")
	var r := s.finish()
	t.eq(r.name, "W")
	t.ok(r.laps.size() >= 2, "a lap per step")
	s.free()
