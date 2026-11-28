class_name FitWriter
extends RefCounted
## Minimal FIT (Garmin Flexible & Interoperable Data Transfer) activity encoder: only the messages
## and fields bikefree2 needs.
##
## Ported from bikefree js/fit.js at commit c5acdda. Tests: tests/test_fit.gd (a small decoder
## here) and tools/check_fit.mjs (Garmin's own SDK).

## base type: [id, size, invalid]
const BASE := {
	"enum": [0x00, 1, 0xff],
	"uint8": [0x02, 1, 0xff],
	"sint16": [0x83, 2, 0x7fff],
	"uint16": [0x84, 2, 0xffff],
	"sint32": [0x85, 4, 0x7fffffff],
	"uint32": [0x86, 4, 0xffffffff],
	"uint32z": [0x8c, 4, 0x00000000],
}

## [name, field number, base type, scale, offset]
const MESSAGES := {
	"file_id": {num = 0, fields = [["type", 0, "enum"], ["manufacturer", 1, "uint16"], ["product", 2, "uint16"],
		["serial_number", 3, "uint32z"], ["time_created", 4, "uint32"]]},
	"event": {num = 21, fields = [["timestamp", 253, "uint32"], ["event", 0, "enum"], ["event_type", 1, "enum"]]},
	"record": {num = 20, fields = [["timestamp", 253, "uint32"], ["position_lat", 0, "sint32"], ["position_long", 1, "sint32"],
		["altitude", 2, "uint16", 5, 500], ["heart_rate", 3, "uint8"], ["cadence", 4, "uint8"],
		["distance", 5, "uint32", 100], ["speed", 6, "uint16", 1000], ["power", 7, "uint16"], ["grade", 9, "sint16", 100]]},
	"lap": {num = 19, fields = [["message_index", 254, "uint16"], ["timestamp", 253, "uint32"], ["event", 0, "enum"],
		["event_type", 1, "enum"], ["start_time", 2, "uint32"], ["total_elapsed_time", 7, "uint32", 1000],
		["total_timer_time", 8, "uint32", 1000], ["total_distance", 9, "uint32", 100], ["total_calories", 11, "uint16"],
		["avg_speed", 13, "uint16", 1000], ["max_speed", 14, "uint16", 1000], ["avg_heart_rate", 15, "uint8"],
		["max_heart_rate", 16, "uint8"], ["avg_cadence", 17, "uint8"], ["max_cadence", 18, "uint8"],
		["avg_power", 19, "uint16"], ["max_power", 20, "uint16"], ["total_ascent", 21, "uint16"],
		["lap_trigger", 24, "enum"], ["sport", 25, "enum"]]},
	"session": {num = 18, fields = [["message_index", 254, "uint16"], ["timestamp", 253, "uint32"], ["event", 0, "enum"],
		["event_type", 1, "enum"], ["start_time", 2, "uint32"], ["sport", 5, "enum"], ["sub_sport", 6, "enum"],
		["total_elapsed_time", 7, "uint32", 1000], ["total_timer_time", 8, "uint32", 1000],
		["total_distance", 9, "uint32", 100], ["total_calories", 11, "uint16"], ["avg_speed", 14, "uint16", 1000],
		["max_speed", 15, "uint16", 1000], ["avg_heart_rate", 16, "uint8"], ["max_heart_rate", 17, "uint8"],
		["avg_cadence", 18, "uint8"], ["max_cadence", 19, "uint8"], ["avg_power", 20, "uint16"],
		["max_power", 21, "uint16"], ["total_ascent", 22, "uint16"], ["first_lap_index", 25, "uint16"],
		["num_laps", 26, "uint16"]]},
	"activity": {num = 34, fields = [["timestamp", 253, "uint32"], ["total_timer_time", 0, "uint32", 1000],
		["num_sessions", 1, "uint16"], ["type", 2, "enum"], ["event", 3, "enum"], ["event_type", 4, "enum"],
		["local_timestamp", 5, "uint32"]]},
}

const FIT_EPOCH_S := 631065600   ## 1989-12-31T00:00:00Z
const SPORT_CYCLING := 2
const SUB_SPORT_INDOOR := 6
const SUB_SPORT_VIRTUAL := 58

