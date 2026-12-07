// Render a diffuse marker for one mass-bearing remnant. The visual sample
// points have no separate masses, temperature, or numerical interactions.
shader_type spatial;
render_mode unshaded, cull_disabled, blend_mix, depth_draw_never, shadows_disabled;
uniform float authored_radius = 1.;
uniform float cloud_age = 0.;
uniform vec3 light_direction = vec3(0.);
varying float seed;
varying float weight;
varying float lighting;
void vertex() {
	seed = INSTANCE_CUSTOM.x;
	// Each multimesh point is a fixed random local offset. The parent carries
	// the real UID and simulation position; its scale is the viewing scale.
	mat4 local_to_view = VIEW_MATRIX*MODEL_MATRIX;
	vec3 c = local_to_view[3].xyz;
	float radius = authored_radius*length(local_to_view[0].xyz);
	float px = abs(c.z)*2./max(1.,VIEWPORT_SIZE.y*PROJECTION_MATRIX[1][1]);
	float rad = radius*(0.014+0.039*pow(seed,3.4))*mix(1.0,0.65,smoothstep(21.0,78.0,radius/max(px,0.000000001)));
	float size = max(rad,min(px*0.84,radius*0.09));
	weight = min(1.,pow(rad/size,1.06));
	float d = 0.90+0.44*fract(seed*11.2);
	POSITION = PROJECTION_MATRIX*vec4(c.xy+VERTEX.xy*vec2(d,1.)*size,c.z,1.);
	vec3 to_observer = normalize(INV_VIEW_MATRIX[3].xyz-MODEL_MATRIX[3].xyz);
	float bounce = 0.52+0.24*dot(-light_direction,to_observer);
	lighting = mix(0.22,bounce,dot(light_direction,light_direction));
	lighting *= 0.62+0.69*INSTANCE_CUSTOM.y;
}
void fragment() {
	vec2 p=UV*2.-1.;
	float angle=atan(p.y+0.00001,p.x);
	float r=length(p)*(1.+0.042*sin(angle*5.+seed*62.));
	float edge=1.-smoothstep(0.24,1.,r);
	float afterglow=exp(-cloud_age*1.65)*0.15*pow(seed,2.4);
	ALBEDO=vec3(0.96,0.85,0.76)*lighting+vec3(1.45,0.62,0.24)*afterglow;
	ALPHA=edge*weight*(0.33+0.54*seed);
}
