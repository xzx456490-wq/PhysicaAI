shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, shadows_disabled;
uniform vec4 ink : source_color;
uniform float half_width_px = 2.2;

void vertex() {
	vec4 clip = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	vec4 tangent = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(NORMAL, 0.0);
	vec2 d = (tangent.xy * clip.w - clip.xy * tangent.w) * VIEWPORT_SIZE;
	vec2 side = vec2(-d.y, d.x) * inversesqrt(max(dot(d,d), 1e-8));
	clip.xy += 2.0 * side * UV.x * half_width_px * clip.w / VIEWPORT_SIZE;
	POSITION = clip;
}

void fragment() {
	float across = abs(UV.x);
	ALBEDO = ink.rgb * mix(1.8, 0.27, smoothstep(0.30, 1.0, across));
	ALPHA = ink.a * (1.0 - smoothstep(0.25, 1.0, across));
}
