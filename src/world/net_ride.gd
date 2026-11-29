class_name NetRide
extends RefCounted
## Riding a road graph freely: the route grows ahead of the rider one edge at a time, and at each
## junction the rider picks left, straight or right (keys A / W / D, or the Zwift Ride's D-pad); with no
## pick it goes the straightest way. Riding on and on this way is the endless ride. Edges that leave the
## map's ground (`bounds`) aren't offered; a dead end turns you round.
##
## Ported in spirit from bikefree js/network.js (NetRide) at commit c5acdda: bikefree's own endless
## courses are generated scenery, which bikefree2's real maps replace with the real network.
## Tests: tests/test_net_ride.gd.

const AHEAD_M := 800.0       ## keep this much route ahead of the rider
const OFFER_M := 250.0       ## show the next junction's choices from this far
const STRAIGHT_DEG := 35.0   ## within this of straight on is "straight"

var graph: RideGraph
var route := RideRoute.new()
var bounds := Rect2()        ## x/z metres in the map frame where the ground is (empty: anywhere)
var projection: MapProjection
var _adj := {}               ## node id → [[edge id, forward?]]
var _end_node := ""          ## where the route currently ends
var _last_edge := ""
var _choice := 0             ## the rider's pick for the next junction: -1 left, 0 straight, 1 right
var _junctions: Array[Dictionary] = []   ## [{at: route metre, node, options}]


static func start(g: RideGraph, first_edge: String, forward: bool, p_bounds := Rect2(), p_proj: MapProjection = null) -> NetRide:
	var n := NetRide.new()
	n.graph = g
	n.bounds = p_bounds
	n.projection = p_proj
	for id in g.edges:
		var e: Dictionary = g.edges[id]
		for pair in [[e.from, true], [e.to, false]]:
			if not n._adj.has(pair[0]):
				n._adj[pair[0]] = []
			n._adj[pair[0]].append([id, pair[1]])
	n.route.name = "Exploring"
	n.route.source = {map = g.json.id, endless = true}
	n.route.closed = false
	n._append(first_edge, forward)
	n.extend(0.0)
	return n


## Grow the route so it reaches AHEAD_M past `pos_m`. Call every frame (cheap when nothing's needed).
func extend(pos_m: float) -> void:
	var guard := 0
	while route.total < pos_m + AHEAD_M and guard < 50:
		guard += 1
		var opts := options_at(_end_node, _last_edge)
		var pick := _pick(opts)
		_junctions.append({at = route.total, node = _end_node, options = opts, picked = pick, from_edge = _last_edge})
		_choice = 0
		_append(opts[pick].edge, opts[pick].forward)


## The rider's pick for the next junction ahead: -1 left, 0 straight, 1 right. It applies to the next
## junction not yet laid down; if that one's already laid (within AHEAD_M), it's re-laid.
func choose(dir: int, pos_m: float) -> void:
	_choice = dir
	var j := next_junction(pos_m)
	if j.is_empty():
		return
	var pick := _pick(j.options)
	if pick == j.picked:
		return
	# re-lay the route from that junction
	_truncate(j.at)
	var idx := _junctions.find(j)
	_junctions = _junctions.slice(0, idx)
	_end_node = j.node
	_last_edge = j.get("from_edge", _last_edge)
	_junctions.append({at = route.total, node = _end_node, options = j.options, picked = pick, from_edge = _last_edge})
	_append(j.options[pick].edge, j.options[pick].forward)
	extend(pos_m)


## The next junction ahead of `pos_m` (within OFFER_M), or {}.
func next_junction(pos_m: float) -> Dictionary:
	for j in _junctions:
		if j.at > pos_m and j.at - pos_m <= OFFER_M and j.options.size() > 1:
			return j
	return {}


