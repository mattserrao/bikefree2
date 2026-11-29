shader_type spatial;
// Roads (baked from Godot Road Generator): the generator's lane-marking atlas for the paint, ambientCG's
// photo-scanned asphalt in world space (4 m, and 23 m for patches) so it doesn't repeat along the road.

uniform sampler2D atlas : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float darken = 0.62;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 a = texture(atlas, UV).rgb;
	// the atlas is flat grey with white and yellow lines: paint is whatever is brighter than the grey
	float paint = smoothstep(0.05, 0.25, max(a.r, a.g) - 0.27);
	vec2 wuv = world_pos.xz * 0.25;
	vec3 fine = texture(asphalt, wuv).rgb;
	float patch = texture(asphalt, world_pos.zx * 0.043 + 0.37).r;
	vec4 nr = texture(asphalt_normal, wuv);
	vec3 road = fine * darken * (0.8 + 0.4 * patch);
	float gutter = clamp(a.r / 0.25, 0.65, 1.0);   // the atlas darkens toward the gutter: a little grime
	ALBEDO = mix(road * gutter, a * 0.85 * (0.85 + 0.15 * fine.r), paint);
	NORMAL_MAP = nr.rgb;
	ROUGHNESS = mix(0.75 + 0.2 * nr.a, 0.55, paint);
	SPECULAR = 0.35;
}
