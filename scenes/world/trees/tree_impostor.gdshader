shader_type spatial;
render_mode cull_disabled;
#include "res://scenes/world/trees/tree_lod.gdshaderinc"
global uniform float world_time;   // seconds, from RideWorld (frozen for QC shots)

// Far trees: one card turned about its trunk to face the rider's camera, with each species' picture from the atlas (one cell per species, chosen by
// INSTANCE_CUSTOM.x), lit as a rounded mass.
uniform sampler2D atlas : source_color, filter_linear_mipmap, repeat_disable;
uniform float cells = 3.0;
uniform vec3 tint_a : source_color = vec3(1.0, 1.0, 1.0);
uniform vec3 tint_b : source_color = vec3(0.85, 0.95, 0.7);
uniform float sway = 0.12;   // as tree_leaves: the crown moves the same when the LOD hands over

varying float cell;
varying float tree_var;

void vertex() {
	lod_keep = lod_weight(MODEL_MATRIX);
	if (lod_keep <= 0.0) VERTEX = vec3(0.0);
	vec3 o = MODEL_MATRIX[3].xyz;
	// face the camera: the card's x along the world's right as seen from it (instances are yaw × scale)
	mat3 m = mat3(MODEL_MATRIX);
	float s = length(m[0]);
	vec3 to_cam = rider_camera - o;
	vec3 right_w = normalize(vec3(to_cam.z, 0.0, -to_cam.x) + vec3(1e-5, 0.0, 0.0));
	vec3 facing_m = transpose(m) * normalize(vec3(to_cam.x, 0.0, to_cam.z) + vec3(0.0, 0.0, 1e-5)) / s;
	VERTEX = transpose(m) * right_w * VERTEX.x / s + vec3(0.0, VERTEX.y, 0.0);
	float t = world_time * 0.9 + o.x * 0.13 + o.z * 0.11;
	float crown = smoothstep(0.25, 0.6, 1.0 - UV.y);   // the card's top sways, the trunk stays
	VERTEX.xz += vec2(sin(t), cos(t * 0.8)) * sway * max(0.0, VERTEX.y) / 18.0 * crown;
	cell = INSTANCE_CUSTOM.x;
	tree_var = INSTANCE_CUSTOM.y;
	// a rounded normal: out from the card's middle, tipped up
	NORMAL = normalize(vec3(VERTEX.x, 0.6 * max(0.0, VERTEX.y), VERTEX.z) / 9.0 + facing_m * 0.8 + vec3(0.0, 0.3, 0.0));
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
