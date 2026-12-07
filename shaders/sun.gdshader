shader_type spatial;
render_mode unshaded;
uniform sampler2D surface_map : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float visual_time = 0.0;
uniform float intensity = 1.35;

float hash(vec3 p) {return fract(sin(dot(p, vec3(127.1,311.7,74.7))) * 43758.5453);}
float noise(vec3 p) {
	vec3 i = floor(p); vec3 f = fract(p); f = f*f*(3.0-2.0*f);
	return mix(mix(mix(hash(i),hash(i+vec3(1,0,0)),f.x),mix(hash(i+vec3(0,1,0)),hash(i+vec3(1,1,0)),f.x),f.y),mix(mix(hash(i+vec3(0,0,1)),hash(i+vec3(1,0,1)),f.x),mix(hash(i+vec3(0,1,1)),hash(i+vec3(1,1,1)),f.x),f.y),f.z);
}
void fragment() {
	vec2 uv = vec2(UV.x + visual_time * 0.002, UV.y);
	float texture_detail = texture(surface_map, uv).r;
	vec3 p = vec3(uv * vec2(180.0, 90.0), visual_time * 0.35);
	float granules = noise(p) * 0.6 + noise(p*2.7) * 0.4;
	float field = texture_detail * 0.55 + granules * 0.45;
	vec3 color = mix(vec3(0.55, 0.045, 0.003), vec3(1.0, 0.68, 0.20), smoothstep(0.12, 0.90, field));
	float limb = pow(max(dot(normalize(NORMAL), normalize(VIEW)), 0.0), 0.22);
	ALBEDO = color * intensity * mix(0.40, 1.0, limb);
	EMISSION = ALBEDO;
}
