extends SceneTree
## Minimal headless test runner (no plugin needed).
##
##   godot --headless --path . --script res://tests/run_tests.gd
##
## Runs every test_* method in every tests/test_*.gd file; exits 1 on any failure.

var _failures := 0
var _checks := 0
var _current := ""


func _init() -> void:
	var dir := DirAccess.open("res://tests")
	var files := Array(dir.get_files()).filter(func(f: String) -> bool: return f.begins_with("test_") and f.ends_with(".gd"))
	files.sort()
	var tests := 0
	for f in files:
		var script: GDScript = load("res://tests/" + f)
		if script == null or not script.can_instantiate():
			_failures += 1
			printerr("FAIL %s: does not load (parse error above)" % f)
			continue
		var suite = script.new()
		for m in suite.get_method_list():
			var method: String = m.name
			if not method.begins_with("test_"):
				continue
			tests += 1
			_current = "%s::%s" % [f.get_basename(), method]
			if OS.get_environment("TEST_VERBOSE") != "":
				printerr(_current)
			suite.call(method, self)
	print("%d tests, %d checks, %d failures" % [tests, _checks, _failures])
	quit(1 if _failures > 0 else 0)


func ok(cond: bool, what := "") -> void:
	_checks += 1
	if not cond:
		_failures += 1
		printerr("FAIL %s: %s" % [_current, what])


func eq(actual, expected, what := "") -> void:
	_checks += 1
	if typeof(actual) != typeof(expected) or actual != expected:
		_failures += 1
		printerr("FAIL %s: %s\n  expected %s (%s)\n  got      %s (%s)" % [
			_current, what, var_to_str(expected), type_string(typeof(expected)), var_to_str(actual), type_string(typeof(actual))])


func near(actual: float, expected: float, tol: float, what := "") -> void:
	_checks += 1
	if not (absf(actual - expected) <= tol):
		_failures += 1
		printerr("FAIL %s: %s\n  expected %s ± %s\n  got      %s" % [_current, what, expected, tol, actual])
