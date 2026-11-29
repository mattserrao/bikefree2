class_name HeartRate
extends BleLink
## A Bluetooth heart-rate strap (the standard Heart Rate service).
##
## Ported from bikefree js/hr.js at commit c5acdda. Tests: tests/test_hr.gd.

const HR_SERVICE := 0x180D
const HR_MEASUREMENT := 0x2A37

var bpm := 0
var last_ms := -INF            ## Time.get_ticks_msec() of the last reading


func _init() -> void:
	who = "hr"


## Parse a Heart Rate Measurement (0x2A37): 8- or 16-bit bpm.
static func parse_heart_rate(b: PackedByteArray) -> int:
	if b.size() < 2:
		return 0
	return b.decode_u16(1) if (b[0] & 0x01) and b.size() >= 3 else b[1]


func _on_services(services: Array) -> bool:
	if not service_uuids(services).has(Ftms.uuid16(HR_SERVICE)):
		_log("%s has no Heart Rate service." % device_name, "error")
		return false
	_device.subscribe_characteristic(Ftms.uuid16(HR_SERVICE), Ftms.uuid16(HR_MEASUREMENT))
	return true


func _on_data(uuid: String, bytes: PackedByteArray) -> void:
	if uuid == Ftms.uuid16(HR_MEASUREMENT):
		bpm = parse_heart_rate(bytes)
		last_ms = Time.get_ticks_msec()


func _on_dropped() -> void:
	bpm = 0
