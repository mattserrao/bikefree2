extends RefCounted
## Zwift Ride handlebars. Ported from bikefree test/parsers.test.mjs (the Ride part) and
## test/trainer-ride.test.mjs at commit c5acdda.

const FakeBle := preload("res://tests/fakes/fake_ble.gd")
const FakeTimers := preload("res://tests/fakes/fake_timers.gd")


class TestRide extends ZwiftRide:
	var timers
	func _wait(seconds: float) -> Signal:
		return timers.wait(seconds)
	func _device_connected() -> bool:
		return _device != null and _device.up
	func _device_disconnect() -> void:
		_device.drop()


func _varint_bytes(v: int) -> Array:
	var out := []
	while v >= 0x80:
		out.append((v & 0x7f) | 0x80)
		v >>= 7
	out.append(v)
	return out


func test_varint(t) -> void:
	t.eq(ZwiftRide.read_varint(PackedByteArray([0xff, 0xff, 0xff, 0xff, 0x0f]), 0), [0xffffffff, 5])


func test_keypad_nothing_pressed(t) -> void:
	var s := ZwiftRide.decode_keypad(PackedByteArray([0x08, 0xff, 0xff, 0xff, 0xff, 0x0f]))
	t.eq(ZwiftRide.pressed_buttons(s), [] as Array[String])


func test_keypad_shift_up_right(t) -> void:
	var bytes := [0x08] + _varint_bytes(0xffffefff)
	var pressed := ZwiftRide.pressed_buttons(ZwiftRide.decode_keypad(PackedByteArray(bytes)))
	t.eq(pressed, ["shiftUpRight"] as Array[String])
	t.eq(ZwiftRide.shift_direction("shiftUpRight"), 1)


func test_keypad_analog_paddles(t) -> void:
	var s := ZwiftRide.decode_keypad(PackedByteArray([
		0x08, 0xff, 0xff, 0xff, 0xff, 0x0f,
		0x1a, 0x04, 0x08, 0x00, 0x10, 0x77,
		0x1a, 0x04, 0x08, 0x01, 0x10, 0x14,
	]))
	t.eq(s.paddles, [{location = 0, value = -60}, {location = 1, value = 10}] as Array[Dictionary])
	t.eq(ZwiftRide.pressed_buttons(s), ["paddleLeft"] as Array[String])
	t.eq(ZwiftRide.shift_direction("paddleLeft"), -1)


func _bars() -> Array:
	var dev := FakeBle.new("Zwift Ride", [ZwiftRide.RIDE_SERVICE, Ftms.uuid16(ZwiftRide.DEVICE_INFO)])
	dev.reads[Ftms.uuid16(ZwiftRide.FIRMWARE_REV)] = "1.2.0".to_utf8_buffer()
	var ride := TestRide.new()
	ride.timers = FakeTimers.new()
	return [ride, dev]


func test_connect_says_ride_on_and_reconnects_once(t) -> void:
	var p := _bars()
	var ride: TestRide = p[0]
	var dev = p[1]
	ride.use_device(dev, "CC")
	t.ok(ride.is_live(), "connected")
	t.eq(dev.writes[0], [ZwiftRide.SYNC_RX_CHAR, "RideOn".to_ascii_buffer()], "RideOn handshake")
	t.eq(ride.firmware, "1.2.0")
	ride.disconnect_link()
	ride.use_device(dev, "CC")
	dev.drop()
	ride.timers.advance(1.0)
	t.ok(ride.is_live() and not ride.is_reconnecting(), "back after 1 s")
	ride.timers.advance(120.0)
	t.eq(dev.connects, 3)
	t.eq(dev.listeners(), 1)
	dev.drop()
	ride.timers.advance(0.2)
	ride.disconnect_link()
	ride.timers.advance(120.0)
	t.eq(dev.connects, 3, "no attempts after a user disconnect")
	ride.free()


func test_only_new_presses_count(t) -> void:
	var p := _bars()
	var ride: TestRide = p[0]
	var dev = p[1]
	ride.use_device(dev, "CC")
	var got: Array[String] = []
	ride.pressed.connect(func(b: String) -> void: got.append(b))
	var frame := [0x23, 0x08] + _varint_bytes(0xffffefff)
	dev.notify(ZwiftRide.ASYNC_CHAR, frame)
	dev.notify(ZwiftRide.ASYNC_CHAR, frame)   # the controller repeats its frames
	dev.notify(ZwiftRide.ASYNC_CHAR, [0x23, 0x08, 0xff, 0xff, 0xff, 0xff, 0x0f])
	dev.notify(ZwiftRide.ASYNC_CHAR, frame)
	t.eq(got, ["shiftUpRight", "shiftUpRight"] as Array[String])
	dev.notify(ZwiftRide.ASYNC_CHAR, [0x19, 0x08, 0x01, 0x10, 77])
	t.eq(ride.battery, 77)
	ride.free()


func test_locked_ride_v2_is_explained(t) -> void:
	var dev := FakeBle.new("Zwift Ride", [Ftms.uuid16(ZwiftRide.DEVICE_INFO)])
	var ride := TestRide.new()
	ride.timers = FakeTimers.new()
	var lines: Array[String] = []
	ride.log_line.connect(func(text: String, _l: String) -> void: lines.append(text))
	ride.use_device(dev, "CC")
	t.ok(not ride.is_live())
	t.ok(lines.any(func(l: String) -> bool: return l.contains("unlock")), "explains the unlock")
	ride.free()


func test_classify_adverts(t) -> void:
	t.eq(BleHub.classify({name = "KICKR CORE 2FE9", services = []}).kind, "trainer")
	var left := BleHub.classify({name = "Zwift Ride", manufacturer_data = {0x094a: PackedByteArray([0x08, 1])}})
	t.eq(left.kind, "ride")
	t.ok(left.ride_left, "left hood")
	t.eq(BleHub.classify({name = "Zwift Ride", manufacturer_data = {0x094a: PackedByteArray([0x07])}}).ride_left, false)
	t.eq(BleHub.classify({name = "Strap", services = [Ftms.uuid16(0x180D).to_upper()]}).kind, "hr")
	t.eq(BleHub.classify({name = "Speaker"}).kind, "")
