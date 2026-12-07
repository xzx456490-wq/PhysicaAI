// Single-scattering ejecta approximation (no extra bodies and no radiation force).
shader_type spatial;
render_mode unshaded, cull_disabled, blend_mix, depth_draw_never, shadows_disabled;
uniform float travel = 0.;
uniform float effect_size = 1.;
uniform vec3 light_direction = vec3(0.);
varying float seed;
varying float alpha_scale;
varying float scatter;
void vertex(){
	seed = INSTANCE_CUSTOM.w;
	vec3 velocity = INSTANCE_CUSTOM.xyz*2.-1.;
	// Velocity is in units of incident speed; one crossing equals 1.5 target radii.
	vec3 world = MODEL_MATRIX[3].xyz + effect_size*1.5*travel*velocity;
	vec3 c = (VIEW_MATRIX*vec4(world,1.)).xyz;
	float texel = abs(c.z)*2./max(1.,VIEWPORT_SIZE.y*PROJECTION_MATRIX[1][1]);
	float rad = effect_size*(0.004+0.018*pow(seed,8.));
	float size = max(rad, min(texel*0.78,effect_size*0.025));
	vec2 stretch = vec2(1.0+0.30*fract(seed*27.16),1.);
	POSITION = PROJECTION_MATRIX*vec4(c.xy+VERTEX.xy*stretch*size,c.z,1.);
	alpha_scale = min(1.,pow(rad/size,1.15));
	// Modest angle-dependent scattering, not a quantitative photometric model.
	vec3 to_observer=normalize(INV_VIEW_MATRIX[3].xyz-world);
	float cosine=clamp(dot(-light_direction,to_observer),-1.,1.);
	float g=0.33;
	scatter=(1.-g*g)/pow(1.+g*g-2.*g*cosine,1.5)*dot(light_direction,light_direction);
}
void fragment(){
	vec2 p=UV*2.-1.;
	float ang=atan(p.y+0.00001,p.x);
	float contour = length(p)*(1.+0.12*sin(ang*5.+seed*43.1));
	float edge=1.-smoothstep(0.30,1.,contour);
	float visible=1.-smoothstep(3.7,6.4,travel);
	float hot=exp(-3.55*travel)*(0.32+0.68*pow(seed,4.));
	vec3 reflected=vec3(0.96,0.86,0.75)*(0.72+fract(seed*29.7)*0.42)*scatter;
	ALBEDO=reflected+hot*vec3(1.7,0.89,0.38);
	ALPHA=visible*edge*alpha_scale*(0.43+0.48*seed);
}
