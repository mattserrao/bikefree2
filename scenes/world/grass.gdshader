shader_type spatial;
render_mode cull_disabled, specular_disabled;
global uniform float world_time;   // seconds, from RideWorld (frozen for QC shots)
// Grass clumps round the rider (GrassField): dark at the root, lighter to the tip, each clump its own
// shade (INSTANCE_CUSTOM.x); the tips sway; clumps sink into the ground towards far_m so the ring's edge
// doesn't show.

global uniform vec3 rider_camera;
uniform float far_m = 26.0;
uniform vec3 root : source_color = vec3(0.16, 0.22, 0.08);
uniform vec3 tip_a : source_color = vec3(0.46, 0.55, 0.24);
uniform vec3 tip_b : source_color = vec3(0.58, 0.6, 0.3);

varying float shade;
varying float up;

void vertex() {
	vec3 o = MODEL_MATRIX[3].xyz;
	float d = distance(o.xz, rider_camera.xz);
	float keep = clamp((far_m - d) / 8.0, 0.0, 1.0);
	up = 1.0 - UV.y;
	float t = world_time * 1.6 + o.x * 0.7 + o.z * 0.5;
	VERTEX.xz += vec2(sin(t), cos(t * 0.7)) * 0.06 * up * up;
	VERTEX.y *= keep;
	shade = INSTANCE_CUSTOM.x;
}

void fragment() {
	ALBEDO = mix(root, mix(tip_a, tip_b, shade), smoothstep(0.0, 0.9, up));
	ROUGHNESS = 0.8;
	BACKLIGHT = vec3(0.3, 0.35, 0.15);
	AO = mix(0.5, 1.0, up);
	AO_LIGHT_AFFECT = 0.6;
}
