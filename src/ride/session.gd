class_name Session
extends Node
## The ride: virtual gears, terrain (manual grade or a route), workouts, trainer control,
## speed/distance physics, the ride clock and 1 Hz recording.
##
## Ported from bikefree js/session.js at commit c5acdda. Not ported yet: network routes (turns at
## junctions), network scenery behind free rides, endless courses, the browser's Worker clock.
## Tests: tests/test_session.gd, tests/test_hill_feel.gd.
##
## The trainer is duck-typed (Trainer, DemoTrainer or a test fake): data {power_w, cadence_rpm,
## speed_kph, heart_rate}, last_data_ms, demo, is_live(), is_busy(), is_reconnecting(),
## set_erg_watts(w), set_grade(g, wind_mps, crr, cw), poll_demo(); signal data_changed.
## The handlebars (ZwiftRide or null): signal pressed(name), vibrate(). The strap (HeartRate or
## null): is_live(), bpm, last_ms.

signal changed
signal ticked(steps: int, run_steps: int, dt: float)
signal lap_marked
signal route_goal
signal route_finished
signal route_lapped
signal segment_changed
signal workout_finished

const TICK_MS := 250.0
const MAX_CATCHUP_MS := 2000.0               ## longest gap caught up with no trainer data through it (a sleeping laptop)
const MAX_RIDING_CATCHUP_MS := 10.0 * 60000.0 ## …and with the trainer's data streaming all through it (a stalled main loop)
const SAMPLE_STEPS := 4                      ## steps per recorded sample: one a second of ride time
const DATA_STALE_MS := 2500.0
const HR_STALE_MS := 5000.0
const AUTO_PAUSE_MS := 3000.0
const DEFAULT_REAL_RATIO := 2.4
const FREE_START_ALT := 100.0
const CARRY_SIM_GRADE := -5.0                ## SIM grade on a conveyor: the trainer's lightest resistance

var trainer
var ride_bars
var hr_strap
var settings: Dictionary
var recorder := Recorder.new()
## The pacer on routes (off at 0 W): a rider holding its power on the same road, from the route's start.
var pacer := Pacer.new()
## The session's clocks, swappable for tests: monotonic ms, and wall ms (unix) for the samples.
var now_ms := func() -> float: return Time.get_ticks_usec() / 1000.0
var wall_ms := func() -> float: return Time.get_unix_time_from_system() * 1000.0
var log_fn := func(_who: String, _text: String, _level: String) -> void: pass
## Steering at junctions (an endless ride): called with -1 (left) or 1 (right) for the D-pad's sides.
var on_turn := Callable()

var mode := "free"          ## free | route | workout
var route: RideRoute
var workout := {}
var gear := 12
var workout_bias := 1.0
var demo_speed_mps := -1.0   ## ≥ 0: the demo holds this speed (bikefree's demo); < 0 off
var auto_start := true       ## the app turns this off on the menu
var hold_resume := false     ## the summary is open: no auto start or resume behind it
var held := false            ## the world is loading ahead: time and distance wait (set_held)
var clock_running := true    ## false: the session is ticked by hand (tests)

var speed_mps := 0.0
var distance_m := 0.0
var altitude_m := FREE_START_ALT
var elev_gain_m := 0.0
var moving_s := 0.0
var running := false
var auto_paused := false
var power := 0.0
var cadence := 0.0
var hr := -1                 ## bpm, -1 when none
var target := {}             ## {mode: ERG|SIM, value, source: gear|workout|carry}
var trainer_grade := NAN     ## the grade the trainer feels (ERG: pedal_grade, SIM: shaped_grade)
var shaped_grade := NAN      ## Hill feel × road grade, blended over distance and ≤ 1 %/s
var pedal_grade := NAN       ## ERG: the shaped grade as the bike's momentum lets it through
var route_offset := 0.0
var route_start := 0.0
var route_finish_m := -1.0   ## point to point: metres to ride before the finish (< 0: ride on)
var route_goal_m := -1.0     ## "keep riding": metres to the planned goal (announced, the ride goes on)
var route_goal_hit := false
var route_done := false
var workout_t := 0.0
var workout_done := false
var seg_index := -1
var real_ratio_est := -1.0

