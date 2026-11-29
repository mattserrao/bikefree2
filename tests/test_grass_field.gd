extends RefCounted
## GrassField: fills the chunks round the camera a few a frame, nearest first, and recycles the ones left behind.


func _field() -> GrassField:
	var g := GrassField.new()
	g.setup(func(x: float, z: float) -> float: return NAN if x < 0.0 else 10.0)   # grass only east of x = 0
	return g


func test_fills_round_the_camera(t) -> void:
	var g := _field()
	var n := (2 * GrassField.RING + 1) * (2 * GrassField.RING + 1)
	g.update(Vector3(4, 0, 4))
	t.eq(g.filled(), GrassField.FILLS_PER_FRAME, "a few chunks a frame")
	t.eq(g.pending(), n - GrassField.FILLS_PER_FRAME)
	for i in 40:
		g.update(Vector3(4, 0, 4))
	t.eq(g.filled(), n, "all filled")
	g.free()


func test_blades_sit_on_the_grass(t) -> void:
	var sample := func(x: float, z: float) -> float: return NAN if x < 0.0 else 10.0
	var here := GrassField.blades(Vector2i(0, 0), sample)
	t.eq(here.size(), GrassField.PER_CHUNK)
	t.ok(here.all(func(xf) -> bool: return xf != null and absf(xf.origin.y - 9.98) < 1e-4), "on the ground")
	t.ok(GrassField.blades(Vector2i(-2, 0), sample).all(func(xf) -> bool: return xf == null), "none west of x = 0")
	t.eq(GrassField.blades(Vector2i(3, 1), sample)[7], GrassField.blades(Vector2i(3, 1), sample)[7], "the same each fill")


func test_recycles_chunks(t) -> void:
	var g := _field()
	for i in 40:
		g.update(Vector3(4, 0, 4))
	for i in 40:
		g.update(Vector3(4 + GrassField.CHUNK_M * 3, 0, 4))
	t.eq(g.filled(), (2 * GrassField.RING + 1) * (2 * GrassField.RING + 1), "same number of chunks after moving")
	t.eq(g.pending(), 0)
	g.free()


