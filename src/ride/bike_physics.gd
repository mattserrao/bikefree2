class_name BikePhysics
extends RefCounted
## Bike physics, virtual gears and ride feel (Hill feel, momentum, descent floor). Pure functions.
##
## Ported from bikefree js/physics.js at commit c5acdda. Tests: tests/test_physics.gd,
## tests/test_ride_feel.gd, tests/test_hill_feel.gd.
##
## Physics params are a Dictionary: {rider_kg, bike_kg, crr, cda} (see DEFAULTS / params()).

const G := 9.81
const RHO := 1.2               ## air density kg/m³
const WHEEL_CIRC := 2.105      ## m, 700x25c
const DRIVETRAIN_LOSS := 0.03

const DEFAULTS := {rider_kg = 80.0, bike_kg = 9.0, crr = 0.004, cda = 0.32}

## 24 virtual gear ratios (chainring/cog), easiest → hardest, a spread like Zwift's.
const GEAR_RATIOS: Array[float] = [
	0.75, 0.87, 0.99, 1.11, 1.23, 1.38, 1.53, 1.68,
	1.86, 2.04, 2.22, 2.40, 2.61, 2.82, 3.03, 3.24,
	3.49, 3.74, 3.99, 4.24, 4.54, 4.84, 5.14, 5.49,
]
const DEFAULT_GEAR := 12   ## 1-based


## Math.round as JavaScript does it (halves round up, -2.5 → -2), so ports give bikefree's numbers.
static func js_round(x: float) -> float:
	return floorf(x + 0.5)


## Physics params with this rider's and bike's weight.
static func params(rider_kg: float, bike_kg: float) -> Dictionary:
	var p := DEFAULTS.duplicate()
	p.rider_kg = rider_kg
	p.bike_kg = bike_kg
	return p


## Virtual road speed (m/s) for a cadence (rpm) in a gear ratio.
static func speed_from_cadence(cadence_rpm: float, ratio: float) -> float:
	return (maxf(0.0, cadence_rpm) / 60.0) * ratio * WHEEL_CIRC


## Resisting force at the wheel (N) at speed v (m/s) on a grade (percent).
static func resist_force(v: float, grade_pct: float, p: Dictionary = DEFAULTS) -> float:
	var m: float = p.rider_kg + p.bike_kg
	var theta := atan(grade_pct / 100.0)
	return m * G * (p.crr * cos(theta) + sin(theta)) + 0.5 * RHO * p.cda * v * v


## Rider power (W) needed to hold speed v on a grade, drivetrain loss included.
static func power_required(v: float, grade_pct: float, p: Dictionary = DEFAULTS) -> float:
	return (resist_force(v, grade_pct, p) * v) / (1.0 - DRIVETRAIN_LOSS)


## One time step of speed from rider power (coasting and acceleration). Returns m/s.
static func step_speed(v: float, power_w: float, grade_pct: float, dt: float, p: Dictionary = DEFAULTS) -> float:
	var m: float = p.rider_kg + p.bike_kg
	var drive := (maxf(0.0, power_w) * (1.0 - DRIVETRAIN_LOSS)) / maxf(v, 1.0)
	var a := (drive - resist_force(v, grade_pct, p)) / m
	return maxf(0.0, v + a * dt)


## ERG virtual shifting: the wattage the trainer holds so pedalling at this cadence in this gear
## feels like riding at the matching speed on this grade.
static func erg_target_for_gear(cadence_rpm: float, ratio: float, grade_pct: float, p: Dictionary = DEFAULTS, difficulty := 1.0) -> int:
	if cadence_rpm < 15.0:
		return 0
	var v := speed_from_cadence(cadence_rpm, ratio)
	return clampi(roundi(power_required(v, grade_pct, p) * difficulty), 0, 1500)


## SIM virtual shifting: the grade to send so the trainer's resistance at the pedals matches the
## virtual gear. The trainer brakes on its own flywheel speed (set by the real chain ratio), and
## pedal torque = wheel force × ratio, so force is scaled by virtual/real ratio. Sent with zero
## wind resistance, so aero is folded into the grade.
static func sim_grade_for_gear(cadence_rpm: float, virtual_ratio: float, real_ratio: float, grade_pct: float, p: Dictionary = DEFAULTS, difficulty := 1.0) -> float:
	var m: float = p.rider_kg + p.bike_kg
	var v := speed_from_cadence(cadence_rpm, virtual_ratio)
	var f_virtual := resist_force(v, grade_pct, p)
	var f_trainer := f_virtual * (virtual_ratio / real_ratio) * difficulty
	var grade: float = (f_trainer / (m * G) - p.crr) * 100.0
	return clampf(js_round(grade * 10.0) / 10.0, -10.0, 20.0)


## Estimate the real chain ratio from trainer speed and cadence (-1 if not usable).
static func estimate_real_ratio(trainer_speed_kph: float, cadence_rpm: float) -> float:
	if not (cadence_rpm > 50.0) or not (trainer_speed_kph > 5.0):
		return -1.0
	return (trainer_speed_kph / 3.6) / ((cadence_rpm / 60.0) * WHEEL_CIRC)


# --- Ride feel --------------------------------------------------------------------------------

## Hill feel choices (%): how much of the road grade the trainer passes on (Zwift's "trainer difficulty").
const HILL_FEEL_OPTIONS: Array[int] = [25, 50, 75, 100]
const HILL_FEEL_DEFAULT := 50   ## Zwift's default


