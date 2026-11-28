class_name RideGraph
extends RefCounted
## A free-ride road graph ("bikefree-graph-1": every street and trail you can bike, as junctions and
## edges sampled every 10 m, from bikefree's tools/build_pgh.py) and its preset rides.
##
## Ported from bikefree js/graph.js at commit c5acdda (decodeGraph), with the preset's path laid end
## to end as bikefree's NetRide lays it (js/network.js): each edge's own samples, its grade the
## central difference along the edge (±40 %), reversed and negated when ridden backwards.
## Turning at junctions (NetRide) isn't ported yet. Tests: tests/test_ride_graph.gd.

const STEP := 10.0
const GRADE_LIMIT := 40.0

var json: Dictionary
var nodes := {}      ## id → {id, name, lat, lon, ele}
var edges := {}      ## id → {id, from, to, name, kind, n, lat, lon, ele: PackedFloat64Array}


static func load_file(path: String) -> RideGraph:
	var g := RideGraph.new()
	var data = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(data) != TYPE_DICTIONARY or data.get("format") != "bikefree-graph-1":
		push_error("Not a bikefree graph: " + path)
		return null
	g.json = data
	var unit: Dictionary = data.get("unit", {})
	var kl: float = unit.get("latlon", 1e-6)
	var ke: float = unit.get("ele", 0.1)
	for n in data.nodes:
		g.nodes[n.id] = n
	for e in data.edges:
		var lat := _undelta(e.lat, kl)
		g.edges[e.id] = {id = e.id, from = e.from, to = e.to, name = e.get("name", ""), kind = e.kind, n = lat.size() - 1,
			lat = lat, lon = _undelta(e.lon, kl), ele = _undelta(e.ele, ke)}
	return g


static func _undelta(a: Array, k: float) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	out.resize(a.size())
	var acc := 0.0
	for i in a.size():
		acc += a[i]
		out[i] = acc * k
	return out


func presets() -> Array:
	return json.get("presets", [])


func preset(id: String) -> Dictionary:
	for p in presets():
		if p.id == id:
			return p
	return {}


## The preset's first lap as a route: traversals end to end, 10 m samples. A plan that ends where
## it starts is a loop (closed).
func preset_route(id: String) -> RideRoute:
	var p := preset(id)
	if p.is_empty():
		push_error("No preset " + id)
		return null
	var lat := PackedFloat64Array()
	var lon := PackedFloat64Array()
	var ele := PackedFloat64Array()
	var grade := PackedFloat64Array()
	for key in p.path:
		var e: Dictionary = edges[String(key).substr(0, key.length() - 1)]
		var fwd: bool = String(key).ends_with("+")
		var n: int = e.n
		# at a junction the last traversal's end sample stands (as bikefree's path route has it)
		for k in range(0 if lat.is_empty() else 1, n + 1):
			var i := k if fwd else n - k
			lat.append(e.lat[i])
			lon.append(e.lon[i])
			ele.append(e.ele[i])
			var a := maxi(0, i - 1)
			var b := mini(n, i + 1)
			var g := clampf(((e.ele[b] - e.ele[a]) / ((b - a) * STEP)) * 100.0, -GRADE_LIMIT, GRADE_LIMIT) if b > a else 0.0
			grade.append(g if fwd else -g)
	var r := RideRoute.new()
	r.name = p.name
	r.source = {map = json.id, preset = id, tags = p.get("tags", [])}
	r.lat = lat
	r.lon = lon
	r.ele = ele
	r.grade = grade
	r.dist.resize(lat.size())
	for i in lat.size():
		r.dist[i] = i * STEP
	r.total = (lat.size() - 1) * STEP
	r.closed = Gpx.haversine({lat = lat[0], lon = lon[0]}, {lat = lat[-1], lon = lon[-1]}) < 1.0
	r.min_ele = INF
	r.max_ele = -INF
	for i in ele.size():
		r.min_ele = minf(r.min_ele, ele[i])
		r.max_ele = maxf(r.max_ele, ele[i])
		if i > 0:
			var d := ele[i] - ele[i - 1]
			if d > 0.0:
				r.ascent += d
			else:
				r.descent -= d
	return r
