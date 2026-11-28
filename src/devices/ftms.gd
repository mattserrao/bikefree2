class_name Ftms
extends RefCounted
## Pure byte parsers and encoders for the Bluetooth Fitness Machine Service (FTMS) and the
## Cycling Power Service. No Bluetooth here, so it is unit-tested headless (tests/test_ftms.gd).
##
## Ported from bikefree js/parsers.js at commit c5acdda (mattserrao/bikefree).

const OP_REQUEST_CONTROL := 0x00
const OP_RESET := 0x01
const OP_SET_TARGET_RESISTANCE := 0x04
const OP_SET_TARGET_POWER := 0x05
const OP_START_RESUME := 0x07
const OP_STOP_PAUSE := 0x08
const OP_SET_SIM_PARAMS := 0x11
const OP_RESPONSE := 0x80

const RESULT_TEXT := {
	0x01: "Success",
	0x02: "Op code not supported",
	0x03: "Invalid parameter",
	0x04: "Operation failed",
	0x05: "Control not permitted",
}

const OP_NAMES := {
	0x00: "REQUEST_CONTROL", 0x01: "RESET", 0x04: "SET_TARGET_RESISTANCE",
	0x05: "SET_TARGET_POWER", 0x07: "START_RESUME", 0x08: "STOP_PAUSE", 0x11: "SET_SIM_PARAMS",
}

# GATT ids (16-bit, expanded with uuid16())
const FTMS_SERVICE := 0x1826
const INDOOR_BIKE_DATA := 0x2AD2
const CONTROL_POINT := 0x2AD9
const MACHINE_STATUS := 0x2ADA
const CYCLING_POWER_SERVICE := 0x1818
const CP_MEASUREMENT := 0x2A63


## A 16-bit Bluetooth SIG id as the lowercase 128-bit UUID string GDBLE uses.
static func uuid16(id: int) -> String:
	return "0000%04x-0000-1000-8000-00805f9b34fb" % id


## Parse an Indoor Bike Data notification (0x2AD2). Keys present only when the trainer sends them:
## speed_kph, cadence_rpm, distance_m, resistance, power_w, heart_rate, elapsed_s.
static func parse_indoor_bike_data(b: PackedByteArray) -> Dictionary:
	var out := {}
	if b.size() < 2:
		return out
	var flags := b.decode_u16(0)
	var i := 2
	# Bit 0 is "More Data": when it is 0, Instantaneous Speed IS present.
	if not (flags & 0x0001):
		out.speed_kph = b.decode_u16(i) / 100.0
		i += 2
	if flags & 0x0002: i += 2   # average speed
	if flags & 0x0004:
		out.cadence_rpm = b.decode_u16(i) / 2.0
		i += 2
	if flags & 0x0008: i += 2   # average cadence
	if flags & 0x0010:
		out.distance_m = b.decode_u16(i) | (b.decode_u8(i + 2) << 16)
		i += 3
	if flags & 0x0020:
		out.resistance = b.decode_s16(i)
		i += 2
	if flags & 0x0040:
		out.power_w = b.decode_s16(i)
		i += 2
	if flags & 0x0080: i += 2   # average power
	if flags & 0x0100: i += 5   # expended energy: total(2) + per hour(2) + per minute(1)
	if flags & 0x0200:
		out.heart_rate = b.decode_u8(i)
		i += 1
	if flags & 0x0400: i += 1   # metabolic equivalent
	if flags & 0x0800:
		out.elapsed_s = b.decode_u16(i)
		i += 2
	return out


static func encode_request_control() -> PackedByteArray:
	return PackedByteArray([OP_REQUEST_CONTROL])


static func encode_start() -> PackedByteArray:
	return PackedByteArray([OP_START_RESUME])


## ERG: hold a target power in watts.
static func encode_target_power(watts: float) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(3)
	b[0] = OP_SET_TARGET_POWER
	b.encode_s16(1, int(round(watts)))
	return b


## SIM: indoor bike simulation parameters. grade_pct in percent (e.g. 3.5), wind in m/s,
## crr the rolling resistance coefficient, cw the wind resistance coefficient (kg/m).
static func encode_sim_params(grade_pct: float, wind_mps := 0.0, crr := 0.004, cw := 0.51) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(7)
	b[0] = OP_SET_SIM_PARAMS
	b.encode_s16(1, int(round(wind_mps * 1000.0)))
	b.encode_s16(3, int(round(grade_pct * 100.0)))
	b[5] = clampi(int(round(crr * 10000.0)), 0, 255)
	b[6] = clampi(int(round(cw * 100.0)), 0, 255)
	return b


## Parse a control point indication: [0x80, request op, result]. Empty dictionary if it isn't one.
static func parse_control_point_response(b: PackedByteArray) -> Dictionary:
	if b.size() < 3 or b[0] != OP_RESPONSE:
		return {}
	var result: int = b[2]
	return {
		"request_op": b[1],
		"result": result,
		"ok": result == 0x01,
		"text": RESULT_TEXT.get(result, "Unknown (%d)" % result),
	}


## Parse a Cycling Power Measurement (0x2A63): power, plus crank revolution data if present.
static func parse_cycling_power(b: PackedByteArray) -> Dictionary:
	var out := {}
	if b.size() < 4:
		return out
	var flags := b.decode_u16(0)
	var i := 2
	out.power_w = b.decode_s16(i)
	i += 2
	if flags & 0x0001: i += 1   # pedal power balance
	if flags & 0x0004: i += 2   # accumulated torque
	if flags & 0x0010: i += 6   # wheel revolution data
	if flags & 0x0020:
		out.crank_revs = b.decode_u16(i)
		out.crank_time = b.decode_u16(i + 2)   # 1/1024 s
		i += 4
	return out


## Cadence (rpm) from two crank samples, handling 16-bit rollover. -1 when there is no new revolution.
static func cadence_from_crank(prev: Dictionary, cur: Dictionary) -> float:
	if prev.is_empty() or not prev.has("crank_revs") or not cur.has("crank_revs"):
		return -1.0
	var d_revs: int = (int(cur.crank_revs) - int(prev.crank_revs) + 0x10000) & 0xFFFF
	var d_time: int = (int(cur.crank_time) - int(prev.crank_time) + 0x10000) & 0xFFFF
	if d_revs == 0 or d_time == 0:
		return -1.0
	return (d_revs * 60.0 * 1024.0) / d_time


static func to_hex(b: PackedByteArray) -> String:
	var parts := PackedStringArray()
	for x in b:
		parts.append("%02x" % x)
	return " ".join(parts)