var _manual_grade := 0.0
var _resume_after_hold := false
var _power3s: Array = []     # [[ms, w], …]
var _power_sum := 0.0
var _power_n := 0
var _last_active_at := 0.0
var _last_sent_at := -INF
var _last_sent = null        # a number (the last target) or a key String
var _last_sent_mode := ""
var _acc := {n = 0, p = 0.0, c = 0.0}
var _last_sample_at := 0.0
var _last_lap := 1
var _ele_route: RideRoute
var _fresh := false
var _clock_at := 0.0
var _clock_debt := 0.0
var _in_clock := false
var _lag_ms := 0.0
var _data_since := -1.0
var _data_last_at := -INF


func setup(p_trainer, p_settings: Dictionary, p_ride = null, p_hr = null) -> Session:
	trainer = p_trainer
	settings = p_settings
	ride_bars = p_ride
	hr_strap = p_hr
	gear = settings.get("start_gear", BikePhysics.DEFAULT_GEAR)
	_reset_ride_state()
	if ride_bars != null:
		ride_bars.pressed.connect(_on_press)
	if trainer.has_signal("reconnected"):
		trainer.reconnected.connect(func() -> void: _last_sent = null)
	trainer.data_changed.connect(func(_d) -> void: _on_trainer_data())
	_clock_at = now_ms.call()
	return self


func _process(_delta: float) -> void:
	if clock_running:
		clock()


## A trainer data notification: note its streak, and run the clock if a step is due.
func _on_trainer_data(now: float = now_ms.call()) -> void:
	if now - _data_last_at > DATA_STALE_MS:
		_data_since = now
	_data_last_at = now
	if not _in_clock and not trainer.demo and now - _clock_at >= TICK_MS - 1.0:
		clock(now)


## How much of a gap the clock catches up: the trainer's data streaming all through it means the
## rider rode it (up to MAX_RIDING_CATCHUP_MS); otherwise MAX_CATCHUP_MS.
func _catchup_cap(now: float) -> float:
	var streamed: bool = not trainer.demo and _data_since >= 0.0 and _data_since <= _clock_at and now - _data_last_at < DATA_STALE_MS
	return MAX_RIDING_CATCHUP_MS if streamed else MAX_CATCHUP_MS


## The clock: one fixed 0.25 s step per TICK_MS of real time; late frames run the missed steps, so
## time and distance follow the wall clock. Returns the steps run.
func clock(now: float = now_ms.call()) -> int:
	if _in_clock:
		return 0
	_clock_debt += minf(_catchup_cap(now), maxf(0.0, now - _clock_at))
	_clock_at = now
	_in_clock = true
	var steps := 0
	var run_steps := 0
	var n := maxi(0, floori((_clock_debt + TICK_MS / 2.0) / TICK_MS))
	while _clock_debt >= TICK_MS / 2.0:
		_clock_debt -= TICK_MS
		_lag_ms = (n - 1 - steps) * TICK_MS
		tick()
		steps += 1
		if running:
			run_steps += 1
	_lag_ms = 0.0
	_in_clock = false
	if steps > 0:
		ticked.emit(steps, run_steps, TICK_MS / 1000.0)
	return steps


func _reset_ride_state() -> void:
	speed_mps = 0.0
	distance_m = 0.0
	altitude_m = FREE_START_ALT
	elev_gain_m = 0.0
	moving_s = 0.0
	running = false
	auto_paused = false
	held = false
	_resume_after_hold = false
	power = 0.0
	cadence = 0.0
	hr = -1
	_power3s = []
	_power_sum = 0.0
	_power_n = 0
	_last_active_at = 0.0
	_last_sent_at = -INF
	_last_sent = null
	target = {}
	trainer_grade = NAN
	shaped_grade = NAN
	pedal_grade = NAN
	route_offset = 0.0
	route_start = 0.0
	route_finish_m = -1.0
	route_goal_m = -1.0
	route_goal_hit = false
	route_done = false
	_last_lap = 1
	workout_t = 0.0
	workout_done = false
	seg_index = -1
	_acc = {n = 0, p = 0.0, c = 0.0}
	_last_sample_at = 0.0


# --- derived values -----------------------------------------------------------------------------

func ratio() -> float:
	return BikePhysics.GEAR_RATIOS[gear - 1]


func gear_count() -> int:
	return BikePhysics.GEAR_RATIOS.size()


func power3s() -> float:
	if _power3s.is_empty():
		return 0.0
	var s := 0.0
	for x in _power3s:
		s += x[1]
	return s / _power3s.size()


