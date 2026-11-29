class_name Settings
extends RefCounted
## The rider's settings, saved as JSON (user://settings.json by default).
##
## Ported from bikefree js/settings.js at commit c5acdda (the ride settings; the browser and
## three.js ones stay behind). Tests: tests/test_settings.gd.

const PATH := "user://settings.json"

const DEFAULTS := {
	units = "imperial",      # imperial | metric
	rider_kg = 80.0,
	bike_kg = 9.0,
	shift_mode = "erg",      # erg | sim
	difficulty = 100.0,      # % of physics resistance
	hill_feel = 50,          # % of the road grade the trainer passes on (25/50/75/100)
	real_ratio = 0.0,        # 0 = estimate from the trainer
	haptics = true,
	start_gear = 12,
	ftp = 200,               # watts, for % FTP workouts
	trainer_address = "",    # the last trainer, connected again at start
	hr_address = "",
	ride_address = "",
	map_id = "cny-howlett",  # the map to ride (MapRegistry)
}

## [min, max, whole number]: a stored value that isn't a finite number falls back to its default,
## one out of range is clamped (a NaN bike weight or gear would poison the ride's physics).
const NUMERIC := {
	rider_kg = [20.0, 300.0, false], bike_kg = [1.0, 100.0, false], difficulty = [50.0, 150.0, false],
	hill_feel = [0.0, 100.0, true], real_ratio = [0.0, 6.0, false], start_gear = [1.0, 24.0, true], ftp = [30.0, 2000.0, true],
}


## Coerce and clamp the numeric settings in place. Returns the same dictionary.
static func sanitize(s: Dictionary) -> Dictionary:
	for k in NUMERIC:
		var lo: float = NUMERIC[k][0]
		var hi: float = NUMERIC[k][1]
		var whole: bool = NUMERIC[k][2]
		var v = s.get(k)
		if typeof(v) == TYPE_STRING and v.strip_edges() != "" and v.strip_edges().is_valid_float():
			v = v.to_float()
		if typeof(v) == TYPE_INT:
			v = float(v)
		if typeof(v) != TYPE_FLOAT or is_nan(v) or is_inf(v):
			v = float(DEFAULTS[k])
		v = clampf(v, lo, hi)
		s[k] = int(BikePhysics.js_round(v)) if whole else v
	return s


static func load_from(path := PATH) -> Dictionary:
	var stored = JsonFile.read(path, {})
	var s := DEFAULTS.duplicate()
	if typeof(stored) == TYPE_DICTIONARY:
		s.merge(stored, true)
	return sanitize(s)


static func save_to(s: Dictionary, path := PATH) -> Error:
	sanitize(s)
	return JsonFile.write(path, s)


const KG_PER_LB := 0.45359237
const MI_PER_KM := 0.621371
