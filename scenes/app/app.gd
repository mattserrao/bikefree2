extends Node
## bikefree2: the menu (devices, what to ride, settings), the ride (3D world and HUD) and the
## summary (save, export .fit). Build steps 2 and 3 (PLAN.md).
##
## Keys while riding: ← → shift, ↑ ↓ grade (free ride) or workout intensity, Space pause,
## L lap, Tab skip a workout step, Esc finish. I shows the frame-budget overlay.

const MAP_ID := "cny-howlett"
const SNAPSHOT_S := 15.0
const BG := Color(0.07, 0.08, 0.1, 0.86)
const ACCENT := Color(1.0, 0.55, 0.15)

var settings: Dictionary
var profiles: Profiles
var store := RideStore.new()
var hub: BleHub
var trainer: Trainer
var demo: DemoTrainer
var hr: HeartRate
var bars: ZwiftRide
var session: Session
var world: RideWorld
var graph: RideGraph
var scenery: RideRoute         ## the map's route: ridden on a route, rolled by under free rides and workouts

var _found := {trainer = {}, hr = {}, ride = {}}   # kind → address → info
var _ui: CanvasLayer
var _menu: Control
var _hud: Control
var _summary: Control
var _labels := {}
var _pickers := {}
var _choices: Array = []       # what to ride: [{label, kind: free|route|gpx|workout, id}]
var _ride_pick: OptionButton
var _status: Label
var _log: RichTextLabel
var _recover: Button
var _rides_box: VBoxContainer
var _last_ride := {}
var _snapshot_left := SNAPSHOT_S
var _bar: ProgressBar


func _ready() -> void:
	settings = Settings.load_from()
	profiles = Profiles.new(Profiles.PATH, settings.rider_kg, settings.ftp)
	_apply_profile()
	graph = RideGraph.load_file("res://maps/source/cny.graph.json")
	world = RideWorld.new()
	world.name = "World"
	add_child(world)
	if world.load_map(MAP_ID):
		scenery = graph.preset_route(world.world.preset)
	_make_devices()
	session = Session.new()
	session.name = "Session"
	add_child(session)
	session.setup(trainer, settings, bars, hr)
	session.log_fn = func(_who: String, text: String, level: String) -> void: _say(text, level)
	session.auto_start = false
	session.workout_finished.connect(func() -> void: _say("Workout complete. Shifting is back to normal.", "ok"))
	session.route_lapped.connect(func() -> void: _say("Lap %d" % session.route_lap(), "ok"))
	_build_ui()
	_show_menu()
	if BleHub.available():
		trainer.start_ble(hub)
	else:
		_say("Bluetooth (GDBLE) isn't installed: run tools/install_addons.sh. The demo trainer still works.", "warn")
	if not store.get_current().is_empty():
		_recover.visible = true
	_smoke_test()


## For checking the app without a bike or a screen: `-- --smoke <seconds> <png>` rides the selected
## route on the demo trainer for that long (the clock sped up), saves a screenshot and quits.
func _smoke_test() -> void:
	var args := OS.get_cmdline_user_args()
	var i := args.find("--smoke")
	if i < 0:
		return
	var secs := args[i + 1].to_float()
	var png := args[i + 2]
	_use_demo(true)
	await get_tree().create_timer(1.0).timeout
	var menu_png := png.get_basename() + "-menu.png"
	get_viewport().get_texture().get_image().save_png(menu_png)
	_start_ride()
	session.clock_running = false
	var ms := Time.get_ticks_usec() / 1000.0
	var steps := int(secs * 4)
	for k in steps:
		ms += 250.0
		session.now_ms = func() -> float: return ms
		demo.now_ms = func() -> float: return ms
		session.clock(ms)
		if k % 40 == 0:
			await get_tree().process_frame
	session.clock_running = true
	session.now_ms = func() -> float: return Time.get_ticks_usec() / 1000.0
	demo.now_ms = func() -> float: return Time.get_ticks_usec() / 1000.0
	for f in 30:
		await get_tree().process_frame
	get_viewport().get_texture().get_image().save_png(png)
	_finish_ride()
	await get_tree().process_frame
	get_viewport().get_texture().get_image().save_png(png.get_basename() + "-summary.png")
	print("smoke: rode %.0f s, %.0f m, %d samples" % [session.moving_s, session.distance_m, session.recorder.samples.size()])
	get_tree().quit()


