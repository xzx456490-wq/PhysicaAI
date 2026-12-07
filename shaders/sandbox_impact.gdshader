// Brief local contact flash. Illustrative time/intensity, not a light curve,
// pressure shock in vacuum, accretion jet, or calibrated temperature.
shader_type spatial;
render_mode unshaded, cull_disabled, blend_add, depth_draw_never, shadows_disabled;
uniform float travel = 0.;
uniform float intensity = 1.;
void vertex(){
	vec3 c=(VIEW_MATRIX*MODEL_MATRIX[3]).xyz;
	MODELVIEW_MATRIX=mat4(vec4(1.,0.,0.,0.),vec4(0.,1.,0.,0.),vec4(0.,0.,1.,0.),vec4(c,1.));
}
void fragment(){
	vec2 p=UV*2.-1.;
	float r2=dot(p,p);
	float peak=exp(-15.*travel);
	float core=exp(-r2/(0.009+0.016*peak));
	float halo=exp(-r2/0.065)*0.12;
	ALBEDO=mix(vec3(2.7,1.02,0.36),vec3(4.0,3.3,2.2),peak);
	ALPHA=intensity*peak*(core*0.78+halo)*(1.-smoothstep(0.42,0.72,travel));
}
