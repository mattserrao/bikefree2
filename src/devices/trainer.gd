class_name Trainer
extends Node
## A smart trainer (Wahoo KICKR CORE 2, or any FTMS trainer) over Bluetooth through GDBLE.
##
## Ported from bikefree js/trainer.js at commit c5acdda: FTMS Indoor Bike Data for power, cadence
## and speed; Cycling Power as a cadence fallback; control point writes serialised (FTMS says to
## wait for each indication before the next op); ERG and SIM; reconnect with back-off.
##
## The Bluetooth manager lives in a BleHub (one per app, shared with the strap and the handlebars).
## GDBLE is optional at parse time: its classes are looked up through ClassDB, so the project still
## opens (and the tests still run) before tools/install_addons.sh has been run.
##
## The session drives it through is_live(), is_busy(), is_reconnecting(), data, last_data_ms,
## set_erg_watts() and set_grade() (DemoTrainer has the same shape).

signal status_changed(state: String)
signal device_found(info: Dictionary)
signal data_changed(data: Dictionary)
signal log_line(text: String, level: String)
signal reconnected

const RECONNECT_DELAYS := [1.0, 2.0, 4.0, 8.0, 15.0, 30.0]
const RESPONSE_TIMEOUT_S := 3.0
## Name fragments that usually mean a smart trainer, listed first in the scan results.
const TRAINER_NAMES := ["KICKR", "Wahoo", "TACX", "Elite", "Saris", "Wattbike", "Zwift Hub"]

var state := "off"            # off, initialising, ready, scanning, connecting, discovering, connected, reconnecting
var data := {}                # speed_kph, cadence_rpm, power_w, ... (latest values)
var has_control := false
var device_name := ""
var last_data_ms := -INF      ## Time.get_ticks_msec() of the last Indoor Bike Data
var demo := false

var hub: BleHub
var _device                   # GDBLE BleDevice
var _address := ""
var _svc := Ftms.uuid16(Ftms.FTMS_SERVICE)
var _bike_data := Ftms.uuid16(Ftms.INDOOR_BIKE_DATA)
var _cp := Ftms.uuid16(Ftms.CONTROL_POINT)
var _cps := Ftms.uuid16(Ftms.CYCLING_POWER_SERVICE)
var _cp_meas := Ftms.uuid16(Ftms.CP_MEASUREMENT)
var _queue: Array[PackedByteArray] = []
var _awaiting_op := -1
var _await_left := 0.0
var _ftms_has_cadence := false
var _last_crank := {}
var _last_crank_change_ms := 0
var _user_disconnect := false
var _gen := 0                 # connection generation: a newer connect or drop ends an older reconnect loop


static func ble_available() -> bool:
	return ClassDB.class_exists("BluetoothManager")


## Use this hub's Bluetooth manager (started here if it isn't yet). Its scan results come back as
## device_found, likely trainers flagged.
func start_ble(p_hub: BleHub = null) -> bool:
	if hub == null:
		hub = p_hub if p_hub != null else BleHub.new()
		if hub.get_parent() == null:
			add_child(hub)
		hub.device_found.connect(func(info: Dictionary) -> void: device_found.emit(info))
		hub.log_line.connect(_log)
		hub.state_changed.connect(_on_hub_state)
	if hub.state == "ready":
		_set_state("ready")
		return true
	return hub.start()


func scan(seconds := 10.0) -> void:
	if hub == null or hub.state != "ready" and hub.state != "scanning":
		_log("Bluetooth isn't ready yet.", "warn")
		return
	_set_state("scanning")
	hub.scan(seconds)


## Connect to a trainer found by the scan.
func connect_to(address: String) -> void:
	if hub == null or hub.manager == null:
		return
	hub.stop_scan()
	_gen += 1
	_user_disconnect = false
	_address = address
	_device = hub.device(address)
	if _device == null:
		_log("Couldn't open %s." % address, "error")
		return
	device_name = _device.get_name()
	_watch(_device)
	_setup()


func disconnect_trainer() -> void:
	_gen += 1
	_user_disconnect = true
	if _device_connected():
		_device.disconnect()
	_set_state("ready")