func _apply_profile() -> void:
	var p := profiles.active()
	settings.rider_kg = float(p.get("weight_kg", settings.rider_kg))
	settings.ftp = int(p.get("ftp", settings.ftp))


# --- devices ------------------------------------------------------------------------------------

func _make_devices() -> void:
	hub = BleHub.new()
	hub.name = "Bluetooth"
	add_child(hub)
	trainer = Trainer.new()
	trainer.name = "Trainer"
	add_child(trainer)
	demo = DemoTrainer.new()
	demo.name = "DemoTrainer"
	add_child(demo)
	hr = HeartRate.new()
	hr.name = "HeartRate"
	hr.hub = hub
	add_child(hr)
	bars = ZwiftRide.new()
	bars.name = "ZwiftRide"
	bars.hub = hub
	add_child(bars)
	hub.device_found.connect(_on_found)
	for d in [trainer, hr, bars]:
		d.log_line.connect(func(text: String, level: String) -> void: _say(text, level))
		d.status_changed.connect(func(_s: String) -> void: _refresh_devices())
	hub.state_changed.connect(func(_s: String) -> void: _refresh_devices())


func _on_found(info: Dictionary) -> void:
	var kind: String = info.get("kind", "")
	if kind == "":
		return
	var address := String(info.get("address", ""))
	var known: bool = _found[kind].has(address)
	_found[kind][address] = info
	if known:
		return
	var picker: OptionButton = _pickers[kind]
	var label := String(info.get("name", "?"))
	if kind == "ride" and info.get("ride_left", false):
		label += " (left)"
	picker.add_item(label)
	picker.set_item_metadata(picker.item_count - 1, address)
	# the last device used is picked again, and connected
	var last: String = settings.get({trainer = "trainer_address", hr = "hr_address", ride = "ride_address"}[kind], "")
	if address == last or picker.item_count == 1 or (kind == "ride" and info.get("ride_left", false)):
		picker.select(picker.item_count - 1)
	if address == last and not _device_for(kind).is_live():
		_connect_kind(kind)
	_refresh_devices()


func _device_for(kind: String):
	return {trainer = trainer, hr = hr, ride = bars}[kind]


func _connect_kind(kind: String) -> void:
	var picker: OptionButton = _pickers[kind]
	if picker.selected < 0:
		_say("Nothing found yet. Wake the device and press Scan.", "warn")
		return
	var address: String = picker.get_item_metadata(picker.selected)
	if kind == "trainer":
		_use_demo(false)
		trainer.connect_to(address)
	else:
		_device_for(kind).connect_to(address, hub)
	settings[{trainer = "trainer_address", hr = "hr_address", ride = "ride_address"}[kind]] = address
	Settings.save_to(settings)


func _use_demo(on: bool) -> void:
	var t = demo if on else trainer
	if session.trainer == t:
		return
	for c in session.trainer.data_changed.get_connections():
		session.trainer.data_changed.disconnect(c.callable)
	session.trainer = t
	t.data_changed.connect(func(_d) -> void: session._on_trainer_data())
	session.settings_changed()
	if _labels.has("demo"):
		_labels.demo.set_pressed_no_signal(on)
	_say("Demo trainer: a rider at %d rpm, the trainer holding its targets." % int(demo.cadence_rpm) if on else "Real trainer selected.", "ok")
	_refresh_devices()


