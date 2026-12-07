shader_type spatial;
render_mode unshaded, blend_add, cull_back, depth_draw_never, shadows_disabled;
uniform vec3 center = vec3(0.0);
uniform vec3 sun_direction = vec3(-1.0, 0.0, 0.0);
uniform float radius = 1.0;
uniform float shell_scale = 1.024;
uniform float scale_height = 0.005;
uniform vec3 rayleigh = vec3(0.18, 0.43, 1.0);
uniform int sample_count = 12;
varying vec3 world_position;
varying float world_scale;

vec2 sphere_hit(vec3 o, vec3 d, float r) {
	// Cross product avoids subtracting two large squared distances from the far camera.
	vec3 offset = cross(o, d);
	float h = r * r - dot(offset, offset);
	if (h < 0.0) return vec2(-1.0);
	float mid = -dot(o, d);
	return vec2(mid - sqrt(h), mid + sqrt(h));
}
void vertex() { world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; world_scale = length(MODEL_MATRIX[0].xyz); }
void fragment() {
	// Single scattering in radius-normalized space; independent of physics time and display radius.
	vec3 origin = (CAMERA_POSITION_WORLD - center) / (radius * max(world_scale, 0.001));
	vec3 dir = normalize(world_position - CAMERA_POSITION_WORLD);
	vec2 hit = sphere_hit(origin, dir, shell_scale);
	float start = max(hit.x, 0.0);
	float end = hit.y;
	vec2 ground = sphere_hit(origin, dir, 1.0);
	if (ground.x > 0.0) end = min(end, ground.x);
	float step_size = max(0.0, end - start) / float(sample_count);
	vec3 sum = vec3(0.0);
	float optical = 0.0;
	vec3 sun = normalize(sun_direction);
	float mu = dot(dir, sun);
	float phase = 0.75 * (1.0 + mu * mu);
	for (int i = 0; i < 24; i++) {
		if (i >= sample_count) break;
		vec3 p = origin + dir * (start + (float(i) + 0.5) * step_size);
		float density = exp(-max(length(p) - 1.0, 0.0) / scale_height);
		float path_density = density * step_size;
		optical += path_density * 0.5;
		vec2 light_ground = sphere_hit(p + sun * 0.00001, sun, 1.0);
		if (light_ground.x <= 0.0) {
			vec2 light_hit = sphere_hit(p, sun, shell_scale);
			float light_step = max(light_hit.y, 0.0) * 0.25;
			float light_depth = 0.0;
			for (int j = 0; j < 4; j++) {
				float h = max(length(p + sun * (float(j) + 0.5) * light_step) - 1.0, 0.0);
				light_depth += exp(-h / scale_height) * light_step;
			}
			sum += path_density * exp(-(optical + light_depth) * (0.38 + rayleigh) * 10.0);
		}
		optical += path_density * 0.5;
	}
	ALBEDO = sum * rayleigh * phase * 9.0;
	ALPHA = 1.0;
}
