shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
uniform sampler2D day_map : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D night_map : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_map : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D specular_map : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D cloud_map : filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool earth = false;
uniform bool ring_shadow = false;
uniform vec3 ring_plane_normal = vec3(0.0, 1.0, 0.0);
uniform sampler2D ring_shadow_map : filter_linear_mipmap, repeat_disable;
uniform vec3 sun_direction = vec3(-1.0, 0.0, 0.0);
uniform float visual_time = 0.0;
varying vec3 local_normal;
varying vec3 local_sun;
varying vec3 world_normal;
varying vec3 world_tangent;
varying vec3 world_bitangent;

void vertex() {
	local_normal = NORMAL;
	local_sun = transpose(mat3(MODEL_MATRIX)) * sun_direction;
	world_normal = MODEL_NORMAL_MATRIX * NORMAL;
	world_tangent = mat3(MODEL_MATRIX) * TANGENT;
	world_bitangent = mat3(MODEL_MATRIX) * BINORMAL;
}

void fragment() {
	vec2 uv = vec2(UV.x + visual_time * 0.006, UV.y);
	vec3 day = texture(day_map, uv).rgb;
	ALBEDO = day;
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
	if (earth) {
		float sea = texture(specular_map, uv).r;
		vec3 sun = normalize(sun_direction);
		float n_dot_l = dot(normalize(world_normal), sun);
		// Follow the sunlight across the raised cloud shell, not a fixed screen-space offset.
		float lat_scale = max(sin(PI * UV.y), 0.15);
		vec2 projected = vec2(dot(sun, normalize(world_tangent)) / (TAU * lat_scale),
			dot(sun, normalize(world_bitangent)) / PI);
		vec2 cloud_uv = vec2(UV.x + visual_time * 0.0065, UV.y);
		float cloud = texture(cloud_map, cloud_uv + projected * 0.005 / max(n_dot_l, 0.16)).r;
		float shade = smoothstep(0.20, 0.90, cloud) * smoothstep(-0.02, 0.18, n_dot_l);
		ALBEDO = day * mix(vec3(0.88, 0.89, 0.91), vec3(0.58, 0.73, 0.86), sea) * (1.0 - 0.38 * shade);
		ROUGHNESS = mix(0.90, 0.36, sea);
		SPECULAR = mix(0.16, 0.34, sea);
		NORMAL_MAP = texture(normal_map, uv).rgb;
		NORMAL_MAP_DEPTH = 0.32;
		// Remove the map's faint blue photographic background; keep actual light clusters.
		vec3 lights = texture(night_map, uv).rgb;
		float cities = smoothstep(0.0035, 0.035, max(lights.r, lights.g) - lights.b * 0.60);
		float darkness = 1.0 - smoothstep(-0.16, 0.06, n_dot_l);
		EMISSION = lights * vec3(1.43, 1.15, 0.83) * cities * darkness;
	}
}