func _refresh_devices() -> void:
	if _status == null:
		return
	var words := {off = "Bluetooth off", initialising = "Starting Bluetooth…", ready = "Bluetooth ready", scanning = "Scanning…"}
	var parts := [words.get(hub.state, hub.state)]
	if session != null and session.trainer == demo:
		parts.append("Demo trainer on")
	elif trainer.is_live():
		parts.append("Trainer: " + trainer.device_name)
	if hr.is_live():
		parts.append("HR: " + hr.device_name)
	if bars.is_live():
		parts.append("Handlebars: " + bars.device_name)
	_status.text = "  ·  ".join(parts)
	for kind in ["trainer", "hr", "ride"]:
		var d = _device_for(kind)
		var b: Button = _labels["connect_" + kind]
		b.text = "Connected" if d.is_live() else ("Reconnecting…" if d.is_reconnecting() else "Connect")
		b.disabled = d.is_live()


# --- the ride -----------------------------------------------------------------------------------

func _start_ride() -> void:
	var c: Dictionary = _choices[_ride_pick.selected]
	settings.shift_mode = "erg" if _pickers.shift.selected == 0 else "sim"
	settings.hill_feel = BikePhysics.HILL_FEEL_OPTIONS[_pickers.hill.selected]
	settings.units = "metric" if _pickers.units.selected == 1 else "imperial"
	settings.rider_kg = _weight_kg()
	settings.ftp = int(_labels.ftp.value)
	profiles.update(profiles.active().id, {weight_kg = settings.rider_kg, ftp = settings.ftp})
	Settings.save_to(settings)
	session.gear = settings.start_gear
	match c.kind:
		"route":
			session.set_route(graph.preset_route(c.id))
		"gpx":
			var g := Gpx.parse_gpx(FileAccess.get_file_as_string(c.id))
			session.set_route(Gpx.build_route(g.points, g.name))
		"workout":
			session.set_workout(Workout.built_in(c.id))
		_:
			session.set_grade(0)
			session.set_free()
	session.settings_changed()
	session.auto_start = true
	session.hold_resume = false
	_snapshot_left = SNAPSHOT_S
	_show_hud()
	_say("Pedal to start: %s." % c.label, "ok")


func _finish_ride() -> void:
	if not session.has_ride():
		session.auto_start = false
		_show_menu()
		return
	session.pause()
	session.hold_resume = true
	_show_summary()


func _save_and_export() -> void:
	var ride := session.finish()
	session.auto_start = false
	session.hold_resume = false
	if ride.is_empty():
		_show_menu()
		return
	ride.profile_id = profiles.active().id
	var err := store.save_finished_ride(ride)
	if err != OK:
		_say("Couldn't save the ride (%s). It's kept for recovery; the .fit is still exported." % error_string(err), "error")
	var path := _export_fit(ride)
	_say("Saved. FIT file: " + path, "ok")
	_show_menu()


func _discard() -> void:
	session.finish()
	store.save_current({})
	session.auto_start = false
	session.hold_resume = false
	_say("Ride discarded.", "warn")
	_show_menu()


func _resume() -> void:
	session.hold_resume = false
	session.start()
	_show_hud()


## Write the ride's .fit to ~/Downloads/bikefree2/. Returns the path.
func _export_fit(ride: Dictionary) -> String:
	var folder := OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS).path_join("bikefree2")
	DirAccess.make_dir_recursive_absolute(folder)
	var path := folder.path_join(Recorder.fit_filename(ride))
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		_say("Couldn't write %s" % path, "error")
		return ""
	f.store_buffer(Recorder.ride_to_fit(ride, Time.get_time_zone_from_system().bias * 60))
	f.close()
	return path


func _recover_ride() -> void:
	var cur := store.get_current()
	if cur.is_empty():
		return
	cur.profile_id = profiles.active().id
	store.save_finished_ride(cur)
	_say("Recovered the last ride. FIT file: " + _export_fit(cur), "ok")
	_recover.visible = false
	_fill_rides()


