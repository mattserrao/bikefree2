extends RefCounted
## The step-3 gate's profile check: bikefree2's Howlett Hill route (from the CNY graph) against the
## profile bikefree itself rides (tools/dump_bikefree_profile.mjs at bikefree c5acdda).

const FIXTURE := "res://tests/fixtures/cny-howlett-hill.bikefree-profile.json"


func test_howlett_hill_matches_bikefree(t) -> void:
	var g := RideGraph.load_file("res://maps/source/cny.graph.json")
	t.ok(g != null, "graph loads")
	var r := g.preset_route("cny-howlett-hill")
	var want: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(FIXTURE))
	t.eq(r.name, "Howlett Hill")
	t.near(r.total, want.lapM, 0.5, "lap length")
	t.ok(r.closed, "a loop")
	t.near(r.ascent, want.lapClimbM, 2.0, "climb per lap")
	var worst_ele := 0.0
	var worst_grade := 0.0
	var worst_pos := 0.0
	for row in want.rows.slice(0, -1):   # (the lap's last metre is the next lap's first on a loop)
		var at := r.at(row[0])
		worst_ele = maxf(worst_ele, absf(at.ele - row[1]))
		worst_grade = maxf(worst_grade, absf(at.grade - row[2]))
		worst_pos = maxf(worst_pos, Gpx.haversine({lat = at.lat, lon = at.lon}, {lat = row[3], lon = row[4]}))
	t.ok(worst_ele < 0.06, "elevation within %.3f m of bikefree's" % worst_ele)
	t.ok(worst_grade < 0.01, "grade within %.4f %% of bikefree's" % worst_grade)
	t.ok(worst_pos < 0.05, "position within %.3f m of bikefree's" % worst_pos)


func test_presets_all_build(t) -> void:
	var g := RideGraph.load_file("res://maps/source/cny.graph.json")
	for p in g.presets():
		var r := g.preset_route(p.id)
		t.ok(r != null and absf(r.total - p.lengthM) < 20.0, "%s: %s m vs %s m" % [p.id, r.total if r else -1, p.lengthM])
