shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;
uniform float meter_per_pixel = 0.001;
uniform float spread = 0.05;
uniform float phase = 0.0;
varying float intensity;
varying float grain;
varying vec3 tint;
void vertex() {
	vec3 velocity = INSTANCE_CUSTOM.xyz;
	float seed = fract(sin(float(INSTANCE_ID+1)*47.106)*43761.122);
	vec3 origin = MODEL_MATRIX[3].xyz;
	vec3 shell = MODEL_MATRIX[0].xyz;
	float travel = (1.0-pow(1.0-phase,2.45));
	float age = phase + 0.04*seed;
	vec3 point = origin + spread*(shell*(0.041+0.052*travel) + velocity*(0.09+1.26*travel));
	vec4 eye = VIEW_MATRIX*vec4(point,1.0);
	vec2 flow = (VIEW_MATRIX*vec4(velocity,0.0)).xy + vec2(0.0001,0.0);
	flow = normalize(flow);
	grain = step(0.15,seed);
	float size_px = mix(2.45+1.8*age,0.53+0.79*fract(seed*13.0),grain);
	float stretch = mix(1.1,1.0+1.40*exp(-2.2*age),grain);
	vec2 diamond = flow*VERTEX.x*size_px*stretch+vec2(-flow.y,flow.x)*VERTEX.y*size_px;
	POSITION = PROJECTION_MATRIX*vec4(eye.xy+diamond*meter_per_pixel,eye.z,1.0);
	float window = smoothstep(0.0,0.09,phase)*(1.0-smoothstep(0.39,1.0,age));
	float heat = exp(-3.0*age);
	intensity = (0.09+0.42*INSTANCE_CUSTOM.w)*mix(0.08,0.63,grain)*window;
	tint = mix(vec3(0.85,0.24,0.065),vec3(1.34,0.74,0.40),clamp(heat+0.25*seed,0.,1.));
}
void fragment() {
	vec2 p = UV*2.0-1.0;
	float d = dot(p,p);
	ALBEDO = tint;
	ALPHA = max(0.0,exp(-mix(4.0,6.0,grain)*d)-0.013)*intensity;
}
