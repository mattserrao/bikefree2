class_name ZwiftRide
extends BleLink
## Zwift Ride handlebars: buttons and paddles for shifting, steering at junctions, laps and pause.
## Protocol from BikeControl (github.com/jonasbark/swiftcontrol, MIT) by way of bikefree.
##
## Ported from bikefree js/ride.js and the Ride part of js/parsers.js at commit c5acdda.
## Tests: tests/test_zwift_ride.gd.

## A newly pressed button (the controller repeats its frames; only new presses count).
signal pressed(button: String)
## Every button held now.
signal buttons_changed(held: Array)

const RIDE_SERVICE := "0000fc82-0000-1000-8000-00805f9b34fb"
const ZWIFT_SERVICE := "00000001-19ca-4651-86e5-fa29dcdd09d1"
const ASYNC_CHAR := "00000002-19ca-4651-86e5-fa29dcdd09d1"     ## notifications (button events)
const SYNC_RX_CHAR := "00000003-19ca-4651-86e5-fa29dcdd09d1"   ## commands are written here
const SYNC_TX_CHAR := "00000004-19ca-4651-86e5-fa29dcdd09d1"   ## indications (responses)
const DEVICE_INFO := 0x180A
const FIRMWARE_REV := 0x2A26
const BATTERY_SERVICE := 0x180F
const BATTERY_LEVEL := 0x2A19
const RIDE_ON := [0x52, 0x69, 0x64, 0x65, 0x4f, 0x6e]   ## "RideOn"
const VIBRATE := [0x12, 0x12, 0x08, 0x0a, 0x06, 0x08, 0x02, 0x10, 0x00, 0x18, 0x20]

const OPCODES := {
	0x19: "BATTERY_NOTIF", 0x23: "CONTROLLER_NOTIFICATION", 0x2a: "LOG_DATA", 0x3c: "GET_RESPONSE",
	0x3e: "STATUS_RESPONSE", 0x52: "RIDE_ON", 0xfe: "LOST_CONTROL", 0xff: "VENDOR_MESSAGE",
}

## Bit masks in the ButtonMap. A bit of 0 means PRESSED.
const BUTTONS := [
	["navLeft", 0x00001], ["navUp", 0x00002], ["navRight", 0x00004], ["navDown", 0x00008],
	["A", 0x00010], ["B", 0x00020], ["Y", 0x00040], ["Z", 0x00080],
	["shiftUpLeft", 0x00100], ["shiftDownLeft", 0x00200], ["powerUpLeft", 0x00400], ["onOffLeft", 0x00800],
	["shiftUpRight", 0x01000], ["shiftDownRight", 0x02000], ["powerUpRight", 0x04000], ["onOffRight", 0x08000],
]
const PADDLE_THRESHOLD := 25   ## analog 0–100; light touches don't count

var firmware := ""
var battery := -1
var show_raw := false
var _service := ""
var _held := {}


func _init() -> void:
	who = "ride"


# --- protobuf ----------------------------------------------------------------------------------

## Read a protobuf varint at i: [value, next index], or [] if truncated.
static func read_varint(b: PackedByteArray, i: int) -> Array:
	var result := 0
	var shift := 0
	while i < b.size():
		var x := b[i]
		i += 1
		result += (x & 0x7f) << shift
		if not (x & 0x80):
			return [result, i]
		shift += 7
	return []


static func _zigzag(n: int) -> int:
	return n / 2 if n % 2 == 0 else -(n + 1) / 2


static func _skip(b: PackedByteArray, i: int, wire: int) -> int:
	match wire:
		0:
			var r := read_varint(b, i)
			return r[1] if not r.is_empty() else b.size()
		1: return i + 8
		2:
			var r := read_varint(b, i)
			return r[1] + r[0] if not r.is_empty() else b.size()
		5: return i + 4
	return b.size()


## Decode a RideKeyPadStatus protobuf (the bytes after the 0x23 opcode): {button_map, paddles}.
## Field 1: ButtonMap (uint32). Field 3: repeated {1: location, 2: sint32 value}.
static func decode_keypad(b: PackedByteArray) -> Dictionary:
	var button_map := -1
	var paddles: Array[Dictionary] = []
	var i := 0
	while i < b.size():
		var tv := read_varint(b, i)
		if tv.is_empty():
			break
		i = tv[1]
		var field: int = tv[0] >> 3
		var wire: int = tv[0] & 7
		if field == 1 and wire == 0:
			var r := read_varint(b, i)
			if r.is_empty():
				break
			button_map = r[0]
			i = r[1]
		elif field == 3 and wire == 2:
			var lr := read_varint(b, i)
			if lr.is_empty():
				break
			var end: int = lr[1] + lr[0]
			var p: int = lr[1]
			var paddle := {location = 0, value = 0}
			while p < end:
				var t := read_varint(b, p)
				if t.is_empty():
					break
				p = t[1]
				var f: int = t[0] >> 3
				var w: int = t[0] & 7
				if f == 1 and w == 0:
					var r := read_varint(b, p)
					paddle.location = r[0]
					p = r[1]
				elif f == 2 and w == 0:
					var r := read_varint(b, p)
					paddle.value = _zigzag(r[0])
					p = r[1]
				else:
					p = _skip(b, p, w)
			paddles.append(paddle)
			i = end
		else:
			i = _skip(b, i, wire)
	return {button_map = button_map, paddles = paddles}


