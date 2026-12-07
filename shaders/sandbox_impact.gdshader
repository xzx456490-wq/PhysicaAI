// Event marker at measured impact location. Halo/ripple is illustrative, not a debris solver.
shader_type spatial;
render_mode unshaded, cull_disabled, blend_add, depth_draw_never, shadows_disabled;
uniform float phase = 0.0;
uniform int impact_kind = 0; // 0 merger, 1 fragmentation, 2 capture
uniform float variant = 0.0;
void vertex() {
	vec3 c=(VIEW_MATRIX*MODEL_MATRIX[3]).xyz;
	MODELVIEW_MATRIX=mat4(vec4(1.,0.,0.,0.),vec4(0.,1.,0.,0.),vec4(0.,0.,1.,0.),vec4(c,1.));
}
void fragment() {
	vec2 xy=UV*2.0-1.0; float r=length(xy); float t=clamp(phase,0.0,1.0);
	float a=atan(xy.y,xy.x);
	float jag=sin(7.0*a+variant)+0.42*sin(17.0*a+variant*2.3);
	float rr=r*(1.0+0.032*jag);
	float front=0.16+0.69*t;
	float ring=exp(-abs(rr-front)/(0.031+0.035*t));
	float flash=exp(-r*(7.0+11.0*t))*exp(-4.1*t);
	float flare=pow(0.5+0.5*sin(9.0*a+variant+2.0*sin(5.0*a)),4.0)*exp(-4.3*r);
	float e=(1.0-t)*(0.68*ring+3.4*flash+(impact_kind==1?1.9:0.47)*flare);
	vec3 shade=impact_kind==2?vec3(0.54,0.46,1.12):mix(vec3(2.2,0.55,0.085),vec3(2.8,2.15,1.1),exp(-2.3*r));
	ALBEDO=shade; ALPHA=clamp(e*(1.0-smoothstep(0.82,1.0,r)),0.0,1.0);
}