func _process(delta: float) -> void:
	if world != null and scenery != null:
		var r: RideRoute = session.route if session.mode == "route" and session.route != null and session.route.source.get("map") == "cny" else scenery
		var pos := session.route_pos() if r == session.route else fposmod(session.distance_m, scenery.total)
		world.update_ride(r, pos, session.speed_mps, delta)
	if _hud.visible:
		_update_hud()
		if session.running:
			_snapshot_left -= delta
			if _snapshot_left <= 0.0:
				_snapshot_left = SNAPSHOT_S
				store.save_current(session.recorder.snapshot(session.ride_meta()))


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed) or not _hud.visible:
		return
	match event.keycode:
		KEY_RIGHT, KEY_EQUAL:
			session.shift(1)
		KEY_LEFT, KEY_MINUS:
			session.shift(-1)
		KEY_UP:
			session.up_down(1)
		KEY_DOWN:
			session.up_down(-1)
		KEY_SPACE:
			session.toggle()
		KEY_L:
			session.lap()
		KEY_TAB:
			session.skip_segment()
		KEY_ESCAPE:
			_finish_ride()
		_:
			return
	get_viewport().set_input_as_handled()


# --- units ----------------------------------------------------------------------------------------

func _metric() -> bool:
	return settings.get("units", "imperial") == "metric"


func _speed(mps: float) -> String:
	return "%.1f km/h" % (mps * 3.6) if _metric() else "%.1f mph" % (mps * 3.6 * Settings.MI_PER_KM)


func _dist(m: float) -> String:
	return "%.2f km" % (m / 1000.0) if _metric() else "%.2f mi" % (m / 1000.0 * Settings.MI_PER_KM)


func _height(m: float) -> String:
	return "%d m" % roundi(m) if _metric() else "%d ft" % roundi(m * 3.28084)


func _clock(s: float) -> String:
	var t := int(s)
	return "%d:%02d:%02d" % [t / 3600, (t / 60) % 60, t % 60] if t >= 3600 else "%d:%02d" % [t / 60, t % 60]


func _weight_kg() -> float:
	var v: float = _labels.weight.value
	return v if _metric() else v * Settings.KG_PER_LB


# --- HUD ----------------------------------------------------------------------------------------

func _update_hud() -> void:
	var s := session
	_labels.power.text = "%d" % roundi(s.power3s())
	_labels.cadence.text = "%d" % roundi(s.cadence)
	_labels.speed.text = _speed(s.speed_mps)
	_labels.hr.text = "%d" % s.hr if s.hr > 0 else "–"
	_labels.time.text = _clock(s.moving_s)
	_labels.distance.text = _dist(s.distance_m)
	_labels.climb.text = _height(s.elev_gain_m)
	_labels.gear.text = "%d / %d" % [s.gear, s.gear_count()]
	_labels.grade.text = "%.1f %%" % s.grade_pct()
	var tgt: Dictionary = s.target
	_labels.target.text = "–" if tgt.is_empty() else ("%s %d W" % [tgt.mode, tgt.value] if tgt.mode == "ERG" else "SIM %.1f %%" % tgt.value)
	var state := "Riding" if s.running else ("Paused — pedal to resume" if s.auto_paused else ("Pedal to start" if not s.has_ride() else "Paused"))
	var line := ""
	_bar.visible = false
	if s.mode == "workout" and not s.workout.is_empty():
		var seg := s.segment()
		if s.workout_done:
			line = "%s — done. Shifting is back to normal." % s.workout.name
		elif not seg.is_empty():
			var left: float = seg.start + seg.duration - s.workout_t
			var wt := s.workout_target()
			line = "%s  ·  %s  ·  %s left  ·  %s" % [s.workout.name, seg.label, _clock(left), ("%d W" % wt) if wt >= 0 else "free: shift"]
			if s.workout_bias != 1.0:
				line += "  ·  intensity %d %%" % roundi(s.workout_bias * 100)
			_bar.visible = true
			_bar.value = s.workout_t / s.workout.duration * 100.0
	elif s.mode == "route" and s.route != null:
		line = "%s  ·  lap %d  ·  %s to go  ·  %s still to climb" % [s.route.name, s.route_lap(), _dist(s.route_lap_to_go()), _height(s.route.ascent_remaining(s.route_pos()))]
		_bar.visible = true
		_bar.value = fmod(s.route_ridden(), s.route.total) / s.route.total * 100.0
	else:
		line = "Free ride  ·  ↑ ↓ change the grade"
	_labels.line.text = "%s   ·   %s" % [state, line]


