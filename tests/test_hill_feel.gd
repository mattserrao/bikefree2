extends RefCounted
## Hill feel up and down: the real Session with the demo trainer (a rider at a steady cadence in
## one gear, the trainer holding the ERG target with a ~1 s response) through a hill's start, a
## crest and a descent. Ported from bikefree test/hill-feel.test.mjs at commit c5acdda.

const TICK := 0.25


class Ride extends RefCounted:
	var session: Session
	var trainer: DemoTrainer
	var ms := 1e6
	func tick() -> void:
		ms += 250.0
		session.tick()
	func settle(sec: float) -> void:
		session.set_grade(0)
		for i in int(sec / 0.25):
			tick()
	func free_all() -> void:
		session.free()
		trainer.free()


func _make(gear := 12, extra := {}) -> Ride:
	var r := Ride.new()
	r.trainer = DemoTrainer.new()
	r.trainer.sim_watts = 200.0
	r.trainer.now_ms = func() -> float: return r.ms
	var st := Settings.DEFAULTS.duplicate()
	st.merge(extra, true)
	st.start_gear = gear
	r.session = Session.new()
	r.session.now_ms = func() -> float: return r.ms
	r.session.clock_running = false
	r.session.setup(r.trainer, st)
	r.session.demo_speed_mps = -1.0
	return r


## A rider at kph in gear (cadence to match), settled on the flat; then grade for sec seconds.
func _hill(kph := 25.0, gear := 12, grade := 6.0, sec := 60.0, extra := {}) -> Dictionary:
	var r := _make(gear, extra)
	r.trainer.cadence_rpm = (kph / 3.6) / (BikePhysics.GEAR_RATIOS[gear - 1] * BikePhysics.WHEEL_CIRC) * 60.0
	r.settle(90)
	var w0: float = r.session.target.value
	r.session.set_grade(grade)
	var rows: Array = []
	for i in int(sec / TICK):
		r.tick()
		rows.append({t = (i + 1) * TICK, w = float(r.session.target.value), felt = r.session.trainer_grade, v = r.session.speed_mps,
			sent = float(r.trainer.erg) if r.trainer.erg >= 0 else r.trainer.sim})
	return {ride = r, w0 = w0, rows = rows}


func _time_to(rows: Array, w0: float, frac: float) -> float:
	var w1: float = rows[-1].w
	for row in rows:
		if row.w >= w0 + frac * (w1 - w0):
			return row.t
	return INF


func _row_at(rows: Array, tt: float) -> Dictionary:
	for row in rows:
		if is_equal_approx(row.t, tt):
			return row
	return {}


func test_6pct_hill_at_25kph_reaches_90pct_in_about_10s(t) -> void:
	var h := _hill()
	var t90 := _time_to(h.rows, h.w0, 0.9)
	t.ok(t90 >= 8.5 and t90 <= 12, "t90 %f s" % t90)
	var rise: float = h.rows[-1].w - h.w0
	t.ok(_row_at(h.rows, 2).w - h.w0 < 0.25 * rise, "gently at first")
	for i in range(4, h.rows.size()):
		t.ok(h.rows[i].w - h.rows[i - 4].w <= 60, "no step over 60 W/s")
	h.ride.free_all()
	for k in [5.0, 8.0]:
		var hk := _hill(25, 12, k)
		var tk := _time_to(hk.rows, hk.w0, 0.9)
		t.ok(tk >= 8 and tk <= 12.5, "%d %%: t90 %f" % [k, tk])
		hk.ride.free_all()


func test_longer_entered_faster(t) -> void:
	var a := _hill(15, 7)
	var b := _hill(25, 12)
	var c := _hill(35, 16)
	var t15 := _time_to(a.rows, a.w0, 0.9)
	var t25 := _time_to(b.rows, b.w0, 0.9)
	var t35 := _time_to(c.rows, c.w0, 0.9)
	t.ok(t15 < t25 - 1.5 and t35 > t25 + 2, "15 %f, 25 %f, 35 %f" % [t15, t25, t35])
	t.ok(t15 >= 5 and t35 <= 18)
	for h in [a, b, c]:
		h.ride.free_all()


