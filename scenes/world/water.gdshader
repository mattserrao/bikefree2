shader_type spatial;
// Rivers, lakes and ponds (MapTiles.water): two scrolling noise normal maps, colour and opacity from the
// water's depth (the depth buffer under it), so shores fade into the ground; the sky's reflection comes
// from the environment through the low roughness.
render_mode blend_mix, cull_disabled, depth_draw_opaque, specular_schlick_ggx;
global uniform float world_time;   // seconds, from RideWorld (frozen for QC shots)

uniform sampler2D depth_tex : hint_depth_texture, filter_linear;
uniform sampler2D ripple_a : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D ripple_b : hint_normal, filter_linear_mipmap, repeat_enable;
uniform vec3 shallow : source_color = vec3(0.20, 0.27, 0.22);
uniform vec3 deep : source_color = vec3(0.04, 0.09, 0.10);
uniform float clear_m = 2.5;          // depth at which the water is fully its deep colour
uniform vec2 flow = vec2(0.02, 0.012); // metres a second
uniform float ripple_scale = 0.035;     // per metre

varying vec2 map_xz;

void vertex() {
	map_xz = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;
}

void fragment() {
	vec2 p = map_xz * ripple_scale;
	vec3 na = texture(ripple_a, p + flow * world_time).xyz;
	vec3 nb = texture(ripple_b, p * 2.3 - flow.yx * 1.7 * world_time).xyz;
	NORMAL_MAP = normalize(mix(na, nb, 0.5));
	NORMAL_MAP_DEPTH = 0.6;
	float z = texture(depth_tex, SCREEN_UV).r;
	vec4 under = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, z, 1.0);
	under.xyz /= under.w;
	float thick = clamp((VERTEX.z - under.z) / clear_m, 0.0, 1.0);
	ALBEDO = mix(shallow, deep, sqrt(thick));
	ALPHA = mix(0.25, 0.94, smoothstep(0.0, 0.6, thick));
	ROUGHNESS = 0.06;
	SPECULAR = 0.55;
	METALLIC = 0.0;
}
