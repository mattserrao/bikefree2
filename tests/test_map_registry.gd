extends RefCounted
## MapRegistry: built maps are listed with their graph; a missing id falls back to the first map.


func test_lists_built_maps(t) -> void:
	var all := MapRegistry.list()
	t.ok(all.size() >= 1, "at least the Howlett Hill map")
	var cny := MapRegistry.entry("cny-howlett")
	t.eq(cny.graph, "res://maps/source/cny.graph.json")
	t.eq(cny.preset, "cny-howlett-hill")
	t.ok(FileAccess.file_exists(cny.graph), "its graph is there")
	t.eq(MapRegistry.entry("common"), {}, "a folder without map.json isn't a map")


func test_pick_falls_back(t) -> void:
	t.eq(MapRegistry.pick("no-such-map").id, MapRegistry.list()[0].id)
	t.eq(MapRegistry.pick("cny-howlett").id, "cny-howlett")
