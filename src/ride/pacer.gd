class_name Pacer
extends RefCounted
## Virtual pacer: a rider who holds a fixed power and rides the same road physics as you.
## Distances are ridden metres in the rider's frame, so the gap is simply pacer.dist − yours.
##
## Ported from bikefree js/pacer.js at commit c5acdda. Tests: tests/test_pacer.gd.

const WATTS: Array[int] = [75, 100, 125, 150, 175, 200]
const LEAD_M := 8.0   ## starts just in front of you

var watts := 0.0
var dist := 0.0
var speed := 0.0
var grade := 0.0      ## % grade where the pacer is (for its posture)


func _init(w := 0.0) -> void:
	watts = w


func is_on() -> bool:
	return watts > 0.0


## Put the pacer just ahead of a rider at rider_dist, standing still.
func reset(rider_dist: float) -> void:
	dist = rider_dist + LEAD_M
	speed = 0.0


## Advance dt seconds. grade_at(dist) → % grade there; p: physics params; carry_at(dist) (optional)
## → a conveyor zone there ({mps}), or an empty Dictionary.
func step(dt: float, grade_at: Callable, p: Dictionary, carry_at := Callable()) -> void:
	if not is_on() or dt <= 0.0:
		return
	var left := minf(dt, 2.0)   # small sub-steps keep it stable through uneven ticks
	while left > 0.0:
		var h := minf(0.25, left)
		grade = grade_at.call(dist)
		var z: Dictionary = carry_at.call(dist) if carry_at.is_valid() else {}
		if not z.is_empty():
			var mps: float = z.mps
			speed = maxf(mps, speed - Gpx.CARRY_EASE_MPS2 * h) if speed > mps else minf(mps, speed + Gpx.CARRY_EASE_MPS2 * h)
		else:
			speed = BikePhysics.step_speed(speed, watts, grade, h, p)
		dist += speed * h
		left -= h


## Pedalling cadence for the animation.
func cadence() -> float:
	return 82.0 + minf(8.0, watts / 40.0) if speed > 0.4 else 0.0