## Names of the pressed buttons in a decoded keypad status.
static func pressed_buttons(status: Dictionary) -> Array[String]:
	var out: Array[String] = []
	if status.button_map >= 0:
		for pair in BUTTONS:
			if (status.button_map & pair[1]) == 0:
				out.append(pair[0])
	for p in status.paddles:
		if absi(p.value) >= PADDLE_THRESHOLD:
			if p.location == 0:
				out.append("paddleLeft")
			elif p.location == 1:
				out.append("paddleRight")
	return out


## A button's shift: +1 harder, -1 easier, 0 none.
static func shift_direction(button: String) -> int:
	if button in ["shiftUpRight", "shiftDownRight", "paddleRight", "powerUpRight"]:
		return 1
	if button in ["shiftUpLeft", "shiftDownLeft", "paddleLeft", "powerUpLeft"]:
		return -1
	return 0


# --- the link ------------------------------------------------------------------------------------

func _on_services(services: Array) -> bool:
	var uuids := service_uuids(services)
	if uuids.has(RIDE_SERVICE):
		_service = RIDE_SERVICE
	elif uuids.has(ZWIFT_SERVICE):
		_service = ZWIFT_SERVICE
	else:
		_log("The Zwift controller service is hidden. This usually means a Ride V2 (firmware 1.3+) that Zwift has locked. " +
			"To unlock: open the Zwift app, pair the trainer and the Ride, wait ~30 s and press a button, " +
			"then fully quit Zwift and connect here again. The unlock lasts about 24 hours.", "error")
		return false
	_held = {}
	if uuids.has(Ftms.uuid16(DEVICE_INFO)):
		_device.read_characteristic(Ftms.uuid16(DEVICE_INFO), Ftms.uuid16(FIRMWARE_REV))
	if uuids.has(Ftms.uuid16(BATTERY_SERVICE)):
		_device.read_characteristic(Ftms.uuid16(BATTERY_SERVICE), Ftms.uuid16(BATTERY_LEVEL))
	_device.subscribe_characteristic(_service, ASYNC_CHAR)
	_device.subscribe_characteristic(_service, SYNC_TX_CHAR)
	_device.write_characteristic(_service, SYNC_RX_CHAR, PackedByteArray(RIDE_ON), false)
	return true


## A short buzz in the handlebars.
func vibrate() -> void:
	if is_live():
		_device.write_characteristic(_service, SYNC_RX_CHAR, PackedByteArray(VIBRATE), false)


func _on_read(uuid: String, bytes: PackedByteArray) -> void:
	if uuid == Ftms.uuid16(FIRMWARE_REV):
		firmware = bytes.get_string_from_utf8().replace(String.chr(0), "").strip_edges()
		var m := RegEx.create_from_string("^(\\d+)\\.(\\d+)").search(firmware)
		var v2 := m != null and (m.get_string(1).to_int() > 1 or (m.get_string(1).to_int() == 1 and m.get_string(2).to_int() >= 3))
		_log("Firmware %s → %s" % [firmware, "Ride V2 (needs the daily Zwift unlock)" if v2 else "Ride V1 (no unlock needed)"], "warn" if v2 else "debug")
	elif uuid == Ftms.uuid16(BATTERY_LEVEL) and bytes.size() > 0:
		battery = bytes[0]
		status_changed.emit(state)


func _on_data(uuid: String, bytes: PackedByteArray) -> void:
	if bytes.is_empty() or (uuid != ASYNC_CHAR and uuid != SYNC_TX_CHAR):
		return
	var op := bytes[0]
	if show_raw:
		_log("%s: %s" % [OPCODES.get(op, "0x%02x" % op), Ftms.to_hex(bytes)], "debug")
	if op == 0x52:
		return   # the RideOn handshake's reply
	if op == 0x23:
		var now := pressed_buttons(decode_keypad(bytes.slice(1)))
		var newly: Array[String] = []
		for b in now:
			if not _held.has(b):
				newly.append(b)
		_held = {}
		for b in now:
			_held[b] = true
		buttons_changed.emit(now)
		for b in newly:
			_log("Pressed: " + b, "debug")
			pressed.emit(b)
	elif op == 0x19:
		# BatteryNotification protobuf: field 2 (tag 0x10) is the new level
		var idx := bytes.find(0x10, 1)
		if idx > 0 and idx + 1 < bytes.size():
			battery = bytes[idx + 1]
			status_changed.emit(state)


func _on_dropped() -> void:
	_held = {}


func _give_up_text() -> String:
	return "Couldn't reconnect. Press a button to wake the handlebars, then connect again."
