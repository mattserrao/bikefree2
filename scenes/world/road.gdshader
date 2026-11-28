shader_type spatial;
// Roads (baked from Godot Road Generator): the generator's lane-marking atlas for the paint, and
// asphalt from noise in world space so it doesn't repeat along the road. Until step 4's Material
// Maker set.

uniform sampler2D atlas : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D grain : filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 asphalt : source_color = vec3(0.19, 0.19, 0.195);

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 a = texture(atlas, UV).rgb;
	// the atlas is flat grey with white and yellow lines: paint is whatever is brighter than the grey
	float paint = smoothstep(0.05, 0.25, max(a.r, a.g) - 0.27);
	float fine = texture(grain, world_pos.xz * 0.6).r;
	float patch = texture(grain, world_pos.xz * 0.035).r;
	vec3 road = asphalt * (0.82 + 0.36 * fine) * (0.85 + 0.3 * patch);
	// the atlas darkens toward the gutter (its left edge): keep that as a little grime
	float gutter = clamp(a.r / 0.25, 0.6, 1.0);
	ALBEDO = mix(road * gutter, a * 0.85, paint);
	ROUGHNESS = mix(0.9 - 0.15 * patch, 0.55, paint);
	SPECULAR = 0.35;
}