## Ways on from a node, arriving by `via`: [{edge, forward, turn: degrees (+ right), dir: -1|0|1, name}].
func options_at(node: String, via: String) -> Array[Dictionary]:
	var heading := _heading_in(via)
	var out: Array[Dictionary] = []
	for pair in _adj.get(node, []):
		var e: Dictionary = graph.edges[pair[0]]
		if pair[0] == via and _adj[node].size() > 1:
			continue   # no U-turn unless it's a dead end
		if not _inside(e):
			continue
		var h := _heading_out(e, pair[1])
		var turn := rad_to_deg(wrapf(h - heading, -PI, PI))
		out.append({edge = pair[0], forward = pair[1], turn = turn, name = e.name,
			dir = 0 if absf(turn) <= STRAIGHT_DEG else (1 if turn > 0 else -1)})
	if out.is_empty():   # everything leaves the map: turn round
		for pair in _adj.get(node, []):
			if pair[0] == via:
				out.append({edge = via, forward = pair[1], turn = 180.0, name = graph.edges[via].name, dir = 0})
	out.sort_custom(func(a, b) -> bool: return a.turn < b.turn)
	return out


func _pick(opts: Array[Dictionary]) -> int:
	var best := 0
	var score := INF
	for i in opts.size():
		var s: float = absf(opts[i].turn) if _choice == 0 else (absf(opts[i].turn - 90.0 * _choice) if opts[i].dir == _choice else 1000.0 + absf(opts[i].turn))
		if s < score:
			score = s
			best = i
	return best


func _inside(e: Dictionary) -> bool:
	if bounds.size == Vector2.ZERO or projection == null:
		return true
	var n: int = e.n
	for i in [0, n / 2, n]:
		if not bounds.has_point(projection.xz(e.lat[i], e.lon[i])):
			return false
	return true


## Compass heading (radians, clockwise from north) of an edge's last 30 m as ridden into its end.
func _heading_in(via: String) -> float:
	if via == "" or route.lat.size() < 2:
		return 0.0
	var k := route.lat.size() - 1
	var j := maxi(0, k - 3)
	return _bearing(route.lat[j], route.lon[j], route.lat[k], route.lon[k])


func _heading_out(e: Dictionary, forward: bool) -> float:
	var n: int = e.n
	var a := 0 if forward else n
	var b := mini(3, n) if forward else maxi(0, n - 3)
	return _bearing(e.lat[a], e.lon[a], e.lat[b], e.lon[b])


static func _bearing(la0: float, lo0: float, la1: float, lo1: float) -> float:
	var dx := (lo1 - lo0) * cos(deg_to_rad(la0))
	var dy := la1 - la0
	return atan2(dx, dy)


## Lay an edge onto the route's end (its samples every 10 m, grade as RideGraph lays presets).
func _append(edge_id: String, forward: bool) -> void:
	var e: Dictionary = graph.edges[edge_id]
	var n: int = e.n
	var first := route.lat.is_empty()
	for k in range(0 if first else 1, n + 1):
		var i := k if forward else n - k
		route.lat.append(e.lat[i])
		route.lon.append(e.lon[i])
		route.ele.append(e.ele[i])
		var a := maxi(0, i - 1)
		var b := mini(n, i + 1)
		var g := clampf(((e.ele[b] - e.ele[a]) / ((b - a) * RideGraph.STEP)) * 100.0, -RideGraph.GRADE_LIMIT, RideGraph.GRADE_LIMIT) if b > a else 0.0
		route.grade.append(g if forward else -g)
		route.dist.append((route.lat.size() - 1) * RideGraph.STEP)
	route.total = (route.lat.size() - 1) * RideGraph.STEP
	_end_node = e.to if forward else e.from
	_last_edge = edge_id


func _truncate(at_m: float) -> void:
	var keep := int(at_m / RideGraph.STEP) + 1
	route.lat.resize(keep)   # (packed arrays are values: each resized in place)
	route.lon.resize(keep)
	route.ele.resize(keep)
	route.grade.resize(keep)
	route.dist.resize(keep)
	route.total = (keep - 1) * RideGraph.STEP
