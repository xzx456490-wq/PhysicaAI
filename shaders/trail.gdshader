shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, shadows_disabled;
uniform float view_opacity : hint_range(0.0, 1.0) = 1.0;
uniform float overview_glow : hint_range(0.0, 1.0) = 0.0;

// Slot 0 in UV2 means "not a stellar history". A star's own past centre
// is a line annotation, not a luminous filament inside its present body.
// No depth substitution for unrelated histories, and no per-pixel body loop.
uniform vec4 source_star_spheres[64];
varying vec4 own_shell;

void vertex() {
	own_shell = vec4(0.0);
	int slot = int(UV2.x + 0.5) - 1;
	if (slot >= 0 && slot < 64) {
		vec4 sphere = source_star_spheres[slot];
		if (sphere.w > 0.0) {
			// Subtract the translated trail and body origins before adding
			// the local sample, preserving the floating-origin convention.
			vec3 from_center = (MODEL_MATRIX[3].xyz - sphere.xyz) + mat3(MODEL_MATRIX)*VERTEX;
			own_shell = vec4(from_center/sphere.w,1.0);
		}
	}
	// Expand the actual integrated centreline in pixels. Project the tangent as a
	// direction (w=0) so radial segments narrow continuously without NaNs.
	vec4 clip = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	vec4 along = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(NORMAL, 0.0);
	vec2 dir = (along.xy * clip.w - clip.xy * along.w) * VIEWPORT_SIZE;
	vec2 side = vec2(-dir.y, dir.x) * inversesqrt(max(dot(dir, dir), 0.00000001));
	clip.xy += side * UV.x * 2.0 * mix(1.05, 1.7, overview_glow) * clip.w / VIEWPORT_SIZE;
	POSITION = clip;
}
void fragment() {
	// Interpolate the actual 3-D centreline, NOT squared vertex distances:
	// a single long chord can enter and leave the sphere with both ends out.
	if (own_shell.w > 0.5 && dot(own_shell.xyz,own_shell.xyz)<1.0) { discard; }
	float edge = 1.0 - smoothstep(0.10, 1.0, abs(UV.x));
	float core = 1.0 - smoothstep(0.04, 0.38, abs(UV.x));
	float halo = 1.0 - smoothstep(0.13, 0.98, abs(UV.x));
	float age = 0.42 + 0.58 * pow(clamp(UV.y, 0.0, 1.0), 0.6);
	// Native depth hides only the part behind opaque geometry, not the foreground path.
	ALBEDO = COLOR.rgb * mix(1.7, 1.03, overview_glow);
	ALPHA = COLOR.a * mix(edge, (core * 0.75 + halo * 0.21) * age, overview_glow) * view_opacity;
}
