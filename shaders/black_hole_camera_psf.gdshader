// Bounded post-tonemap lens scatter. The 3-D subviewport is already composited
// (including transparent surfaces); its parent draws the composer afterwards.
// A positive multi-scale kernel approximates the skirt of a camera point-spread
// function, not a second emitting disk or a brightness painted on the shadow.
shader_type canvas_item;
render_mode unshaded, blend_add;
uniform sampler2D scene_color : hint_screen_texture, repeat_disable, filter_linear_mipmap;
uniform vec2 source_center_px;
uniform float shadow_px = 64.0;
uniform float lens_width_px = 16.0;
uniform float gain : hint_range(0.0, 2.0) = 0.42;

// The source is actual resolved scene colour. Reject cold sky, noise and black;
// blurred values are low-contrast on the wide skirt, so avoid a hard threshold.
vec3 sample_source(vec2 uv, vec2 texel, float lod) {
	vec3 c = textureLod(scene_color, clamp(uv, vec2(0.0), vec2(1.0)), lod).rgb;
	float near_hole = 1.0 - smoothstep(5.9, 7.2, length(uv / texel - source_center_px) / shadow_px);
	float bright_neutral = smoothstep(0.16, 0.64, min(c.r, min(c.g, c.b)));
	float warm = max(bright_neutral, smoothstep(0.005, 0.13, c.r - c.b));
	float exposure = smoothstep(0.03, 0.33, dot(c, vec3(0.30, 0.59, 0.11)));
	return c * (near_hole * warm * exposure);
}

void fragment() {
	vec2 uv = SCREEN_UV;
	vec2 px = SCREEN_PIXEL_SIZE;
	float spread = max(2.0, lens_width_px);
	float lod = max(0.0, log2(spread) - 0.65);
	// Summed, approximately normalized low-pass lobes. Off-centre samples
	// soften the square texel footprint of a mip; the wide tail is faint.
	vec3 shoulder = sample_source(uv, px, max(0.0, lod - 1.65)) * 0.21;
	vec3 skirt = sample_source(uv, px, lod + 0.48) * 0.19;
	for (int i = 0; i < 6; ++i) {
		float angle = 6.2831853 * (float(i) + 0.21) / 6.0;
		vec2 d = vec2(cos(angle), sin(angle)) * spread * px;
		shoulder += sample_source(uv + d * 0.58, px, lod) * 0.061;
		skirt += sample_source(uv + d * 1.58, px, lod + 1.1) * 0.039;
	}
	// Non-emissive pixels receive light only from the positive kernel.
	// An ACES highlight is already close to white; reserve display headroom.
	vec3 base = textureLod(scene_color, uv, 0.0).rgb;
	float radius = length(uv / px - source_center_px) / shadow_px;
	float bounds = 1.0 - smoothstep(6.5, 8.2, radius);
	// A slight cold transmission in the broad skirt contrasts with the warm
	// disk without introducing light when its actual source is black.
	vec3 skirt_tint = vec3(0.86, 1.02, 1.33);
	vec3 headroom = max(vec3(0.0), vec3(1.0) - base);
	// This is a display-referred approximation after 3-D tonemapping. Use
	// its shoulder to conserve visible texture on already exposed disk lanes;
	// the light falling into the dark, occluding silhouette is not attenuated.
	float exposed = smoothstep(0.045, 0.44, dot(base, vec3(0.30,0.59,0.11)));
	float shoulder_rolloff = mix(1.0, 0.46, exposed);
	COLOR = vec4((shoulder + skirt * skirt_tint) * headroom * mix(vec3(1.0),headroom,0.55) * (gain * bounds * shoulder_rolloff), 1.0);
}