func avg_power() -> float:
	return _power_sum / _power_n if _power_n > 0 else 0.0


func real_ratio() -> float:
	if settings.get("real_ratio", 0.0) > 0.0:
		return settings.real_ratio
	return real_ratio_est if real_ratio_est > 0.0 else DEFAULT_REAL_RATIO


## Distance ridden on the current route (all laps).
func route_ridden() -> float:
	var d := maxf(0.0, distance_m - route_offset)
	return d if route_finish_m < 0.0 else minf(d, route_finish_m)


## Position along the route (wraps round on loops).
func route_pos() -> float:
	if route == null:
		return 0.0
	var at := route_ridden() + route_start
	if route_finish_m >= 0.0 and at >= route.total:
		return route.total - 0.01
	return route.wrap_dist(at)


## The pacer's lead in metres (behind: negative), or NAN when it's off or there's no route.
func pacer_gap() -> float:
	if not pacer.is_on() or route == null or mode != "route":
		return NAN
	return pacer.dist - route_ridden()


## Where the pacer is on the route (wraps on loops).
func pacer_pos() -> float:
	return route.wrap_dist(pacer.dist + route_start) if route != null else 0.0


## Distance left in this lap (or to the finish).
func route_lap_to_go() -> float:
	if route == null:
		return 0.0
	if route_finish_m >= 0.0:
		return route_finish_m - route_ridden()
	return route.total - fmod(route_ridden(), route.total)


func route_lap() -> int:
	return 1 if route == null else route.lap_at(route_ridden())


## The conveyor carrying you (an escalator), or {}.
func carry() -> Dictionary:
	if mode == "route" and route != null and not route_done:
		return route.carry_at(route_pos())
	return {}


func grade_pct() -> float:
	if mode == "route" and route != null:
		return 0.0 if route_done else route.at(route_pos()).grade
	return _manual_grade


func segment() -> Dictionary:
	if not workout.is_empty() and seg_index >= 0:
		return workout.segments[seg_index]
	return {}


## The current workout ERG target, or -1 off a workout or in a free step.
func workout_target() -> int:
	if mode != "workout" or workout.is_empty() or workout_done:
		return -1
	return Workout.target_watts(segment(), workout_t, settings.ftp, workout_bias)


func has_ride() -> bool:
	return recorder.is_active()


func physics_params() -> Dictionary:
	return BikePhysics.params(settings.rider_kg, settings.bike_kg)


func _changed() -> void:
	changed.emit()


func _vibrate() -> void:
	if settings.get("haptics", true) and ride_bars != null:
		ride_bars.vibrate()


# --- controls -----------------------------------------------------------------------------------

func shift(dir: int) -> void:
	var g := clampi(gear + dir, 1, gear_count())
	if g == gear:
		return
	gear = g
	_last_sent = null
	_vibrate()
	_changed()


func set_grade(pct: float) -> void:
	_manual_grade = clampf(BikePhysics.js_round(pct * 2.0) / 2.0, -10.0, 16.0)
	_last_sent = null
	_changed()


## Workout intensity as a multiplier (0.5–1.5).
func set_bias(b: float) -> void:
	workout_bias = clampf(BikePhysics.js_round(b * 100.0) / 100.0, 0.5, 1.5)
	_last_sent = null
	_changed()


func start() -> void:
	if held:
		_resume_after_hold = true
		return
	if not recorder.is_active():
		recorder.set_lap_label(_lap_name())
	running = true
	auto_paused = false
	recorder.start(wall_ms.call())
	_changed()


func pause() -> void:
	_resume_after_hold = false
	running = false
	recorder.stop(wall_ms.call())
	_changed()


func toggle() -> void:
	if held:
		_resume_after_hold = not _resume_after_hold
		_changed()
		return
	if running:
		pause()
	else:
		start()


## Hold the ride while the world loads ahead: time and distance stop (as a pause, so the recording
## has the gap) and the ride carries on by itself when the hold ends, unless you paused meanwhile.
func set_held(on: bool) -> void:
	if on == held:
		return
	if on:
		var was := running
		if was:
			pause()
		held = true
		_resume_after_hold = was
	else:
		held = false
		var go := _resume_after_hold
		_resume_after_hold = false
		if go:
			start()
	_changed()