const _CRC_TABLE := [0x0000, 0xcc01, 0xd801, 0x1400, 0xf001, 0x3c00, 0x2800, 0xe401,
	0xa001, 0x6c00, 0x7800, 0xb401, 0x5000, 0x9c01, 0x8801, 0x4400]

var _body := PackedByteArray()
var _local := {}   # message name → local type


## FIT time (s since the FIT epoch) for unix ms.
static func fit_time(ms: float) -> int:
	return int(BikePhysics.js_round(ms / 1000.0)) - FIT_EPOCH_S


## Degrees → FIT semicircles.
static func semicircles(deg: float) -> int:
	return int(BikePhysics.js_round((deg * 2147483648.0) / 180.0))


static func crc(bytes: PackedByteArray, c := 0) -> int:
	for b in bytes:
		var tmp: int = _CRC_TABLE[c & 0xf]
		c = (c >> 4) & 0x0fff
		c = c ^ tmp ^ _CRC_TABLE[b & 0xf]
		tmp = _CRC_TABLE[c & 0xf]
		c = (c >> 4) & 0x0fff
		c = c ^ tmp ^ _CRC_TABLE[(b >> 4) & 0xf]
	return c


func _define(msg_name: String) -> int:
	var spec: Dictionary = MESSAGES[msg_name]
	var local_type := _local.size()
	assert(local_type <= 15, "Too many FIT message types")
	var b := PackedByteArray()
	b.resize(6 + spec.fields.size() * 3)
	b[0] = 0x40 | local_type
	b[1] = 0      # reserved
	b[2] = 0      # little endian
	b.encode_u16(3, spec.num)
	b[5] = spec.fields.size()
	for i in spec.fields.size():
		var f: Array = spec.fields[i]
		b[6 + i * 3] = f[1]
		b[7 + i * 3] = BASE[f[2]][1]
		b[8 + i * 3] = BASE[f[2]][0]
	_body.append_array(b)
	_local[msg_name] = local_type
	return local_type


## Write a data message. Missing, null or NAN values become FIT "invalid"; out-of-range ones too.
func write(msg_name: String, values: Dictionary) -> void:
	var spec: Dictionary = MESSAGES[msg_name]
	var local_type: int = _local[msg_name] if _local.has(msg_name) else _define(msg_name)
	var size := 1
	for f in spec.fields:
		size += BASE[f[2]][1]
	var b := PackedByteArray()
	b.resize(size)
	b[0] = local_type
	var i := 1
	for f in spec.fields:
		var type: String = f[2]
		var scale: float = f[3] if f.size() > 3 else 1.0
		var offset: float = f[4] if f.size() > 4 else 0.0
		var n_bytes: int = BASE[type][1]
		var invalid: int = BASE[type][2]
		var raw = values.get(f[0])
		var signed := type.begins_with("sint")
		var v := invalid
		if raw != null and not (typeof(raw) == TYPE_FLOAT and is_nan(raw)):
			v = int(BikePhysics.js_round((float(raw) + offset) * scale))
			var mx := (1 << (n_bytes * 8 - 1)) - 2 if signed else (1 << (n_bytes * 8)) - 2
			var mn := -(1 << (n_bytes * 8 - 1)) + 1 if signed else 0
			if v > mx or v < mn:
				v = invalid
		match n_bytes:
			1: b.encode_u8(i, v & 0xff)
			2:
				if signed:
					b.encode_s16(i, v)
				else:
					b.encode_u16(i, v)
			_:
				if signed:
					b.encode_s32(i, v)
				else:
					b.encode_u32(i, v)
		i += n_bytes
	_body.append_array(b)


## The complete .fit file.
func finish() -> PackedByteArray:
	var header := PackedByteArray()
	header.resize(14)
	header[0] = 14
	header[1] = 0x20                   # protocol 2.0
	header.encode_u16(2, 2132)         # profile 21.32
	header.encode_u32(4, _body.size())
	header[8] = 0x2e                   # ".FIT"
	header[9] = 0x46
	header[10] = 0x49
	header[11] = 0x54
	header.encode_u16(12, crc(header.slice(0, 12)))
	var out := header + _body
	var c := crc(out)
	out.resize(out.size() + 2)
	out.encode_u16(out.size() - 2, c)
	return out
