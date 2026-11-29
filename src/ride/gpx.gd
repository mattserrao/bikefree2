class_name Gpx
extends RefCounted
## GPX → a smoothed, evenly spaced RideRoute with grade. Pure functions.
##
## Ported from bikefree js/gpx.js at commit c5acdda. Tests: tests/test_gpx.gd.

const STEP_M := RideRoute.STEP_M
const ELE_SMOOTH_M := 60.0    ## ± window for elevation smoothing (a route may ask for its own)
const GRADE_SPAN_M := 30.0    ## ± span for the grade
const GRADE_LIMIT := 25.0
const CLOSED_LOOP_M := 150.0  ## start and end this close → a loop you can ride forever
const CARRY_EASE_MPS2 := 1.5  ## how fast speed eases onto (and the approach slows to) a conveyor's pace
const EARTH_R := 6371008.8


## Parse GPX text into {name, points: [{lat, lon, ele}], waypoints: {name: [lat, lon]}}.
## Handles trkpt and rtept. Returns {error} when there are fewer than two points.
static func parse_gpx(text: String) -> Dictionary:
	var name := ""
	var nm := _re("<trk>[\\s\\S]*?<name>([\\s\\S]*?)</name>").search(text)
	if nm == null:
		nm = _re("<name>([\\s\\S]*?)</name>").search(text)
	if nm != null:
		name = decode_xml(nm.get_string(1).strip_edges())
	var points: Array[Dictionary] = []
	var lat_re := _re("lat\\s*=\\s*[\"']([^\"']+)[\"']")
	var lon_re := _re("lon\\s*=\\s*[\"']([^\"']+)[\"']")
	var ele_re := _re("<ele>([^<]+)</ele>")
	for m in _re("<(trkpt|rtept)\\b([^>]*?)(/>|>([\\s\\S]*?)</\\1>)").search_all(text):
		var attrs := m.get_string(2)
		var la := lat_re.search(attrs)
		var lo := lon_re.search(attrs)
		if la == null or lo == null:
			continue
		var e := ele_re.search(m.get_string(4))
		var p := {lat = la.get_string(1).to_float(), lon = lo.get_string(1).to_float(), ele = e.get_string(1).to_float() if e != null else NAN}
		points.append(p)
	if points.size() < 2:
		return {error = "No track points found in this GPX file"}
	var waypoints := {}
	for m in _re("<wpt\\b([^>]*?)>([\\s\\S]*?)</wpt>").search_all(text):
		var la := lat_re.search(m.get_string(1))
		var lo := lon_re.search(m.get_string(1))
		var wn := _re("<name>([\\s\\S]*?)</name>").search(m.get_string(2))
		if la != null and lo != null and wn != null and wn.get_string(1).strip_edges() != "":
			waypoints[decode_xml(wn.get_string(1).strip_edges())] = [la.get_string(1).to_float(), lo.get_string(1).to_float()]
	return {name = name, points = points, waypoints = waypoints}


static func decode_xml(s: String) -> String:
	s = _re("<!\\[CDATA\\[([\\s\\S]*?)\\]\\]>").sub(s, "$1", true)
	return s.replace("&amp;", "&").replace("&lt;", "<").replace("&gt;", ">").replace("&quot;", "\"").replace("&#39;", "'").replace("&apos;", "'")


## Great-circle distance in metres between {lat, lon} points.
static func haversine(a: Dictionary, b: Dictionary) -> float:
	var d_lat := deg_to_rad(b.lat - a.lat)
	var d_lon := deg_to_rad(b.lon - a.lon)
	var h := pow(sin(d_lat / 2.0), 2) + cos(deg_to_rad(a.lat)) * cos(deg_to_rad(b.lat)) * pow(sin(d_lon / 2.0), 2)
	return 2.0 * EARTH_R * asin(sqrt(h))


