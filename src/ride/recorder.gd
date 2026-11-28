class_name Recorder
extends RefCounted
## Records a ride at 1 Hz, tracks pause/resume and laps, summarises, and exports .fit.
##
## Ported from bikefree js/recorder.js at commit c5acdda. Tests: tests/test_fit.gd.
##
## A sample is an Array: [t_ms, power, cadence, speed, dist, alt, hr, grade, lat, lon]
## (lat/lon null off a route). Times are unix milliseconds.

enum { T, POWER, CAD, SPEED, DIST, ALT, HR, GRADE, LAT, LON }

var samples: Array = []
var events: Array[Dictionary] = []   ## {t, type: "start" | "stop"}
var laps: Array[Dictionary] = []     ## {start_t, end_t, start_idx, end_idx, label}
var started_at := -1.0
var timer_on := false
var _lap_start_t := 0.0
var _lap_start_idx := 0
var _lap_label = null


func reset() -> void:
	samples = []
	events = []
	laps = []
	started_at = -1.0
	_lap_start_t = 0.0
	_lap_start_idx = 0
	_lap_label = null
	timer_on = false


func is_active() -> bool:
	return started_at >= 0.0


func start(t: float) -> void:
	if timer_on:
		return
	if started_at < 0.0:
		started_at = t
		_lap_start_t = t
	timer_on = true
	events.append({t = t, type = "start"})


func stop(t: float) -> void:
	if not timer_on:
		return
	timer_on = false
	events.append({t = t, type = "stop"})


func add(sample: Array) -> void:
	samples.append(sample)


## Close the current lap and start a new one.
func lap(t: float, next_label = null) -> void:
	if not is_active():
		return
	if samples.size() > _lap_start_idx:
		laps.append({start_t = _lap_start_t, end_t = t, start_idx = _lap_start_idx, end_idx = samples.size(), label = _lap_label})
	_lap_start_t = t
	_lap_start_idx = samples.size()
	_lap_label = next_label


func set_lap_label(label) -> void:
	_lap_label = label


## End the ride. Returns the ride (plain data, storable) or {} if nothing was recorded.
func finish(t: float, meta := {}) -> Dictionary:
	if samples.is_empty():
		return {}
	stop(t)
	lap(t)
	var ride := {id = int(started_at), started_at = started_at, ended_at = t}
	ride.merge(meta)
	ride.samples = samples
	ride.events = events
	ride.laps = laps
	ride.summary = summarize(samples, 0, samples.size(), started_at, t)
	return ride


## A snapshot for crash recovery ({} if nothing recorded yet).
func snapshot(meta := {}) -> Dictionary:
	if samples.is_empty():
		return {}
	var t: float = samples[-1][T]
	var l := laps.duplicate()
	if samples.size() > _lap_start_idx:
		l.append({start_t = _lap_start_t, end_t = t, start_idx = _lap_start_idx, end_idx = samples.size(), label = _lap_label})
	var ev := events.duplicate()
	ev.append({t = t, type = "stop"})
	var ride := {id = int(started_at), started_at = started_at, ended_at = t}
	ride.merge(meta)
	ride.samples = samples
	ride.events = ev
	ride.laps = l
	ride.recovered = true
	ride.summary = summarize(samples, 0, samples.size(), started_at, t)
	return ride


## Stats for samples[from, to). Each sample is one second of timer time.
static func summarize(s: Array, from: int, to: int, start_t := 0.0, end_t := 0.0) -> Dictionary:
	var n := to - from
	var out := {
		timer_s = n, elapsed_s = maxi(n, roundi((end_t - start_t) / 1000.0)),
		distance_m = 0.0, avg_power = 0.0, max_power = 0.0, avg_hr = null, max_hr = null, avg_cadence = 0.0, max_cadence = 0.0,
		avg_speed = 0.0, max_speed = 0.0, ascent_m = 0.0, kj = 0.0, np = 0.0,
	}
	if n <= 0:
		return out
	var p_sum := 0.0
	var hr_sum := 0.0
	var hr_n := 0
	var c_sum := 0.0
	var c_n := 0
	var asc := 0.0
	var max_hr := 0.0
	for i in range(from, to):
		var x: Array = s[i]
		p_sum += x[POWER]
		out.max_power = maxf(out.max_power, x[POWER])
		if x[HR]:
			hr_sum += x[HR]
			hr_n += 1
			max_hr = maxf(max_hr, x[HR])
		if x[CAD] > 0:
			c_sum += x[CAD]
			c_n += 1
		out.max_cadence = maxf(out.max_cadence, x[CAD])
		out.max_speed = maxf(out.max_speed, x[SPEED])
		if i > from:
			var d: float = x[ALT] - s[i - 1][ALT]
			if d > 0.0:
				asc += d
	var d0: float = s[from - 1][DIST] if from > 0 else s[from][DIST] - s[from][SPEED]
	out.distance_m = maxf(0.0, s[to - 1][DIST] - maxf(0.0, d0))
	out.avg_power = p_sum / n
	out.kj = p_sum / 1000.0
	out.avg_hr = hr_sum / hr_n if hr_n > 0 else null
	out.max_hr = max_hr if hr_n > 0 else null
	out.avg_cadence = c_sum / c_n if c_n > 0 else 0.0
	out.avg_speed = out.distance_m / n
	out.ascent_m = asc
	out.np = normalized_power(s, from, to)
	return out


