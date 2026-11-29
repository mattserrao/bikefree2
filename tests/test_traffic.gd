extends RefCounted
## Traffic: cars appear round the rider, drive on, keep to the right of the road's centreline, and come
## back near the rider when it moves away.


func _setup(people := false) -> Array:
	var g := RideGraph.load_file("res://maps/source/cny.graph.json")
	var w = JSON.parse_string(FileAccess.get_file_as_string("res://maps/cny-howlett/world.json"))
	var proj := MapProjection.from_world(w)
	var tr := Traffic.new()
	tr.setup(g, proj, g.json.widths, true, people)
	return [tr, proj]


func test_cars_round_the_rider(t) -> void:
	var r := _setup()
	var tr: Traffic = r[0]
	var rider := Vector3(-429.4, 141.3, 1255.8)
	tr.step(0.1, rider)
	t.eq(tr.car_count(), Traffic.CARS)
	for i in tr.car_count():
		var m := tr.car(i)
		var p: Vector3 = m.lane.at(m.s if m.forward else m.lane.length() - m.s)[0]
		t.ok(Vector2(p.x - rider.x, p.z - rider.z).length() < Traffic.DROP_M, "car %d near the rider" % i)
		t.ok(m.side > 0.0, "on the right")
	# they drive on
	var m0 := tr.car(0)
	var lane0 := m0.lane
	var s0 := m0.s
	tr.step(0.5, rider)
	t.ok(m0.lane != lane0 or m0.s > s0, "car 0 moved along")
	# the rider rides 3 km off: everyone comes back round them
	var far := rider + Vector3(1500, 0, -2500)
	tr.step(0.1, far)
	tr.step(0.1, far)
	var near := 0
	for i in tr.car_count():
		var m := tr.car(i)
		var p: Vector3 = m.lane.at(m.s if m.forward else m.lane.length() - m.s)[0]
		if Vector2(p.x - far.x, p.z - far.z).length() < Traffic.DROP_M:
			near += 1
	t.eq(near, tr.car_count(), "all back near the rider")
	tr.free()


func test_people_walk_the_sidewalks(t) -> void:
	var r := _setup(true)
	var tr: Traffic = r[0]
	tr.step(0.1, Vector3(-429.4, 141.3, 1255.8))
	t.eq(tr.person_count(), Traffic.PEOPLE)
	tr.free()
