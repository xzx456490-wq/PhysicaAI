// Cinematic thin emitting disc. Precomputed Schwarzschild light paths,
// fixed far-observer geometry on a local projected proxy. Art-directed
// emission only: neither gas dynamics nor the capture radius is computed here.
shader_type spatial;
render_mode unshaded, cull_disabled, blend_add, depth_draw_never, shadows_disabled, fog_disabled;

uniform sampler2D light_lut : filter_linear, repeat_disable;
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

float orbit_radius(float b, float phi) {
	float x = b <= 1.30 ? (b-0.04)/2.52 : 0.5+(b-1.30)/11.40;
	vec2 size = vec2(textureSize(light_lut, 0));
	vec2 coord = (vec2(clamp(x,0.0,1.0),clamp(phi/TAU,0.0,1.0))*(size-1.0)+0.5)/size;
	vec2 code = textureLod(light_lut, coord, 0.0).rg;
	float inverse_r = dot(code, vec2(0.99610895, 0.00389105));
	return 0.38490018/max(inverse_r, 1e-5); // lengths in apparent shadow radii
}

vec3 emitter(vec2 ray, vec3 n, float b, float phi, out float opacity, out float depth) {
	float r = orbit_radius(b, phi);
	float edge_width = clamp(fwidth(r)*0.25, 0.035, 0.16);
	// No optically bright gas in the model's plunging region (ISCO at 3 Rs).
	float inner = smoothstep(1.155-edge_width, 1.42+edge_width, r);
	float outer = 1.0-smoothstep(4.05, 5.2, r);
	float delta = max(0.0, r-1.26);
	float density = inner*outer;
	vec3 direction = vec3(ray*sin(phi),cos(phi));
	vec2 uv = vec2(dot(direction,normalize(axis_x)),dot(direction,normalize(axis_z)));
	float azimuth = atan(uv.y,uv.x);
	float winding = azimuth + 2.0*log(max(1.0,r))-visual_time*0.15/pow(max(1.0,r),0.85);
	vec2 swirled = vec2(cos(winding),sin(winding));
	float veins = noise2(swirled*3.1+vec2(r*2.6,0.55*r));
	float shear = noise2(swirled*6.5+vec2(r*4.2,-r*0.4));
	float speedsign = dot(cross(n,direction),vec3(0.0,0.0,1.0));
	float boost = pow(1.0/(1.0-0.15*speedsign/sqrt(max(1.0,r))),2.0);
	float glow = 1.66*density*exp(-0.87*delta)*(0.68+0.33*veins+0.18*shear)*boost;
	vec3 temperature = mix(vec3(0.70,0.79,1.04),vec3(1.06,1.01,0.91),0.73*exp(-0.72*delta));
	opacity = density*0.72;
	depth = max(0.0,r*direction.z) * smoothstep(0.03,0.18,density);
	return temperature*glow;
}

vec4 disc(vec2 ray, vec3 n, float b, float face) {
	// A small optical scale height makes the exactly edge-on view finite.
	float phi = atan(-face*max(abs(n.z),0.042), dot(n.xy,ray));
	phi = mod(phi,PI);
	float opacity = 0.0;
	float near_depth = 0.0;
	vec3 near_image = emitter(ray,n,b,phi,opacity,near_depth);
	float far_opacity = 0.0;
	float far_depth = 0.0;
	vec3 far_image = emitter(ray,n,b,phi+PI,far_opacity,far_depth);
	return vec4(near_image + far_image*(1.0-opacity)*0.72,near_depth);
}

void fragment() {
	vec2 p = vec2(UV.x-0.5, 0.5-UV.y)*10.0/apparent;
	float b = max(length(p),0.0001);
	vec2 ray = p/b;
	vec3 normal = normalize(axis_n);
	float w = smoothstep(-0.042,0.042,normal.z);
	vec4 images;
	if (w<=0.0) {
		images = disc(ray,normal,b,-1.0);
	} else if (w>=1.0) {
		images = disc(ray,normal,b,1.0);
	} else {
		images = mix(disc(ray,normal,b,-1.0),disc(ray,normal,b,1.0),w);
	}
	float pix = clamp(fwidth(b),0.006,0.13);
	float width = sqrt(0.009*0.009 + 0.42*pix*pix);
	float thin_ring = exp(-pow((b-1.016)/width,2.0))*0.009/width;
	float edge_on = sqrt(max(0.0,1.0-normal.z*normal.z));
	vec3 light = images.rgb + vec3(0.9,0.94,1.0)*thin_ring*(0.025+0.10*edge_on);
	float dz = min(images.a*world_radius,length(VERTEX)*0.83);
	vec4 clip = PROJECTION_MATRIX * vec4(VERTEX + normalize(VIEW)*dz,1.0);
	DEPTH = clamp(clip.z/clip.w,0.0,1.0);
	ALBEDO = light;
	ALPHA = (1.0-smoothstep(4.72,4.98,b));
}