## The grade the trainer should feel: road grade × Hill feel. On-screen speed still uses the real grade.
static func felt_grade(grade_pct: float, hill_feel_pct: float = HILL_FEEL_DEFAULT) -> float:
	return grade_pct * clampf(hill_feel_pct, 0.0, 100.0) / 100.0


# Three stages between the road and the trainer, each run once per tick by the session:
#   road grade → felt_grade (Hill feel) → shape_grade (blended over distance, ≤ 1 %/s)
#     → SIM: sent as it is (the trainer's own flywheel carries the momentum)
#     → ERG: momentum_grade (the bike's momentum takes the hill first) → erg_target_for_bike

const GRADE_RATE_PCT_S := 1.0   ## most the felt grade changes per second (%/s)
const GRADE_BLEND_M := 2.0      ## the felt grade blends over GRADE_BLEND_M + GRADE_BLEND_S × speed metres
const GRADE_BLEND_S := 1.0
const _GRADE_BLEND_MIN_MPS := 1.5   ## below this speed the blend runs as if rolling at it (a change while stopped still arrives)


## One step of the felt grade's shaping: blend toward target over distance, then limit the change
## to GRADE_RATE_PCT_S. cur NAN: start at the target.
static func shape_grade(cur: float, target: float, v: float, dt: float) -> float:
	if is_nan(cur) or is_inf(cur):
		return target
	var sp := maxf(_GRADE_BLEND_MIN_MPS, v)
	var length := GRADE_BLEND_M + GRADE_BLEND_S * sp
	var want := cur + (target - cur) * (1.0 - exp(-(sp * dt) / length))
	var mx := GRADE_RATE_PCT_S * dt
	return cur + clampf(want - cur, -mx, mx)


## Momentum (ERG): a bike rolling into a hill doesn't meet its full force at the pedals at once —
## the force first slows the bike. The hill bites over τ = speed / MOMENTUM_ACCEL (~5 s at 25 km/h,
## longer when you come in faster). The same at a crest and into a descent.
const MOMENTUM_ACCEL := 1.3       ## m/s²: a 5–8 % hill entered at 25 km/h is at ~90 % in ~10 s (Hill feel 50 %)
const MOMENTUM_MIN_TAU_S := 0.8   ## at a crawl the load still comes over the trainer's response time


## One step of the grade the pedals feel in ERG: toward target over τ = v / MOMENTUM_ACCEL, ≤ 1 %/s.
static func momentum_grade(cur: float, target: float, v: float, dt: float) -> float:
	if is_nan(cur) or is_inf(cur):
		return target
	var tau := maxf(MOMENTUM_MIN_TAU_S, maxf(0.0, v) / MOMENTUM_ACCEL)
	var mx := GRADE_RATE_PCT_S * dt
	return cur + clampf((target - cur) * (1.0 - exp(-dt / tau)), -mx, mx)


## Descents: pedalling still meets the air and rolling drag of the bike you're driving at the
## descent's speed (up to what your gear still drives, gear speed / SPIN_OUT_FROM) × DESCENT_FLOOR_SHARE,
## fading to DESCENT_FLOOR_MIN of that as you spin out. Never 0 while you pedal; coasting is 0.
const DESCENT_FLOOR_SHARE := 0.7
const DESCENT_FLOOR_MIN := 0.4
const SPIN_OUT_FROM := 0.95   ## gear speed / bike speed where the fade starts…
const SPIN_OUT_TO := 0.5      ## …and where it is all the way down to DESCENT_FLOOR_MIN
const PEDAL_FLOOR_MIN_W := 10.0


## Engagement of the pedals with the bike: 1 while the gear keeps up, down to DESCENT_FLOOR_MIN as you spin out.
static func gear_engagement(gear_mps: float, bike_mps: float) -> float:
	if not (bike_mps > 0.5):
		return 1.0
	var x := clampf((gear_mps / bike_mps - SPIN_OUT_TO) / (SPIN_OUT_FROM - SPIN_OUT_TO), 0.0, 1.0)
	var s := x * x * (3.0 - 2.0 * x)
	return DESCENT_FLOOR_MIN + (1.0 - DESCENT_FLOOR_MIN) * s


## The descent floor (W) for pedalling at this cadence and gear with the bike at bike_mps (0 below 15 rpm).
static func descent_floor_w(cadence_rpm: float, ratio: float, bike_mps: float, p: Dictionary = DEFAULTS, difficulty := 1.0) -> float:
	if cadence_rpm < 15.0:
		return 0.0
	var vc := speed_from_cadence(cadence_rpm, ratio)
	var vb := clampf(bike_mps, vc, vc / SPIN_OUT_FROM)
	var drag := resist_force(vb, 0.0, p)
	var w := (drag * vc / (1.0 - DRIVETRAIN_LOSS)) * DESCENT_FLOOR_SHARE * gear_engagement(vc, bike_mps)
	return maxf(PEDAL_FLOOR_MIN_W, w * difficulty)


## ERG target for the simulated bike: the gear/cadence demand on the grade the pedals feel, never
## under the descent floor while you pedal. A shift changes it at once; the hill comes in with the bike.
static func erg_target_for_bike(cadence_rpm: float, ratio: float, pedal_grade_pct: float, bike_mps: float, p: Dictionary = DEFAULTS, difficulty := 1.0) -> int:
	if cadence_rpm < 15.0:
		return 0
	var v := speed_from_cadence(cadence_rpm, ratio)
	var demand := power_required(v, pedal_grade_pct, p) * difficulty
	return clampi(roundi(maxf(demand, descent_floor_w(cadence_rpm, ratio, bike_mps, p, difficulty))), 0, 1500)
