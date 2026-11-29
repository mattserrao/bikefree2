extends SceneTree
## Make the ground's detail textures for Terrain3D (until step 4's Material Maker set): a pale,
## fine-grained albedo (height in alpha) that the NAIP colour map tints, and its normal map
## (roughness in alpha). Seamless, 1024², written to maps/common/.
##
##   godot --headless --path . --script res://tools/make_ground_textures.gd

func _initialize() -> void:
	var size := 1024
	var n := FastNoiseLite.new()
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.frequency = 0.02
	n.fractal_octaves = 5
	n.seed = 7
	var fine := FastNoiseLite.new()
	fine.noise_type = FastNoiseLite.TYPE_CELLULAR
	fine.frequency = 0.08
	fine.seed = 11
	var h_img: Image = n.get_seamless_image(size, size)
	var f_img: Image = fine.get_seamless_image(size, size)
	var albedo := Image.create(size, size, true, Image.FORMAT_RGBA8)
	var normal := Image.create(size, size, true, Image.FORMAT_RGBA8)
	var hmap := PackedFloat32Array()
	hmap.resize(size * size)
	for y in size:
		for x in size:
			hmap[y * size + x] = h_img.get_pixel(x, y).r * 0.7 + f_img.get_pixel(x, y).r * 0.3
	for y in size:
		for x in size:
			var h := hmap[y * size + x]
			var v := 0.86 + (h - 0.5) * 0.18
			albedo.set_pixel(x, y, Color(v, v * 0.995, v * 0.985, h))
			var hx := hmap[y * size + (x + 1) % size] - hmap[y * size + (x - 1 + size) % size]
			var hy := hmap[((y + 1) % size) * size + x] - hmap[((y - 1 + size) % size) * size + x]
			var nv := Vector3(-hx * 6.0, -hy * 6.0, 1.0).normalized()
			normal.set_pixel(x, y, Color(nv.x * 0.5 + 0.5, nv.y * 0.5 + 0.5, nv.z * 0.5 + 0.5, 0.85 + (0.5 - h) * 0.1))
	albedo.generate_mipmaps()
	normal.generate_mipmaps()
	albedo.save_png("res://maps/common/ground_albedo_h.png")
	normal.save_png("res://maps/common/ground_normal_r.png")
	print("Wrote maps/common/ground_albedo_h.png and ground_normal_r.png")
	quit()
