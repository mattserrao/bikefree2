extends RefCounted
## Settings and profiles. Ported from bikefree test/settings-validate.test.mjs and
## test/profiles.test.mjs at commit c5acdda.

const DIR := "user://test-settings"


func _path(n: String) -> String:
	DirAccess.make_dir_recursive_absolute(DIR)
	var p := "%s/%s.json" % [DIR, n]
	JsonFile.remove(p)
	return p


func test_non_numbers_fall_back_to_defaults(t) -> void:
	var p := _path("a")
	FileAccess.open(p, FileAccess.WRITE).store_string(JSON.stringify({bike_kg = null, start_gear = "x", difficulty = null, hill_feel = {}, real_ratio = "NaN", rider_kg = true, ftp = []}))
	var s := Settings.load_from(p)
	for k in ["bike_kg", "start_gear", "difficulty", "hill_feel", "real_ratio", "rider_kg", "ftp"]:
		t.eq(s[k], Settings.DEFAULTS[k], k)


func test_out_of_range_clamped_strings_read_whole_numbers_rounded(t) -> void:
	var p := _path("b")
	FileAccess.open(p, FileAccess.WRITE).store_string(JSON.stringify({bike_kg = -5, start_gear = 99.4, difficulty = 1000, hill_feel = "75", real_ratio = 40, ftp = 251.6}))
	var s := Settings.load_from(p)
	t.eq([s.bike_kg, s.start_gear, s.difficulty, s.hill_feel, s.real_ratio, s.ftp], [1.0, 24, 150.0, 75, 6.0, 252])


func test_good_values_kept(t) -> void:
	var p := _path("c")
	FileAccess.open(p, FileAccess.WRITE).store_string(JSON.stringify({bike_kg = 8.4, start_gear = 7, difficulty = 85, hill_feel = 25, real_ratio = 0, rider_kg = 71.3, ftp = 240}))
	var s := Settings.load_from(p)
	t.eq([s.bike_kg, s.start_gear, s.difficulty, s.hill_feel, s.real_ratio, s.rider_kg, s.ftp], [8.4, 7, 85.0, 25, 0.0, 71.3, 240])


func test_saving_checks_in_place(t) -> void:
	var p := _path("d")
	var s := Settings.DEFAULTS.duplicate()
	s.difficulty = NAN
	s.start_gear = NAN
	t.eq(Settings.save_to(s, p), OK)
	t.eq(s.difficulty, Settings.DEFAULTS.difficulty)
	t.eq(s.start_gear, Settings.DEFAULTS.start_gear)
	t.eq(Settings.load_from(p).difficulty, Settings.DEFAULTS.difficulty)


func test_first_run_profile_persists(t) -> void:
	var p := _path("profiles-a")
	var a := Profiles.new(p, 72.0)
	t.eq(a.all().size(), 1)
	t.eq(a.active().weight_kg, 72.0)
	a.update(a.active().id, {name = "Matt", height_cm = 180, gender = "male"})
	var b := Profiles.new(p, 99.0)
	t.eq(b.active().name, "Matt")
	t.eq(b.active().weight_kg, 72.0)
	t.eq(b.active().height_cm, 180.0)


func _ride(profile_id, distance_m: float) -> Dictionary:
	return {profile_id = profile_id, started_at = 1.0, summary = {distance_m = distance_m, timer_s = 600, ascent_m = 10.0}}


func test_stats_per_profile(t) -> void:
	var pr := Profiles.new(_path("profiles-b"))
	var first: String = pr.active().id
	var second: String = pr.create({name = "Guest"}).id
	t.eq(pr.active().id, second)
	var rides := [_ride(null, 1000), _ride(first, 2000), _ride(second, 5000), _ride("gone", 300)]
	t.eq(pr.stats(first, rides).rides, 3)
	t.eq(pr.stats(first, rides).distance_m, 3300.0)
	t.eq(pr.stats(second, rides).rides, 1)


func test_remove_keeps_one(t) -> void:
	var pr := Profiles.new(_path("profiles-c"))
	var first: String = pr.active().id
	t.eq(pr.remove(first), false)
	var second: String = pr.create().id
	t.eq(pr.remove(second), true)
	t.eq(pr.active().id, first)
	t.eq(pr.stats(first, [_ride(second, 400)]).rides, 1)


func test_bad_profile_weight_takes_fallback(t) -> void:
	var p := _path("profiles-d")
	JsonFile.write(p, {active_id = "a", first_id = "a", profiles = [{id = "a", name = "A", weight_kg = null, ftp = 210}, {id = "b", name = "B", weight_kg = "heavy", ftp = 200}]})
	var pr := Profiles.new(p, 77.0)
	t.eq(pr.all().map(func(x) -> float: return x.weight_kg), [77.0, 77.0])


func test_helpers(t) -> void:
	t.eq(Profiles.initials("matt serrao"), "MS")
	t.eq(Profiles.initials(""), "?")
	t.eq(Profiles.cm_to_ft_in(180), [5, 11] as Array[int])
	t.near(Profiles.ft_in_to_cm(5, 11), 180.34, 0.01)
