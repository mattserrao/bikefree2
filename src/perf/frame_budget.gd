extends Node
## Frame budget: holds the 60 fps target and shows whether we're inside it.
##
## Autoloaded as FrameBudget. It
##  - turns on MetalFX temporal upscaling (with its temporal anti-aliasing) when the Metal driver
##    is active, rendering 3D below native resolution;
##  - keeps the last 10 s of frame times and draws an overlay with the I key (as in bikefree);
##  - prints a one-line summary of the stretch when the overlay closes, so a test ride leaves numbers.
##
## Budgets come from bikefree (PLAN.md): 60 fps, no frame over 25 ms, 600 draw calls, 2M triangles.

const TARGET_FPS := 60
const FRAME_MS := 1000.0 / TARGET_FPS
const WORST_MS := 25.0
const MAX_DRAW_CALLS := 600
const MAX_TRIANGLES := 2_000_000
const WINDOW_S := 10.0
## 3D render scale under MetalFX. 0.75 of a 2560x1664 Air panel is 1920x1248.
const METALFX_SCALE := 0.75

var upscaler := "native"
var _times: PackedFloat32Array = []   # frame times (ms) in the window
var _stretch := {"frames": 0, "over": 0, "worst": 0.0, "sum": 0.0, "peak_calls": 0, "peak_tris": 0}
var _layer: CanvasLayer
var _label: Label


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_apply_upscaler()
	_build_overlay()


func _apply_upscaler() -> void:
	var driver := RenderingServer.get_current_rendering_driver_name()
	var vp := get_viewport()
	if driver == "metal":
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_METALFX_TEMPORAL
		vp.scaling_3d_scale = METALFX_SCALE
		upscaler = "MetalFX temporal %d%%" % int(METALFX_SCALE * 100)
	else:
		upscaler = "native (%s)" % driver


func _process(delta: float) -> void:
	var ms := delta * 1000.0
	_times.append(ms)
	var keep := int(WINDOW_S * TARGET_FPS)
	if _times.size() > keep:
		_times = _times.slice(_times.size() - keep)
	if _layer.visible:
		_track(ms)
		_label.text = _overlay_text()
		_label.modulate = _status_colour()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_I:
		_layer.visible = not _layer.visible
		if _layer.visible:
			_reset_stretch()
		else:
			print(summary_line())


## Median, 95th percentile and worst frame (ms) in the last 10 s.
func frame_stats() -> Dictionary:
	if _times.is_empty():
		return {"median": 0.0, "p95": 0.0, "worst": 0.0, "fps": 0.0}
	var s := _times.duplicate()
	s.sort()
	var n := s.size()
	var total := 0.0
	for t in s:
		total += t
	return {
		"median": s[n / 2],
		"p95": s[min(n - 1, int(n * 0.95))],
		"worst": s[n - 1],
		"fps": 1000.0 * n / total if total > 0.0 else 0.0,
	}


func draw_calls() -> int:
	return RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)


func triangles() -> int:
	return RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)


func summary_line() -> String:
	var f: int = _stretch.frames
	var avg_fps: float = 1000.0 * f / _stretch.sum if _stretch.sum > 0.0 else 0.0
	return "[perf] %d frames, avg %.1f fps, %d over %d ms, worst %.1f ms, peak %d draw calls / %d triangles, %s" % [
		f, avg_fps, _stretch.over, int(WORST_MS), _stretch.worst, _stretch.peak_calls, _stretch.peak_tris, upscaler]


func _track(ms: float) -> void:
	_stretch.frames += 1
	_stretch.sum += ms
	if ms > WORST_MS:
		_stretch.over += 1
	_stretch.worst = max(_stretch.worst, ms)
	_stretch.peak_calls = max(_stretch.peak_calls, draw_calls())
	_stretch.peak_tris = max(_stretch.peak_tris, triangles())


func _reset_stretch() -> void:
	_stretch = {"frames": 0, "over": 0, "worst": 0.0, "sum": 0.0, "peak_calls": 0, "peak_tris": 0}


func _overlay_text() -> String:
	var st := frame_stats()
	return "%.0f fps   frame %.1f / p95 %.1f / worst %.1f ms (budget %.1f, max %d)\ndraw calls %d / %d   triangles %.2fM / %.1fM\n%s · %s" % [
		st.fps, st.median, st.p95, st.worst, FRAME_MS, int(WORST_MS),
		draw_calls(), MAX_DRAW_CALLS, triangles() / 1e6, MAX_TRIANGLES / 1e6,
		upscaler, Engine.get_version_info().string]


## Green inside budget, amber over, red at 1.5x over (bikefree's colours).
func _status_colour() -> Color:
	var st := frame_stats()
	var ratio: float = max(st.p95 / FRAME_MS, max(float(draw_calls()) / MAX_DRAW_CALLS, float(triangles()) / MAX_TRIANGLES))
	if st.worst > WORST_MS * 1.5 or ratio > 1.5:
		return Color(1.0, 0.45, 0.4)
	if st.worst > WORST_MS or ratio > 1.0:
		return Color(1.0, 0.78, 0.3)
	return Color(0.7, 1.0, 0.75)


func _build_overlay() -> void:
	_layer = CanvasLayer.new()
	_layer.layer = 100
	_layer.visible = false
	add_child(_layer)
	var panel := PanelContainer.new()
	panel.position = Vector2(12, 12)
	_layer.add_child(panel)
	_label = Label.new()
	_label.add_theme_font_size_override("font_size", 14)
	panel.add_child(_label)
