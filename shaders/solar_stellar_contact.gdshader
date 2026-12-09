shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, blend_mix;
uniform float phase : hint_range(0.0,1.0) = 0.0;
uniform float strength : hint_range(0.0,1.0) = 0.0;
uniform bool plume = false;
float hash21(vec2 p) {
	p = fract(p * vec2(0.1031,0.1030));
	p += dot(p,p.yx + 31.32);
	return fract((p.x + p.y) * p.y);
}
float turbulence(vec2 p) {
	vec2 i = floor(p), f = fract(p);
	f = f*f*(3.0-2.0*f);
	return mix(mix(hash21(i),hash21(i+vec2(1,0)),f.x),mix(hash21(i+vec2(0,1)),hash21(i+vec2(1)),f.x),f.y);
}
void vertex() {
	if (plume) {
		float rise = (0.08+0.92*smoothstep(0.005,0.28,phase))*(1.0-0.77*smoothstep(0.42,0.96,phase));
		VERTEX += normalize(VERTEX)*UV2.x*rise;
	}
}
void fragment() {
	float p = clamp(phase,0.0,1.0);
	float fade = 1.0-smoothstep(0.57,1.0,p);
	vec3 color;
	float a;
	if (plume) {
		float strand = pow(max(0.,sin(UV.y*3.141593)),0.8);
		float tip = sin(UV.x*3.141593);
		float flow = 0.15+0.85*turbulence(vec2(UV.x*8.0-p*2.0,UV2.y*18.0));
		float front = 1.0-smoothstep(0.06+p*4.5,0.27+p*4.5,UV.x);
		a = strand*tip*front*fade*(0.21+0.46*flow);
		color = mix(vec3(1.25,0.12,0.022),vec3(5.7,2.45,0.71),pow(flow,1.1)*fade);
	} else {
		vec2 q = (UV-0.5)*2.0;
		float theta = atan(q.y,q.x+0.000001);
		float broad = turbulence(q*3.4 + vec2(-p*0.57,p*0.23));
		float eddy = 0.63*turbulence(q*12.0 + 2.0*broad - p*0.72)
					+ 0.37*turbulence(q*30.0 - 2.0*broad + p*0.36);
		float r = length(q) + (broad-0.5)*0.18 + (eddy-0.5)*0.05;
		float travel = 0.085+0.62*(1.0-exp(-p*3.9));
		// A one-sided turbulent pressure front, not a perfect luminous ring.
		float lobes = 0.16+0.84*smoothstep(-0.65,0.83,cos(theta+0.64)+0.30*cos(2.0*theta-0.7)+0.75*(broad-0.5));
		float wave = exp(-pow((r-travel)/0.092,2.0))*lobes*(0.44+0.68*eddy);
		float hot = exp(-r*r/(0.014+p*0.021))*(1.0-smoothstep(0.02,0.48,p));
		float plume_foot = exp(-dot(q*vec2(1.0,1.45),q*vec2(1.0,1.45))/(0.11+p*0.14))*smoothstep(0.37,0.75,eddy);
		float seam = exp(-pow((r-travel+0.13)/0.13,2.0))*smoothstep(0.035,0.29,p)*(0.4+0.6*broad);
		float intensity = min(1.0,hot+wave*(0.86-0.35*p)+plume_foot*0.58);
		color = mix(vec3(0.28,0.041,0.012),vec3(5.7+4.5*strength,2.55+1.5*strength,0.49+0.72*strength),pow(intensity,1.13));
		a = min(0.95,max(intensity,0.72*seam))*fade*(1.0-smoothstep(0.84,1.0,r));
	}
	if (a < 0.006) discard;
	ALBEDO = color;
	ALPHA = a;
}