# --- UI ------------------------------------------------------------------------------------------

func _show_menu() -> void:
	_menu.visible = true
	_hud.visible = false
	_summary.visible = false
	_fill_rides()
	_refresh_devices()


func _show_hud() -> void:
	_menu.visible = false
	_hud.visible = true
	_summary.visible = false


func _show_summary() -> void:
	_summary.visible = true
	var r := session.recorder.snapshot(session.ride_meta())
	var s: Dictionary = r.get("summary", {})
	var text := "[b]%s[/b]\n\n" % session.ride_meta().name
	if not s.is_empty():
		text += "Time  %s\nDistance  %s\nClimb  %s\nAverage power  %d W   (normalised %d W)\nAverage cadence  %d rpm\n" % [
			_clock(s.timer_s), _dist(s.distance_m), _height(s.ascent_m), roundi(s.avg_power), roundi(s.np), roundi(s.avg_cadence)]
		if s.avg_hr != null:
			text += "Average heart rate  %d bpm\n" % roundi(s.avg_hr)
		text += "Work  %d kJ\n" % roundi(s.kj)
	_labels.summary.text = text


func _fill_rides() -> void:
	for c in _rides_box.get_children():
		c.queue_free()
	var rides := store.list_rides().slice(0, 6)
	if rides.is_empty():
		var l := Label.new()
		l.text = "No rides yet."
		l.modulate = Color(1, 1, 1, 0.6)
		_rides_box.add_child(l)
	for r in rides:
		var row := HBoxContainer.new()
		var l := Label.new()
		var d := Time.get_datetime_dict_from_unix_time(int(r.started_at / 1000.0) + Time.get_time_zone_from_system().bias * 60)
		l.text = "%d/%d  %s  ·  %s  ·  %s" % [d.month, d.day, r.get("name", "Ride"), _dist(r.summary.distance_m), _clock(r.summary.timer_s)]
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(l)
		var b := Button.new()
		b.text = "Export .fit"
		var id = r.id
		b.pressed.connect(func() -> void: _say("FIT file: " + _export_fit(store.get_ride(id)), "ok"))
		row.add_child(b)
		_rides_box.add_child(row)


func _say(text: String, level := "info") -> void:
	if _log == null:
		return
	var colours := {"error": "#ff8a80", "warn": "#ffd27f", "ok": "#a5e3b0", "debug": "#9aa5b1"}
	if level == "debug":
		return
	_log.append_text("[color=%s]%s  %s[/color]\n" % [colours.get(level, "#e6e6e6"), Time.get_time_string_from_system(), text])


func _panel(parent: Control) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = BG
	sb.set_corner_radius_all(10)
	sb.set_content_margin_all(16)
	p.add_theme_stylebox_override("panel", sb)
	parent.add_child(p)
	return p


func _label(parent: Node, text: String, size := 16, colour := Color.WHITE) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", colour)
	parent.add_child(l)
	return l


