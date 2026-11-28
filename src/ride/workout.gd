class_name Workout
extends RefCounted
## Structured workouts: .zwo (Zwift), .erg (watts) and .mrc (% FTP). Pure functions.
##
## A workout is {name, description, duration, segments: [{start, duration, from, to, unit, kind, label}]}
##   unit: "ftp" (fraction of FTP) or "w" (absolute watts)
##   kind: "erg" (the trainer holds the target) or "free" (normal shifting)
##
## Ported from bikefree js/workout.js at commit c5acdda. Tests: tests/test_workout.gd.


static func _attr(tag: String, attr_name: String) -> String:
	var m := RegEx.create_from_string("(?i)\\b%s\\s*=\\s*[\"']([^\"']*)[\"']" % attr_name).search(tag)
	return m.get_string(1) if m != null else ""


static func _num(tag: String, attr_name: String, def: float) -> float:
	var s := _attr(tag, attr_name)
	return s.to_float() if s.is_valid_float() else def


static func _finalize(wname: String, description: String, raw: Array) -> Dictionary:
	var t := 0.0
	var segments: Array[Dictionary] = []
	for s in raw:
		if not (s.duration > 0.0):
			continue
		var seg: Dictionary = s.duplicate()
		seg.start = t
		segments.append(seg)
		t += s.duration
	if segments.is_empty():
		return {error = "This workout has no steps"}
	return {name = wname if wname != "" else "Workout", description = description, segments = segments, duration = t}


static func _seg(dur: float, from: float, to: float, unit: String, kind: String, label: String) -> Dictionary:
	return {duration = dur, from = from, to = to, unit = unit, kind = kind, label = label}


## Parse a Zwift .zwo workout. Returns the workout, or {error}.
static func parse_zwo(text: String) -> Dictionary:
	var nm := RegEx.create_from_string("<name>([\\s\\S]*?)</name>").search(text)
	var dm := RegEx.create_from_string("<description>([\\s\\S]*?)</description>").search(text)
	var bm := RegEx.create_from_string("<workout>([\\s\\S]*?)</workout>").search(text)
	if bm == null:
		return {error = "No <workout> section found"}
	var raw: Array = []
	var re := RegEx.create_from_string("(?i)<(Warmup|Cooldown|SteadyState|Ramp|IntervalsT|FreeRide|MaxEffort|SolidState)\\b([^>]*?)(/>|>[\\s\\S]*?</\\1>)")
	for m in re.search_all(bm.get_string(1)):
		var type := m.get_string(1).to_lower()
		var tag := m.get_string(2)
		var dur := _num(tag, "Duration", 0.0)
		if type in ["warmup", "cooldown", "ramp"]:
			var lo := _num(tag, "PowerLow", _num(tag, "Power", 0.5))
			var hi := _num(tag, "PowerHigh", _num(tag, "Power", lo))
			var label := "Warm up" if type == "warmup" else "Cool down" if type == "cooldown" else "Ramp"
			raw.append(_seg(dur, lo, hi, "ftp", "erg", label))
		elif type in ["steadystate", "solidstate"]:
			var p := _num(tag, "Power", _num(tag, "PowerLow", 0.6))
			raw.append(_seg(dur, p, p, "ftp", "erg", "Steady"))
		elif type == "intervalst":
			var reps := maxi(1, roundi(_num(tag, "Repeat", 1.0)))
			var on := _num(tag, "OnDuration", 0.0)
			var off := _num(tag, "OffDuration", 0.0)
			var on_p := _num(tag, "OnPower", _num(tag, "PowerOnHigh", 1.0))
			var off_p := _num(tag, "OffPower", _num(tag, "PowerOffLow", 0.5))
			for i in range(1, reps + 1):
				raw.append(_seg(on, on_p, on_p, "ftp", "erg", "Interval %d/%d" % [i, reps]))
				raw.append(_seg(off, off_p, off_p, "ftp", "erg", "Recover %d/%d" % [i, reps]))
		else:
			raw.append(_seg(dur, 0.0, 0.0, "ftp", "free", "Max effort" if type == "maxeffort" else "Free ride"))
	return _finalize(nm.get_string(1).strip_edges() if nm != null else "", dm.get_string(1).strip_edges() if dm != null else "", raw)