## ERG: the trainer holds this power whatever the cadence.
func set_erg_watts(watts: float) -> void:
	_take_control_if_needed()
	_enqueue(Ftms.encode_target_power(watts))


## SIM: the trainer simulates this grade (percent).
func set_grade(grade_pct: float, wind_mps := 0.0, crr := 0.004, cw := 0.51) -> void:
	_take_control_if_needed()
	_enqueue(Ftms.encode_sim_params(grade_pct, wind_mps, crr, cw))


## Connected, and ready for data and targets.
func is_live() -> bool:
	return state == "connected" and _device_connected()


## A control point write is waiting for its indication.
func is_busy() -> bool:
	return _awaiting_op >= 0


func is_reconnecting() -> bool:
	return state == "reconnecting"


func poll_demo() -> void:
	pass


func address() -> String:
	return _address


func _process(delta: float) -> void:
	if _awaiting_op >= 0:
		_await_left -= delta
		if _await_left <= 0.0:
			_log("No response from trainer for %s (%.0f s timeout)" % [Ftms.OP_NAMES.get(_awaiting_op, str(_awaiting_op)), RESPONSE_TIMEOUT_S], "warn")
			_awaiting_op = -1
			_send_next()
	# Cadence fallback from crank data goes to 0 when the crank stops turning for 3 s.
	if not _ftms_has_cadence and not _last_crank.is_empty() and Time.get_ticks_msec() - _last_crank_change_ms > 3000:
		data.cadence_rpm = 0.0


# --- connection -------------------------------------------------------------------------------

func _watch(dev) -> void:
	var pairs := {
		"connected": _on_connected,
		"disconnected": _on_disconnected,
		"connection_failed": _on_connection_failed,
		"services_discovered": _on_services_discovered,
		"characteristic_notified": _on_notified,
		"operation_failed": _on_operation_failed,
	}
	# BleDevice overrides Object.is_connected() and disconnect() for the BLE link, so signal
	# wiring goes through Signal objects instead.
	for sig in pairs:
		var s := Signal(dev, sig)
		if not s.is_connected(pairs[sig]):
			s.connect(pairs[sig])


func _setup() -> void:
	_set_state("connecting")
	has_control = false
	_ftms_has_cadence = false
	_last_crank = {}
	_queue.clear()
	_awaiting_op = -1
	_log("Connecting to %s…" % (device_name if device_name != "" else _address))
	_device.connect_async()


func _on_connected() -> void:
	_set_state("discovering")
	_device.discover_services()


func _on_services_discovered(services: Array) -> void:
	var has_ftms := false
	var has_cps := false
	for s in services:
		var uuid := String(s.get("uuid", "")).to_lower()
		has_ftms = has_ftms or uuid == _svc
		has_cps = has_cps or uuid == _cps
	if not has_ftms:
		_log("%s has no Fitness Machine Service (FTMS). Is it a smart trainer?" % device_name, "error")
		disconnect_trainer()
		return
	_device.subscribe_characteristic(_svc, _bike_data)
	_device.subscribe_characteristic(_svc, _cp)   # indications
	if has_cps:
		_device.subscribe_characteristic(_cps, _cp_meas)
	var was_reconnecting := state == "reconnecting"
	_set_state("connected")
	_log("Connected to %s" % device_name, "ok")
	if was_reconnecting:
		reconnected.emit()


func _on_connection_failed(error: String) -> void:
	_log("Connection failed: " + error, "error")
	if state == "reconnecting":
		return
	_set_state("ready")


func _on_disconnected() -> void:
	has_control = false
	data = {}
	data_changed.emit(data)
	if _user_disconnect:
		_log("Disconnected")
		return
	_reconnect()


## Reconnect after a drop: 1, 2, 4, 8, 15, 30 s apart (as bikefree). A newer connect ends it.
func _reconnect() -> void:
	_gen += 1
	var gen := _gen
	_set_state("reconnecting")
	_log("Connection lost — reconnecting…", "warn")
	for delay in RECONNECT_DELAYS:
		await get_tree().create_timer(delay).timeout
		if gen != _gen:
			return
		if _device_connected():
			return
		_setup()
		await get_tree().create_timer(5.0).timeout   # give the attempt time to land
		if gen != _gen or _device_connected():
			return
	_set_state("ready")
	_log("Couldn't reconnect. Scan and connect again.", "error")


