extends RefCounted
## The benchmark's report: per-second CSV rows and the verdict against the frame budget.


func test_report_and_verdict(t) -> void:
	var b := Bench.new()
	b.folder = ProjectSettings.globalize_path("user://test-bench")
	b.start(0.05, "test")   # 3 s
	for i in 200:
		b._process(1.0 / 60.0)
	t.ok(b._done, "stops after its time")
	var report := b.stop()
	t.eq(report, "", "stop() twice writes once")
	var txt := FileAccess.get_file_as_string(b._path + ".txt")
	t.ok(txt.contains("PASS:"), "steady 60 fps passes:\n" + txt)
	var rows := FileAccess.get_file_as_string(b._path + ".csv").strip_edges().split("\n")
	t.ok(rows.size() >= 3, "a row a second (%d lines)" % rows.size())
	b.free()


func test_a_long_frame_fails(t) -> void:
	var b := Bench.new()
	b.folder = ProjectSettings.globalize_path("user://test-bench")
	b.start(1.0, "test")
	for i in 120:
		b._process(1.0 / 60.0)
	b._process(0.03)
	var txt := b.stop()
	t.ok(txt.contains("FAIL:") and txt.contains("frames over 25 ms: 1"), txt)
	b.free()
