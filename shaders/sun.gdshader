shader_type spatial;
render_mode unshaded;

uniform sampler2D surface_map : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float visual_time = 0.0;
varying vec3 surface_position;

#include "res://shaders/illustrated_solid_depth.gdshaderinc"

void vertex() {
	POSITION = optical_solid_clip(MODELVIEW_MATRIX * vec4(VERTEX,1.0), MODELVIEW_MATRIX[3].z,PROJECTION_MATRIX);
	surface_position = VERTEX;
}

float hash31(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.yzx + 33.33);
	return fract((p.x + p.y) * p.z);
}

float noise3(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(mix(hash31(i), hash31(i + vec3(1, 0, 0)), f.x),
			mix(hash31(i + vec3(0, 1, 0)), hash31(i + vec3(1, 1, 0)), f.x), f.y),
		mix(mix(hash31(i + vec3(0, 0, 1)), hash31(i + vec3(1, 0, 1)), f.x),
			mix(hash31(i + vec3(0, 1, 1)), hash31(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

float sunspot(vec3 p, vec3 axis, float size, float breakup) {
	float d = length(p - normalize(axis)) / size + breakup * 0.32;
	return mix(1.0, 0.46, 1.0 - smoothstep(0.48, 1.25, d))
		* mix(1.0, 0.32, 1.0 - smoothstep(0.28, 0.62, d));
}

void fragment() {
	// Procedural granulation lives on the sphere, not in screen space; the
	// credited photosphere map supplies the broad pattern underneath.
	vec3 p = normalize(surface_position);
	float turn = visual_time * 0.018;
	float c = cos(turn);
	float s = sin(turn);
	vec3 rotating = vec3(p.x*c + p.z*s, p.y, p.z*c - p.x*s);
	vec2 uv = vec2(UV.x + turn / TAU, UV.y);
	float map_detail = dot(texture(surface_map, uv).rgb, vec3(0.44, 0.44, 0.12));
	float flow = noise3(rotating * 51.0 + vec3(0.0, visual_time * 0.29, 0.0));
	float granules = noise3(rotating * 127.0 + flow * 0.8);
	float fine = noise3(rotating * 303.0 - flow * 0.55);
	float detail = smoothstep(0.12, 0.78, 0.52 * map_detail + 0.32 * granules + 0.16 * fine);
	float cells = smoothstep(0.25, 0.65, 0.72 * granules + 0.28 * fine);
	vec3 copper = vec3(0.47, 0.047, 0.010);
	vec3 gold = vec3(1.73, 0.72, 0.20);
	vec3 color = mix(copper, gold, pow(detail, 1.28)) * mix(0.74, 1.04, cells);

	// Small, irregular sunspot groups: darker umbra and warmer penumbra.
	float breakup = (fine - 0.5) + (flow - 0.5) * 0.55;
	color *= sunspot(rotating, vec3(-0.35, 0.27, 0.89), 0.058, breakup);
	color *= sunspot(rotating, vec3(-0.28, 0.239, 0.93), 0.027, -breakup);
	color *= sunspot(rotating, vec3(-0.71, -0.33, 0.63), 0.041, breakup);
	color *= sunspot(rotating, vec3(0.09, -0.28, 0.95), 0.048, -breakup);
	color *= sunspot(rotating, vec3(0.14, -0.33, 0.93), 0.023, breakup);
	color *= sunspot(rotating, vec3(0.71, 0.5, -0.48), 0.053, breakup);

	float mu = max(dot(normalize(NORMAL), normalize(VIEW)), 0.0);
	// Optical limb darkening gives the disc volume without a hard black rim.
	float limb = 0.39 + 0.61 * pow(mu, 0.58);
	ALBEDO = color * limb * mix(vec3(1.0, 0.75, 0.60), vec3(1.0), smoothstep(0.0, 0.7, mu));
}
