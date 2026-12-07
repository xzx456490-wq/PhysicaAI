shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled;
uniform float view_opacity : hint_range(0.0, 1.0) = 1.0;

void vertex() {
	// Expand the actual integrated centreline in pixels. Project the tangent as a
	// direction (w=0) so radial segments narrow continuously without NaNs.
	vec4 clip = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	vec4 along = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(NORMAL, 0.0);
	vec2 dir = (along.xy * clip.w - clip.xy * along.w) * VIEWPORT_SIZE;
	vec2 side = vec2(-dir.y, dir.x) * inversesqrt(max(dot(dir, dir), 0.00000001));
	clip.xy += side * UV.x * 2.0 * 1.35 * clip.w / VIEWPORT_SIZE;
	POSITION = clip;
}
void fragment() {
	float edge = 1.0 - smoothstep(0.10, 1.0, abs(UV.x));
	ALBEDO = COLOR.rgb * 1.7;
	ALPHA = COLOR.a * edge * view_opacity;
}
