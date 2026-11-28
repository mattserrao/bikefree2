extends Control
## Build step 1: the Bluetooth spike (PLAN.md).
##
## Scan, connect a smart trainer, show live power, cadence and speed, and set ERG watts or a SIM
## grade. Gate: it works on the M4 Air, as an exported ad-hoc-signed app, with the macOS
## Bluetooth permission prompt. Press I for the frame-budget overlay.

var trainer: Trainer
var _devices := {}            # address -> info
var _status: Label
var _list: ItemList
var _connect_btn: Button
var _power: Label
var _cadence: Label
var _speed: Label
var _control: Label
var _erg: HSlider
var _erg_value: Label
var _grade: SpinBox
var _log: RichTextLabel


func _ready() -> void:
	_build_ui()
	trainer = Trainer.new()
	trainer.name = "Trainer"
	add_child(trainer)
	trainer.status_changed.connect(_on_status)
	trainer.device_found.connect(_on_device_found)
	trainer.data_changed.connect(_on_data)
	trainer.log_line.connect(_on_log)
	if Trainer.ble_available():
		trainer.start_ble()
	else:
		_on_status("off")
		_on_log("GDBLE isn't installed. In Terminal, run tools/install_addons.sh in the project folder, then reopen the project in Godot.", "error")


func _on_status(state: String) -> void:
	var words := {
		"off": "Bluetooth off", "initialising": "Starting Bluetooth…", "ready": "Ready — press Scan",
		"scanning": "Scanning…", "connecting": "Connecting…", "discovering": "Reading services…",
		"connected": "Connected to %s" % trainer.device_name, "reconnecting": "Reconnecting…",
	}
	_status.text = words.get(state, state)
	_control.text = "Trainer control: %s" % ("yes" if trainer.has_control else "not yet (taken on first ERG/SIM)")
	_connect_btn.disabled = state in ["connecting", "discovering"]


func _on_device_found(info: Dictionary) -> void:
	var address := String(info.get("address", ""))
	if address == "":
		return
	var known := _devices.has(address)
	_devices[address] = info
	if known:
		return
	var label := "%s   %s dBm%s" % [info.get("name", "?"), info.get("rssi", "?"), "   ★ trainer" if info.get("likely_trainer", false) else ""]
	var idx := _list.add_item(label)
	_list.set_item_metadata(idx, address)
	if info.get("likely_trainer", false):
		_list.move_item(idx, 0)


func _on_data(d: Dictionary) -> void:
	_power.text = "%d W" % int(d.get("power_w", 0))
	_cadence.text = "%d rpm" % int(round(d.get("cadence_rpm", 0.0)))
	_speed.text = "%.1f km/h" % d.get("speed_kph", 0.0)


func _on_log(text: String, level: String) -> void:
	var colours := {"error": "#ff8a80", "warn": "#ffd27f", "ok": "#a5e3b0", "debug": "#9aa5b1"}
	var time := Time.get_time_string_from_system()
	_log.append_text("[color=%s]%s  %s[/color]\n" % [colours.get(level, "#e6e6e6"), time, text])


func _connect_selected() -> void:
	var sel := _list.get_selected_items()
	if sel.is_empty():
		_on_log("Pick a device in the list first.", "warn")
		return
	trainer.connect_to(String(_list.get_item_metadata(sel[0])))


func _build_ui() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var bg := ColorRect.new()
	bg.color = Color(0.09, 0.11, 0.13)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 28)
	add_child(margin)
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 28)
	margin.add_child(cols)

	# Left: devices
	var left := VBoxContainer.new()
	left.custom_minimum_size.x = 420
	left.add_theme_constant_override("separation", 10)
	cols.add_child(left)
	left.add_child(_title("bikefree2 · Bluetooth spike"))
	_status = Label.new()
	left.add_child(_status)
	var row := HBoxContainer.new()
	left.add_child(row)
	var scan_btn := Button.new()
	scan_btn.text = "Scan"
	scan_btn.pressed.connect(func() -> void: trainer.scan())
	row.add_child(scan_btn)
	_connect_btn = Button.new()
	_connect_btn.text = "Connect"
	_connect_btn.pressed.connect(_connect_selected)
	row.add_child(_connect_btn)
	var disc_btn := Button.new()
	disc_btn.text = "Disconnect"
	disc_btn.pressed.connect(func() -> void: trainer.disconnect_trainer())
	row.add_child(disc_btn)
	_list = ItemList.new()
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.item_activated.connect(func(_i: int) -> void: _connect_selected())
	left.add_child(_list)
	var hint := Label.new()
	hint.text = "Quit Zwift, Zwift Companion and the Wahoo app first,\nso they don't hold the trainer. Press I for the frame budget."
	hint.modulate = Color(1, 1, 1, 0.6)
	left.add_child(hint)

	# Right: live data, control, log
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_theme_constant_override("separation", 14)
	cols.add_child(right)
	var tiles := HBoxContainer.new()
	tiles.add_theme_constant_override("separation", 18)
	right.add_child(tiles)
	_power = _tile(tiles, "Power", "– W")
	_cadence = _tile(tiles, "Cadence", "– rpm")
	_speed = _tile(tiles, "Speed", "– km/h")
	_control = Label.new()
	right.add_child(_control)

	var erg_row := HBoxContainer.new()
	right.add_child(erg_row)
	erg_row.add_child(_caption("ERG target"))
	_erg = HSlider.new()
	_erg.min_value = 50
	_erg.max_value = 400
	_erg.step = 5
	_erg.value = 150
	_erg.custom_minimum_size.x = 320
	erg_row.add_child(_erg)
	_erg_value = Label.new()
	_erg_value.text = "150 W"
	_erg.value_changed.connect(func(v: float) -> void: _erg_value.text = "%d W" % int(v))
	erg_row.add_child(_erg_value)
	var erg_btn := Button.new()
	erg_btn.text = "Set ERG"
	erg_btn.pressed.connect(func() -> void: trainer.set_erg_watts(_erg.value))
	erg_row.add_child(erg_btn)

	var sim_row := HBoxContainer.new()
	right.add_child(sim_row)
	sim_row.add_child(_caption("SIM grade %"))
	_grade = SpinBox.new()
	_grade.min_value = -10
	_grade.max_value = 20
	_grade.step = 0.5
	_grade.value = 2
	sim_row.add_child(_grade)
	var sim_btn := Button.new()
	sim_btn.text = "Set grade"
	sim_btn.pressed.connect(func() -> void: trainer.set_grade(_grade.value))
	sim_row.add_child(sim_btn)

	_log = RichTextLabel.new()
	_log.bbcode_enabled = true
	_log.scroll_following = true
	_log.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right.add_child(_log)


func _title(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", 24)
	return l


func _caption(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.custom_minimum_size.x = 110
	return l


func _tile(parent: Control, caption: String, value: String) -> Label:
	var box := PanelContainer.new()
	box.custom_minimum_size = Vector2(200, 110)
	parent.add_child(box)
	var v := VBoxContainer.new()
	box.add_child(v)
	var c := Label.new()
	c.text = caption
	c.modulate = Color(1, 1, 1, 0.6)
	v.add_child(c)
	var l := Label.new()
	l.text = value
	l.add_theme_font_size_override("font_size", 40)
	v.add_child(l)
	return l