func lap() -> void:
	if not recorder.is_active():
		return
	recorder.lap(wall_ms.call(), "Manual lap")
	log_fn.call("app", "Lap", "info")
	lap_marked.emit()


func _lap_name() -> String:
	if mode == "route" and route != null:
		return "%s · lap %d" % [route.name, route_lap()] if route.closed and route_finish_m < 0.0 else route.name
	if mode == "workout" and not segment().is_empty():
		return segment().label
	return "Free ride"


func _mode_lap() -> void:
	if recorder.is_active():
		recorder.lap(wall_ms.call(), _lap_name())


## Up/down on the D-pad or arrow keys: workout intensity during ERG steps, otherwise grade.
func up_down(dir: int) -> void:
	if workout_target() >= 0:
		set_bias(workout_bias + dir * 0.05)
	elif mode != "route":
		set_grade(_manual_grade + dir * 0.5)


func set_free() -> void:
	mode = "free"
	_mode_lap()
	_last_sent = null
	_changed()


## Ride a route from start_m. finish_m: metres to the finish (< 0: ride on, round each loop);
## goal_m: a goal that's only announced.
func set_route(r: RideRoute, start_m := 0.0, finish_m := -1.0, goal_m := -1.0) -> void:
	route_start = start_m
	route_finish_m = finish_m if finish_m > 0.0 else -1.0
	route_goal_m = goal_m if route_finish_m < 0.0 and goal_m > 0.0 else -1.0
	route_goal_hit = false
	mode = "route"
	route = r
	route_offset = distance_m
	pacer.reset(0.0)
	route_done = false
	_last_lap = 1
	_last_sent = null
	_mode_lap()
	_changed()


func set_workout(w: Dictionary) -> void:
	mode = "workout"
	workout = w
	workout_t = 0.0
	workout_done = false
	workout_bias = 1.0
	seg_index = 0
	if recorder.is_active():
		recorder.lap(wall_ms.call(), w.segments[0].label)
	else:
		recorder.set_lap_label(w.segments[0].label)
	_last_sent = null
	_changed()


## Jump to the next workout step.
func skip_segment() -> void:
	if mode != "workout" or workout.is_empty() or workout_done:
		return
	var seg := segment()
	if not seg.is_empty():
		workout_t = seg.start + seg.duration


## End the ride: returns the ride ({} if nothing was recorded) and resets.
func finish() -> Dictionary:
	var r := recorder.finish(wall_ms.call(), ride_meta())
	recorder.reset()
	_reset_ride_state()
	if mode == "workout" and not workout.is_empty():
		seg_index = 0
	_changed()
	return r


func ride_meta() -> Dictionary:
	var n := "Free ride"
	if mode == "route" and route != null:
		n = route.name
	elif mode == "workout" and not workout.is_empty():
		n = workout.name
	var demo := demo_speed_mps >= 0.0 or bool(trainer.demo)
	return {name = "Demo · " + n if demo else n, mode = mode, ftp = settings.ftp, rider_kg = settings.rider_kg, demo = demo}


func _on_press(button: String) -> void:
	var dir := ZwiftRide.shift_direction(button)
	if dir != 0:
		shift(dir)
	elif button == "navUp":
		up_down(1)
	elif button == "navDown":
		up_down(-1)
	elif button == "A":
		toggle()
	elif button == "Y":
		lap()
	elif button in ["navLeft", "navRight"] and mode == "route" and on_turn.is_valid():
		on_turn.call(-1 if button == "navLeft" else 1)
	elif button == "navRight" and mode == "workout":
		skip_segment()


# --- the loop -----------------------------------------------------------------------------------

