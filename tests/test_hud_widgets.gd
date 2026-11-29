extends RefCounted
## PowerBar's zones and the Minimap's heading-up view.


func test_power_zones(t) -> void:
	t.eq(PowerBar.zone(100, 200), 0, "50 %: recovery")
	t.eq(PowerBar.zone(140, 200), 1, "70 %: endurance")
	t.eq(PowerBar.zone(200, 200), 3, "100 %: threshold")
	t.eq(PowerBar.zone(260, 200), 5, "130 %: anaerobic")
	t.eq(PowerBar.zone(900, 200), 5, "way over stays in the top zone")


func test_minimap_heading_up(t) -> void:
	var m := Minimap.new()
	m.size = Vector2(200, 200)
	m.set_rider(Vector2(100, 100), 0.0)
	t.ok(m.to_screen(Vector2(100, 100)).distance_to(Vector2(100, 100)) < 1e-4, "the rider in the middle")
	t.ok(m.to_screen(Vector2(100, 0)).y < 100.0, "north is up when heading north")
	m.set_rider(Vector2(100, 100), PI / 2.0)   # heading east
	var east := m.to_screen(Vector2(200, 100))
	t.ok(east.y < 99.0 and absf(east.x - 100.0) < 1e-3, "heading east: east is up")
	m.free()
