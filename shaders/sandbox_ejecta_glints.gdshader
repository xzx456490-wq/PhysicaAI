// Fine particulate ejecta: GPU billboards, never registered in the numerical solver.
shader_type spatial;
render_mode unshaded, cull_disabled, blend_mix, depth_draw_never, shadows_disabled;
uniform float phase = 0.0;
uniform float effect_size = 1.0;
uniform vec3 bulk_offset = vec3(0.);
uniform vec3 palette = vec3(1.9,0.38,0.08);
varying float seed;
varying float fade;
varying float temp;
void vertex(){
	seed=INSTANCE_CUSTOM.w;
	vec3 velocity=(INSTANCE_CUSTOM.xyz*2.-1.)*1.55;
	float speed=length(velocity);
	float t=max(0.,phase-fract(seed*36.71)*0.065);
	float travel=(1.70+0.23*fract(seed*59.2))*pow(t,0.77);
	vec3 center=MODEL_MATRIX[3].xyz+bulk_offset+effect_size*velocity*travel;
	vec3 c=(VIEW_MATRIX*vec4(center,1.)).xyz;
	float size=effect_size*(0.0015+0.0055*pow(seed,2.8))*(1.-0.40*t);
	// Anti-alias subpixel grains where the actual plume is resolved, not at overview scale.
	float pixel=max(0.00000001,abs(c.z)*2./(VIEWPORT_SIZE.y*PROJECTION_MATRIX[1][1]));
	size=max(size,min(pixel*0.85,effect_size*0.009));
	vec2 d=(VIEW_MATRIX*vec4(velocity,0.)).xy;
	d=normalize(d+vec2(0.0001,0.));
	vec2 o=(d*VERTEX.x*(1.12+speed*0.36)+vec2(-d.y,d.x)*VERTEX.y)*size;
	POSITION=PROJECTION_MATRIX*vec4(c.xy+o,c.z,1.);
	fade=smoothstep(0.,0.044,t)*(1.-smoothstep(0.46+0.14*seed,0.85+0.15*seed,t));
	temp=clamp(t*1.10+0.39*fract(seed*17.2)+speed*0.09,0.,1.);
}
void fragment(){
	vec2 p=UV*2.-1.;
	float r=dot(p,p);
	float sh=1.-smoothstep(0.13,1.,r);
	vec3 hot=mix(vec3(4.1,2.4,1.0),palette,smoothstep(0.10,0.54,temp));
	vec3 cooled=mix(hot,vec3(0.32,0.25,0.23),smoothstep(0.34,0.98,temp));
	ALBEDO=cooled*(0.43+0.74*fract(seed*41.31));
	ALPHA=sh*fade*(0.62+0.35*seed);
}
