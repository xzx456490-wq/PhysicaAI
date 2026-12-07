shader_type spatial;
render_mode unshaded, blend_add, cull_back, depth_draw_never, shadows_disabled;
uniform vec3 center = vec3(0.0);
uniform vec3 sun_direction = vec3(-1.0,0.0,0.0);
uniform float radius = 1.0;
uniform vec3 rayleigh = vec3(0.20, 0.48, 1.0);
uniform int sample_count = 12;
varying vec3 world_position;

vec2 sphere_hit(vec3 o, vec3 d, float r) {
	float b=dot(o,d); float c=dot(o,o)-r*r; float h=b*b-c;
	if(h<0.0) return vec2(-1.0);
	return vec2(-b-sqrt(h),-b+sqrt(h));
}
void vertex() {world_position=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz;}
void fragment() {
	// 单次散射近似，沿视线积分密度并估计光照路径；仅视觉，不参与引力。
	vec3 origin = (CAMERA_POSITION_WORLD-center)/radius;
	vec3 direction = normalize(world_position-CAMERA_POSITION_WORLD);
	vec2 hit = sphere_hit(origin,direction,1.065);
	float start=max(hit.x,0.0); float end=hit.y;
	vec2 ground=sphere_hit(origin,direction,1.0);
	if(ground.x>0.0) end=min(end,ground.x);
	float step_size=max(0.0,end-start)/float(sample_count);
	vec3 sum=vec3(0.0); float optical=0.0;
	vec3 sun=normalize(sun_direction);
	float mu=dot(direction,sun);
	float phase=0.75*(1.0+mu*mu);
	for(int i=0;i<24;i++) {
		if(i>=sample_count) break;
		vec3 p=origin+direction*(start+(float(i)+0.5)*step_size);
		float altitude=max(length(p)-1.0,0.0);
		float density=exp(-altitude/0.012);
		optical+=density*step_size;
		vec2 light_ground=sphere_hit(p+sun*0.0001,sun,1.0);
		if(light_ground.y>0.0 && light_ground.x>0.0) continue;
		vec2 light_hit=sphere_hit(p,sun,1.065);
		float light_step=max(light_hit.y,0.0)/4.0;
		float light_depth=0.0;
		for(int j=0;j<4;j++) {
			float h=max(length(p+sun*(float(j)+0.5)*light_step)-1.0,0.0);
			light_depth+=exp(-h/0.012)*light_step;
		}
		sum+=density*step_size*exp(-(optical+light_depth)*rayleigh*32.0);
	}
	ALBEDO=sum*rayleigh*phase*5.5;
	EMISSION=ALBEDO;
	ALPHA=1.0;
}
