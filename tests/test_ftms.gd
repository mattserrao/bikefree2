extends RefCounted
## FTMS parser/encoder tests, ported from bikefree test/parsers.test.mjs (commit c5acdda).

const Ftms := preload("res://src/devices/ftms.gd")


func test_indoor_bike_data_speed_cadence_power(t) -> void:
	# flags 0x0044: speed present (bit0=0), cadence (bit2), power (bit6)
	# speed 3250 = 32.50 km/h, cadence 180 = 90 rpm, power 215 W
	var d := Ftms.parse_indoor_bike_data(PackedByteArray([0x44, 0x00, 0xb2, 0x0c, 0xb4, 0x00, 0xd7, 0x00]))
	t.eq(d.speed_kph, 32.5, "speed")
	t.eq(d.cadence_rpm, 90.0, "cadence")
	t.eq(d.power_w, 215, "power")


func test_indoor_bike_data_skips_fields(t) -> void:
	# avg speed(0x02) cadence(0x04) distance(0x10) resistance(0x20) power(0x40) HR(0x200) = 0x0276
	var bytes := PackedByteArray([0x76, 0x02,
		0xe8, 0x03,         # speed 10.00
		0x00, 0x00,         # avg speed
		0x50, 0x00,         # cadence 40
		0x10, 0x27, 0x00,   # distance 10000 m
		0x05, 0x00,         # resistance 5
		0x2c, 0x01,         # power 300
		0x8c,               # HR 140
	])
	var d := Ftms.parse_indoor_bike_data(bytes)
	t.eq(d, {"speed_kph": 10.0, "cadence_rpm": 40.0, "distance_m": 10000, "resistance": 5, "power_w": 300, "heart_rate": 140}, "all fields")


func test_indoor_bike_data_more_data_flag(t) -> void:
	var d := Ftms.parse_indoor_bike_data(PackedByteArray([0x41, 0x00, 0x64, 0x00]))
	t.ok(not d.has("speed_kph"), "no speed when More Data is set")
	t.eq(d.power_w, 100, "power")


func test_indoor_bike_data_negative_power(t) -> void:
	# power is signed: -5 W = 0xfffb
	var d := Ftms.parse_indoor_bike_data(PackedByteArray([0x41, 0x00, 0xfb, 0xff]))
	t.eq(d.power_w, -5, "signed power")


func test_encode_target_power(t) -> void:
	t.eq(Ftms.encode_target_power(250), PackedByteArray([0x05, 0xfa, 0x00]), "ERG 250 W")


func test_encode_sim_params(t) -> void:
	# grade 5.5% -> 550 = 0x0226; crr 0.004 -> 40; cw 0.51 -> 51
	t.eq(Ftms.encode_sim_params(5.5), PackedByteArray([0x11, 0x00, 0x00, 0x26, 0x02, 40, 51]), "SIM 5.5%")
	# negative grade -2% -> -200 = 0xff38
	t.eq(Ftms.encode_sim_params(-2.0).slice(3, 5), PackedByteArray([0x38, 0xff]), "SIM -2%")


func test_control_point_response(t) -> void:
	t.eq(Ftms.parse_control_point_response(PackedByteArray([0x80, 0x05, 0x01])),
		{"request_op": 5, "result": 1, "ok": true, "text": "Success"}, "success")
	t.eq(Ftms.parse_control_point_response(PackedByteArray([0x80, 0x00, 0x05])).ok, false, "not permitted")
	t.eq(Ftms.parse_control_point_response(PackedByteArray([0x01, 0x02])), {}, "not a response")


func test_cycling_power_crank_rollover(t) -> void:
	var a := Ftms.parse_cycling_power(PackedByteArray([0x20, 0x00, 0xc8, 0x00, 0xff, 0xff, 0x00, 0xfc]))
	t.eq(a.power_w, 200, "power")
	var b := {"crank_revs": 0x0000, "crank_time": (0xfc00 + 683) & 0xffff}   # ~0.667 s later, rolled over
	var rpm := Ftms.cadence_from_crank(a, b)
	t.ok(absf(rpm - 90.0) < 0.5, "cadence ~90 rpm across rollover (got %.2f)" % rpm)
	t.eq(Ftms.cadence_from_crank({}, b), -1.0, "no previous sample")


func test_uuid16(t) -> void:
	t.eq(Ftms.uuid16(Ftms.FTMS_SERVICE), "00001826-0000-1000-8000-00805f9b34fb", "FTMS service uuid")
	t.eq(Ftms.uuid16(Ftms.INDOOR_BIKE_DATA), "00002ad2-0000-1000-8000-00805f9b34fb", "indoor bike data uuid")
