class_name Minimap
extends Control
## A small map that turns with the rider (heading up): the map's roads faint, the ride's route bright, the
## rider at the middle and the pacer when it's on. Roads and route are map-frame polylines (x east,
## z south, metres), set once; the view is RADIUS_M across each way.

const RADIUS_M := 450.0

var roads: Array[PackedVector2Array] = []
var route := PackedVector2Array()
var rider := Vector2.ZERO
var heading := 0.0              ## radians: the rider's facing, 0 = north (−z), clockwise
var pacer := Vector2(NAN, NAN)


## The map's roads from its ride graph, in the map frame.
func set_roads(graph: RideGraph, proj: MapProjection) -> void:
	roads.clear()
	for e in graph.edges.values():
		var line := PackedVector2Array()
		var la: PackedFloat64Array = e.lat
		var lo: PackedFloat64Array = e.lon
		for i in range(0, la.size(), 2 if la.size() > 8 else 1):
			line.append(proj.xz(la[i], lo[i]))
		line.append(proj.xz(la[-1], lo[-1]))
		roads.append(line)
	queue_redraw()


func set_route(r: RideRoute, proj: MapProjection) -> void:
	route = PackedVector2Array()
	if r != null:
		for i in range(0, r.lat.size(), 3):
			route.append(proj.xz(r.lat[i], r.lon[i]))
	queue_redraw()


func set_rider(pos: Vector2, p_heading: float, p_pacer := Vector2(NAN, NAN)) -> void:
	rider = pos
	heading = p_heading
	pacer = p_pacer
	queue_redraw()


## Map frame → this control's pixels: the rider in the middle, heading up.
func to_screen(p: Vector2) -> Vector2:
	var k := minf(size.x, size.y) / 2.0 / RADIUS_M
	return size / 2.0 + (p - rider).rotated(-heading) * k


func _draw() -> void:
	var c := size / 2.0
	var rad := minf(size.x, size.y) / 2.0
	draw_circle(c, rad, Color(0.05, 0.07, 0.08, 0.6))
	var reach := RADIUS_M * 1.5
	for line in roads:
		_poly(line, reach, Color(1, 1, 1, 0.25), 2.0)
	_poly(route, reach, Color(1.0, 0.62, 0.2, 0.95), 3.0)
	if is_finite(pacer.x) and pacer.distance_to(rider) < RADIUS_M:
		draw_circle(to_screen(pacer), 4.0, Color(0.95, 0.55, 0.1))
	draw_colored_polygon(PackedVector2Array([c + Vector2(0, -9), c + Vector2(6, 6), c + Vector2(-6, 6)]), Color.WHITE)
	draw_arc(c, rad - 1.0, 0.0, TAU, 64, Color(1, 1, 1, 0.35), 2.0)


## Draw the parts of a polyline near the rider (clipped to the circle by skipping far segments).
func _poly(line: PackedVector2Array, reach: float, colour: Color, width: float) -> void:
	var run := PackedVector2Array()
	for p in line:
		if p.distance_to(rider) < reach:
			run.append(to_screen(p))
		else:
			if run.size() >= 2:
				draw_polyline(run, colour, width, true)
			run = PackedVector2Array()
	if run.size() >= 2:
		draw_polyline(run, colour, width, true)
