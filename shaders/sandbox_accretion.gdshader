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
varying float close_lens;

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
	close_lens = smoothstep(0.092,0.153,q);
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
	float outer = 1.0-smoothstep(4.2, 7.45, r);
	float delta = max(0.0, r-1.26);
	float density = inner*outer;
	vec3 direction = vec3(ray*sin(phi),cos(phi));
	vec2 uv = vec2(dot(direction,normalize(axis_x)),dot(direction,normalize(axis_z)));
	float azimuth = atan(uv.y,uv.x);
	float winding = azimuth + 2.0*log(max(1.0,r))-visual_time*0.15/pow(max(1.0,r),0.85);
	vec2 swirled = vec2(cos(winding),sin(winding));
	float veins = noise2(swirled*3.1+vec2(r*2.6,0.55*r));
	float shear = noise2(swirled*6.5+vec2(r*4.2,-r*0.4));
	// Tapered, independently shearing filaments instead of a uniform white band.
	vec2 fil_q = swirled*vec2(15.0,8.0)+vec2(r*19.4+3.6*shear,-r*3.2);
	float sharp = 1.0-smoothstep(0.32,1.65,length(fwidth(fil_q)));
	float filaments = (noise2(fil_q)-0.5)*sharp;
	float speedsign = dot(cross(n,direction),vec3(0.0,0.0,1.0));
	float boost = pow(1.0/(1.0-mix(0.10,0.028,close_lens)*speedsign/sqrt(max(1.0,r))),2.0);
	float core = 1.30*exp(-1.08*delta);
	float tails = 0.28*exp(-0.54*delta);
	float glow = density*(core+tails)*(0.58+0.38*veins+0.22*shear+0.38*filaments)*boost*(1.0+0.39*close_lens);
	vec3 temperature = mix(vec3(0.65,0.75,1.02),vec3(1.10,0.98,0.85),0.80*exp(-0.61*delta));
	temperature = mix(temperature,vec3(1.09,0.98,0.87),0.57*close_lens);
	opacity = density*mix(0.72,0.50,close_lens);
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

float bloom_radiance(float b, float phi) {
	float r = orbit_radius(b, phi);
	float outer = 1.0-smoothstep(2.7,5.8,r);
	return smoothstep(1.13,1.38,r)*outer*exp(-0.93*max(r-1.32,0.0));
}

void fragment() {
	vec2 p = vec2(UV.x-0.5, 0.5-UV.y)*14.4/apparent;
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
	// Local, low-energy lens glare only. It fades into the viewport, and
	// is absent from the shadow core and outside this black hole's proxy.
	vec2 vertical = normal.xy/max(length(normal.xy),0.001);
	float height = abs(dot(p,vertical));
	float reach = abs(dot(p,vec2(vertical.y,-vertical.x)));
	float broad_glare = exp(-0.10*b*b)*smoothstep(0.95,1.42,b);
	float long_glare = exp(-0.15*reach*reach-1.35*height*height)*smoothstep(0.99,1.55,b);
	float blue_haze = (0.031*broad_glare+0.032*long_glare*edge_on);
	float lens_veil = close_lens * smoothstep(0.96,1.16,b)
		* (0.088*exp(-0.29*(b-1.05)*(b-1.05))
		+ 0.035*exp(-0.052*b*b-0.52*height*height)*edge_on);
	vec3 light = images.rgb + vec3(0.58,0.70,1.0)*(blue_haze+lens_veil);
	// Approximate an optical spread of hot disk light with nearby samples of
	// the same path table. A separate low-frequency layer softens sharp
	// caustics without blurring the stellar field or the application UI.
	if (b > 0.82 && b < 5.3) {
		float phi = mod(atan(-max(abs(normal.z),0.042)*(normal.z < 0.0 ? -1.0 : 1.0),dot(normal.xy,ray)),PI);
		float lobe = (bloom_radiance(b+0.22,phi)+bloom_radiance(max(0.04,b-0.22),phi))
			+ 0.66*(bloom_radiance(b+0.28,phi+PI)+bloom_radiance(max(0.04,b-0.28),phi+PI));
		float near_crossing = smoothstep(0.07,0.19,abs(normal.z));
		float symmetric_fade = mix(0.30,1.0,near_crossing);
		light += vec3(0.90,0.91,1.0)*mix(0.225,0.38,close_lens)*lobe*symmetric_fade*smoothstep(0.93,1.08,b);
	}
	light += vec3(0.96,0.96,1.0)*thin_ring*(0.014+0.055*edge_on);
	float dz = images.a*world_radius;
	// A near-side disk crossing is in front of the opaque silhouette. Keep
	// its soft tail on the nearer side of the shadow depth instead of
	// cutting away low optical density at the sphere's depth threshold.
	if (b < 1.0 && images.a > 0.0) {
		dz = max(dz,world_radius*sqrt(max(0.0,1.0-b*b))+0.008*world_radius);
	}
	dz = min(dz,length(VERTEX)*0.83);
	light += vec3((hash2(FRAGCOORD.xy)-0.5)*0.007)*smoothstep(0.022,0.075,dot(light,vec3(0.2126,0.7152,0.0722)));
	vec4 clip = PROJECTION_MATRIX * vec4(VERTEX + normalize(VIEW)*dz,1.0);
	DEPTH = clamp(clip.z/clip.w,0.0,1.0);
	ALBEDO = max(light,vec3(0.0));
	ALPHA = (1.0-smoothstep(5.65,6.98,b));
}
