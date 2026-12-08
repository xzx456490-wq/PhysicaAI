// Local, analytic image of an illustrative thin emitting disk around a nonspinning hole.
// No scene copy, ray marching, external texture, or force/capture input. The direct
// image uses the approximate bending relation 1-cos(alpha) ~ (1-Rs/r)(1-cos(psi)).
// Higher-order light is a narrow visual approximation, NOT a GR or gas solver.
shader_type spatial;
render_mode unshaded, cull_disabled, blend_add, depth_draw_never, shadows_disabled, fog_disabled;

uniform float visual_time = 0.0;
uniform float shadow_radius = 1.0;
varying vec3 axis_n;
varying vec3 axis_x;
varying vec3 axis_z;
varying float apparent;
varying float world_radius;

void vertex() {
	vec3 center = MODELVIEW_MATRIX[3].xyz;
	vec3 facing = normalize(-center);
	vec3 ref_up = abs(facing.y) < 0.98 ? vec3(0,1,0) : vec3(0,0,1);
	vec3 right = normalize(cross(ref_up, facing));
	vec3 up = cross(facing, right);
	mat3 eye_frame = transpose(mat3(right, up, facing));
	axis_x = eye_frame * normalize(MODELVIEW_MATRIX[0].xyz);
	axis_n = eye_frame * normalize(MODELVIEW_MATRIX[1].xyz);
	axis_z = eye_frame * normalize(MODELVIEW_MATRIX[2].xyz);
	float s = length(MODEL_MATRIX[0].xyz);
	world_radius = shadow_radius*s;
	float q = min(0.94, world_radius/max(0.000001,length(center)));
	apparent = inversesqrt(1.0-q*q);
	MODELVIEW_MATRIX = mat4(vec4(right*s,0.0), vec4(up*s,0.0), vec4(facing*s,0.0), vec4(center,1.0));
}

float hash2(vec2 p) {
	vec3 q = fract(p.xyx * vec3(0.1031, 0.1030, 0.0973));
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y)*q.z);
}

float noise2(vec2 p) {
	vec2 i = floor(p), f = fract(p);
	f = f*f*(3.0-2.0*f);
	return mix(mix(hash2(i),hash2(i+vec2(1,0)),f.x),
	           mix(hash2(i+vec2(0,1)),hash2(i+vec2(1,1)),f.x),f.y);
}

vec2 turn(vec2 v, float a) {
	return vec2(v.x*cos(a)-v.y*sin(a), v.x*sin(a)+v.y*cos(a));
}

