shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back, diffuse_burley;
uniform sampler2D cloud_map : filter_linear_mipmap_anisotropic, repeat_enable;
uniform float visual_time = 0.0;
void fragment() {
	float cloud = texture(cloud_map, vec2(UV.x + visual_time * 0.0065, UV.y)).r;
	ALBEDO = vec3(0.95, 0.97, 1.0);
	ROUGHNESS = 1.0;
	ALPHA = smoothstep(0.15, 0.82, cloud) * 0.88;
}
