extends RefCounted
## Workout files. Ported from bikefree test/workout.test.mjs at commit c5acdda.


func test_zwo_ramp_intervals_free_ride(t) -> void:
	var w := Workout.parse("""<workout_file><name>T</name><workout>
	<Warmup Duration="300" PowerLow="0.5" PowerHigh="0.7"/>
	<IntervalsT Repeat="2" OnDuration="60" OffDuration="30" OnPower="1.2" OffPower="0.5"/>
	<FreeRide Duration="120" FlatRoad="1"/>
	<SteadyState Duration="60" Power="0.8"><textevent timeoffset="10" message="hi"/></SteadyState>
	</workout></workout_file>""")
	t.eq(w.name, "T")
	t.eq(w.segments.size(), 1 + 4 + 1 + 1)
	t.eq(w.duration, 300.0 + 180 + 120 + 60)
	t.eq(Workout.target_watts(w.segments[0], 0, 200), 100)
	t.eq(Workout.target_watts(w.segments[0], 150, 200), 120)
	t.eq(Workout.target_watts(w.segments[1], 310, 200), 240)
	t.eq(w.segments[5].kind, "free")
	t.eq(Workout.target_watts(w.segments[5], 500, 200), -1)
	t.eq(Workout.segment_index_at(w, 0), 0)
	t.eq(Workout.segment_index_at(w, 365), 2)
	t.eq(Workout.segment_index_at(w, 659), 6)
	t.eq(Workout.segment_index_at(w, 660), -1)
	t.eq(Workout.target_watts(w.segments[6], 630, 200, 1.1), 176)


func test_erg_in_watts(t) -> void:
	var w := Workout.parse("""[COURSE HEADER]
VERSION = 2
UNITS = ENGLISH
DESCRIPTION = Test ERG
MINUTES WATTS
[END COURSE HEADER]
[COURSE DATA]
0 100
5 200
5 250
10 250
[END COURSE DATA]""", "x.erg")
	t.eq(w.name, "Test ERG")
	t.eq(w.duration, 600.0)
	t.eq(w.segments.size(), 2)
	t.eq(Workout.target_watts(w.segments[0], 150, 999), 150)
	t.eq(Workout.target_watts(w.segments[1], 400, 999), 250)


func test_mrc_in_percent(t) -> void:
	var w := Workout.parse("""[COURSE HEADER]
MINUTES PERCENT
[END COURSE HEADER]
[COURSE DATA]
0	50
10	50
10	90
20	90
[END COURSE DATA]""", "x.mrc")
	t.eq(Workout.target_watts(w.segments[1], 700, 250), 225)


func test_built_ins_parse(t) -> void:
	for b in Workout.BUILT_IN:
		var w := Workout.built_in(b.id)
		t.ok(not w.has("error") and w.duration >= 1200, "%s %s" % [b.id, w.get("duration")])
	t.eq(Workout.zone_color(1.15), Color("#ff7a1a"))
	t.ok(Workout.built_in("builtin-ftp-test-20").get("ftp_test", false), "the FTP test is marked")


func test_rejects_junk(t) -> void:
	t.ok(Workout.parse("hello").has("error"))
