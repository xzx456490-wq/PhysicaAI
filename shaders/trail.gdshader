shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, shadows_disabled;
uniform float view_opacity : hint_range(0.0, 1.0) = 1.0;
uniform float overview_glow : hint_range(0.0, 1.0) = 0.0;
uniform vec3 overview_star = vec3(0.5, 0.5, 0.0);

void vertex() {
	// Expand the actual integrated centreline in pixels. Project the tangent as a
	// direction (w=0) so radial segments narrow continuously without NaNs.
	vec4 clip = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	vec4 along = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(NORMAL, 0.0);
	vec2 dir = (along.xy * clip.w - clip.xy * along.w) * VIEWPORT_SIZE;
	vec2 side = vec2(-dir.y, dir.x) * inversesqrt(max(dot(dir, dir), 0.00000001));
	clip.xy += side * UV.x * 2.0 * mix(1.35, 4.4, overview_glow) * clip.w / VIEWPORT_SIZE;
	POSITION = clip;
}
void fragment() {
	float edge = 1.0 - smoothstep(0.10, 1.0, abs(UV.x));
	float core = 1.0 - smoothstep(0.04, 0.38, abs(UV.x));
	float halo = 1.0 - smoothstep(0.13, 0.98, abs(UV.x));
	float age = 0.42 + 0.58 * pow(clamp(UV.y, 0.0, 1.0), 0.6);
	// Soften projected paths over the magnified photosphere, never change their vertices.
	float toward_disc = length((SCREEN_UV - overview_star.xy) * VIEWPORT_SIZE)
		/ max(1.0, overview_star.z * VIEWPORT_SIZE.x);
	float display_visibility = mix(1.0, smoothstep(1.0, 1.44, toward_disc) * mix(0.68, 1.0, smoothstep(1.44, 3.2, toward_disc)), overview_glow);
	ALBEDO = COLOR.rgb * mix(1.7, 1.03, overview_glow);
	ALPHA = COLOR.a * mix(edge, (core * 0.75 + halo * 0.21) * age, overview_glow) * view_opacity * display_visibility;
}
