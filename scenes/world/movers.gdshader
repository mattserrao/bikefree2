shader_type spatial;
// Cars and people (Traffic): vertex alpha 1 takes the mover's colour (palette[INSTANCE_CUSTOM.z]), 0 keeps
// the vertex colour; a person's legs (alpha 0.5 and 0.25) swing at their walking pace.
global uniform float world_time;
uniform vec3 palette[8];

varying vec3 tint;

void vertex() {
	float a = COLOR.a;
	tint = a > 0.9 ? palette[int(INSTANCE_CUSTOM.z) % 8] : COLOR.rgb;
	if (a > 0.1 && a < 0.9) {
		// a leg: swing about the hip (y = 0.9) at the walking pace, the two legs opposite
		float swing = sin(world_time * INSTANCE_CUSTOM.y * 5.0 + INSTANCE_CUSTOM.x + (a > 0.4 ? 0.0 : 3.14159)) * 0.45;
		float y = VERTEX.y - 0.9;
		VERTEX = vec3(VERTEX.x, 0.9 + y * cos(swing), VERTEX.z + y * sin(swing));
		tint = COLOR.rgb;
	}
}

void fragment() {
	ALBEDO = tint;
	ROUGHNESS = 0.45;
	SPECULAR = 0.5;
}