## Parse .erg (MINUTES WATTS) or .mrc (MINUTES PERCENT). Returns the workout, or {error}.
static func parse_erg_mrc(text: String) -> Dictionary:
	var hm := RegEx.create_from_string("(?i)\\[COURSE HEADER\\]([\\s\\S]*?)\\[END COURSE HEADER\\]").search(text)
	var header := hm.get_string(1) if hm != null else ""
	var nm := RegEx.create_from_string("(?im)^\\s*(?:DESCRIPTION|FILE NAME)\\s*=\\s*(.+)$").search(header)
	var wname := nm.get_string(1).strip_edges() if nm != null else ""
	var um := RegEx.create_from_string("(?im)^\\s*MINUTES\\s+(\\w+)").search(header)
	var units := um.get_string(1).to_upper() if um != null else ""
	var percent := units == "PERCENT" or RegEx.create_from_string("(?i)\\.mrc\\b").search(wname) != null
	var dm := RegEx.create_from_string("(?i)\\[COURSE DATA\\]([\\s\\S]*?)\\[END COURSE DATA\\]").search(text)
	if dm == null:
		return {error = "No [COURSE DATA] section found"}
	var pts: Array = []
	for line in dm.get_string(1).strip_edges().split("\n"):
		var parts := line.strip_edges().split(" ", false)
		var tabbed: PackedStringArray = []
		for p in parts:
			tabbed.append_array(p.split("\t", false))
		if tabbed.size() < 2 or not tabbed[0].is_valid_float() or not tabbed[1].is_valid_float():
			continue
		pts.append([tabbed[0].to_float(), tabbed[1].to_float()])
	if pts.size() < 2:
		return {error = "Not enough data points"}
	var raw: Array = []
	for i in pts.size() - 1:
		var m0: float = pts[i][0]
		var v0: float = pts[i][1]
		var m1: float = pts[i + 1][0]
		var v1: float = pts[i + 1][1]
		var dur := (m1 - m0) * 60.0
		if dur <= 0.0:
			continue
		var label := "Steady" if v0 == v1 else "Ramp"
		if percent:
			raw.append(_seg(dur, v0 / 100.0, v1 / 100.0, "ftp", "erg", label))
		else:
			raw.append(_seg(dur, v0, v1, "w", "erg", label))
	return _finalize(wname, "", raw)


## Parse any supported workout file. Returns the workout, or {error}.
static func parse(text: String, filename := "") -> Dictionary:
	if RegEx.create_from_string("(?i)<workout_file|<workout>").search(text) != null:
		return parse_zwo(text)
	if RegEx.create_from_string("(?i)\\[COURSE DATA\\]").search(text) != null:
		var w := parse_erg_mrc(text)
		if w.has("error"):
			return w
		if filename.to_lower().ends_with(".mrc") and w.segments[0].unit == "w":
			for s in w.segments:
				s.unit = "ftp"
				s.from /= 100.0
				s.to /= 100.0
		return w
	return {error = "Unrecognized workout file (expected .zwo, .erg or .mrc)"}


## The segment index at workout time t, or -1 once the workout is over.
static func segment_index_at(workout: Dictionary, t: float) -> int:
	var segs: Array = workout.segments
	if t >= workout.duration:
		return -1
	var lo := 0
	var hi := segs.size() - 1
	while lo < hi:
		var mid := (lo + hi + 1) >> 1
		if segs[mid].start <= t:
			lo = mid
		else:
			hi = mid - 1
	return lo


## FTP from a 20-minute test: 95 % of the average power.
static func ftp_from_twenty_minutes(avg_w: float) -> int:
	return roundi(avg_w * 0.95)


## Mark the 20-minute all-out segment of an FTP test workout.
static func mark_ftp_test(workout: Dictionary) -> Dictionary:
	for seg in workout.segments:
		if seg.kind == "free" and absf(seg.duration - 1200.0) < 1.0:
			seg.ftp_test = true
			seg.label = "FTP test · all-out"
			workout.ftp_test = true
			break
	return workout


## Target watts for a segment at time t (-1 for free segments or no segment).
static func target_watts(seg: Dictionary, t: float, ftp: float, bias := 1.0) -> int:
	if seg.is_empty() or seg.kind != "erg":
		return -1
	var f := clampf((t - seg.start) / seg.duration, 0.0, 1.0)
	var v: float = seg.from + (seg.to - seg.from) * f
	return int(BikePhysics.js_round((v * ftp if seg.unit == "ftp" else v) * bias))


## Intensity as a fraction of FTP (for zone colours).
static func seg_intensity(seg: Dictionary, ftp: float) -> float:
	var avg: float = (seg.from + seg.to) / 2.0
	return avg if seg.unit == "ftp" else avg / ftp


