// Unresolved mixed ejecta/condensate from a recorded disruption. These optical lobes
// have no extra mass, triggers, forced secondary flashes or fluid thermodynamics.
shader_type spatial;
render_mode unshaded, cull_disabled, blend_mix, depth_draw_never, shadows_disabled;
uniform float phase = 0.;
uniform float effect_size = 1.;
uniform vec3 bulk_offset = vec3(0.);
varying float seed;
varying float advect;
varying float fade;
void vertex(){
	seed=INSTANCE_CUSTOM.w;
	vec3 vel=(INSTANCE_CUSTOM.xyz*2.-1.)*1.55;
	float t=max(0.,phase-fract(seed*7.17)*0.085);
	float travel=1.48*pow(t,0.76);
	vec3 world=MODEL_MATRIX[3].xyz+bulk_offset+vel*travel*effect_size;
	vec3 c=(VIEW_MATRIX*vec4(world,1.)).xyz;
	float rad=effect_size*(0.012+(0.14+0.17*seed)*sqrt(t));
	float a=seed*31.796;
	vec2 ux=vec2(cos(a),sin(a)), uy=vec2(-ux.y,ux.x);
	vec2 o=(ux*VERTEX.x*(0.83+seed*0.41)+uy*VERTEX.y)*rad;
	POSITION=PROJECTION_MATRIX*vec4(c.xy+o,c.z,1.);
	advect=t;
	fade=smoothstep(0.,0.085,t)*(1.-smoothstep(0.42,1.,t));
}
float h(vec2 p){vec3 q=fract(vec3(p.xyx)*0.1031);q+=dot(q,q.yzx+33.33);return fract((q.x+q.y)*q.z);}
float n(vec2 p){vec2 i=floor(p),f=fract(p);f=f*f*(3.-2.*f);return mix(mix(h(i),h(i+vec2(1,0)),f.x),mix(h(i+vec2(0,1)),h(i+vec2(1)),f.x),f.y);}
void fragment(){
	vec2 p=UV*2.-1.; float r2=dot(p,p);
	if(r2>1.)discard;
	vec2 base=p*1.8+vec2(seed*57.3,seed*27.1);
	vec2 drift=vec2(advect,-0.46*advect);
	float broad=n(base+drift);
	vec2 w=base+vec2(broad, n(base*1.2-drift))*1.24;
	float f=0.55*broad+0.30*n(w*2.2-drift)+0.15*n(w*5.4+drift);
	float body=smoothstep(0.24,0.73,f+0.15*(1.-r2))*(1.-smoothstep(0.08,1.,r2+(0.51-f)*0.63));
	float cooling=clamp(advect*1.28+seed*0.18+0.15*(1.-f),0.,1.);
	vec3 col=mix(vec3(1.86,0.85,0.32),vec3(0.81,0.31,0.145),smoothstep(0.05,0.42,cooling));
	col=mix(col,vec3(0.32,0.265,0.255),smoothstep(0.30,0.89,cooling));
	ALBEDO=col*(0.63+0.67*f);
	ALPHA=body*fade*(0.24+0.25*f);
}
