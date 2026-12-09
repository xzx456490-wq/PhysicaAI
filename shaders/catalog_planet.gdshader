shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

// Single sourced optical appearance: rock albedo (Mercury/Mars) or cloud tops
// (Venus/giants). Unavailable channels have no sampler, no night emission and
// no invented terrain normal. Sunlight is the scene's native 3-D lighting.
uniform sampler2D day_map : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool ring_shadow = false;
uniform vec3 ring_plane_normal = vec3(0.0, 1.0, 0.0);
uniform sampler2D ring_shadow_map : filter_linear_mipmap, repeat_disable;
uniform vec3 sun_direction = vec3(-1.0, 0.0, 0.0);
uniform float visual_time = 0.0;
uniform float portrait_gain = 1.0;
varying float exposure;
varying vec3 local_normal;
varying vec3 local_sun;

void vertex() {
	local_normal = NORMAL;
	float radius = length(mat3(MODEL_MATRIX) * VERTEX);
	float view_ratio = radius / max(distance(CAMERA_POSITION_WORLD, MODEL_MATRIX[3].xyz), 1e-8);
	// No brightness rescaling on map-sized discs; a gradual, bounded exposure
	// correction in a resolved close-up, independent of the focus command.
	exposure = mix(1.0, portrait_gain, smoothstep(0.025,0.12,view_ratio));
	local_sun = transpose(mat3(MODEL_MATRIX)) * sun_direction;
}

void fragment() {
	ALBEDO = texture(day_map, vec2(UV.x + visual_time * 0.006, UV.y)).rgb * exposure;
	METALLIC = 0.0;
	ROUGHNESS = 0.88;
	SPECULAR = 0.24;
	// Intersect the actual inclined annulus toward the sun; its alpha carries the gaps.
	if (ring_shadow) {
		vec3 p = normalize(local_normal);
		vec3 l = normalize(local_sun);
		float den = dot(ring_plane_normal, l);
		if (abs(den) > 0.015) {
			float t = -dot(p, ring_plane_normal) / den;
			float u = (length(p + t * l) - 1.28) / (2.35 - 1.28);
			if (t > 0.0 && u > 0.0 && u < 1.0) {
				float opacity = texture(ring_shadow_map, vec2(u, 0.5)).a;
				ALBEDO *= 1.0 - 0.74 * opacity * smoothstep(0.0, 0.13, dot(p, l));
			}
		}
	}
}