## One 0.25 s step.
func tick() -> void:
	var now: float = now_ms.call()
	var wall: float = wall_ms.call()
	var dt := TICK_MS / 1000.0
	if trainer.demo:
		trainer.poll_demo()
	var d: Dictionary = trainer.data
	_fresh = trainer.is_live() and now - trainer.last_data_ms < DATA_STALE_MS
	power = maxf(0.0, d.get("power_w", 0.0)) if _fresh else 0.0
	cadence = maxf(0.0, d.get("cadence_rpm", 0.0)) if _fresh else 0.0
	var strap_fresh: bool = hr_strap != null and hr_strap.is_live() and now - hr_strap.last_ms < HR_STALE_MS
	if strap_fresh:
		hr = hr_strap.bpm
	elif _fresh and d.get("heart_rate", 0) > 0:
		hr = int(d.heart_rate)
	else:
		hr = -1

	var est := BikePhysics.estimate_real_ratio(d.get("speed_kph", 0.0), cadence) if _fresh else -1.0
	if est > 0.5 and est < 6.0:
		real_ratio_est = real_ratio_est * 0.97 + est * 0.03 if real_ratio_est > 0.0 else est

	_power3s.append([now, power])
	while not _power3s.is_empty() and now - _power3s[0][0] > 3000.0:
		_power3s.pop_front()

	var pedalling := power > 5.0 or cadence > 10.0
	if pedalling:
		_last_active_at = now

	# Auto start / auto pause (hold_resume: the summary is open — pedalling neither starts nor resumes)
	if auto_start and not hold_resume and not held and not running and not auto_paused and pedalling and moving_s == 0.0:
		start()
	if running and not pedalling and speed_mps < 0.5 and now - _last_active_at > AUTO_PAUSE_MS:
		running = false
		auto_paused = true
		recorder.stop(wall)
		_changed()
	if auto_paused and pedalling and not held and not hold_resume:
		start()

	# Physics
	var p := physics_params()
	var grade := grade_pct()
	var cz := carry()
	if cz.is_empty():
		speed_mps = BikePhysics.step_speed(speed_mps, power, grade, dt, p)
	if demo_speed_mps >= 0.0:
		speed_mps = demo_speed_mps if running else 0.0
	if mode == "route" and route != null and not route.carry.is_empty() and not route_done:
		speed_mps = route.carry_speed(route_pos(), speed_mps, dt)
	if running:
		var ds := speed_mps * dt
		distance_m += ds
		if mode == "route" and route != null:
			var ele: float = route.at(route_pos()).ele
			# only climbing along the route counts, not the jump to its start's elevation (nor a conveyor's lift)
			if _ele_route == route and ele > altitude_m and cz.is_empty():
				elev_gain_m += ele - altitude_m
			_ele_route = route
			altitude_m = ele
		else:
			_ele_route = null
			var dz := ds * sin(atan(grade / 100.0))
			altitude_m += dz
			if dz > 0.0:
				elev_gain_m += dz
		if speed_mps > 0.3 or pedalling or not cz.is_empty():
			moving_s += dt
		_power_sum += power
		_power_n += 1
		if mode == "workout" and not workout.is_empty() and not workout_done:
			workout_t += dt

	if running and mode == "route" and route != null and pacer.is_on() and not route_done:
		pacer.step(dt, func(d: float) -> float: return route.at(route_start + d).grade, p,
			func(d: float) -> Dictionary: return route.carry_at(route_start + d))
	_update_route()
	_update_workout(wall)
	_record(wall - _lag_ms, 0.0 if not cz.is_empty() else grade)
	_control(now, p, grade, cz, dt)


func _update_route() -> void:
	if mode != "route" or route == null or route_done:
		return
	if route_goal_m >= 0.0 and not route_goal_hit and distance_m - route_offset >= route_goal_m:
		route_goal_hit = true
		_vibrate()
		log_fn.call("app", "Goal reached: " + route.name, "ok")
		route_goal.emit()
	if route_finish_m >= 0.0:
		if distance_m - route_offset >= route_finish_m:
			route_done = true
			_last_sent = null
			log_fn.call("app", "Finish: " + route.name, "ok")
			route_finished.emit()
		return
	if route.closed:
		var lp := route_lap()
		if lp != _last_lap:
			_last_lap = lp
			if recorder.is_active():
				recorder.lap(wall_ms.call(), "%s · lap %d" % [route.name, lp])
			_vibrate()
			log_fn.call("app", "Lap %d of %s" % [lp, route.name], "ok")
			route_lapped.emit()
		return
	if route_ridden() >= route.total:
		route_done = true
		_last_sent = null
		log_fn.call("app", "Route complete: " + route.name, "ok")
		route_finished.emit()


func _update_workout(now: float) -> void:
	if mode != "workout" or workout.is_empty() or workout_done:
		return
	var idx := Workout.segment_index_at(workout, workout_t)
	if idx == -1:
		workout_done = true
		seg_index = -1
		_last_sent = null
		if recorder.is_active():
			recorder.lap(now, "After workout")
		log_fn.call("app", "Workout complete: %s. Shifting is back to normal." % workout.name, "ok")
		workout_finished.emit()
		_changed()
		return
	if idx != seg_index:
		seg_index = idx
		if recorder.is_active():
			recorder.lap(now, workout.segments[idx].label)
		_last_sent = null
		_vibrate()
		segment_changed.emit()
		_changed()