static func zone_color(pct: float) -> Color:
	if pct <= 0.0:
		return Color("#5b6275")
	if pct < 0.6:
		return Color("#7f8aa3")   # Z1
	if pct < 0.76:
		return Color("#3b8beb")   # Z2
	if pct < 0.9:
		return Color("#3ccf7a")   # Z3
	if pct < 1.05:
		return Color("#f2c14e")   # Z4
	if pct < 1.19:
		return Color("#ff7a1a")   # Z5
	return Color("#ff4d4d")       # Z6+


## The built-in workouts (bikefree's five), as {id, ftp_test, text}.
const BUILT_IN := [
	{id = "builtin-ftp-test-20", ftp_test = true, text = """<workout_file><name>FTP Test · 20 minutes</name>
<description>Warm up, three short openers, then ride 20 minutes as hard as you can hold steadily. Your new FTP is 95% of your 20-minute average power. Shift to pace yourself in the test: the trainer isn't in ERG.</description><workout>
<Warmup Duration="600" PowerLow="0.5" PowerHigh="0.75"/>
<SteadyState Duration="60" Power="0.95"/><SteadyState Duration="60" Power="0.5"/>
<SteadyState Duration="60" Power="0.95"/><SteadyState Duration="60" Power="0.5"/>
<SteadyState Duration="60" Power="0.95"/><SteadyState Duration="300" Power="0.55"/>
<FreeRide Duration="1200"/>
<Cooldown Duration="600" PowerLow="0.6" PowerHigh="0.4"/>
</workout></workout_file>"""},
	{id = "builtin-endurance-45", ftp_test = false, text = """<workout_file><name>Endurance 45</name>
<description>Steady zone 2 riding with a gentle build.</description><workout>
<Warmup Duration="600" PowerLow="0.45" PowerHigh="0.65"/>
<SteadyState Duration="900" Power="0.68"/>
<SteadyState Duration="600" Power="0.72"/>
<SteadyState Duration="300" Power="0.65"/>
<Cooldown Duration="300" PowerLow="0.6" PowerHigh="0.45"/>
</workout></workout_file>"""},
	{id = "builtin-sweetspot-3x10", ftp_test = false, text = """<workout_file><name>Sweet Spot 3×10</name>
<description>Three 10-minute blocks at 88–90% FTP.</description><workout>
<Warmup Duration="600" PowerLow="0.45" PowerHigh="0.75"/>
<SteadyState Duration="600" Power="0.89"/>
<SteadyState Duration="300" Power="0.55"/>
<SteadyState Duration="600" Power="0.89"/>
<SteadyState Duration="300" Power="0.55"/>
<SteadyState Duration="600" Power="0.89"/>
<Cooldown Duration="480" PowerLow="0.6" PowerHigh="0.4"/>
</workout></workout_file>"""},
	{id = "builtin-vo2-5x3", ftp_test = false, text = """<workout_file><name>VO2 Max 5×3</name>
<description>Five hard 3-minute efforts at 115% FTP with equal recovery.</description><workout>
<Warmup Duration="600" PowerLow="0.45" PowerHigh="0.75"/>
<SteadyState Duration="60" Power="1.0"/>
<SteadyState Duration="120" Power="0.5"/>
<IntervalsT Repeat="5" OnDuration="180" OffDuration="180" OnPower="1.15" OffPower="0.5"/>
<Cooldown Duration="420" PowerLow="0.6" PowerHigh="0.4"/>
</workout></workout_file>"""},
	{id = "builtin-openers-20", ftp_test = false, text = """<workout_file><name>Quick Spin 20</name>
<description>Short easy spin with a few openers. Good for testing ERG.</description><workout>
<Warmup Duration="300" PowerLow="0.45" PowerHigh="0.65"/>
<IntervalsT Repeat="3" OnDuration="60" OffDuration="120" OnPower="0.95" OffPower="0.55"/>
<FreeRide Duration="180"/>
<Cooldown Duration="240" PowerLow="0.6" PowerHigh="0.45"/>
</workout></workout_file>"""},
]


## A built-in workout by id, parsed (and marked if it is the FTP test).
static func built_in(id: String) -> Dictionary:
	for b in BUILT_IN:
		if b.id == id:
			var w := parse(b.text)
			w.id = id
			return mark_ftp_test(w) if b.ftp_test else w
	return {error = "No built-in workout " + id}
