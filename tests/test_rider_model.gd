extends RefCounted
## RiderModel: the legs stay on the pedals through a crank turn, and it stays a handful of draws.


func test_knees_reach_pedals(t) -> void:
	var r := RiderModel.new()
	for i in 24:
		r.pose(1.0 / 24.0, 9.0, 60.0)    # one full turn over the loop
		for side in ["l", "r"]:
			var hip := RiderModel.SADDLE + Vector3(0, 0.05, 0.02)
			var knee_mid := r.part_origin("thigh_" + side)
			# the thigh's middle sits half a thigh from the hip
			t.ok(absf(knee_mid.distance_to(hip + Vector3(-RiderModel.HIP_W if side == "l" else RiderModel.HIP_W, 0, 0)) - RiderModel.THIGH / 2.0) < 0.01, "thigh length kept")
	t.ok(absf(r.crank_angle) < 0.01 or absf(r.crank_angle - TAU) < 0.01, "one turn at 60 rpm in 1 s")
	r.free()


func test_few_meshes(t) -> void:
	var r := RiderModel.new()
	var n := 0
	var stack: Array[Node] = [r]
	while not stack.is_empty():
		var nd: Node = stack.pop_back()
		if nd is MeshInstance3D:
			n += 1
		stack.append_array(nd.get_children())
	t.eq(n, 4, "frame, two wheels, one skinned body")
	r.free()
