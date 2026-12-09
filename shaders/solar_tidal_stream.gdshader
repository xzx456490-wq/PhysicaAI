// Optical depiction around the live two-parcel line. Not fluid or radiation physics.
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;
uniform float phase = 0.0;
uniform float px = 0.001;
uniform float span = 0.05;
uniform float band = 0.01;
uniform vec3 axis_world = vec3(1.0,0.0,0.0);
uniform vec3 side_world = vec3(0.0,1.0,0.0);
uniform vec3 lift_world = vec3(0.0,0.0,1.0);
varying float weight;
varying float grain;
varying vec3 ink;
void vertex() {
	vec4 d = INSTANCE_CUSTOM;
	float k = d.x*2.0-1.0;
	float age = phase+0.05*d.w;
	float bloom_width = (0.24+0.76*sqrt(max(0.0,1.0-k*k))) * (0.74+0.62*phase);
	vec2 jitter = d.yz*2.0-1.0;
	vec3 p = MODEL_MATRIX[3].xyz + axis_world*(k*span) + bloom_width*band*(side_world*jitter.x+lift_world*jitter.y);
	vec4 eye = VIEW_MATRIX*vec4(p,1.0);
	vec2 direction = normalize((VIEW_MATRIX*vec4(axis_world,0.0)).xy + vec2(0.00001,0.0));
	grain = step(0.21,fract(d.w*13.71));
	float size = mix(3.15,0.72+1.28*d.w,grain);
	vec2 v = direction*VERTEX.x*(1.0+2.6*grain) + vec2(-direction.y,direction.x)*VERTEX.y;
	POSITION = PROJECTION_MATRIX*vec4(eye.xy+v*size*px,eye.z,1.0);
	float window = smoothstep(0.0,0.10,phase)*(1.0-smoothstep(0.50,1.0,age));
	float edge = 1.0-smoothstep(0.68,1.0,abs(k));
	weight = window*(0.25+0.68*d.w)*mix(0.24,0.88,grain)*(0.28+0.72*edge);
	// Thin warm debris can stand out in partial absorption against a bright disk.
	ink = mix(vec3(0.28,0.047,0.015),vec3(1.70,0.43,0.086),smoothstep(0.27,0.87,d.w)*(1.0-0.53*age));
}
void fragment() {
	vec2 p = UV*2.0-1.0;
	ALBEDO = ink;
	ALPHA = max(0.0,exp(-dot(p,p)*mix(3.5,5.2,grain))-0.018)*weight;
}
