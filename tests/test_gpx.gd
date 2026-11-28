extends RefCounted
## GPX parsing and route building. Ported from bikefree test/gpx.test.mjs at commit c5acdda
## (the catalog checks of bikefree's own park routes stay in bikefree).


## A straight line north: 1 km flat, then 1 km at 5 %.
func _climb_gpx() -> String:
	var pts := PackedStringArray()
	for i in 201:
		var d := i * 10.0
		var lat := 44.0 + d / 111195.0
		var ele := 100.0 if d <= 1000.0 else 100.0 + (d - 1000.0) * 0.05
		pts.append("<trkpt lat=\"%.9f\" lon=\"-74\"><ele>%s</ele></trkpt>" % [lat, ele])
	return "<?xml version=\"1.0\"?><gpx><trk><name>Test &amp; Climb</name><trkseg>%s</trkseg></trk></gpx>" % "".join(pts)


## A closed 4 km loop: a circle with one hill. gap_m leaves a gap at the end.
func _loop_gpx(gap_m := 0.0) -> String:
	var pts := PackedStringArray()
	var r := 4000.0 / TAU
	for i in 401:
		var a := (i / 400.0) * TAU - gap_m / r
		var x := r * sin(a)
		var y := r * (1.0 - cos(a))
		var lat := 44.0 + y / 111195.0
		var lon := -74.0 + x / (111195.0 * cos(deg_to_rad(44.0)))
		pts.append("<trkpt lat=\"%.9f\" lon=\"%.9f\"><ele>%f</ele></trkpt>" % [lat, lon, 100.0 + 30.0 * sin(a + 0.4)])
	return "<gpx><trk><trkseg>%s</trkseg></trk></gpx>" % "".join(pts)


func _build(text: String) -> RideRoute:
	var g := Gpx.parse_gpx(text)
	return Gpx.build_route(g.points, g.name)


func test_parse(t) -> void:
	var g := Gpx.parse_gpx(_climb_gpx())
	t.eq(g.name, "Test & Climb")
	t.eq(g.points.size(), 201)
	t.near(g.points[200].ele, 150.0, 1e-9)


func test_distance_grade_ascent(t) -> void:
	var r := _build(_climb_gpx())
	t.near(r.total, 2000.0, 5.0, "total")
	t.near(r.at(500).grade, 0.0, 0.2)
	t.near(r.at(1500).grade, 5.0, 0.3, "grade on the climb")
	t.near(r.ascent, 50.0, 3.0, "ascent")
	t.near(r.average_grade_ahead(1200, 500), 5.0, 0.3)
	var left := r.ascent_remaining(1500)
	t.ok(left < 27 and left > 23, "ascent remaining %f" % left)
	t.near(r.at(99999).lat, 44.0 + 2000.0 / 111195.0, 1e-4, "clamped at the end")


func test_rtept_and_missing_elevation(t) -> void:
	var r := _build("<gpx><rte><rtept lat=\"44\" lon=\"-74\"/><rtept lat=\"44.001\" lon=\"-74\"/><rtept lat=\"44.002\" lon=\"-74\"/></rte></gpx>")
	t.eq(r.has_elevation, false)
	t.eq(r.ascent, 0.0)


func test_demo_route_parses(t) -> void:
	var r := _build(FileAccess.get_file_as_string("res://routes/demo-hills.gpx"))
	t.ok(r.total > 5000 and r.total < 20000, "total %f" % r.total)
	t.ok(r.ascent > 50, "ascent %f" % r.ascent)


func test_haversine_one_degree(t) -> void:
	t.near(Gpx.haversine({lat = 0.0, lon = 0.0}, {lat = 1.0, lon = 0.0}), 111195.0, 10.0)


func test_closed_loop_wraps_without_a_seam(t) -> void:
	var r := _build(_loop_gpx())
	t.eq(r.closed, true)
	t.near(r.total, 4000.0, 20.0, "total")
	var a := r.at(100)
	var b := r.at(r.total + 100)
	var c := r.at(3 * r.total + 100)
	t.near(a.lat, b.lat, 1e-9)
	t.near(a.lat, c.lat, 1e-9)
	var before := r.at(r.total - 5)
	var after := r.at(r.total + 5)
	t.near(before.ele, after.ele, 0.5, "elevation continuous over the line")
	t.near(before.grade, after.grade, 0.5, "grade continuous over the line")
	t.ok(r.ascent_remaining(r.total + 10) > 0)


func test_small_gap_closed_open_route_not_a_loop(t) -> void:
	t.eq(_build(_loop_gpx(60)).closed, true)
	t.eq(_build(_climb_gpx()).closed, false)


func test_narrow_smoothing_keeps_a_crest(t) -> void:
	var pts: Array = []
	for i in 201:
		var d := i * 10.0
		pts.append({lat = 44.0 + d / 111195.0, lon = -74.0, ele = 100.0 + 8.0 * maxf(0.0, 1.0 - absf(d - 1000.0) / 100.0)})
	var wide := Gpx.build_route(pts)
	var narrow := Gpx.build_route(pts, "", 10.0)
	t.ok(wide.max_ele - 100.0 < 6.5, "±60 m rounds the crest (%f m)" % (wide.max_ele - 100.0))
	t.ok(narrow.max_ele - 100.0 > 7.3, "±10 m keeps it (%f m)" % (narrow.max_ele - 100.0))
	for i in range(1, narrow.grade.size()):
		t.ok(absf(narrow.grade[i] - narrow.grade[i - 1]) < 3, "no grade jolt")
