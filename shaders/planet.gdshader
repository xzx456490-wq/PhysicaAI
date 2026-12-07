shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
uniform sampler2D day_map : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D night_map : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_map : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D specular_map : filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool earth = false;
uniform vec3 sun_direction = vec3(-1.0, 0.0, 0.0);
uniform float visual_time = 0.0;
uniform float night_strength = 1.8;
varying vec3 world_normal;

void vertex() {
	world_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

void fragment() {
	vec2 uv = vec2(UV.x + visual_time * 0.006, UV.y);
	vec3 day = texture(day_map, uv).rgb;
	ALBEDO = day;
	METALLIC = 0.0;
	ROUGHNESS = 0.88;
	SPECULAR = 0.24;
	if (earth) {
		float sea = texture(specular_map, uv).r;
		ROUGHNESS = mix(0.92, 0.20, sea);
		SPECULAR = mix(0.18, 0.58, sea);
		NORMAL_MAP = texture(normal_map, uv).rgb;
		NORMAL_MAP_DEPTH = 0.45;
		float darkness = 1.0 - smoothstep(-0.15, 0.13, dot(normalize(world_normal), normalize(sun_direction)));
		vec3 lights = texture(night_map, uv).rgb;
		EMISSION = pow(lights, vec3(1.25)) * darkness * night_strength;
	}
}