## Normalized power: the 4th-power mean of the 30 s rolling average.
static func normalized_power(s: Array, from: int, to: int) -> float:
	if to - from < 30:
		return 0.0
	var win := 0.0
	var sum4 := 0.0
	var count := 0
	var q: Array[float] = []
	for i in range(from, to):
		var p: float = s[i][POWER]
		q.append(p)
		win += p
		if q.size() > 30:
			win -= q.pop_front()
		if q.size() == 30:
			sum4 += pow(win / 30.0, 4)
			count += 1
	return pow(sum4 / count, 0.25) if count > 0 else 0.0


## Build a .fit file for a ride. tz_offset_s: the local time zone's offset (for local_timestamp).
static func ride_to_fit(ride: Dictionary, tz_offset_s := 0) -> PackedByteArray:
	var w := FitWriter.new()
	var s: Array = ride.samples
	var has_gps := false
	for x in s:
		if x[LAT] != null:
			has_gps = true
			break
	var t0 := FitWriter.fit_time(ride.started_at)
	var t_end := FitWriter.fit_time(ride.ended_at)
	var serial := int(ride.started_at) % 4294967295
	w.write("file_id", {type = 4, manufacturer = 255, product = 1, serial_number = serial if serial != 0 else 1, time_created = t0})

	# Records and timer events interleaved in time order.
	var ev: Array = ride.events.duplicate()
	ev.sort_custom(func(a, b): return a.t < b.t)
	var e := 0
	for x in s:
		while e < ev.size() and ev[e].t <= x[T]:
			w.write("event", {timestamp = FitWriter.fit_time(ev[e].t), event = 0, event_type = 0 if ev[e].type == "start" else 4})
			e += 1
		w.write("record", {
			timestamp = FitWriter.fit_time(x[T]),
			position_lat = FitWriter.semicircles(x[LAT]) if x[LAT] != null else null,
			position_long = FitWriter.semicircles(x[LON]) if x[LON] != null else null,
			altitude = x[ALT], heart_rate = x[HR] if x[HR] else null, cadence = roundi(x[CAD]),
			distance = x[DIST], speed = x[SPEED], power = roundi(x[POWER]), grade = x[GRADE],
		})
	while e < ev.size():
		w.write("event", {timestamp = FitWriter.fit_time(ev[e].t), event = 0, event_type = 0 if ev[e].type == "start" else 4})
		e += 1

	var lap_list: Array = ride.laps if not ride.laps.is_empty() else [{start_t = ride.started_at, end_t = ride.ended_at, start_idx = 0, end_idx = s.size()}]
	for i in lap_list.size():
		var lp: Dictionary = lap_list[i]
		var sum := summarize(s, lp.start_idx, lp.end_idx, lp.start_t, lp.end_t)
		var msg := _lap_msg(sum, lp.start_t)
		msg.merge({message_index = i, timestamp = FitWriter.fit_time(lp.end_t), event = 9, event_type = 1,
			lap_trigger = 7 if i == lap_list.size() - 1 else 0, sport = FitWriter.SPORT_CYCLING})
		w.write("lap", msg)

	var total: Dictionary = ride.summary
	var smsg := _lap_msg(total, ride.started_at)
	smsg.merge({message_index = 0, timestamp = t_end, event = 8, event_type = 1, sport = FitWriter.SPORT_CYCLING,
		sub_sport = FitWriter.SUB_SPORT_VIRTUAL if has_gps else FitWriter.SUB_SPORT_INDOOR, first_lap_index = 0, num_laps = lap_list.size()})
	w.write("session", smsg)
	w.write("activity", {timestamp = t_end, total_timer_time = total.timer_s, num_sessions = 1, type = 0,
		event = 26, event_type = 1, local_timestamp = t_end + tz_offset_s})
	return w.finish()


static func _lap_msg(sum: Dictionary, start_t: float) -> Dictionary:
	return {
		start_time = FitWriter.fit_time(start_t), total_elapsed_time = sum.elapsed_s, total_timer_time = sum.timer_s,
		total_distance = sum.distance_m, total_calories = roundi(sum.kj), avg_speed = sum.avg_speed,
		max_speed = sum.max_speed, avg_heart_rate = roundi(sum.avg_hr) if sum.avg_hr != null else null,
		max_heart_rate = sum.max_hr, avg_cadence = roundi(sum.avg_cadence), max_cadence = roundi(sum.max_cadence),
		avg_power = roundi(sum.avg_power), max_power = roundi(sum.max_power), total_ascent = roundi(sum.ascent_m),
	}


## bikefree2-YYYYMMDD-HHMM-name.fit, in local time.
static func fit_filename(ride: Dictionary) -> String:
	var d := Time.get_datetime_dict_from_unix_time(int(ride.started_at / 1000.0) + Time.get_time_zone_from_system().bias * 60)
	var slug := RegEx.create_from_string("[^a-z0-9]+").sub(String(ride.get("name", "ride")).to_lower(), "-", true).trim_prefix("-").trim_suffix("-")
	return "bikefree2-%04d%02d%02d-%02d%02d-%s.fit" % [d.year, d.month, d.day, d.hour, d.minute, slug]
