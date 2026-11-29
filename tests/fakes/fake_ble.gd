extends RefCounted
## A hand-written stand-in for a GDBLE BleDevice: connects (or fails), discovers the services it
## was given, records subscriptions and writes, answers reads, and drops on request. Its signals
## are wired once per instance, as GDBLE's are.

signal connected
signal disconnected
signal connection_failed(error: String)
signal services_discovered(services: Array)
signal characteristic_notified(char_uuid: String, data: PackedByteArray)
signal characteristic_read(char_uuid: String, data: PackedByteArray)
signal operation_failed(operation: String, error: String)

var dev_name := "Fake"
var services: Array = []        ## [{uuid, characteristics: []}]
var reads := {}                 ## char uuid → PackedByteArray
var up := false
var connects := 0
var fail_next := 0
var subscribed: Array = []
var writes: Array = []          ## [char uuid, bytes]


func _init(n := "Fake", service_ids: Array = []) -> void:
	dev_name = n
	for u in service_ids:
		services.append({uuid = u, characteristics = []})


func get_name() -> String:
	return dev_name


func connect_async() -> void:
	connects += 1
	if fail_next > 0:
		fail_next -= 1
		connection_failed.emit("Connection attempt failed")
		return
	up = true
	connected.emit()


func discover_services() -> void:
	services_discovered.emit(services)


func subscribe_characteristic(_svc: String, ch: String) -> void:
	subscribed.append(ch)


func write_characteristic(_svc: String, ch: String, bytes: PackedByteArray, _with_response: bool) -> void:
	writes.append([ch, bytes])


func read_characteristic(_svc: String, ch: String) -> void:
	if reads.has(ch):
		characteristic_read.emit(ch, reads[ch])


func notify(ch: String, bytes: Array) -> void:
	characteristic_notified.emit(ch, PackedByteArray(bytes))


## The link drops (out of range, powered off).
func drop() -> void:
	up = false
	disconnected.emit()


func listeners() -> int:
	return characteristic_notified.get_connections().size()
