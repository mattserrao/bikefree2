class_name BleLink
extends Node
## One Bluetooth LE device over GDBLE (the base of HeartRate and ZwiftRide): connect, discover,
## subscribe, and reconnect after a drop 1, 2, 4, 8, 15, 30 s apart. A newer connect, a drop or a
## user disconnect starts a new generation, and an older reconnect loop stops at its next wait.
##
## Ported from bikefree js/ble.js at commit c5acdda (its connection generations). Subclasses
## override _on_services(services) → bool (subscribe; false if the device is the wrong kind),
## _on_data(uuid, bytes) and _on_read(uuid, bytes). Tests: tests/test_hr.gd, tests/test_zwift_ride.gd.

signal status_changed(state: String)
signal log_line(text: String, level: String)

const RECONNECT_DELAYS := [1.0, 2.0, 4.0, 8.0, 15.0, 30.0]
const ATTEMPT_WAIT_S := 5.0

var who := "ble"               ## the log's prefix
var state := "off"             ## off, connecting, discovering, connected, reconnecting
var device_name := ""
var hub: BleHub
var _device                    # GDBLE BleDevice (or a test fake)
var _address := ""
var _gen := 0
var _user_disconnect := false
var _wired := {}               # device instance id → true: its signals are wired once


func connect_to(address: String, p_hub: BleHub = null) -> void:
	if p_hub != null:
		hub = p_hub
	if hub == null:
		return
	hub.stop_scan()
	use_device(hub.device(address), address)


## Connect to this device object (GDBLE's, or a fake in tests).
func use_device(dev, address := "") -> void:
	if dev == null:
		_log("Couldn't open %s." % address, "error")
		return
	_gen += 1
	_user_disconnect = false
	_address = address
	_device = dev
	device_name = dev.get_name()
	_watch(dev)
	_setup()


func disconnect_link() -> void:
	_gen += 1
	_user_disconnect = true
	var was := state
	if _device_connected():
		_device_disconnect()
	_set_state("off")
	if was == "reconnecting":
		_log("Disconnected")


func is_live() -> bool:
	return state == "connected" and _device_connected()


func is_reconnecting() -> bool:
	return state == "reconnecting"


func address() -> String:
	return _address


func _watch(dev) -> void:
	var key: int = dev.get_instance_id()
	if _wired.has(key):
		return
	_wired[key] = true
	# BleDevice overrides Object.is_connected() and disconnect(), so wire through Signal objects.
	Signal(dev, "connected").connect(_on_connected)
	Signal(dev, "disconnected").connect(_on_disconnected)
	Signal(dev, "connection_failed").connect(_on_connection_failed)
	Signal(dev, "services_discovered").connect(_on_services_discovered)
	Signal(dev, "characteristic_notified").connect(func(u: String, b: PackedByteArray) -> void: _on_data(u.to_lower(), b))
	Signal(dev, "characteristic_read").connect(func(u: String, b: PackedByteArray) -> void: _on_read(u.to_lower(), b))
	Signal(dev, "operation_failed").connect(func(op: String, err: String) -> void: _log("%s failed: %s" % [op, err], "debug"))


func _setup() -> void:
	if state != "reconnecting":
		_set_state("connecting")
	_log("Connecting to %s…" % (device_name if device_name != "" else _address))
	_device.connect_async()


func _on_connected() -> void:
	if state != "reconnecting":
		_set_state("discovering")
	_device.discover_services()


func _on_services_discovered(services: Array) -> void:
	if not _on_services(services):
		disconnect_link()
		return
	_set_state("connected")
	_log("Connected to %s" % device_name, "ok")


func _on_connection_failed(error: String) -> void:
	_log("Connection failed: " + error, "warn")
	if state != "reconnecting":
		_set_state("off")


func _on_disconnected() -> void:
	_on_dropped()
	if _user_disconnect:
		_log("Disconnected")
		return
	_reconnect()


func _reconnect() -> void:
	_gen += 1
	var gen := _gen
	_set_state("reconnecting")
	_log("Connection lost — reconnecting…", "warn")
	for delay in RECONNECT_DELAYS:
		await _wait(delay)
		if gen != _gen:
			return
		if _device_connected():
			return
		_setup()
		await _wait(ATTEMPT_WAIT_S)
		if gen != _gen or is_live():
			return
	_set_state("off")
	_log(_give_up_text(), "error")


## A timer (a seam: tests replace it so the back-off runs without real waiting).
func _wait(seconds: float) -> Signal:
	return get_tree().create_timer(seconds).timeout


## Seams for tests (a script can't override Object.is_connected() or disconnect() as BleDevice does).
func _device_connected() -> bool:
	return _device != null and _device.is_connected()


func _device_disconnect() -> void:
	_device.disconnect()


func _set_state(s: String) -> void:
	state = s
	status_changed.emit(s)


func _log(text: String, level := "info") -> void:
	log_line.emit(text, level)
	print("[%s] %s" % [who, text])


# --- for subclasses -------------------------------------------------------------------------------

## Subscribe to what's needed. Return false if this isn't the right kind of device.
func _on_services(_services: Array) -> bool:
	return true


func _on_data(_uuid: String, _bytes: PackedByteArray) -> void:
	pass


func _on_read(_uuid: String, _bytes: PackedByteArray) -> void:
	pass


## The link dropped (or was disconnected): forget live values.
func _on_dropped() -> void:
	pass


func _give_up_text() -> String:
	return "Couldn't reconnect. Scan and connect again."


static func service_uuids(services: Array) -> Array:
	return services.map(func(s) -> String: return String(s.get("uuid", "") if typeof(s) == TYPE_DICTIONARY else s).to_lower())
