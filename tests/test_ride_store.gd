extends RefCounted
## Saving rides. Ported from bikefree test/store.test.mjs at commit c5acdda (IndexedDB → files):
## a track and its summary are saved together; a failed save saves no summary; the crash copy is
## cleared only once the ride is saved, and kept (as the finished ride) if not.


func _store(n: String) -> RideStore:
	var root := "user://test-rides-" + n
	for sub in ["/tracks", "/library", ""]:
		var d := DirAccess.open(root + sub)
		if d != null:
			for f in d.get_files():
				d.remove(f)
	return RideStore.new(root)


func _ride(id := 1000) -> Dictionary:
	return {id = id, started_at = float(id), ended_at = id + 3600e3, name = "Test ride", samples = [[id, 200, 90, 8, 8, 100, 0, 0, null, null]],
		events = [], laps = [], summary = {timer_s = 1, distance_m = 8}}


func test_saved_listed_read_deleted(t) -> void:
	var s := _store("a")
	t.eq(s.save_ride(_ride(1)), OK)
	var rides := s.list_rides()
	t.eq(rides.size(), 1)
	t.eq(int(rides[0].lap_count), 0)
	t.ok(not rides[0].has("samples"), "the index has no samples")
	t.eq(s.get_ride(1).samples.size(), 1)
	s.save_ride(_ride(2))
	t.eq(s.list_rides()[0].id, 2.0, "newest first")
	s.delete_ride(1)
	t.eq(s.list_rides().size(), 1)
	t.eq(s.get_ride(1), {})


func test_finished_ride_clears_the_crash_copy(t) -> void:
	var s := _store("b")
	var cur := _ride(3)
	cur.recovered = true
	s.save_current(cur)
	t.eq(s.get_current().get("recovered"), true)
	t.eq(s.save_finished_ride(_ride(3)), OK)
	t.eq(s.get_current(), {})
	t.eq(s.list_rides().size(), 1)


class FullDisk extends RideStore:
	func save_ride(_ride: Dictionary) -> Error:
		return ERR_FILE_CANT_WRITE


func test_a_failed_save_keeps_the_ride_as_the_crash_copy(t) -> void:
	_store("c")
	var s := FullDisk.new("user://test-rides-c")
	var snap := _ride(4)
	snap.samples = []
	s.save_current(snap)
	t.eq(s.save_finished_ride(_ride(4)), ERR_FILE_CANT_WRITE)
	t.eq(s.get_current().samples.size(), 1, "the recovery copy is the finished ride")


func test_library(t) -> void:
	var s := _store("d")
	s.save_library_item({id = "w1", kind = "workout", name = "b", text = "x"})
	s.save_library_item({id = "r1", kind = "route", name = "a", text = "y"})
	s.save_library_item({id = "w2", kind = "workout", name = "a", text = "z"})
	t.eq(s.list_library("workout").map(func(x) -> String: return x.id), ["w2", "w1"])
	s.delete_library_item("w1")
	t.eq(s.list_library().size(), 2)
