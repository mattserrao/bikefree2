class_name RideRoute
extends RefCounted
## A route resampled every STEP_M metres with smoothed elevation and grade (built by Gpx.build_route).
##
## Ported from bikefree js/gpx.js at commit c5acdda (the route object and its lookups).
## Tests: tests/test_gpx.gd.

const STEP_M := 10.0

var name := "Route"
var total := 0.0
var ascent := 0.0
var descent := 0.0
var min_ele := 0.0
var max_ele := 0.0
var has_elevation := true
var closed := false
var dist := PackedFloat64Array()
var ele := PackedFloat64Array()
var lat := PackedFloat64Array()
var lon := PackedFloat64Array()
var grade := PackedFloat64Array()
## Point to point (a one-way stage mirrored A → B → A): turn_s is where it turns back.
var mirrored := false
var one_way := false
var turn_s := 0.0
## Conveyors (escalators): [{from, to, mps, label}] in route metres.
var carry: Array[Dictionary] = []
## Where this route came from (a map preset id), for the world to find its scenery.
var source := {}


## Position within the route: wraps on loops, clamps otherwise.
func wrap_dist(d: float) -> float:
	if closed:
		return fposmod(d, total)
	return clampf(d, 0.0, total)


## Which lap (1-based) a ridden distance is on.
func lap_at(d: float) -> int:
	return floori(maxf(0.0, d) / total) + 1 if closed else 1


## Interpolated values at a distance: {ele, lat, lon, grade}.
func at(d: float) -> Dictionary:
	var x := wrap_dist(d)
	var i := mini(dist.size() - 2, floori(x / STEP_M))
	var span := dist[i + 1] - dist[i]
	if span == 0.0:
		span = 1.0
	var f := clampf((x - dist[i]) / span, 0.0, 1.0)
	return {
		ele = lerpf(ele[i], ele[i + 1], f),
		lat = lerpf(lat[i], lat[i + 1], f),
		lon = lerpf(lon[i], lon[i + 1], f),
		grade = lerpf(grade[i], grade[i + 1], f),
	}


## Average grade from d over the next `ahead` metres.
func average_grade_ahead(d: float, ahead: float) -> float:
	if closed:
		var a := wrap_dist(d)
		return ((at(a + ahead).ele - at(a).ele) / ahead) * 100.0
	var a := clampf(d, 0.0, total)
	var b := minf(total, a + ahead)
	if b - a < 1.0:
		return 0.0
	return ((at(b).ele - at(a).ele) / (b - a)) * 100.0


## Elevation still to climb from d to the finish (the end of this lap on loops).
func ascent_remaining(d: float) -> float:
	var asc := 0.0
	var start := maxi(1, ceili(wrap_dist(d) / STEP_M))
	for i in range(start, ele.size()):
		var diff := ele[i] - ele[i - 1]
		if diff > 0.0:
			asc += diff
	return asc


## A one-way stage mirrored into A → B → A (not a loop, not there-and-back).
func is_point_to_point() -> bool:
	return mirrored and one_way


## Metres from a start point to the finish: the far end riding forward, back at A riding back.
func finish_distance_m(start_m: float) -> float:
	var turn := turn_s if turn_s > 0.0 else total
	var s := fposmod(start_m, total)
	return (turn if s < turn else total) - s


# --- conveyors ---------------------------------------------------------------------------------

## The conveyor zone at route metre s, or {}.
func carry_at(s: float) -> Dictionary:
	if carry.is_empty():
		return {}
	var x := wrap_dist(s)
	for z in carry:
		if x >= z.from and x < z.to:
			return z
	return {}


## The next conveyor starting within reach metres ahead of s: {zone, dist}, or {}.
func carry_ahead(s: float, reach := 80.0) -> Dictionary:
	if carry.is_empty():
		return {}
	var x := wrap_dist(s)
	var best := {}
	for z in carry:
		var d: float = z.from - x
		if d > 0.0 and d <= reach and (best.is_empty() or d < best.dist):
			best = {zone = z, dist = d}
	return best


## Speed for one step near conveyors: eased to a conveyor's pace on one; approaching one, no faster
## than a gentle slow-down onto its pace allows. Otherwise v unchanged.
func carry_speed(s: float, v: float, dt: float) -> float:
	var z := carry_at(s)
	if not z.is_empty():
		var step := Gpx.CARRY_EASE_MPS2 * dt
		return maxf(z.mps, v - step) if v > z.mps else minf(z.mps, v + step)
	var a := carry_ahead(s)
	if not a.is_empty():
		var cap := sqrt(pow(a.zone.mps, 2) + 2.0 * Gpx.CARRY_EASE_MPS2 * a.dist)
		if v > cap:
			return cap
	return v
