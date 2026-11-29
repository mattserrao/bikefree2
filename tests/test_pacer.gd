extends RefCounted
## The virtual pacer. Ported from bikefree test/pacer.test.mjs at commit c5acdda.


func _run(p: Pacer, secs: float, grade := 0.0) -> void:
	var tt := 0.0
	while tt < secs:
		p.step(0.5, func(_d: float) -> float: return grade, BikePhysics.DEFAULTS)
		tt += 0.5


func test_six_power_levels(t) -> void:
	t.eq(Pacer.WATTS, [75, 100, 125, 150, 175, 200] as Array[int])


func test_starts_just_ahead_standing(t) -> void:
	var p := Pacer.new(150)
	p.reset(1234)
	t.eq(p.dist, 1234 + Pacer.LEAD_M)
	t.eq(p.speed, 0.0)


func test_settles_at_its_power_on_the_flat(t) -> void:
	var p := Pacer.new(150)
	p.reset(0)
	_run(p, 180)
	t.near(BikePhysics.power_required(p.speed, 0), 150.0, 3.0, "steady power")


func test_more_power_faster_climbs_slower_off_stays(t) -> void:
	t.ok(_speed(200, 0) > _speed(100, 0))
	t.ok(_speed(150, 6) < _speed(150, 0))
	var off := Pacer.new(0)
	off.reset(0)
	_run(off, 60)
	t.eq(off.dist, Pacer.LEAD_M)


func _speed(w: float, g: float) -> float:
	var p := Pacer.new(w)
	p.reset(0)
	_run(p, 240, g)
	return p.speed
