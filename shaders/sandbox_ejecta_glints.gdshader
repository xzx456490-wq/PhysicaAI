// Unresolved luminous grit for the first seconds of contact, not integrated debris.
// Major fragment bodies and their trajectories are rendered separately from solver samples.
shader_type spatial;
render_mode unshaded, cull_disabled, blend_add, depth_draw_never, shadows_disabled;
uniform float phase = 0.0;
uniform float effect_size = 1.0;
uniform vec3 palette = vec3(2.9,0.63,0.085);
varying float spark;
varying float fading;
void vertex() {
	vec4 data=INSTANCE_CUSTOM;
	vec3 dir=(data.xyz*2.0-1.0);
	float seed=data.w;
	float t=clamp(phase,0.0,1.0);
	float start=seed*0.12;
	float live=max(0.0,t-start);
	float speed=(0.27+0.94*fract(seed*7.729));
	float push=effect_size*speed*(0.36*live+0.85*sqrt(live));
	vec3 c=(VIEW_MATRIX*vec4(MODEL_MATRIX[3].xyz+dir*push,1.0)).xyz;
	vec2 ax=(VIEW_MATRIX*vec4(dir,0.0)).xy+vec2(0.0001,0.0); ax=normalize(ax);
	vec2 side=vec2(-ax.y,ax.x);
	float thin=effect_size*(0.005+seed*0.006)*(1.0-live*0.77);
	float tail=thin*(7.5+9.0*speed)*smoothstep(0.0,0.12,live);
	vec2 v=VERTEX.xy;
	VERTEX=vec3(c.xy+ax*(v.x*(thin+tail*0.65)-tail*0.34)+side*(v.y*thin),c.z);
	POSITION=PROJECTION_MATRIX*vec4(VERTEX,1.0);
	spark=seed;
	fading=smoothstep(0.0,0.035,live)*(1.0-smoothstep(0.24+seed*0.28,0.72+seed*0.25,live));
}
void fragment(){
	float front=smoothstep(0.02,0.85,UV.x);
	float edge=1.0-smoothstep(0.05,0.47,abs(UV.y-0.5));
	float cap=1.0-smoothstep(0.88,1.0,UV.x);
	float warm=clamp(phase*2.1+spark*0.36,0.0,1.0);
	ALBEDO=mix(vec3(4.5,3.2,1.55),palette,warm)*(0.65+1.1*spark);
	ALPHA=fading*front*edge*cap*(0.38+spark*0.62);
}
