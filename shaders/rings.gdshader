shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never;
uniform sampler2D ring_map : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec3 center = vec3(0.0);
uniform vec3 sun_direction = vec3(0.0,0.0,-1.0);
uniform float radius = 1.0;
varying vec3 world_position;
varying vec3 world_normal;
varying float world_scale;
void vertex() {
	world_position=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz;
	world_normal=normalize(MODEL_NORMAL_MATRIX*NORMAL);
	world_scale = length(MODEL_MATRIX[0].xyz);
}
void fragment() {
	vec4 rings = texture(ring_map, vec2(UV.x, 0.5));
	vec3 p = (world_position - center) / (radius * max(world_scale, 0.001));
	vec3 sun = normalize(sun_direction);
	vec3 n = normalize(world_normal);
	vec3 eye = normalize(CAMERA_POSITION_WORLD - world_position);
	// Distance of the sunward ray to Saturn, in planet radii. Filter the
	// silhouette on the pixel footprint instead of switching a whole pixel.
	float ray_distance = length(p - min(dot(p, sun), 0.0) * sun);
	float width = max(0.003, 0.5 * fwidth(ray_distance));
	float shadow = mix(0.08, 1.0, smoothstep(1.0 - width, 1.0 + width, ray_distance));

	// The map supplies band density; preserve transparent gaps. A slant
	// view traverses more material, but do not turn thin bands into a wall.
	float n_eye = dot(n, eye);
	float n_sun = dot(n, sun);
	float path = 1.0 / mix(0.60, 1.0, abs(n_eye));
	float opacity = 1.0 - pow(1.0 - 0.94 * rings.a, path);
	float backlit = smoothstep(0.0, 0.08, -n_eye * n_sun);
	float transmission = mix(1.0, 1.14 - 0.42 * rings.a, backlit);
	float illumination = (0.14 + 0.85 * sqrt(abs(n_sun))) * shadow;
	ALBEDO = rings.rgb * illumination * transmission;
	ALPHA = opacity;
}
