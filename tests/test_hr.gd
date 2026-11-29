extends RefCounted
## The heart-rate strap. Ported from bikefree test/hr.test.mjs at commit c5acdda: it connects,
## subscribes and reads 8- and 16-bit rates; signals are wired once per device however often it
## connects; a user disconnect or a new connect ends an old reconnect loop.

const FakeBle := preload("res://tests/fakes/fake_ble.gd")
const FakeTimers := preload("res://tests/fakes/fake_timers.gd")


class TestStrap extends HeartRate:
	var timers
	func _wait(seconds: float) -> Signal:
		return timers.wait(seconds)
	func _device_connected() -> bool:
		return _device != null and _device.up
	func _device_disconnect() -> void:
		_device.drop()


func _strap() -> Array:
	var dev := FakeBle.new("HRM-Pro", [Ftms.uuid16(HeartRate.HR_SERVICE)])
	var hr := TestStrap.new()
	hr.timers = FakeTimers.new()
	return [hr, dev]


func test_connects_subscribes_reads_8_and_16_bit(t) -> void:
	var p := _strap()
	var hr: TestStrap = p[0]
	var dev = p[1]
	hr.use_device(dev, "AA")
	t.ok(hr.is_live(), "connected")
	t.eq(dev.subscribed, [Ftms.uuid16(HeartRate.HR_MEASUREMENT)])
	dev.notify(Ftms.uuid16(HeartRate.HR_MEASUREMENT), [0x00, 142])
	t.eq(hr.bpm, 142)
	dev.notify(Ftms.uuid16(HeartRate.HR_MEASUREMENT).to_upper(), [0x01, 0x2c, 0x01])
	t.eq(hr.bpm, 300, "16-bit, upper-case uuid")
	t.eq(HeartRate.parse_heart_rate(PackedByteArray([0, 60])), 60)
	hr.free()


func test_reconnect_once_with_one_listener(t) -> void:
	var p := _strap()
	var hr: TestStrap = p[0]
	var dev = p[1]
	hr.use_device(dev, "AA")
	hr.disconnect_link()
	hr.use_device(dev, "AA")
	dev.drop()
	t.ok(hr.is_reconnecting(), "reconnecting")
	hr.timers.advance(1.0)
	t.ok(hr.is_live() and not hr.is_reconnecting(), "back after 1 s")
	hr.timers.advance(120.0)
	t.eq(dev.connects, 3)
	t.eq(dev.listeners(), 1, "one notification listener")
	hr.free()


func test_user_disconnect_cancels_backoff_new_connect_supersedes(t) -> void:
	var p := _strap()
	var hr: TestStrap = p[0]
	var dev = p[1]
	hr.use_device(dev, "AA")
	dev.drop()
	hr.timers.advance(0.3)
	hr.disconnect_link()
	t.ok(not hr.is_reconnecting())
	hr.timers.advance(120.0)
	t.eq(dev.connects, 1, "no attempts after the disconnect")
	hr.use_device(dev, "AA")
	dev.drop()
	hr.timers.advance(0.3)
	hr.disconnect_link()
	hr.use_device(dev, "AA")
	hr.timers.advance(120.0)
	t.eq(dev.connects, 3, "only the two connects: the old loop stayed stopped")
	hr.free()


func test_wrong_device_is_dropped(t) -> void:
	var dev := FakeBle.new("Speaker", [])
	var hr := TestStrap.new()
	hr.timers = FakeTimers.new()
	hr.use_device(dev, "BB")
	t.ok(not hr.is_live())
	t.eq(hr.state, "off")
	hr.free()
