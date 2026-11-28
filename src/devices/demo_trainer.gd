class_name DemoTrainer
extends Node
## A trainer with a rider on it, for riding without a bike (and for the tests): the rider holds
## a cadence, and the trainer holds the ERG target with a ~1 s response; in SIM the rider makes
## sim_watts. Stop pedalling (pedalling = false) and the power and cadence drop to zero.
## Same shape as Trainer for the session.

signal status_changed(state: String)
signal data_changed(data: Dictionary)
signal log_line(text: String, level: String)

var demo := true
var state := "connected"
var device_name := "Demo trainer"
var data := {power_w = 0.0, cadence_rpm = 0.0, speed_kph = 0.0, heart_rate = 0}
var last_data_ms := -INF
var now_ms := func() -> float: return Time.get_ticks_usec() / 1000.0
var cadence_rpm := 85.0
var pedalling := true
var sim_watts := 180.0
var response_s := 1.0
var erg := -1                  ## the last ERG target (-1: SIM or none)
var sim := NAN                 ## the last SIM grade
var _hr := 92.0


func is_live() -> bool:
	return true


func is_busy() -> bool:
	return false


func is_reconnecting() -> bool:
	return false


func set_erg_watts(watts: float) -> void:
	erg = int(watts)
	sim = NAN


func set_grade(grade_pct: float, _wind_mps := 0.0, _crr := 0.004, _cw := 0.51) -> void:
	sim = grade_pct
	erg = -1


## One 0.25 s sample (the session calls this every tick, so the data is never stale).
func poll_demo(dt := 0.25) -> void:
	var cad := cadence_rpm if pedalling else 0.0
	var want := float(erg) if erg >= 0 else (sim_watts if not is_nan(sim) else 0.0)
	var p: float = data.power_w
	data.power_w = 0.0 if cad < 15.0 else p + (want - p) * (1.0 - exp(-dt / response_s))
	data.cadence_rpm = cad
	data.speed_kph = BikePhysics.speed_from_cadence(cad, 2.4) * 3.6
	_hr += (minf(185.0, 72.0 + data.power_w * 0.32) - _hr) * 0.02
	data.heart_rate = roundi(_hr)
	last_data_ms = now_ms.call()
	data_changed.emit(data)
