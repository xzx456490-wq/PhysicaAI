shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

instance uniform float horizon_world = 0.0;
varying float fade;
// Locator at the true depth, NOT a collision surface. Exact solver points
// have a tiny cool centre; unresolved horizons have an open, warm diamond.
void vertex() {
	vec4 center = MODELVIEW_MATRIX * vec4(0.0,0.0,0.0,1.0);
	vec4 p = PROJECTION_MATRIX * center;
	float px_radius = horizon_world * PROJECTION_MATRIX[1][1] * VIEWPORT_SIZE.y / (2.0 * max(-center.z,1e-12));
	fade = 1.0 - smoothstep(0.35,1.5,px_radius);
	p.xy += (UV * 2.0 - 1.0) * ((horizon_world > 0.0 ? 8.0 : 4.0) / VIEWPORT_SIZE) * p.w;
	POSITION = p;
}
void fragment() {
	vec2 p = UV*2.0-1.0;
	float ink = horizon_world > 0.0 ? 1.0-smoothstep(0.09,0.32,abs(abs(p.x)+abs(p.y)-0.70)) :
			1.0-smoothstep(0.30,1.0,length(p));
	ALBEDO = horizon_world > 0.0 ? vec3(1.0,0.67,0.36) : vec3(0.74,0.87,0.94);
	ALPHA = 0.9*ink*fade;
}
