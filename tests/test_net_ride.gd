extends RefCounted
## Riding the CNY graph freely: the route grows ahead, junction picks steer it, it stays on the map.


func _start() -> NetRide:
	var g := RideGraph.load_file("res://maps/source/cny.graph.json")
	var p := g.preset("cny-howlett-hill")
	var first: String = p.path[0]
	return NetRide.start(g, first.substr(0, first.length() - 1), first.ends_with("+"))


func test_grows_ahead_and_is_continuous(t) -> void:
	var n := _start()
	t.ok(n.route.total >= NetRide.AHEAD_M, "route laid ahead: %d m" % n.route.total)
	n.extend(5000.0)
	t.ok(n.route.total >= 5000.0 + NetRide.AHEAD_M, "keeps growing: %d m" % n.route.total)
	var worst := 0.0
	for i in range(1, n.route.lat.size()):
		worst = maxf(worst, Gpx.haversine({lat = n.route.lat[i - 1], lon = n.route.lon[i - 1]}, {lat = n.route.lat[i], lon = n.route.lon[i]}))
	t.ok(worst < 15.0, "no jumps between samples (largest step %.1f m)" % worst)
	t.eq(n.route.dist.size(), n.route.lat.size())


func test_a_pick_relays_the_route(t) -> void:
	var n := _start()
	var pos := 0.0
	var j := {}
	while j.is_empty() and pos < 20000.0:
		pos += 50.0
		n.extend(pos)
		j = n.next_junction(pos)
	t.ok(not j.is_empty(), "found a junction with a choice by %d m" % pos)
	var before := [n.route.lat[-1], n.route.lon[-1]]
	var other := -1 if j.options[j.picked].dir >= 0 else 1
	var has_other: bool = j.options.any(func(o) -> bool: return o.dir == other)
	n.choose(other, pos)
	var j2 := n.next_junction(pos)
	t.ok(not has_other or j2.options[j2.picked].dir == other, "the pick took")
	t.ok(n.route.total >= pos + NetRide.AHEAD_M, "still laid ahead")


func test_stays_on_the_map(t) -> void:
	var g := RideGraph.load_file("res://maps/source/cny.graph.json")
	var w: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://maps/cny-howlett/world.json"))
	var proj := MapProjection.from_world(w)
	var gr: Dictionary = w.grid
	var bounds := Rect2(gr.x0 + 150.0, gr.z0 + 150.0, gr.width * gr.spacing - 300.0, gr.height * gr.spacing - 300.0)
	var p := g.preset("cny-howlett-hill")
	var first: String = p.path[0]
	var n := NetRide.start(g, first.substr(0, first.length() - 1), first.ends_with("+"), bounds, proj)
	n.extend(30000.0)
	var outside := 0
	for i in n.route.lat.size():
		if not bounds.grow(60.0).has_point(proj.xz(n.route.lat[i], n.route.lon[i])):
			outside += 1
	t.eq(outside, 0, "30 km without leaving the ground")
