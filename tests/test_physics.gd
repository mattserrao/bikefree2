extends RefCounted
## Bike physics and virtual gears. Ported from bikefree test/physics.test.mjs and
## test/ride-feel.test.mjs (the physics parts) at commit c5acdda.

func test_24_increasing_gears(t) -> void:
	t.eq(BikePhysics.GEAR_RATIOS.size(), 24)
	for i in range(1, 24):
		t.ok(BikePhysics.GEAR_RATIOS[i] > BikePhysics.GEAR_RATIOS[i - 1], "gear %d harder than %d" % [i + 1, i])


func test_default_gear_on_flat_is_moderate(t) -> void:
	var v := BikePhysics.speed_from_cadence(90, BikePhysics.GEAR_RATIOS[BikePhysics.DEFAULT_GEAR - 1])
	var kph := v * 3.6
	t.ok(kph > 25 and kph < 30, "kph %f" % kph)
	var w := BikePhysics.erg_target_for_gear(90, BikePhysics.GEAR_RATIOS[BikePhysics.DEFAULT_GEAR - 1], 0)
	t.ok(w > 90 and w < 160, "watts %d" % w)


func test_harder_gear_and_steeper_grade_need_more_power(t) -> void:
	var r := BikePhysics.GEAR_RATIOS[11]
	t.ok(BikePhysics.erg_target_for_gear(90, BikePhysics.GEAR_RATIOS[12], 0) > BikePhysics.erg_target_for_gear(90, r, 0))
	t.ok(BikePhysics.erg_target_for_gear(90, r, 5) > BikePhysics.erg_target_for_gear(90, r, 0))
	t.eq(BikePhysics.erg_target_for_gear(0, r, 5), 0)


func test_downhill_never_negative(t) -> void:
	t.eq(BikePhysics.erg_target_for_gear(60, BikePhysics.GEAR_RATIOS[0], -10), 0)


func test_speed_converges_to_steady_state(t) -> void:
	var p := BikePhysics.power_required(10, 0)
	var v := 0.0
	for i in 4 * 600:
		v = BikePhysics.step_speed(v, p, 0, 0.25)
	t.near(v, 10.0, 0.05, "steady speed")


func test_coasting(t) -> void:
	t.ok(BikePhysics.step_speed(10, 0, 0, 1) < 10, "slows on the flat")
	t.ok(BikePhysics.step_speed(10, 0, -8, 1) > 10, "speeds up downhill")


func test_sim_grade_matches_when_gears_match(t) -> void:
	t.near(BikePhysics.sim_grade_for_gear(0, 2.4, 2.4, 5), 5.0, 0.2)


func test_sim_harder_virtual_gear_steeper_grade(t) -> void:
	t.ok(BikePhysics.sim_grade_for_gear(80, 3.5, 2.4, 2) > BikePhysics.sim_grade_for_gear(80, 2.4, 2.4, 2))


func test_estimate_real_ratio(t) -> void:
	var v := BikePhysics.speed_from_cadence(90, 2.5) * 3.6
	t.near(BikePhysics.estimate_real_ratio(v, 90), 2.5, 1e-9)
	t.eq(BikePhysics.estimate_real_ratio(20, 30), -1.0, "not usable")


func test_js_round(t) -> void:
	t.eq(BikePhysics.js_round(2.5), 3.0)
	t.eq(BikePhysics.js_round(-2.5), -2.0, "halves round up, as JavaScript")
	t.eq(BikePhysics.sim_grade_for_gear(0, 2.4, 2.4, -12.55), -10.0, "clamped")


# --- ride feel (test/ride-feel.test.mjs) ---------------------------------------------------------

func test_hill_feel_defaults_and_scaling(t) -> void:
	t.eq(BikePhysics.HILL_FEEL_DEFAULT, 50)
	t.eq(Settings.DEFAULTS.hill_feel, 50)
	t.eq(BikePhysics.HILL_FEEL_OPTIONS, [25, 50, 75, 100] as Array[int])
	t.eq(BikePhysics.felt_grade(4, 50), 2.0)
	t.eq(BikePhysics.felt_grade(-6, 25), -1.5)
	t.eq(BikePhysics.felt_grade(3, 100), 3.0)
	t.eq(BikePhysics.felt_grade(0, 50), 0.0)


