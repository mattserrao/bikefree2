shader_type spatial;
render_mode cull_disabled;
#include "res://scenes/world/trees/tree_lod.gdshaderinc"
global uniform float world_time;   // seconds, from RideWorld (frozen for QC shots)

// Leaf cards: alpha-cut, normals from the crown's centre (so a crown lights as one rounded mass), light
// through the leaves from behind, a little colour per tree (INSTANCE_CUSTOM.y) and a slow sway.
uniform sampler2D leaves : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec3 tint_a : source_color = vec3(1.0, 1.0, 1.0);
uniform vec3 tint_b : source_color = vec3(0.85, 0.95, 0.7);
uniform float sway = 0.12;

varying float tree_var;

void vertex() {
	lod_keep = lod_weight(MODEL_MATRIX);
	if (lod_keep <= 0.0) {
		VERTEX = vec3(0.0);
	} else {
		tree_var = INSTANCE_CUSTOM.y;
		vec3 o = MODEL_MATRIX[3].xyz;
		float t = world_time * 0.9 + o.x * 0.13 + o.z * 0.11;
		VERTEX.xz += vec2(sin(t), cos(t * 0.8)) * sway * max(0.0, VERTEX.y) / 18.0;
	}
}

void fragment() {
	lod_dither(FRAGCOORD.xy, lod_keep);
	vec4 c = texture(leaves, UV);
	ALBEDO = c.rgb * mix(tint_a, tint_b, tree_var);
	ALPHA = c.a;
	ALPHA_SCISSOR_THRESHOLD = 0.45;
	ROUGHNESS = 0.7;
	SPECULAR = 0.3;
	BACKLIGHT = vec3(0.35, 0.4, 0.2);
}