func _on_operation_failed(operation: String, error: String) -> void:
	_log("%s failed: %s" % [operation, error], "warn")


# --- data ---------------------------------------------------------------------------------------

func _on_notified(char_uuid: String, bytes: PackedByteArray) -> void:
	var uuid := char_uuid.to_lower()
	if uuid == _bike_data:
		var d := Ftms.parse_indoor_bike_data(bytes)
		if d.has("cadence_rpm"):
			_ftms_has_cadence = true
		data.merge(d, true)
		last_data_ms = Time.get_ticks_msec()
		data_changed.emit(data)
	elif uuid == _cp:
		_on_control_response(bytes)
	elif uuid == _cp_meas:
		_on_cycling_power(bytes)


func _on_cycling_power(bytes: PackedByteArray) -> void:
	if _ftms_has_cadence:
		return
	var cur := Ftms.parse_cycling_power(bytes)
	if not cur.has("crank_revs"):
		return
	var rpm := Ftms.cadence_from_crank(_last_crank, cur)
	if rpm >= 0.0:
		data.cadence_rpm = rpm
		_last_crank_change_ms = Time.get_ticks_msec()
	_last_crank = cur


func _on_control_response(bytes: PackedByteArray) -> void:
	var r := Ftms.parse_control_point_response(bytes)
	if r.is_empty():
		return
	var op_name: String = Ftms.OP_NAMES.get(r.request_op, "0x%02x" % r.request_op)
	if not r.ok:
		_log("%s → %s" % [op_name, r.text], "warn")
	elif r.request_op != Ftms.OP_SET_TARGET_POWER and r.request_op != Ftms.OP_SET_SIM_PARAMS:
		_log("%s → %s" % [op_name, r.text], "debug")
	if r.request_op == Ftms.OP_REQUEST_CONTROL and r.ok:
		has_control = true
		status_changed.emit(state)
	if r.result == 0x05:
		has_control = false   # control not permitted: request it again next time
	if r.request_op == _awaiting_op:
		_awaiting_op = -1
		_send_next()


# --- control point ------------------------------------------------------------------------------

func _take_control_if_needed() -> void:
	if has_control:
		return
	for b in _queue:
		if b[0] == Ftms.OP_REQUEST_CONTROL:
			return
	if _awaiting_op == Ftms.OP_REQUEST_CONTROL:
		return
	_enqueue(Ftms.encode_request_control())
	_enqueue(Ftms.encode_start())


## Queue a write. A newer target replaces one of the same kind still waiting, so dragging a slider
## sends the latest value, not every step of the drag.
func _enqueue(bytes: PackedByteArray) -> void:
	var op := bytes[0]
	if op == Ftms.OP_SET_TARGET_POWER or op == Ftms.OP_SET_SIM_PARAMS:
		for i in range(_queue.size() - 1, -1, -1):
			if _queue[i][0] == op:
				_queue.remove_at(i)
	_queue.append(bytes)
	_send_next()


func _send_next() -> void:
	if _awaiting_op >= 0 or _queue.is_empty():
		return
	if not _device_connected() or state != "connected":
		return
	var bytes: PackedByteArray = _queue.pop_front()
	_awaiting_op = bytes[0]
	_await_left = RESPONSE_TIMEOUT_S
	_device.write_characteristic(_svc, _cp, bytes, true)


## True while the BLE link is up. (A seam for tests, which use a fake device.)
func _device_connected() -> bool:
	return _device != null and _device.is_connected()


# --- hub events ---------------------------------------------------------------------------------

## Until a trainer is connected, the trainer's state follows the hub's (off, initialising, ready, scanning).
func _on_hub_state(hub_state: String) -> void:
	if state in ["off", "initialising", "ready", "scanning"]:
		_set_state(hub_state)


func _set_state(s: String) -> void:
	state = s
	status_changed.emit(s)
	if s == "connected":
		_send_next()


func _log(text: String, level := "info") -> void:
	log_line.emit(text, level)
	if level == "error":
		push_warning("[trainer] " + text)
	else:
		print("[trainer] ", text)
