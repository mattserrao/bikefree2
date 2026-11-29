class_name MapRegistry
extends RefCounted
## The maps the app can ride: every maps/<id>/ with a map.json (what to build) and a world.json (built and
## imported). Each entry: {id, name, graph (res:// path of its ride graph), preset, region}.


## Every ready map, sorted by name. `root` is for tests.
static func list(root := "res://maps") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for id in DirAccess.get_directories_at(root):
		var m := entry(id, root)
		if not m.is_empty():
			out.append(m)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.name < b.name)
	return out


## One map, or {} when it isn't built (no world.json) or isn't a map (no map.json).
static func entry(id: String, root := "res://maps") -> Dictionary:
	var dir := root.path_join(id)
	if not FileAccess.file_exists(dir.path_join("map.json")):
		return {}
	var cfg = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join("map.json")))
	if typeof(cfg) != TYPE_DICTIONARY or not FileAccess.file_exists(dir.path_join("world.json")):
		return {}
	return {id = id, name = str(cfg.get("name", id)), graph = "res://" + str(cfg.get("graph", "")),
		preset = str(cfg.get("preset", "")), region = str(cfg.get("region", ""))}


## The map with this id, else the first one, else {}.
static func pick(id: String, root := "res://maps") -> Dictionary:
	var all := list(root)
	for m in all:
		if m.id == id:
			return m
	return all[0] if not all.is_empty() else {}