## One sample per 4 running steps (1 s of the session's clock), stamped with the wall time. A
## part-second at a pause carries over, so the samples add up to the timer.
func _record(now: float, grade: float) -> void:
	if not running:
		return
	_acc.n += 1
	_acc.p += power
	_acc.c += cadence
	if _acc.n < SAMPLE_STEPS:
		return
	now = maxf(now, _last_sample_at + 1.0)
	_last_sample_at = now
	var n: int = _acc.n
	var la = null
	var lo = null
	if mode == "route" and route != null:
		var at := route.at(route_pos())
		la = at.lat
		lo = at.lon
	recorder.add([now, roundi(_acc.p / n), roundi(_acc.c / n), snappedf(speed_mps, 0.001), snappedf(distance_m, 0.01),
		snappedf(altitude_m, 0.01), maxi(hr, 0), snappedf(grade, 0.01), la, lo])
	_acc = {n = 0, p = 0.0, c = 0.0}


## Send the trainer the resistance for the gear, cadence, grade or workout step.
func _control(now: float, p: Dictionary, grade: float, cz: Dictionary, dt: float) -> void:
	# Ride feel: the trainer gets Hill feel × grade blended over distance (≤ 1 %/s); in ERG the
	# bike's momentum then takes the hill first. Shifts still change resistance at once.
	var v := speed_mps
	shaped_grade = BikePhysics.shape_grade(shaped_grade, BikePhysics.felt_grade(grade, settings.get("hill_feel", BikePhysics.HILL_FEEL_DEFAULT)), v, dt)
	pedal_grade = BikePhysics.momentum_grade(pedal_grade, shaped_grade, v, dt)
	var erg_mode: bool = settings.get("shift_mode", "erg") == "erg"
	trainer_grade = pedal_grade if erg_mode else shaped_grade
	if not trainer.is_live() or trainer.is_busy() or trainer.is_reconnecting():
		return
	var wt := workout_target()
	# no recent data (a Bluetooth hiccup): hold the last resistance rather than guess
	if not _fresh and wt < 0:
		return
	var diff: float = settings.get("difficulty", 100.0) / 100.0
	var due := now - _last_sent_at > 2000.0

	if wt >= 0:
		target = {mode = "ERG", value = wt, source = "workout"}
		var key := "w%d" % wt
		if not (typeof(_last_sent) == TYPE_STRING and _last_sent == key) or due:
			_send(key, now)
			trainer.set_erg_watts(wt)
		return

	if not cz.is_empty():
		target = {mode = "ERG" if erg_mode else "SIM", value = 0 if erg_mode else CARRY_SIM_GRADE, source = "carry"}
		if not (typeof(_last_sent) == TYPE_STRING and _last_sent == "carry") or due:
			_last_sent_mode = "carry"
			_send("carry", now)
			if erg_mode:
				trainer.set_erg_watts(0)
			else:
				trainer.set_grade(CARRY_SIM_GRADE, 0.0, 0.0, 0.0)
		return

	var last = _last_sent if typeof(_last_sent) in [TYPE_INT, TYPE_FLOAT] else null
	if erg_mode:
		var watts := BikePhysics.erg_target_for_bike(cadence, ratio(), pedal_grade, v, p, diff)
		target = {mode = "ERG", value = watts, source = "gear"}
		if last == null or _last_sent_mode != "erg" or absf(watts - last) >= 3.0 or due:
			_last_sent_mode = "erg"
			_send(watts, now)
			trainer.set_erg_watts(watts)
	else:
		var g := BikePhysics.sim_grade_for_gear(cadence, ratio(), real_ratio(), shaped_grade, p, diff)
		target = {mode = "SIM", value = g, source = "gear"}
		if last == null or _last_sent_mode != "sim" or absf(g - last) >= 0.2 or due:
			_last_sent_mode = "sim"
			_send(g, now)
			trainer.set_grade(g, 0.0, p.crr, 0.0)


func _send(key, now: float) -> void:
	_last_sent = key
	_last_sent_at = now


func settings_changed() -> void:
	_last_sent = null
	_changed()