func test_half_hill_feel_softens_a_1pct_hill(t) -> void:
	var r := BikePhysics.GEAR_RATIOS[11]
	var flat := float(BikePhysics.erg_target_for_gear(85, r, 0))
	var full := float(BikePhysics.erg_target_for_gear(85, r, 1))
	var half := float(BikePhysics.erg_target_for_gear(85, r, BikePhysics.felt_grade(1, 50)))
	t.ok(full / flat > 1.6, "full %d vs flat %d" % [full, flat])
	t.ok(half / flat < 1.4, "half %d vs flat %d" % [half, flat])


func test_felt_grade_blends_and_rate_limits(t) -> void:
	t.eq(BikePhysics.shape_grade(NAN, 3, 7, 0.25), 3.0)
	var g := 0.0
	var biggest := 0.0
	var tt := 0.0
	while tt < 12.0:
		var n := BikePhysics.shape_grade(g, 3, 7, 0.25)
		biggest = maxf(biggest, n - g)
		g = n
		tt += 0.25
	t.ok(biggest <= 0.25 + 1e-9, "never over 1 %/s")
	t.ok(g > 2.95, "settled after ~12 s: %f" % g)
	var slow := _after_20m(3.0)
	var fast := _after_20m(12.0)
	t.ok(slow > fast, "longer at speed: %f vs %f" % [slow, fast])
	var s0 := 0.0
	tt = 0.0
	while tt < 10.0:
		s0 = BikePhysics.shape_grade(s0, 1, 0, 0.25)
		tt += 0.25
	t.ok(s0 > 0.95, "arrives while stopped")


func _after_20m(v: float) -> float:
	var x := 0.0
	var d := 0.0
	while d < 20.0:
		x = BikePhysics.shape_grade(x, 0.5, v, 0.25)
		d += v * 0.25
	return x


func test_momentum_slower_when_faster(t) -> void:
	var a := _momentum_after(4.0)
	var b := _momentum_after(7.0)
	var c := _momentum_after(10.0)
	t.ok(a > b and b > c, "%f %f %f" % [a, b, c])
	t.eq(BikePhysics.momentum_grade(NAN, 2, 7, 0.25), 2.0)


func _momentum_after(v: float) -> float:
	var x := 0.0
	for i in 12:
		x = BikePhysics.momentum_grade(x, 3, v, 0.25)
	return x


func test_descent_floor_fades_as_you_spin_out(t) -> void:
	var r := BikePhysics.GEAR_RATIOS[11]
	var cad := 85.0
	var vc := BikePhysics.speed_from_cadence(cad, r)
	t.ok(BikePhysics.descent_floor_w(cad, r, vc) > 50 and BikePhysics.descent_floor_w(cad, r, vc) <= BikePhysics.descent_floor_w(cad, r, vc * 1.03) + 1)
	var prev := INF
	var vb := vc * 1.06
	while vb < vc * 4:
		var w := BikePhysics.descent_floor_w(cad, r, vb)
		t.ok(w <= prev + 1e-9, "fades: %f at %f" % [w, vb])
		prev = w
		vb += 0.5
	var far := BikePhysics.descent_floor_w(cad, r, vc * 3)
	t.ok(far >= BikePhysics.PEDAL_FLOOR_MIN_W and far < 0.5 * BikePhysics.descent_floor_w(cad, r, vc), "%f" % far)
	t.eq(BikePhysics.descent_floor_w(10, r, 15), 0.0)
	t.eq(BikePhysics.erg_target_for_bike(0, r, -6, 15), 0)
	t.ok(BikePhysics.erg_target_for_bike(cad, r, 0, vc) > BikePhysics.descent_floor_w(cad, r, vc), "the gear demand wins on the flat")
