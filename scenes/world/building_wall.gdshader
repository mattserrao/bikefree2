shader_type spatial;
render_mode cull_disabled;
// Building walls (MapBuildings): siding tinted per house (COLOR) or brick (COLOR.a = 0), and windows drawn
// from the UVs: UV = metres along the wall and up from its base, UV2 = (wall length, window band top,
// 0 = no windows). Floors 2.8 m, windows about every 3.2 m (brick: 4 m), none within 0.8 m of a corner.

uniform sampler2D siding : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D siding_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D brick : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D brick_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;

void fragment() {
	bool is_brick = COLOR.a < 0.5;
	vec2 tuv = UV / (is_brick ? vec2(2.0, 2.0) : vec2(3.0, 3.0));
	vec3 base = is_brick ? texture(brick, tuv).rgb : texture(siding, tuv).rgb * COLOR.rgb;
	vec4 nr = is_brick ? texture(brick_normal, tuv) : texture(siding_normal, tuv);
	float rough = nr.a;
	vec3 albedo = base;
	float metal = 0.0;
	float wl = UV2.x;
	float band = UV2.y;
	if (band > 0.0 && UV.y > 0.0 && UV.y < band && wl > 2.4) {
		float pitch = is_brick ? 4.0 : 3.2;
		float n = max(1.0, floor((wl - 1.6) / pitch));
		float step_u = (wl - 1.6) / n;
		float lu = mod(UV.x - 0.8, step_u) - step_u * 0.5;
		float fl = mod(UV.y, 2.8);
		float half_w = is_brick ? 0.8 : 0.5;
		bool in_x = UV.x > 0.8 && UV.x < wl - 0.8 && abs(lu) < half_w;
		bool in_y = fl > 0.9 && fl < 2.2;
		if (in_x && in_y) {
			bool frame = abs(lu) > half_w - 0.07 || fl < 0.97 || fl > 2.13;
			albedo = frame ? vec3(0.92) : vec3(0.08, 0.1, 0.12);
			rough = frame ? 0.6 : 0.08;
			metal = frame ? 0.0 : 0.3;
		}
	}
	ALBEDO = albedo;
	NORMAL_MAP = nr.rgb;
	ROUGHNESS = rough;
	METALLIC = metal;
}