func _row(parent: Node, title: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	parent.add_child(row)
	var l := _label(row, title, 16, Color(1, 1, 1, 0.75))
	l.custom_minimum_size.x = 150
	return row


func _option(parent: Node, items: Array, selected := 0) -> OptionButton:
	var o := OptionButton.new()
	for it in items:
		o.add_item(it)
	o.select(selected)
	o.custom_minimum_size.x = 260
	parent.add_child(o)
	return o


func _build_ui() -> void:
	_ui = CanvasLayer.new()
	_ui.name = "UI"
	add_child(_ui)
	_build_menu()
	_build_hud()
	_build_summary()


func _build_menu() -> void:
	_menu = Control.new()
	_menu.set_anchors_preset(Control.PRESET_FULL_RECT)
	_ui.add_child(_menu)
	var p := _panel(_menu)
	p.position = Vector2(40, 40)
	p.custom_minimum_size = Vector2(640, 0)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	p.add_child(v)
	_label(v, "bikefree2", 34, ACCENT)
	_status = _label(v, "", 15, Color(1, 1, 1, 0.8))

	_label(v, "Devices", 20)
	for kind in ["trainer", "hr", "ride"]:
		var row := _row(v, {trainer = "Smart trainer", hr = "Heart rate", ride = "Zwift Ride"}[kind])
		var o := OptionButton.new()
		o.custom_minimum_size.x = 260
		row.add_child(o)
		_pickers[kind] = o
		var b := Button.new()
		b.text = "Connect"
		b.pressed.connect(_connect_kind.bind(kind))
		row.add_child(b)
		_labels["connect_" + kind] = b
	var drow := _row(v, "")
	var scan := Button.new()
	scan.text = "Scan"
	scan.pressed.connect(func() -> void: hub.scan(10.0))
	drow.add_child(scan)
	var demo_btn := CheckButton.new()
	demo_btn.text = "Demo trainer (no bike)"
	demo_btn.toggled.connect(_use_demo)
	drow.add_child(demo_btn)
	_labels.demo = demo_btn

	_label(v, "Ride", 20)
	_choices = [{label = "Free ride (Howlett Hill scenery)", kind = "free", id = ""}]
	for pr in graph.presets():
		if pr.id == world.world.get("preset", ""):
			_choices.append({label = "Route: %s, CNY · %.1f km, %d m climb" % [pr.name, pr.lengthM / 1000.0, pr.climbM], kind = "route", id = pr.id})
	_choices.append({label = "Route: Demo hills (GPX)", kind = "gpx", id = "res://routes/demo-hills.gpx"})
	for b in Workout.BUILT_IN:
		var w := Workout.built_in(b.id)
		_choices.append({label = "Workout: %s · %d min" % [w.name, roundi(w.duration / 60.0)], kind = "workout", id = b.id})
	var rrow := _row(v, "What to ride")
	_ride_pick = _option(rrow, _choices.map(func(c) -> String: return c.label), 1 if _choices.size() > 1 else 0)
	_ride_pick.custom_minimum_size.x = 420

	var srow := _row(v, "Shifting")
	_pickers.shift = _option(srow, ["ERG (virtual gears)", "SIM (trainer grade)"], 0 if settings.shift_mode == "erg" else 1)
	var hrow := _row(v, "Hill feel")
	_pickers.hill = _option(hrow, BikePhysics.HILL_FEEL_OPTIONS.map(func(x) -> String: return "%d %%" % x), maxi(0, BikePhysics.HILL_FEEL_OPTIONS.find(int(settings.hill_feel))))
	var urow := _row(v, "Units")
	_pickers.units = _option(urow, ["Miles, pounds", "Kilometres, kilograms"], 1 if _metric() else 0)
	var wrow := _row(v, "Weight / FTP")
	var weight := SpinBox.new()
	weight.min_value = 30
	weight.max_value = 600
	weight.step = 1
	weight.value = roundf(settings.rider_kg if _metric() else settings.rider_kg / Settings.KG_PER_LB)
	weight.suffix = "kg" if _metric() else "lb"
	weight.custom_minimum_size.x = 120
	wrow.add_child(weight)
	_labels.weight = weight
	var ftp := SpinBox.new()
	ftp.min_value = 50
	ftp.max_value = 600
	ftp.value = settings.ftp
	ftp.suffix = "W FTP"
	ftp.custom_minimum_size.x = 140
	wrow.add_child(ftp)
	_labels.ftp = ftp
	_pickers.units.item_selected.connect(func(i: int) -> void:
		var kg := _weight_kg()
		settings.units = "metric" if i == 1 else "imperial"
		weight.suffix = "kg" if i == 1 else "lb"
		weight.value = roundf(kg if i == 1 else kg / Settings.KG_PER_LB))

	var go := Button.new()
	go.text = "Ride"
	go.add_theme_font_size_override("font_size", 22)
	go.custom_minimum_size = Vector2(0, 48)
	go.pressed.connect(_start_ride)
	v.add_child(go)
	_recover = Button.new()
	_recover.text = "Recover the last ride (it didn't finish)"
	_recover.visible = false
	_recover.pressed.connect(_recover_ride)
	v.add_child(_recover)

	_label(v, "Recent rides", 20)
	_rides_box = VBoxContainer.new()
	v.add_child(_rides_box)

	var lp := _panel(_menu)
	lp.position = Vector2(720, 40)
	lp.custom_minimum_size = Vector2(660, 300)
	_log = RichTextLabel.new()
	_log.bbcode_enabled = true
	_log.scroll_following = true
	_log.custom_minimum_size = Vector2(620, 280)
	lp.add_child(_log)
	var attr := _label(_menu, world.attribution(), 12, Color(1, 1, 1, 0.7))
	attr.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_MINSIZE, 12)


