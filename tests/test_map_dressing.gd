extends RefCounted
## Step 4's map dressing: trees binned for MultiMesh buffers, buildings meshed from footprints.


func _rows(list: Array) -> PackedByteArray:
	var f := PackedFloat32Array()
	for r in list:
		f.append_array(PackedFloat32Array(r))
	return f.to_byte_array()


func test_trees_binned_as_multimesh_rows(t) -> void:
	var trees := MapTrees.from_rows(_rows([[10, 100, 20, 18, 0.0, 0], [70, 101, 20, 9, 1.0, 2], [-10, 99, -30, 18, 2.0, 1]]), 3)
	t.eq(trees.count, 3)
	t.eq(trees.bins.size(), 3, "one bin each (64 m)")
	var row: PackedFloat32Array = trees.bins[Vector2i(0, 0)][0]
	t.eq(row.size(), MapTrees.STRIDE)
	t.eq([row[3], row[7], row[11]], [10.0, 100.0, 20.0] as Array[float], "origin in the transform's last column")
	t.eq(row[12], 0.0, "custom: species")
	t.near(Vector3(row[0], row[4], row[8]).length(), 1.0, 1e-5, "18 m tall is scale 1")
	var small: PackedFloat32Array = trees.bins[Vector2i(1, 0)][2]
	t.near(Vector3(small[0], small[4], small[8]).length(), 0.5, 1e-5, "9 m tall is scale 0.5")


func test_trees_gathered_by_quadrant(t) -> void:
	var trees := MapTrees.from_rows(_rows([[10, 0, 10, 18, 0, 0], [-100, 0, 10, 18, 0, 0], [10, 0, -100, 18, 0, 0], [900, 0, 900, 18, 0, 0]]), 1)
	var q := trees.gather(0.0, 0.0, 200.0, 0)
	t.eq(q.size(), 4)
	var n := q.map(func(b: PackedFloat32Array) -> int: return b.size() / MapTrees.STRIDE)
	t.eq(n.reduce(func(a, b): return a + b), 3, "the far tree is left out")
	t.eq(n, [0, 1, 1, 1], "by bin centre: (−100, 10) is x−z+, (10, −100) x+z−, (10, 10) x+z+")


func test_gable_house_and_flat_roof(t) -> void:
	var house := {kind = "house", base = 100.0, wall = 6.0, roof = "gable", colour = 1, brick = false,
		obb = [0.0, 0.0, 12.0, 8.0, 0.0], ridge = 2.5}
	var shop := {kind = "other", base = 99.0, wall = 7.6, roof = "flat", colour = 0, brick = true,
		pts = [[30, 0], [50, 0], [50, 15], [40, 15], [40, 25], [30, 25]]}
	var b := MapBuildings.build([house, shop])
	var walls: MapTiles = b.walls
	var roofs: MapTiles = b.roofs
	t.eq(walls.meshes.size(), 1, "one 256 m tile")
	# house: 4 walls × 2 + 2 gable ends; shop: 6 walls × 2
	t.eq(walls.triangles, 10 + 12)
	# house: 2 slopes × 2; shop: an L of 6 corners → 4 triangles
	t.eq(roofs.triangles, 4 + 4)
	var aabb: AABB = roofs.meshes[0].get_aabb()
	t.near(aabb.end.y, 100.0 + 6.0 + 2.5, 1e-3, "the ridge")
	t.near(walls.meshes[0].get_aabb().position.y, 99.0 - MapBuildings.SINK, 1e-3, "walls run into the ground")


func test_hip_and_pyramid_roofs(t) -> void:
	var hip := {kind = "house", base = 0.0, wall = 5.0, roof = "hip", colour = 0, brick = false,
		obb = [0.0, 0.0, 14.0, 8.0, 0.3], ridge = 2.0}
	var pyr := {kind = "house", base = 0.0, wall = 5.0, roof = "pyramid", colour = 0, brick = false,
		obb = [40.0, 0.0, 8.0, 8.0, 0.0], ridge = 2.0}
	var b := MapBuildings.build([hip, pyr])
	var roofs: MapTiles = b.roofs
	# hip: 2 trapezoids (2 triangles each) + 2 ends; pyramid: the ridge is a point, 4 faces
	t.eq(roofs.triangles, 6 + 4)
	t.near(roofs.meshes[0].get_aabb().end.y, 7.0, 1e-3, "the ridge")
	var walls: MapTiles = b.walls
	t.eq(walls.triangles, 8 + 8, "no gable ends")
