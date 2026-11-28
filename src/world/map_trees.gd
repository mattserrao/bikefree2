class_name MapTrees
extends Resource
## Every tree of a map, binned BIN_M square, each bin's trees per species already laid out as MultiMesh
## buffer rows (a 3D transform, then custom data: species, colour variation), so the world only ever
## concatenates bins. Built by tools/import_map.gd from build/trees.f32 (tools/dress_map.py).

const BIN_M := 64.0
const STRIDE := 16      ## floats per tree: 12 transform + 4 custom

@export var count := 0
@export var species_count := 3
@export var bins := {}  ## Vector2i → Array of PackedFloat32Array, one per species


static func bin_of(x: float, z: float) -> Vector2i:
	return Vector2i(floori(x / BIN_M), floori(z / BIN_M))


## From rows of 6 float32: x, y, z, height, yaw, species.
static func from_rows(raw: PackedByteArray, n_species: int) -> MapTrees:
	var out := MapTrees.new()
	out.species_count = n_species
	var f := raw.to_float32_array()
	var n := f.size() / 6
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	for i in n:
		var x := f[i * 6]
		var y := f[i * 6 + 1]
		var z := f[i * 6 + 2]
		var s := f[i * 6 + 3] / TreeSpecies.REF_HEIGHT
		var yaw := f[i * 6 + 4]
		var sp := int(f[i * 6 + 5])
		var key := bin_of(x, z)
		if not out.bins.has(key):
			var lists: Array = []
			for k in n_species:
				lists.append(PackedFloat32Array())
			out.bins[key] = lists
		var b := Basis(Vector3.UP, yaw).scaled(Vector3(s, s * rng.randf_range(0.92, 1.08), s))
		var row := PackedFloat32Array([b.x.x, b.y.x, b.z.x, x, b.x.y, b.y.y, b.z.y, y, b.x.z, b.y.z, b.z.z, z, float(sp), rng.randf(), 0.0, 0.0])
		out.bins[key][sp].append_array(row)
	out.count = n
	return out


## The trees of species `sp` in every bin within `radius` of (x, z), in four buffers by quadrant round
## (x, z) (so each can be frustum-culled on its own): [x−z−, x+z−, x−z+, x+z+].
func gather(x: float, z: float, radius: float, sp: int) -> Array[PackedFloat32Array]:
	var out: Array[PackedFloat32Array] = [PackedFloat32Array(), PackedFloat32Array(), PackedFloat32Array(), PackedFloat32Array()]
	var lo := bin_of(x - radius, z - radius)
	var hi := bin_of(x + radius, z + radius)
	for bz in range(lo.y, hi.y + 1):
		for bx in range(lo.x, hi.x + 1):
			var key := Vector2i(bx, bz)
			if not bins.has(key):
				continue
			var cx := (bx + 0.5) * BIN_M - x
			var cz := (bz + 0.5) * BIN_M - z
			if sqrt(cx * cx + cz * cz) > radius + BIN_M * 0.71:
				continue
			out[(1 if cx > 0.0 else 0) + (2 if cz > 0.0 else 0)].append_array(bins[key][sp])
	return out
