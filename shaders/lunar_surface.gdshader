shader_type spatial;
render_mode unshaded;

// Measured LROC color and LRO/LOLA relief. Detail affects shading only;
// crater heights never affect the collision sphere or satellite centre.
uniform sampler2D albedo_map : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D height_map : filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 near_side = vec3(0.0,0.0,1.0);
uniform vec3 sun_direction = vec3(1.0,0.0,0.0);
varying vec3 surface_normal;

void vertex() {
	surface_normal = MODEL_NORMAL_MATRIX * NORMAL;
}

void fragment() {
	vec3 n = normalize(surface_normal);
	vec3 up = vec3(0.0,1.0,0.0);
	vec3 f = normalize(near_side);
	vec3 e = cross(up,f);
	float lon = atan(dot(n,e),dot(n,f));
	float lat = asin(clamp(n.y,-1.0,1.0));
	float c = cos(lat);
	vec2 uv = vec2(fract(0.5 + lon/TAU),clamp(0.5 - lat/PI,0.001,0.999));
	vec2 texel = 1.0 / vec2(textureSize(height_map,0));
	float e_h = texture(height_map,uv + vec2(texel.x,0.0)).r;
	float w_h = texture(height_map,uv - vec2(texel.x,0.0)).r;
	float n_h = texture(height_map,vec2(uv.x,max(0.001,uv.y-texel.y))).r;
	float s_h = texture(height_map,vec2(uv.x,min(0.999,uv.y+texel.y))).r;
	vec3 equator = f*cos(lon) + e*sin(lon);
	vec3 east = e*cos(lon) - f*sin(lon);
	vec3 north = up*c - equator*sin(lat);
	// Deliberately slightly accentuated for legibility. JPEG height values
	// are treated as relative; constants are not scientific elevations.
	float polar_fade = smoothstep(0.04,0.20,c);
	float d_e = polar_fade * (e_h-w_h) * 0.018 / (2.0*TAU*texel.x*max(c,0.15));
	float d_n = polar_fade * (n_h-s_h) * 0.018 / (2.0*PI*texel.y);
	vec3 relief = normalize(n-east*d_e-north*d_n);
	float direct = max(dot(relief,sun_direction),0.0);
	float macro = dot(n,sun_direction);
	float terminator = smoothstep(-0.16,0.05,macro);
	vec3 surface = texture(albedo_map,uv).rgb;
	vec3 neutral = mix(vec3(dot(surface,vec3(0.2126,0.7152,0.0722))),surface,0.48);
	// Low night-side fill only; actual phase follows the simulated nearest star.
	ALBEDO = (neutral*1.05 + vec3(0.027)) * (0.032 + 1.05*pow(direct,0.78)*terminator);
}
