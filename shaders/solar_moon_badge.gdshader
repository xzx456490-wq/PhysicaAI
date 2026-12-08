shader_type canvas_item;
render_mode unshaded;

uniform sampler2D moon_albedo : source_color, filter_linear_mipmap, repeat_enable;
uniform float tint_alpha = 1.0;

// Orthographic icon of the near side. This fixed illustrative lighting is
// deliberately independent of the actual lunar phase and simulation radius.
void fragment() {
	vec2 p = (UV * 2.0 - 1.0) / 0.94;
	float r = length(p);
	vec3 n = vec3(p.x, -p.y, sqrt(max(0.0, 1.0 - dot(p,p))));
	vec2 geo = vec2(0.5 + atan(n.x, max(0.0001, n.z)) / TAU,
		0.5 - asin(clamp(n.y, -1.0, 1.0)) / PI);
	vec3 albedo = texture(moon_albedo, geo).rgb;
	float maria = pow(clamp(dot(albedo, vec3(0.2126,0.7152,0.0722)), 0.0, 1.0), 0.82);
	float diffuse = pow(max(dot(n, normalize(vec3(-0.67, 0.44, 0.78))), 0.0), 0.78);
	float lum = clamp((0.12 + maria * 1.29) * (0.27 + diffuse * 0.77), 0.0, 1.0);
	float aa = max(fwidth(r), 0.025);
	float alpha = 1.0 - smoothstep(1.0 - 0.5*aa, 1.0 + 0.5*aa, r);
	COLOR = vec4(lum * vec3(1.00, 0.97, 0.91), alpha * tint_alpha);
}
