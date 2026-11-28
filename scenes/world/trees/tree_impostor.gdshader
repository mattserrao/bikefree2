shader_type spatial;
render_mode cull_disabled;
#include "res://scenes/world/trees/tree_lod.gdshaderinc"

// Far trees: two crossed cards with each species' picture from the atlas (one cell per species, chosen by
// INSTANCE_CUSTOM.x), lit as a rounded mass.
uniform sampler2D atlas : source_color, filter_linear_mipmap, repeat_disable;
uniform float cells = 3.0;
uniform vec3 tint_a : source_color = vec3(1.0, 1.0, 1.0);
uniform vec3 tint_b : source_color = vec3(0.85, 0.95, 0.7);

varying float cell;
varying float tree_var;

void vertex() {
	lod_keep = lod_weight(MODEL_MATRIX);
	if (lod_keep <= 0.0) VERTEX = vec3(0.0);
	cell = INSTANCE_CUSTOM.x;
	tree_var = INSTANCE_CUSTOM.y;
	// a rounded normal: out from the card's middle, tipped up
	NORMAL = normalize(vec3(VERTEX.x, 0.6 * max(0.0, VERTEX.y), VERTEX.z) + vec3(0.0, 0.25, 0.0));
}

void fragment() {
	lod_dither(FRAGCOORD.xy, lod_keep);
	vec4 c = texture(atlas, vec2((UV.x + floor(cell + 0.5)) / cells, UV.y));
	ALBEDO = c.rgb * mix(tint_a, tint_b, tree_var);
	ALPHA = c.a;
	ALPHA_SCISSOR_THRESHOLD = 0.5;
	ROUGHNESS = 0.85;
	SPECULAR = 0.2;
	BACKLIGHT = vec3(0.2, 0.25, 0.1);
}
