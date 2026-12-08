// Unresolved angular/velocity density, not fluid or turbulent smoke. Each fixed
// Gaussian kernel is centered on a sample of the same ballistic curtain; its
// widening accounts for the unresolved velocity spread, with density dilution.
shader_type spatial;
render_mode unshaded, cull_disabled, blend_add, depth_draw_never, shadows_disabled;
uniform float travel = 0.;
uniform float effect_size = 1.;
uniform vec3 light_direction = vec3(0.);
varying float heat;
varying float opacity;
varying float scatter;
void vertex(){
	float seed=INSTANCE_CUSTOM.w;
	vec3 velocity=INSTANCE_CUSTOM.xyz*2.-1.;
	vec3 world=MODEL_MATRIX[3].xyz+effect_size*1.5*travel*velocity;
	vec3 c = (VIEW_MATRIX*vec4(world,1.)).xyz;
	float radius = effect_size*(0.037+(0.035+0.023*seed)*travel);
	vec2 axis=(VIEW_MATRIX*vec4(velocity,0.)).xy+vec2(0.00001,0.);
	axis=normalize(axis);
	vec2 offset=radius*(1.48*axis*VERTEX.x+vec2(-axis.y,axis.x)*VERTEX.y);
	POSITION=PROJECTION_MATRIX*vec4(c.xy+offset,c.z,1.);
	vec3 to_observer=normalize(INV_VIEW_MATRIX[3].xyz-world);
	float cosine=clamp(dot(-light_direction,to_observer),-1.,1.);
	float g=0.33;
	scatter=(1.-g*g)/pow(1.+g*g-2.*g*cosine,1.5)*dot(light_direction,light_direction);
	float diluted=1./pow(1.+travel*0.83,1.6);
	opacity=(0.029+0.06*seed)*diluted*(1.-smoothstep(3.8,6.4,travel));
	heat=exp(-3.9*travel);
}
void fragment(){
	float r2=dot(UV*2.-1.,UV*2.-1.);
	float core=max(0., exp(-4.8*r2)-0.00823);
	ALBEDO=vec3(0.88,0.83,0.76)*scatter+vec3(2.5,1.34,0.62)*heat;
	ALPHA=core*opacity;
}
