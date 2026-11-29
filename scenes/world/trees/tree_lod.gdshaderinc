// Distance LODs for trees drawn as MultiMesh instances: each LOD's material draws its instances only between
// lod_near and lod_far from the rider's camera (the global `rider_camera`, so the shadow pass agrees), with a
// dithered cross-fade over fade_m at each end. Outside the range the instance collapses to a point.

global uniform vec3 rider_camera;
uniform float lod_near = 0.0;
uniform float lod_far = 100000.0;
uniform float fade_m = 20.0;

varying float lod_keep;

// call in vertex(): 0 outside the range (then collapse VERTEX), 1 inside, between in the fade bands
float lod_weight(mat4 model) {
	float d = distance(model[3].xyz, rider_camera);
	float a = lod_near <= 0.0 ? 1.0 : clamp((d - lod_near) / fade_m + 0.5, 0.0, 1.0);
	float b = clamp((lod_far - d) / fade_m + 0.5, 0.0, 1.0);
	return min(a, b);
}

// call in fragment(): screen-door dither for the cross-fade
void lod_dither(vec2 frag, float keep) {
	if (keep >= 0.999) return;
	float h = fract(52.9829189 * fract(dot(floor(frag), vec2(0.06711056, 0.00583715))));
	if (h > keep) discard;
}
