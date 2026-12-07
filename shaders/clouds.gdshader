shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back, diffuse_burley, specular_disabled;
uniform sampler2D cloud_map : filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 sun_direction = vec3(-1.0, 0.0, 0.0);
uniform float visual_time = 0.0;
varying vec3 world_normal;
void vertex() {
	world_normal = MODEL_NORMAL_MATRIX * NORMAL;
}
void fragment() {
	vec2 uv = vec2(UV.x + visual_time * 0.0065, UV.y);
	float density = texture(cloud_map, uv).r;
	float n_dot_l = dot(normalize(world_normal), normalize(sun_direction));
	// Optical depth, not a binary white mask: cirrus lets the blue ocean show through.
	float thin = smoothstep(0.12, 0.57, density);
	float deep = smoothstep(0.42, 0.96, density);
	vec3 cloud_color = mix(vec3(0.51, 0.60, 0.71), vec3(0.84, 0.87, 0.90), deep);
	ALBEDO = mix(cloud_color * vec3(1.0, 0.80, 0.66), cloud_color, smoothstep(0.0, 0.29, n_dot_l));
	ROUGHNESS = 1.0;
	ALPHA = 0.30 * thin + 0.60 * deep;
}
