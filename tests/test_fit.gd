extends RefCounted
## The recorder and the FIT export. Ported from bikefree test/fit.test.mjs at commit c5acdda.
## bikefree checks its files with Garmin's decoder; here a small decoder reads them back, and
## tools/check_fit.mjs runs Garmin's SDK over a file written by the end-to-end ride test.

func _fake_ride(gps := false, seconds := 600, pause_at := 300, pause_len := 60) -> Dictionary:
	var r := Recorder.new()
	var t0 := 1794693600000.0   # 2026-11-14T22:00:00Z
	r.start(t0)
	r.set_lap_label("Warmup")
	var tt := t0
	var dist := 0.0
	var alt := 100.0
	for i in seconds:
		if i == pause_at:
			r.stop(tt)
			tt += pause_len * 1000.0
			r.start(tt)
		if i == 200:
			r.lap(tt, "Main")
		tt += 1000.0
		var speed := 8.0 + sin(i / 30.0)
		dist += speed
		alt += 0.05
		r.add([tt, 150 + (i % 60), 88, speed, dist, alt, 130 + (i % 10), 2.5,
			44.0 + dist / 111000.0 if gps else null, -74.0 + i * 1e-5 if gps else null])
	return r.finish(tt + 1000.0, {name = "Test ride"})


## A minimal FIT reader: {ok, crc_ok, messages: {global_num: [{field_num: raw int}]}}.
static func decode(b: PackedByteArray) -> Dictionary:
	var out := {ok = false, crc_ok = false, messages = {}}
	if b.size() < 16 or b[0] != 14 or b.slice(8, 12).get_string_from_ascii() != ".FIT":
		return out
	out.crc_ok = FitWriter.crc(b) == 0
	var end := 14 + b.decode_u32(4)
	var defs := {}
	var i := 14
	while i < end:
		var h := b[i]
		i += 1
		if h & 0x40:
			var num := b.decode_u16(i + 2)
			var n := b[i + 4]
			var fields: Array = []
			for k in n:
				fields.append([b[i + 5 + k * 3], b[i + 6 + k * 3], b[i + 7 + k * 3]])
			defs[h & 0x0f] = {num = num, fields = fields}
			i += 5 + n * 3
		else:
			var d: Dictionary = defs[h & 0x0f]
			var msg := {}
			for f in d.fields:
				var v: int
				match f[1]:
					1: v = b[i]
					2: v = b.decode_s16(i) if f[2] == 0x83 else b.decode_u16(i)
					_: v = b.decode_s32(i) if f[2] == 0x85 else b.decode_u32(i)
				msg[f[0]] = v
				i += f[1]
			if not out.messages.has(d.num):
				out.messages[d.num] = []
			out.messages[d.num].append(msg)
	out.ok = i == end
	return out


func test_indoor_ride_reads_back(t) -> void:
	var ride := _fake_ride()
	var f := decode(Recorder.ride_to_fit(ride))
	t.ok(f.ok, "well formed")
	t.ok(f.crc_ok, "CRC")
	t.eq(f.messages[0][0][0], 4, "file_id type: activity")
	var records: Array = f.messages[20]
	t.eq(records.size(), 600)
	var rec: Dictionary = records[10]
	t.eq(rec[7], int(ride.samples[10][Recorder.POWER]), "power")
	t.eq(rec[4], 88, "cadence")
	t.near(rec[5] / 100.0, ride.samples[10][Recorder.DIST], 0.01, "distance")
	t.near(rec[2] / 5.0 - 500.0, ride.samples[10][Recorder.ALT], 0.2, "altitude")
	t.eq(rec[0], 0x7fffffff, "no position indoors")
	var session: Dictionary = f.messages[18][0]
	t.eq(session[5], FitWriter.SPORT_CYCLING)
	t.eq(session[6], FitWriter.SUB_SPORT_INDOOR)
	t.eq(session[8], 600 * 1000, "timer time")
	t.eq(session[7], 661 * 1000, "elapsed time")
	t.eq(session[26], 2, "laps")
	t.eq(f.messages[19].size(), 2)
	t.eq(f.messages[19][0][8], 200 * 1000, "first lap timer time")
	t.eq(f.messages[34][0][1], 1, "one session")
	var stops := 0
	for e in f.messages[21]:
		if e[1] == 4:
			stops += 1
	t.eq(stops, 2, "the pause and the finish")


func test_route_ride_has_gps_and_is_virtual(t) -> void:
	var ride := _fake_ride(true)
	var f := decode(Recorder.ride_to_fit(ride))
	t.ok(f.ok and f.crc_ok)
	t.eq(f.messages[18][0][6], FitWriter.SUB_SPORT_VIRTUAL)
	var lat: float = f.messages[20][0][0] * 180.0 / 2147483648.0
	t.near(lat, ride.samples[0][Recorder.LAT], 1e-6)


func test_summary_math(t) -> void:
	var s: Dictionary = _fake_ride().summary
	t.eq(s.timer_s, 600)
	t.ok(s.avg_power > 150 and s.avg_power < 210)
	t.eq(s.max_power, 209.0)
	t.eq(s.max_hr, 139.0)
	t.ok(s.np >= s.avg_power)
	var ride := _fake_ride()
	t.near(s.distance_m, ride.samples[599][Recorder.DIST], 0.01)
	t.eq(Recorder.summarize(ride.samples, 200, 600).timer_s, 400)


func test_filename(t) -> void:
	var name := Recorder.fit_filename({started_at = 1794693600000.0, name = "Sweet Spot 3×10"})
	t.ok(name.begins_with("bikefree2-2026111") and name.ends_with("-sweet-spot-3-10.fit"), name)
