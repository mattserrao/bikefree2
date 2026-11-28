class_name BleHub
extends Node
## The app's one Bluetooth manager (GDBLE), shared by the trainer, the heart-rate strap and the
## Zwift Ride handlebars. It scans, classifies what it finds and hands out devices by address.
##
## GDBLE's classes are looked up through ClassDB, so the project opens without the plugin.

signal state_changed(state: String)
## info: GDBLE's device info plus kind ("trainer" | "hr" | "ride" | ""), and ride_left for the
## Ride's left hood (the one to connect to).
signal device_found(info: Dictionary)
signal log_line(text: String, level: String)

## Name fragments that usually mean a smart trainer.
const TRAINER_NAMES := ["KICKR", "Wahoo", "TACX", "Elite", "Saris", "Wattbike", "Zwift Hub"]
const ZWIFT_MANUFACTURER_ID := 0x094a
const RIDE_LEFT_SIDE := 0x08   ## first byte of the Zwift manufacturer data on the left hood

var state := "off"             ## off, initialising, ready, scanning
var manager                    ## GDBLE BluetoothManager (untyped: it may not be installed)
var auto_scan := true          ## scan as soon as the adapter is ready
var found := {}                ## address → classified info


static func available() -> bool:
	return ClassDB.class_exists("BluetoothManager")


func start() -> bool:
	if manager != null:
		return true
	if not available():
		log_line.emit("GDBLE isn't installed. Run tools/install_addons.sh, then reopen the project.", "error")
		return false
	manager = ClassDB.instantiate("BluetoothManager")
	add_child(manager)
	Signal(manager, "adapter_initialized").connect(_on_adapter_initialized)
	Signal(manager, "device_discovered").connect(_on_device)
	Signal(manager, "device_updated").connect(_on_device)
	Signal(manager, "scan_stopped").connect(_on_scan_stopped)
	Signal(manager, "error_occurred").connect(func(msg: String) -> void: log_line.emit("Bluetooth: " + msg, "warn"))
	_set_state("initialising")
	manager.initialize()
	return true


func scan(seconds := 10.0) -> void:
	if manager == null or not manager.is_initialized():
		log_line.emit("Bluetooth isn't ready yet.", "warn")
		return
	_set_state("scanning")
	manager.start_scan(seconds)


func stop_scan() -> void:
	if manager != null:
		manager.stop_scan()
	if state == "scanning":
		_set_state("ready")


## The GDBLE BleDevice for an address (null if Bluetooth isn't running).
func device(address: String):
	return manager.get_or_create_device(address) if manager != null else null


## What kind of device an advert is: "trainer", "hr", "ride" or "".
static func classify(info: Dictionary) -> Dictionary:
	var out := info.duplicate()
	var n := String(info.get("name", "") if info.get("name") != null else "")
	var services: Array = info.get("services", [])
	var uuids := services.map(func(u) -> String: return String(u).to_lower())
	var mfr: Dictionary = info.get("manufacturer_data", {})
	out.kind = ""
	out.ride_left = false
	if uuids.has(Ftms.uuid16(Ftms.FTMS_SERVICE)) or TRAINER_NAMES.any(func(t: String) -> bool: return n.containsn(t)):
		out.kind = "trainer"
	elif mfr.has(ZWIFT_MANUFACTURER_ID) or n.containsn("Zwift Ride") or n.containsn("Zwift Play"):
		out.kind = "ride"
		var bytes: PackedByteArray = mfr.get(ZWIFT_MANUFACTURER_ID, PackedByteArray())
		out.ride_left = bytes.size() > 0 and bytes[0] == RIDE_LEFT_SIDE
	elif uuids.has(Ftms.uuid16(HeartRate.HR_SERVICE)) or n.containsn("HRM") or n.containsn("Heart") or n.containsn("TICKR") or n.containsn("Polar H"):
		out.kind = "hr"
	out.likely_trainer = out.kind == "trainer"
	return out


func _on_adapter_initialized(success: bool, error: String) -> void:
	if not success:
		_set_state("off")
		log_line.emit("Bluetooth adapter: " + error, "error")
		return
	_set_state("ready")
	log_line.emit("Bluetooth ready", "ok")
	if auto_scan:
		scan()


func _on_scan_stopped() -> void:
	if state == "scanning":
		_set_state("ready")


func _on_device(info: Dictionary) -> void:
	if info.get("name") == null or String(info.get("name")) == "":
		return
	var c := classify(info)
	found[c.get("address", "")] = c
	device_found.emit(c)


func _set_state(s: String) -> void:
	if s == state:
		return
	state = s
	state_changed.emit(s)
