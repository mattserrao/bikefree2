class_name RideStore
extends RefCounted
## Saved rides, the ride in progress (crash recovery) and the rider's own routes and workouts, as
## JSON files under one folder (user://rides by default).
##
##   index.json         every ride's summary (no samples), newest first
##   tracks/<id>.json   each ride in full
##   current.json       the ride in progress, rewritten every 15 s
##   library/<id>.json  imported routes and workouts {id, kind, name, text}
##
## Ported from bikefree js/store.js at commit c5acdda (IndexedDB → files). A ride is saved track
## first and summary second, so the index never lists a ride without its track; the crash copy is
## removed only once the ride is saved, and if saving fails the finished ride becomes the crash copy.
## Tests: tests/test_ride_store.gd.

var root := "user://rides"


func _init(folder := "user://rides") -> void:
	root = folder


func _index() -> Array:
	var a = JsonFile.read(root + "/index.json", [])
	return a if typeof(a) == TYPE_ARRAY else []


static func _meta(ride: Dictionary) -> Dictionary:
	var m := ride.duplicate()
	m.erase("samples")
	m.erase("events")
	m.erase("laps")
	m.lap_count = ride.get("laps", []).size()
	return m


## Save a ride: its track, then its summary. Returns OK or the error.
func save_ride(ride: Dictionary) -> Error:
	if ride.is_empty() or not ride.has("id"):
		return ERR_INVALID_PARAMETER
	var id := str(int(ride.id))
	var err := JsonFile.write("%s/tracks/%s.json" % [root, id], ride)
	if err != OK:
		return err
	var index := _index().filter(func(r) -> bool: return str(int(r.id)) != id)
	index.append(_meta(ride))
	index.sort_custom(func(a, b) -> bool: return a.started_at > b.started_at)
	err = JsonFile.write(root + "/index.json", index)
	if err != OK:
		JsonFile.remove("%s/tracks/%s.json" % [root, id])
	return err


## Save a finished ride, and only then drop the crash copy. If the save fails, the finished ride
## itself becomes the crash copy (offered again at the next start) and the error comes back, so
## the app can still offer the .fit.
func save_finished_ride(ride: Dictionary) -> Error:
	var err := save_ride(ride)
	if err == OK:
		JsonFile.remove(root + "/current.json")
	else:
		save_current(ride)
	return err


func list_rides() -> Array:
	return _index()


func get_ride(id) -> Dictionary:
	var r = JsonFile.read("%s/tracks/%s.json" % [root, str(int(id))], {})
	return r if typeof(r) == TYPE_DICTIONARY else {}


func delete_ride(id) -> void:
	var key := str(int(id))
	JsonFile.write(root + "/index.json", _index().filter(func(r) -> bool: return str(int(r.id)) != key))
	JsonFile.remove("%s/tracks/%s.json" % [root, key])


## The ride in progress ({} clears it).
func save_current(ride: Dictionary) -> Error:
	if ride.is_empty():
		JsonFile.remove(root + "/current.json")
		return OK
	return JsonFile.write(root + "/current.json", ride)


func get_current() -> Dictionary:
	var r = JsonFile.read(root + "/current.json", {})
	return r if typeof(r) == TYPE_DICTIONARY else {}


func save_library_item(item: Dictionary) -> Error:
	return JsonFile.write("%s/library/%s.json" % [root, item.id], item)


func list_library(kind := "") -> Array:
	var out: Array = []
	var dir := DirAccess.open(root + "/library")
	if dir == null:
		return out
	for f in dir.get_files():
		if f.ends_with(".json"):
			var item = JsonFile.read(root + "/library/" + f, null)
			if typeof(item) == TYPE_DICTIONARY and (kind == "" or item.get("kind") == kind):
				out.append(item)
	out.sort_custom(func(a, b) -> bool: return String(a.name).naturalnocasecmp_to(b.name) < 0)
	return out


func delete_library_item(id: String) -> void:
	JsonFile.remove("%s/library/%s.json" % [root, id])
