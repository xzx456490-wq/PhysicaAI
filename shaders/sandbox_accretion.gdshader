// Stylized optically thin accretion disk; NOT a relativistic ray trace.
shader_type spatial;
render_mode unshaded, cull_disabled, blend_add, depth_draw_never;
uniform float visual_time = 0.0;
void fragment(){
	float r=UV.x, az=UV.y*6.2831853;
	float turn=az+2.2*r-visual_time*(0.21/(0.34+r));
	float streams=0.5+0.5*sin(71.0*r+1.4*sin(5.0*turn)+0.5*sin(13.0*turn-3.0*r));
	float bands=0.5+0.5*sin(21.0*r+1.6*sin(3.0*turn+4.0*r));
	float edge=smoothstep(0.0,0.08,r)*(1.0-smoothstep(0.55,1.0,r));
	float strength=edge*exp(-2.4*r)*(0.3+0.7*streams)*(0.65+0.35*bands)*(0.72+0.28*cos(az));
	ALBEDO=mix(vec3(3.1,1.45,0.68),vec3(1.7,0.27,0.07),smoothstep(0.0,0.73,r));
	ALPHA=strength;
}
