shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled;

uniform float visual_time = 0.0;
uniform float photosphere_radius = 0.24;
uniform vec3 corona_color : source_color = vec3(1.0, 0.73, 0.49);
varying float limb_radius;

void vertex() {
	// Face the eye rather than the camera's forward axis. The apparent
	// photosphere radius on this plane grows as the camera approaches.
	vec3 center = (VIEW_MATRIX * MODEL_MATRIX[3]).xyz;
	vec3 facing = normalize(-center);
	vec3 base_up = abs(facing.y) < 0.98 ? vec3(0, 1, 0) : vec3(0, 0, 1);
	vec3 right = normalize(cross(base_up, facing));
	vec3 up = cross(facing, right);
	float body_scale = length(MODEL_MATRIX[0].xyz);
	MODELVIEW_MATRIX = mat4(vec4(right * body_scale, 0.0), vec4(up * body_scale, 0.0), vec4(facing, 0.0), vec4(center, 1.0));
	float apparent_radius = photosphere_radius * body_scale;
	float q = min(0.92, apparent_radius / max(apparent_radius, length(center)));
	limb_radius = inversesqrt(1.0 - q*q);
}

float hash21(vec2 p) {
	vec3 q = fract(p.xyx * 0.1031);
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

float noise2(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash21(i), hash21(i + vec2(1, 0)), f.x),
		mix(hash21(i + vec2(0, 1)), hash21(i + vec2(1, 1)), f.x), f.y);
}

float angular_offset(float a, float center) {
	return atan(sin(a - center), cos(a - center));
}

float prominence(float a, float altitude, float center, float width, float height) {
	float x = angular_offset(a, center) / width;
	float arc = height * sqrt(max(0.0, 1.0 - x*x));
	float thickness = 0.010 + 0.006 * max(0.0, 1.0 - x*x);
	return exp(-abs(altitude - arc) / thickness) * (1.0 - smoothstep(0.83, 1.08, abs(x)));
}

void fragment() {
	vec2 p = (UV * 2.0 - 1.0) * (3.0 / limb_radius);
	float r = length(p);
	float h = max(0.0, r - 1.0);
	float a = atan(p.y, p.x);
	float t = visual_time * 0.037;
	// Seamless angular noise and curved streamers; no repeating radial
	// harmonics. Broad plumes fade into asymmetric, wind-swept filaments.
	float bend = (0.33*sin(a * 2.0 + 0.3) + 0.12*cos(a * 3.0 - 0.8)) * h;
	vec2 dir = vec2(cos(a + bend), sin(a + bend));
	float cloud = noise2(dir * 4.0 + vec2(h * 1.8, t * 0.20));
	float comb = noise2(dir * 21.0 + vec2(h * 3.0, t * 0.16) + cloud * 0.85);
	float hair = noise2(dir * 54.0 + vec2(h * 3.5, -t * 0.30) + comb * 0.6);
	float plume = pow(max(0.0, dot(dir, normalize(vec2(0.92, -0.16)))), 7.0)
		+ 0.78 * pow(max(0.0, dot(dir, normalize(vec2(-0.9, 0.44)))), 9.0)
		+ 0.68 * pow(max(0.0, dot(dir, normalize(vec2(-0.29, -0.94)))), 14.0);
	float smooth_halo = 0.064 * exp(-h * 6.0);
	float streams = plume * exp(-h * (2.9 + 2.8 * (1.0 - cloud)))
		* mix(0.035, 0.30, smoothstep(0.18, 0.82, comb)) * mix(0.63, 1.13, hair);
	float rim = (0.25 + 0.22 * hair) * exp(-h * (23.0 + 12.0 * comb));
	float loops = prominence(a, h, -0.62 + 0.015*sin(t), 0.087, 0.105)
		+ 0.72 * prominence(a, h, 2.45, 0.066, 0.071)
		+ 0.46 * prominence(a, h, -2.67, 0.042, 0.054);
	vec3 pearl = vec3(1.0, 0.88, 0.73);
	vec3 light = (smooth_halo + streams) * mix(pearl, corona_color, smoothstep(0.02, 0.6, h));
	light += rim * vec3(1.0, 0.41, 0.14);
	light += loops * vec3(0.61, 0.14, 0.035) * mix(0.60, 1.0, hair);
	ALBEDO = light;
	ALPHA = smoothstep(0.985, 1.012, r) * (1.0 - smoothstep(1.8, 2.75, r));
}