func test_felt_grade_rate_limited_erg_and_sim(t) -> void:
	for mode in ["erg", "sim"]:
		for feel in [50, 100]:
			var h := _hill(25, 12, 10, 60, {shift_mode = mode, hill_feel = feel})
			var prev := 0.0
			var ok := true
			for row in h.rows:
				ok = ok and absf(row.felt - prev) <= BikePhysics.GRADE_RATE_PCT_S * TICK + 1e-9
				prev = row.felt
			t.ok(ok, "%s %d: ≤ 1 %%/s" % [mode, feel])
			t.near(h.rows[-1].felt, 10.0 * feel / 100.0, 0.05, "gets there")
			h.ride.free_all()
	var sim := _hill(25, 12, 6, 60, {shift_mode = "sim"})
	var erg := _hill(25, 12, 6)
	t.ok(_row_at(sim.rows, 4).felt > _row_at(erg.rows, 4).felt + 0.3, "SIM ahead of ERG's momentum")
	t.ok(_row_at(sim.rows, 3).felt <= 3 * BikePhysics.GRADE_RATE_PCT_S and _row_at(sim.rows, 6).felt > 2.5)
	t.ok(sim.rows[3].sent < sim.rows[-1].sent - 1, "SIM grade ramps, not a step")
	sim.ride.free_all()
	erg.ride.free_all()


func test_hill_feel_scales_the_hill(t) -> void:
	var a := _hill(25, 12, 6, 60, {hill_feel = 25})
	var b := _hill(25, 12, 6, 60, {hill_feel = 100})
	t.ok(b.rows[-1].w - b.w0 > 3 * (a.rows[-1].w - a.w0))
	a.ride.free_all()
	b.ride.free_all()


func test_crest_eases_off(t) -> void:
	var h := _hill(25, 12, 6, 60)
	var r: Ride = h.ride
	var climb: float = h.rows[-1].w
	r.session.set_grade(0)
	var ws: Array[float] = []
	for i in int(60 / TICK):
		r.tick()
		ws.append(float(r.session.target.value))
	var flat := ws[-1]
	t.ok(absf(flat - BikePhysics.erg_target_for_bike(r.trainer.cadence_rpm, r.session.ratio(), 0, r.session.speed_mps)) <= 1)
	t.ok(ws[3] > climb - 0.25 * (climb - flat), "1 s over the crest: %f" % ws[3])
	var t90 := INF
	for i in ws.size():
		if ws[i] <= climb - 0.9 * (climb - flat):
			t90 = (i + 1) * TICK
			break
	t.ok(t90 > 3 and t90 < 15, "crest t90 %f" % t90)
	r.free_all()


func test_descent_floor_and_coasting(t) -> void:
	var h := _hill(25, 12, -6, 60)
	var r: Ride = h.ride
	var ws: Array = h.rows.map(func(row) -> float: return row.w)
	t.ok(ws.min() >= BikePhysics.PEDAL_FLOOR_MIN_W, "never 0 while pedalling")
	t.ok(ws[7] > 0.6 * h.w0, "2 s in still %f" % ws[7])
	for i in range(4, ws.size()):
		t.ok(ws[i - 4] - ws[i] <= 40, "drop ≤ 40 W/s")
	var end: float = ws[-1]
	t.ok(end < 0.5 * h.w0, "spun out: %f" % end)
	r.session.shift(6)
	r.tick()
	t.ok(r.session.target.value > 2 * end, "a bigger gear keeps more")
	r.trainer.cadence_rpm = 0.0
	r.tick()
	t.eq(r.session.target.value, 0)
	t.eq(r.trainer.erg, 0)
	r.free_all()


func test_a_shift_changes_the_target_at_once(t) -> void:
	var h := _hill(25, 12, 6, 30)
	var r: Ride = h.ride
	var before: float = h.rows[-1].w
	r.session.shift(-2)
	r.tick()
	var now: int = r.session.target.value
	t.eq(now, BikePhysics.erg_target_for_bike(r.trainer.cadence_rpm, r.session.ratio(), r.session.pedal_grade, r.session.speed_mps))
	t.eq(r.trainer.erg, now, "sent the same tick")
	for i in 40:
		r.tick()
	var settled: float = r.session.target.value
	t.ok(absf(now - settled) < 0.1 * (before - settled), "at once %d, settled %f, before %f" % [now, settled, before])
	r.free_all()


func test_workouts_and_conveyors_untouched(t) -> void:
	var h := _hill(25, 12, 6, 5)
	var r: Ride = h.ride
	r.session.set_workout({name = "w", duration = 600.0, segments = [{start = 0.0, duration = 600.0, label = "z2", kind = "erg", unit = "ftp", from = 0.6, to = 0.6}]})
	r.tick()
	t.eq(r.session.target.source, "workout")
	t.eq(r.session.target.value, 120)
	t.eq(r.trainer.erg, 120)
	r.session.set_free()
	r.session._control(r.ms, r.session.physics_params(), 6, {from = 0.0, to = 50.0, mps = 1.0}, TICK)
	t.eq(r.session.target.source, "carry")
	t.eq(r.session.target.value, 0)
	r.free_all()
