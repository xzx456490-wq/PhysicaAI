// Optical glow of an actual surface contact. No blast force or fictitious debris bodies.
shader_type spatial;
render_mode unshaded, cull_disabled, blend_add, depth_draw_never, shadows_disabled;
uniform float phase = 0.0;
uniform int impact_kind = 0;
uniform float variant = 0.0;
uniform float intensity = 1.0;
uniform vec3 impact_axis = vec3(1.0, 0.0, 0.0);
varying vec2 flattened_axis;
void vertex() {
	vec3 c=(VIEW_MATRIX*MODEL_MATRIX[3]).xyz;
	MODELVIEW_MATRIX=mat4(vec4(1.,0.,0.,0.),vec4(0.,1.,0.,0.),vec4(0.,0.,1.,0.),vec4(c,1.));
	vec2 d=(VIEW_MATRIX*vec4(impact_axis,0.0)).xy;
	flattened_axis=length(d)>0.02?normalize(d):vec2(1.,0.);
}
float hash21(vec2 p){
	p=fract(p*vec2(0.1031,0.11369));p+=dot(p,p.yx+19.19);
	return fract((p.x+p.y)*p.x);
}
float fog(vec2 p){
	vec2 a=floor(p), f=fract(p); f=f*f*(3.0-2.0*f);
	return mix(mix(hash21(a),hash21(a+vec2(1,0)),f.x),mix(hash21(a+vec2(0,1)),hash21(a+vec2(1,1)),f.x),f.y);
}
void fragment() {
	float t=clamp(phase,0.0,1.0);
	vec2 p=UV*2.0-1.0;
	vec2 n=flattened_axis;
	vec2 q=vec2(dot(p,n),dot(p,vec2(-n.y,n.x)));
	float r=length(q), a=atan(q.y, q.x+1e-6), wing=max(q.x,0.0);
	float peak=exp(-10.5*t);
	float live=smoothstep(0.02,0.23,t)*(1.0-smoothstep(0.35,1.0,t));
	// High color temperature contact core decays into a warm, asymmetric luminous plume.
	float core=exp(-r*r/(0.0009+0.018*peak))*peak;
	float glow=exp(-r*(6.0+4.0*t))*(0.18+peak*0.95);
	float layers=fog(q*13.0-vec2(5.2*t,0.0)+variant)+0.48*fog(q*31.0-vec2(8.3*t,0.0)-variant);
	float fan=pow(max(0.0,cos(a)),1.8)*exp(-abs(q.y)*(7.0+3.5*t));
	float shock=0.15+0.75*t;
	float wave=exp(-abs(r-shock-0.052*layers)/(0.022+0.046*t))*0.78;
	float veil=(0.48*exp(-3.4*wing)+wave)*fan*live*smoothstep(0.20,1.04,layers);
	float rays=pow(0.5+0.5*sin(17.0*a+variant+0.8*sin(7.0*a)),9.0)*exp(-r*6.8)*peak*0.24;
	vec3 late=impact_kind==2?vec3(0.69,0.38,2.05):vec3(2.18,0.42,0.062);
	vec3 hot=mix(late,vec3(4.10,3.25,2.30),clamp(core*3.5+peak*0.46,0.0,1.0));
	float e=(core*1.7+glow*0.65+veil*(impact_kind==1?1.0:0.49)+rays)*intensity;
	ALBEDO=hot;
	ALPHA=clamp(e*(1.0-smoothstep(0.78,1.0,r)),0.0,1.0);
}
