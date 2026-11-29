class_name Bench
extends Node
## The 60 fps check as one run: every frame's time, draw calls and triangles, written each second to a
## CSV and summed up at the end against the budget (16.7 ms frames, none over 25 ms, < 600 draw calls,
## < 2M triangles), with the frame rate per 5 minutes so a fanless Air slowing down as it warms shows.
## Files go to ~/Downloads/bikefree2/bench-<date>.csv and .txt.

signal finished(report: String)

var duration_s := 600.0
var label := ""
var folder := ""
var _t := 0.0
var _frames := 0
var _over_budget := 0       ## frames over 25 ms
var _over_frame := 0        ## frames over 16.7 ms × 1.2 (missed vsync)
var _times := PackedFloat32Array()
var _sec := {n = 0, sum = 0.0, worst = 0.0, draws = 0, tris = 0}
var _peak_draws := 0
var _peak_tris := 0
var _blocks: Array = []     ## [frames, seconds] per 5 minutes
var _block := [0, 0.0]
var _csv: FileAccess
var _path := ""
var _done := false


func start(minutes: float, what: String) -> void:
	duration_s = minutes * 60.0
	label = what
	if folder == "":
		folder = OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS).path_join("bikefree2")
	DirAccess.make_dir_recursive_absolute(folder)
	var d := Time.get_datetime_dict_from_system()
	_path = folder.path_join("bench-%04d%02d%02d-%02d%02d" % [d.year, d.month, d.day, d.hour, d.minute])
	_csv = FileAccess.open(_path + ".csv", FileAccess.WRITE)
	_csv.store_line("second,fps,mean_ms,worst_ms,draw_calls,triangles")


func _process(delta: float) -> void:
	if _done or _csv == null:
		return
	var ms := delta * 1000.0
	_t += delta
	_frames += 1
	_times.append(ms)
	if ms > FrameBudget.WORST_MS:
		_over_budget += 1
	if ms > FrameBudget.FRAME_MS * 1.2:
		_over_frame += 1
	var draws := int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))
	var tris := int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME))
	_peak_draws = maxi(_peak_draws, draws)
	_peak_tris = maxi(_peak_tris, tris)
	_sec.n += 1
	_sec.sum += ms
	_sec.worst = maxf(_sec.worst, ms)
	_sec.draws = maxi(_sec.draws, draws)
	_sec.tris = maxi(_sec.tris, tris)
	_block[0] += 1
	_block[1] += delta
	if _sec.sum >= 1000.0:
		_csv.store_line("%d,%.1f,%.2f,%.1f,%d,%d" % [roundi(_t), _sec.n * 1000.0 / _sec.sum, _sec.sum / _sec.n, _sec.worst, _sec.draws, _sec.tris])
		_sec = {n = 0, sum = 0.0, worst = 0.0, draws = 0, tris = 0}
	if _block[1] >= 300.0:
		_blocks.append(_block)
		_block = [0, 0.0]
	if _t >= duration_s:
		stop()


## End now and write the summary. Returns its text.
func stop() -> String:
	if _done:
		return ""
	_done = true
	if _block[1] > 10.0:
		_blocks.append(_block)
	var sorted := _times.duplicate()
	sorted.sort()
	var p99 := sorted[int(sorted.size() * 0.99)] if sorted.size() > 0 else 0.0
	var mean := _t / maxf(1.0, _frames) * 1000.0
	var ok := _over_budget == 0 and mean <= FrameBudget.FRAME_MS * 1.02 and _peak_draws < FrameBudget.MAX_DRAW_CALLS and _peak_tris < FrameBudget.MAX_TRIANGLES
	var lines := PackedStringArray([
		"bikefree2 benchmark: %s" % label,
		"%s · %s · %s" % [OS.get_model_name(), RenderingServer.get_video_adapter_name(), Time.get_datetime_string_from_system()],
		"",
		"%s: %d frames in %.0f s, mean %.2f ms (%.1f fps), 99th percentile %.1f ms" % ["PASS" if ok else "FAIL", _frames, _t, mean, 1000.0 / mean, p99],
		"frames over 25 ms: %d (budget 0) · frames over 20 ms: %d" % [_over_budget, _over_frame],
		"peak draw calls %d (budget 600) · peak triangles %d (budget 2,000,000)" % [_peak_draws, _peak_tris],
		"",
		"fps per 5 minutes (a fanless Air slows as it warms):",
	])
	for i in _blocks.size():
		lines.append("  %3d–%3d min: %.1f fps" % [i * 5, i * 5 + 5, _blocks[i][0] / maxf(0.001, _blocks[i][1])])
	lines.append("")
	lines.append("Per second: " + _path + ".csv")
	var text := "\n".join(lines)
	if _csv != null:
		_csv.close()
	var f := FileAccess.open(_path + ".txt", FileAccess.WRITE)
	if f != null:
		f.store_string(text + "\n")
	print(text)
	finished.emit(text)
	return text
