shader_type spatial;
render_mode cull_disabled;
// Roofs (MapBuildings): asphalt shingles tinted per house (COLOR); UV in 2 m units.
uniform sampler2D shingles : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D shingles_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;

void fragment() {
	vec4 nr = texture(shingles_normal, UV);
	vec3 c = texture(shingles, UV).rgb;
	float l = dot(c, vec3(0.2126, 0.7152, 0.0722));
	ALBEDO = mix(c, vec3(l) * COLOR.rgb * 2.2, 0.75);
	NORMAL_MAP = nr.rgb;
	ROUGHNESS = 0.85 * nr.a + 0.1;
}
