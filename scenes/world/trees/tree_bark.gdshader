shader_type spatial;
render_mode cull_back;
#include "res://scenes/world/trees/tree_lod.gdshaderinc"

uniform sampler2D bark : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D bark_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;

void vertex() {
	lod_keep = lod_weight(MODEL_MATRIX);
	if (lod_keep <= 0.0) VERTEX = vec3(0.0);
}

void fragment() {
	lod_dither(FRAGCOORD.xy, lod_keep);
	vec4 n = texture(bark_normal, UV);
	ALBEDO = texture(bark, UV).rgb;
	NORMAL_MAP = n.rgb;
	ROUGHNESS = 0.85 + 0.15 * n.a;
}
