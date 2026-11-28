class_name Profiles
extends RefCounted
## Rider profiles: name, height, weight, gender, FTP, and ride totals worked out from the saved
## rides (each ride is tagged with the profile that rode it). Saved as JSON.
##
## Ported from bikefree js/profiles.js at commit c5acdda. Tests: tests/test_profiles.gd.

const PATH := "user://profiles.json"
const GENDERS := [["", "Prefer not to say"], ["male", "Male"], ["female", "Female"], ["nonbinary", "Non-binary"]]

var data := {}
var _path := PATH


static func _new_id() -> String:
	return "p%x%04x" % [Time.get_ticks_usec() + int(Time.get_unix_time_from_system() * 1000.0), randi() % 0x10000]


static func blank(fields := {}) -> Dictionary:
	var p := {id = _new_id(), name = "", height_cm = null, weight_kg = 80.0, gender = "", ftp = 200, created_at = Time.get_unix_time_from_system() * 1000.0}
	p.merge(fields, true)
	return p


func _init(path := PATH, fallback_kg := 80.0, fallback_ftp := 200) -> void:
	_path = path
	var d = JsonFile.read(path, null)
	if typeof(d) != TYPE_DICTIONARY or typeof(d.get("profiles")) != TYPE_ARRAY or d.profiles.is_empty():
		var first := blank({weight_kg = fallback_kg, ftp = fallback_ftp})
		d = {active_id = first.id, first_id = first.id, profiles = [first]}
	if not d.profiles.any(func(p) -> bool: return p.id == d.get("active_id")):
		d.active_id = d.profiles[0].id
	if not d.get("first_id"):
		d.first_id = d.profiles[0].id
	for p in d.profiles:
		if typeof(p.get("ftp")) not in [TYPE_INT, TYPE_FLOAT]:
			p.ftp = fallback_ftp
		var w = p.get("weight_kg")
		if typeof(w) not in [TYPE_INT, TYPE_FLOAT] or not (w > 0):
			p.weight_kg = fallback_kg
	data = d
	_save()


func _save() -> void:
	JsonFile.write(_path, data)


func all() -> Array:
	return data.profiles


func active() -> Dictionary:
	for p in data.profiles:
		if p.id == data.active_id:
			return p
	return {}


func first_id() -> String:
	return data.first_id


func set_active(id: String) -> bool:
	if not data.profiles.any(func(p) -> bool: return p.id == id):
		return false
	data.active_id = id
	_save()
	return true


func create(fields := {}) -> Dictionary:
	var a := active()
	var f := {weight_kg = a.get("weight_kg", 80.0), ftp = a.get("ftp", 200)}
	f.merge(fields, true)
	var p := blank(f)
	data.profiles.append(p)
	data.active_id = p.id
	_save()
	return p


func update(id: String, fields: Dictionary) -> Dictionary:
	for p in data.profiles:
		if p.id == id:
			p.merge(fields, true)
			p.id = id
			_save()
			return p
	return {}


## Remove a profile (never the last one). Its rides move to the first remaining profile.
func remove(id: String) -> bool:
	if data.profiles.size() < 2:
		return false
	data.profiles = data.profiles.filter(func(p) -> bool: return p.id != id)
	if data.first_id == id:
		data.first_id = data.profiles[0].id
	if data.active_id == id:
		data.active_id = data.profiles[0].id
	_save()
	return true


## Which profile a saved ride belongs to.
func owner_of(ride: Dictionary) -> String:
	var id = ride.get("profile_id")
	if id and data.profiles.any(func(p) -> bool: return p.id == id):
		return id
	return data.first_id


## Ride totals for one profile, from the saved rides' summaries.
func stats(id: String, rides: Array) -> Dictionary:
	var out := {rides = 0, distance_m = 0.0, moving_s = 0.0, ascent_m = 0.0, last_at = null}
	for r in rides:
		if owner_of(r) != id:
			continue
		var s: Dictionary = r.get("summary", {})
		out.rides += 1
		out.distance_m += s.get("distance_m", 0.0)
		out.moving_s += s.get("timer_s", 0.0)
		out.ascent_m += s.get("ascent_m", 0.0)
		out.last_at = maxf(out.last_at if out.last_at != null else 0.0, r.get("started_at", 0.0))
	return out


static func initials(full_name: String) -> String:
	var words := full_name.strip_edges().split(" ", false)
	var s := ""
	for w in words.slice(0, 2):
		s += w[0].to_upper()
	return s if s != "" else "?"


static func cm_to_ft_in(cm: float) -> Array[int]:
	var inches := roundi(cm / 2.54)
	return [inches / 12, inches % 12]


static func ft_in_to_cm(ft: float, inch: float) -> float:
	return (ft * 12.0 + inch) * 2.54