## Build a route resampled every 10 m with smoothed elevation and grade. points: [{lat, lon, ele}]
## (ele NAN where missing). ele_smooth_m: the ± moving-average window (a rideable city profile asks
## for a narrow one so crests stay put). Returns null (and pushes an error) if too short.
static func build_route(points: Array, route_name := "", ele_smooth_m := ELE_SMOOTH_M) -> RideRoute:
	var pts: Array[Dictionary] = [points[0].duplicate()]
	for i in range(1, points.size()):
		if haversine(pts[-1], points[i]) > 0.5:
			pts.append(points[i].duplicate())
	if pts.size() < 2:
		push_error("Route is too short")
		return null
	# A closed loop? Close a small gap so the end joins the start exactly.
	var closed := pts.size() > 10 and haversine(pts[0], pts[-1]) < CLOSED_LOOP_M
	if closed and haversine(pts[0], pts[-1]) > 0.5:
		pts.append(pts[0].duplicate())
	if closed:
		pts[-1] = pts[0].duplicate()
	var any_ele := false
	var last_ele := 0.0
	for p in pts:
		if not is_nan(p.ele):
			if not any_ele:
				last_ele = p.ele
			any_ele = true
	for p in pts:
		if is_nan(p.ele):
			p.ele = last_ele
		else:
			last_ele = p.ele

	var cum := PackedFloat64Array()
	cum.resize(pts.size())
	for i in range(1, pts.size()):
		cum[i] = cum[i - 1] + haversine(pts[i - 1], pts[i])
	var total := cum[-1]
	if total < 50.0:
		push_error("Route is too short")
		return null

	# Resample
	var n := floori(total / STEP_M) + 1
	var r := RideRoute.new()
	r.name = route_name if route_name != "" else "Route"
	r.dist.resize(n + 1)
	r.lat.resize(n + 1)
	r.lon.resize(n + 1)
	var raw := PackedFloat64Array()
	raw.resize(n + 1)
	var j := 0
	for i in n + 1:
		var d := i * STEP_M if i < n else total
		while j < pts.size() - 2 and cum[j + 1] < d:
			j += 1
		var span := cum[j + 1] - cum[j]
		if span == 0.0:
			span = 1.0
		var f := clampf((d - cum[j]) / span, 0.0, 1.0)
		r.dist[i] = d
		raw[i] = pts[j].ele + (pts[j + 1].ele - pts[j].ele) * f
		r.lat[i] = pts[j].lat + (pts[j + 1].lat - pts[j].lat) * f
		r.lon[i] = pts[j].lon + (pts[j + 1].lon - pts[j].lon) * f

	# On a loop the last sample is the start again: smoothing and grade wrap round the start, so
	# a new lap has no bump.
	var m := r.dist.size() - 1 if closed else r.dist.size()
	var w := maxi(0, roundi((ele_smooth_m if is_finite(ele_smooth_m) else ELE_SMOOTH_M) / STEP_M))
	r.ele.resize(r.dist.size())
	for i in m:
		var s := 0.0
		var c := 0
		if closed:
			for k in range(i - w, i + w + 1):
				s += raw[posmod(k, m)]
				c += 1
		else:
			for k in range(maxi(0, i - w), mini(m - 1, i + w) + 1):
				s += raw[k]
				c += 1
		r.ele[i] = s / c
	if closed:
		r.ele[m] = r.ele[0]

	var g := roundi(GRADE_SPAN_M / STEP_M)
	r.grade.resize(r.dist.size())
	for i in m:
		var rise: float
		var run: float
		if closed:
			rise = r.ele[posmod(i + g, m)] - r.ele[posmod(i - g, m)]
			run = 2.0 * g * STEP_M
		else:
			var a := maxi(0, i - g)
			var b := mini(m - 1, i + g)
			rise = r.ele[b] - r.ele[a]
			run = r.dist[b] - r.dist[a]
		r.grade[i] = clampf((rise / run) * 100.0, -GRADE_LIMIT, GRADE_LIMIT) if run > 0.0 else 0.0
	if closed:
		r.grade[m] = r.grade[0]

	r.min_ele = INF
	r.max_ele = -INF
	for i in r.ele.size():
		r.min_ele = minf(r.min_ele, r.ele[i])
		r.max_ele = maxf(r.max_ele, r.ele[i])
		if i > 0:
			var d := r.ele[i] - r.ele[i - 1]
			if d > 0.0:
				r.ascent += d
			else:
				r.descent -= d
	r.total = total
	r.has_elevation = any_ele
	r.closed = closed
	return r


static var _cache := {}

static func _re(pattern: String) -> RegEx:
	if not _cache.has(pattern):
		_cache[pattern] = RegEx.create_from_string(pattern)
	return _cache[pattern]
