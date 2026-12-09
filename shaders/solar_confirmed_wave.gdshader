shader_type canvas_item;
render_mode unshaded, blend_add;

// Short photographic exposure of a confirmed event, never physical ejecta.
// Ordinary mergers expand; material crossing the black ball spirals inward.
uniform float phase : hint_range(0.0,1.0)=0.0;
uniform bool capture=false;
uniform float variation=0.0;
float hash21(vec2 p) {return fract(sin(dot(p,vec2(127.1,311.7)))*43758.5453);}
float noise21(vec2 p) {
	vec2 i=floor(p), f=fract(p); f=f*f*(3.0-2.0*f);
	return mix(mix(hash21(i),hash21(i+vec2(1,0)),f.x),
		mix(hash21(i+vec2(0,1)),hash21(i+vec2(1,1)),f.x),f.y);
}
void fragment() {
	vec2 p=UV*2.0-1.0;
	float r=length(p);
	vec2 d=p/max(r,0.0001);
	float a=atan(p.y,p.x), t=phase;
	float vapor=noise21(d*4.3+variation+0.38*t)+0.39*noise21(d*13.0+variation);
	float radius=capture ? mix(0.89,0.13,1.0-pow(1.0-t,1.3)) : 0.09+0.73*(1.0-exp(-3.4*t));
	float band=0.014+0.011*t;
	float rim=exp(-pow((r-radius*(0.91+0.1*vapor))/band,2.0));
	float wake=exp(-pow((r-(radius-0.047-vapor*0.012))/(band*3.1),2.0));
	float energy=1.0-smoothstep(0.34,1.0,t);
	float streak=pow(0.5+0.5*cos((capture?5.0:10.0)*a+(capture?20.0*r-11.0*t:7.0*vapor)+variation),5.0);
	float jets=exp(-r*(capture?1.7:3.8))*streak*(capture?smoothstep(.055,.19,r):1.0)*energy;
	float core=capture ? 0.0 : exp(-r*r/(0.009+0.014*exp(-5.0*t)))*exp(-5.6*t);
	float optical_depth=energy*(rim*(0.40+0.7*vapor)+0.44*wake)+0.5*jets+2.0*core;
	vec3 color=mix(vec3(1.0,0.38,0.065),vec3(1.0,0.86,0.51),clamp(rim+core,0.0,1.0));
	if(capture) color=mix(vec3(0.72,0.27,0.09),vec3(0.96,0.76,0.55),rim);
	COLOR=vec4(color,clamp(optical_depth,0.0,1.0)*(1.0-smoothstep(0.88,1.0,r)));
}