vec4 disk_image(vec2 ray, vec3 n, float side, float b, float pix) {
	// Finite optical scale height prevents an infinitesimal edge-on singularity.
	vec3 src = normalize(vec3(ray*max(abs(n.z),0.095), -dot(n.xy,ray)*side));
	float mu = clamp(src.z,-1.0,1.0);
	float k = 0.38490018*(1.0-mu)*(1.0-mu); // Rs / shadow radius = 2/(3 sqrt(3))
	float r = 2.0*b*b/max(0.0001, sqrt(k*k + 4.0*(1.0-mu*mu)*b*b) + k);
	float rw = clamp(fwidth(r),0.015,0.24);
	float inner = smoothstep(1.12-rw,1.42+rw,r);
	float edge = 1.0-smoothstep(3.0,4.55,r);
	float x = max(r-1.28,0.0);
	float density = inner*edge * (0.78*exp(-1.20*x)+0.22*exp(-0.45*x));
	vec2 dir = vec2(dot(src, normalize(axis_x)),dot(src,normalize(axis_z)));
	float t = visual_time*0.095;
	// Radially sheared eddies, not a radial sine/tiling ring texture.
	vec2 wind = turn(dir,0.78*log(max(1.0,r))-0.2*t)*(2.0+0.54*r);
	float eddy = noise2(wind + vec2(1.39,7.82));
	float warp = noise2(wind*2.34+vec2(2.52,3.71));
	vec2 flow = turn(dir, 2.1*log(max(r,1.0)) - t/(0.7+0.30*r) + 0.26*eddy);
	float broad = noise2(flow*(1.9 + 0.80*r)+vec2(2.7,-0.8));
	float mid = noise2(turn(flow,1.4 + 0.44*warp + 1.7*log(max(r,1.0)))*(3.0+1.3*r));
	vec2 fine_q = turn(dir,4.4*log(max(r,1.0))-t*0.56+0.30*broad+0.21*eddy)*(5.5+1.1*r);
	float resolvable = 1.0-smoothstep(0.24,1.05,max(length(dFdx(fine_q)),length(dFdy(fine_q))));
	float fine = (noise2(fine_q)-0.5)*resolvable;
	float lane = smoothstep(0.32,0.75,mid + fine*0.32);
	float flow_value = (0.48 + 0.52*broad + 0.34*eddy + 0.27*fine)*(0.79+0.38*lane);
	float los = dot(cross(n,src),vec3(0,0,1));
	float beam = pow(1.0/(1.0-0.32*los/sqrt(max(1.0,r*0.63))),2.7);
	float hot = clamp(0.73*exp(-0.98*x) + 0.17*los + 0.12*broad,0.0,1.0);
	vec3 amber = vec3(0.76,0.14,0.032);
	vec3 gold = vec3(1.72,0.75,0.30);
	vec3 cream = vec3(2.22,1.74,1.18);
	vec3 thermal = mix(mix(amber,gold,smoothstep(0.0,0.68,hot)),cream,smoothstep(0.48,1.0,hot));
	float occult = mix(smoothstep(0.992-pix,1.02+pix,b),1.0,smoothstep(0.0,0.3,mu));
	vec3 light = 0.84*thermal*density*beam*flow_value*occult;
	return vec4(light, max(0.0,r*mu)*smoothstep(0.0,0.025,density));
}

void fragment() {
	vec2 p = vec2(UV.x-0.5, 0.5-UV.y)*10.0/apparent;
	float b = max(length(p),0.0001);
	vec2 ray = p/b;
	vec3 n = normalize(axis_n);
	float tilt = sqrt(max(0.0,1.0-n.z*n.z));
	float pix = clamp(fwidth(b),0.006,0.17);
	// Both faces are visible symmetrically when the line of sight is in the
	// disk plane. Cross-fade these images instead of flipping the arc abruptly.
	float w = smoothstep(-0.13,0.13,n.z);
	vec4 direct;
	if (w<=0.0) {
		direct = disk_image(ray,n,-1.0,b,pix);
	} else if (w>=1.0) {
		direct = disk_image(ray,n,1.0,b,pix);
	} else {
		vec4 a = disk_image(ray,n,-1.0,b,pix);
		vec4 c = disk_image(ray,n,1.0,b,pix);
		direct = vec4(mix(a.rgb,c.rgb,w), max(a.a*(1.0-w),c.a*w));
	}
	vec3 light = direct.rgb;
	// Dim returned light from the opposite face converges just outside the shadow.
	// Broaden subpixel features while conserving their integrated brightness.
	float width = 0.018 + 0.025*tilt;
	float footprint = sqrt(width*width + 0.30*pix*pix);
	float rim = exp(-pow((b-1.06)/footprint,2.0)) * (width/footprint);
	float rim_los = n.x*ray.y - n.y*ray.x;
	light += vec3(1.10,0.58,0.26)*rim*(0.06+0.23*tilt)*pow(1.0+0.50*rim_los,2.5);
	// The near-side plasma is in front of the shadow sphere, not painted on
	// its surface. Test at the emitting depth; intervening planets still win.
	float dz = min(direct.a*world_radius, length(VERTEX)*0.83);
	vec4 clip = PROJECTION_MATRIX * vec4(VERTEX + normalize(VIEW)*dz,1.0);
	DEPTH = clamp(clip.z/clip.w,0.0,1.0);
	ALBEDO = light;
	ALPHA = (1.0-smoothstep(4.55,4.98,b));
}
