extends RefCounted
## Trainer control-point behaviour with a fake BLE device: control is taken before the first
## target, writes wait for each indication, and a newer target replaces one still queued.

const Ftms := preload("res://src/devices/ftms.gd")


class FakeDevice extends RefCounted:
	var writes: Array[PackedByteArray] = []
	func write_characteristic(_svc: String, _ch: String, bytes: PackedByteArray, _with_response: bool) -> int:
		writes.append(bytes)
		return writes.size()


class LinkedTrainer extends "res://src/devices/trainer.gd":
	func _device_connected() -> bool:
		return _device != null


func _trainer() -> Array:
	var tr := LinkedTrainer.new()
	var dev := FakeDevice.new()
	tr._device = dev
	tr.state = "connected"
	return [tr, dev]


func _respond(tr, op: int, result := 0x01) -> void:
	tr._on_notified(Ftms.uuid16(Ftms.CONTROL_POINT).to_upper(), PackedByteArray([0x80, op, result]))


func test_takes_control_then_sets_power(t) -> void:
	var pair := _trainer()
	var tr = pair[0]
	var dev: FakeDevice = pair[1]
	tr.set_erg_watts(200)
	t.eq(dev.writes.size(), 1, "only one write in flight")
	t.eq(dev.writes[0], Ftms.encode_request_control(), "request control first")
	_respond(tr, Ftms.OP_REQUEST_CONTROL)
	t.ok(tr.has_control, "control granted")
	t.eq(dev.writes[1], Ftms.encode_start(), "then start")
	_respond(tr, Ftms.OP_START_RESUME)
	t.eq(dev.writes[2], Ftms.encode_target_power(200), "then the target")
	_respond(tr, Ftms.OP_SET_TARGET_POWER)
	t.eq(dev.writes.size(), 3, "nothing else sent")
	tr.free()


func test_newer_target_replaces_queued_one(t) -> void:
	var pair := _trainer()
	var tr = pair[0]
	var dev: FakeDevice = pair[1]
	tr.has_control = true
	tr.set_erg_watts(150)          # sent at once
	tr.set_erg_watts(180)          # queued
	tr.set_erg_watts(210)          # replaces 180
	tr.set_grade(3.0)              # a different op stays queued
	_respond(tr, Ftms.OP_SET_TARGET_POWER)
	_respond(tr, Ftms.OP_SET_TARGET_POWER)
	t.eq(dev.writes, [Ftms.encode_target_power(150), Ftms.encode_target_power(210), Ftms.encode_sim_params(3.0)] as Array[PackedByteArray], "150, then 210 (180 dropped), then the grade")
	tr.free()


func test_timeout_moves_on(t) -> void:
	var pair := _trainer()
	var tr = pair[0]
	var dev: FakeDevice = pair[1]
	tr.has_control = true
	tr.set_erg_watts(150)
	tr.set_erg_watts(160)
	tr._process(3.1)               # no indication within 3 s
	t.eq(dev.writes.size(), 2, "the next write goes after the timeout")
	tr.free()


func test_control_not_permitted_drops_control(t) -> void:
	var pair := _trainer()
	var tr = pair[0]
	tr.has_control = true
	tr.set_erg_watts(150)
	_respond(tr, Ftms.OP_SET_TARGET_POWER, 0x05)
	t.ok(not tr.has_control, "control is requested again next time")
	tr.free()


func test_bike_data_updates_and_cadence_source(t) -> void:
	var pair := _trainer()
	var tr = pair[0]
	tr._on_notified(Ftms.uuid16(Ftms.INDOOR_BIKE_DATA), PackedByteArray([0x44, 0x00, 0xb2, 0x0c, 0xb4, 0x00, 0xd7, 0x00]))
	t.eq(tr.data.power_w, 215, "power from FTMS")
	t.eq(tr.data.cadence_rpm, 90.0, "cadence from FTMS")
	# Cycling Power crank data is ignored once FTMS supplies cadence.
	tr._on_notified(Ftms.uuid16(Ftms.CP_MEASUREMENT), PackedByteArray([0x20, 0x00, 0xc8, 0x00, 0x05, 0x00, 0x00, 0x04]))
	t.eq(tr.data.cadence_rpm, 90.0, "FTMS cadence wins")
	tr.free()