func _tile(parent: Node, key: String, unit: String) -> void:
	var p := _panel(parent)
	p.custom_minimum_size = Vector2(128, 0)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 0)
	p.add_child(v)
	_labels[key] = _label(v, "–", 34)
	_label(v, unit, 13, Color(1, 1, 1, 0.65))


func _build_hud() -> void:
	_hud = Control.new()
	_hud.set_anchors_preset(Control.PRESET_FULL_RECT)
	_hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ui.add_child(_hud)
	var top := HBoxContainer.new()
	top.position = Vector2(20, 18)
	top.add_theme_constant_override("separation", 10)
	_hud.add_child(top)
	_tile(top, "power", "watts (3 s)")
	_tile(top, "cadence", "rpm")
	_tile(top, "hr", "bpm")
	_tile(top, "speed", "speed")
	var right := HBoxContainer.new()
	right.add_theme_constant_override("separation", 10)
	right.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT, Control.PRESET_MODE_MINSIZE, 18)
	right.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_hud.add_child(right)
	_tile(right, "time", "time")
	_tile(right, "distance", "distance")
	_tile(right, "climb", "climbed")
	var bottom := _panel(_hud)
	bottom.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE, Control.PRESET_MODE_MINSIZE, 16)
	bottom.grow_vertical = Control.GROW_DIRECTION_BEGIN
	var bv := VBoxContainer.new()
	bottom.add_child(bv)
	var stats := HBoxContainer.new()
	stats.add_theme_constant_override("separation", 30)
	bv.add_child(stats)
	for k in [["gear", "Gear"], ["grade", "Grade"], ["target", "Trainer"]]:
		var h := HBoxContainer.new()
		_label(h, k[1], 15, Color(1, 1, 1, 0.65))
		_labels[k[0]] = _label(h, "–", 20)
		stats.add_child(h)
	_labels.line = _label(bv, "", 16)
	_bar = ProgressBar.new()
	_bar.custom_minimum_size.y = 8
	_bar.show_percentage = false
	bv.add_child(_bar)
	_label(bv, "← → shift   ↑ ↓ grade / intensity   Space pause   L lap   Tab next step   Esc finish   I frame budget", 12, Color(1, 1, 1, 0.55))


func _build_summary() -> void:
	_summary = Control.new()
	_summary.set_anchors_preset(Control.PRESET_FULL_RECT)
	_ui.add_child(_summary)
	var p := _panel(_summary)
	p.set_anchors_and_offsets_preset(Control.PRESET_CENTER, Control.PRESET_MODE_MINSIZE)
	p.custom_minimum_size = Vector2(520, 0)
	p.position = Vector2(460, 200)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 12)
	p.add_child(v)
	var rt := RichTextLabel.new()
	rt.bbcode_enabled = true
	rt.fit_content = true
	rt.custom_minimum_size = Vector2(480, 220)
	rt.add_theme_font_size_override("normal_font_size", 18)
	rt.add_theme_font_size_override("bold_font_size", 24)
	v.add_child(rt)
	_labels.summary = rt
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	v.add_child(row)
	for b in [["Save and export .fit", _save_and_export], ["Keep riding", _resume], ["Discard", _discard]]:
		var btn := Button.new()
		btn.text = b[0]
		btn.custom_minimum_size.y = 40
		btn.pressed.connect(b[1])
		row.add_child(btn)
