// Cinematic thin emitting disc. Precomputed Schwarzschild light paths,
// fixed far-observer geometry on a local projected proxy. Art-directed
// emission only: neither gas dynamics nor the capture radius is computed here.
shader_type spatial;
render_mode unshaded, cull_disabled, blend_add, depth_draw_never, shadows_disabled, fog_disabled;

#include "res://shaders/schwarzschild_transfer.gdshaderinc"

// Clip every emitting layer before blending. A near sheet cannot pull a
// far sheet forward through an opaque photosphere.
uniform sampler2D opaque_depth : hint_depth_texture, repeat_disable, filter_nearest;
uniform sampler2D light_lut : filter_linear, repeat_disable;
uniform float optical_depth_factor = 1.0;
uniform float visual_time = 0.0;
uniform float shadow_radius = 1.0;
varying vec3 axis_n;
varying vec3 axis_x;
varying vec3 axis_z;
varying float apparent;
varying float world_radius;
varying float observer_ratio;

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
	observer_ratio = q;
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

// Three emission surfaces: a dense equatorial photosphere with two less
// opaque streams above/below it. Each is intersected on the LUT light ray,
// not shifted in screen space. This is a thin, stratified emission model,
// not a solution of a 3-D fluid flow.
vec4 gas(vec3 dir, float lambda_shadow, float r, float layer, bool indirect, bool direct_foreground, out float depth) {
	float px = clamp(fwidth(r), 0.0001, 0.22);
	float inner = smoothstep(1.155 - px*0.22, 1.34 + px*0.22, r);
	float rim = 1.0 - smoothstep(4.45, 7.15, r);
	float envelope = inner*rim;
	depth = max(0.0,r*dir.z)*smoothstep(0.015,0.07,envelope);
	float rr = clamp(r,1.0,7.2);
	float delta = max(0.0,rr - 1.28);
	vec2 d = vec2(dot(dir,normalize(axis_x)), dot(dir,normalize(axis_z)));
	float az = atan(d.y,d.x);
	float lr = log(rr);
	// Blend two bounded stretches of differential rotation: without the
	// reset even a paused/reopened scene would eventually wind to noise.
	float tick = visual_time/22.0;
	float t0 = (fract(tick)-0.5)*22.0;
	float t1 = (fract(tick+0.5)-0.5)*22.0;
	float w0 = 1.0-abs(2.0*fract(tick)-1.0);
	float omega = (0.57+0.060*layer)/pow(rr,1.5);
	float grain = 0.0;
	float ridge = 0.0;
	float masking = 0.0;
	float immersion = direct_foreground ?
		smoothstep(0.222,0.270,observer_ratio)*smoothstep(0.07,0.54,dir.z) : 0.0;
	float stream_pockets = 0.0;
	for (int j=0; j<2; j++) {
		float advection = (j==0 ? t0 : t1)*omega;
		float ang = az + 1.35*lr + layer*0.39 - advection;
		vec2 flow = vec2(cos(ang),sin(ang));
		// Broad clumps modulate the *position* of finer stream boundaries.
		float clump = noise2(flow*2.15 + vec2(lr*3.3,lr*1.3)+layer*3.4);
		float crease = noise2(flow*4.7 + vec2(lr*10.5,-lr*1.4)+layer*2.3);
		float warp = 2.4*(clump-0.5)+0.8*(crease-0.5);
		float phase = 28.0*lr + warp*2.0 + 1.18*sin(ang*2.0+rr) + layer*1.7;
		float fine = 1.0-smoothstep(0.65,3.5,abs(fwidth(phase)));
		float stream = mix(0.24, pow(0.5+0.5*cos(phase),5.0), fine);
		float w = j==0 ? w0 : 1.0-w0;
		if (immersion > 0.0) {
			// Patches drawn from the same advected coordinates break up the
			// bright layers at contact distance, instead of lifting all of
			// the near-side flow to white after tonemapping.
			vec2 q = flow*vec2(7.3,4.6) + vec2(35.0*lr+2.6*clump,2.9*lr) + layer*2.1;
			float resolvable = 1.0-smoothstep(0.45,1.65,length(fwidth(q)));
			stream_pockets += w*mix(0.52,noise2(q),resolvable);
		}
		grain += w*crease;
		ridge += w*stream*(0.48+0.78*clump);
		masking += w*clump;
	}
	float wing = abs(layer);
	float tau = envelope*mix(1.04,0.405,wing)*(0.49+0.84*masking+0.65*ridge);
	float alpha = 1.0-exp(-tau);
	float transfer = disk_bolometric_transfer(r,lambda_shadow);
	float energy = 2.75*exp(-0.97*delta)+0.37*exp(-0.4*delta);
	float channel = smoothstep(0.23,0.71,grain*0.63+masking*0.37);
	float filament = (0.12+1.18*channel+1.80*ridge)*(0.39+0.86*masking);
	float backlit = smoothstep(-0.25,0.58,-dir.z);
	// Little contrast in the distant bent image; visibly warmer, structured
	// material where the foredisk sweeps across the silhouette.
	float milk = max(backlit,indirect ? 0.88 : 0.0);
	vec3 hot = mix(vec3(1.12,0.86,0.60),vec3(1.075,0.994,0.897),milk);
	vec3 cool = mix(vec3(0.70,0.38,0.18),vec3(0.77,0.73,0.67),milk);
	vec3 source = mix(cool,hot,exp(-0.23*delta));
	float emission = mix(filament,0.94+0.35*ridge,milk*0.77);
	float trough = smoothstep(0.22,0.72,0.47*stream_pockets+0.32*grain+0.21*masking);
	float near_energy = 0.043 + 0.38*trough + 0.19*ridge;
	emission *= mix(1.0,near_energy,immersion);
	source *= mix(vec3(1.0),mix(vec3(1.0,0.63,0.41),vec3(1.0,0.93,0.82),trough),immersion);
	return vec4(source*energy*transfer*alpha*emission, alpha);
}

// At low incidence the direct image of the *foreground* is best evaluated
// as an actual intersection: near the eye LUT encodings/angle wrapping
// cannot describe a plane passing in front of the silhouetted horizon.
// Only the far/bent images remain LUT samples in this limit.
float grazing_fore(vec3 n) {
	return 1.0-smoothstep(0.28,0.53,abs(n.z));
}

vec4 foreground(vec2 p, vec3 n, float stop_z, out float nearest) {
	float ratio = observer_ratio*mix(0.20,0.94,smoothstep(0.152,0.235,observer_ratio));
	float dist = 1.0/max(ratio,0.002);
	vec3 eye = vec3(0.0,0.0,dist);
	vec3 path = vec3(p*apparent,-dist);
	// Gas advances toward +atan(z,x), i.e. around the NEGATIVE plane normal.
	// For the straight foreground proxy use L = position × photon direction.
	float lambda_shadow = dot(-n,cross(eye,-normalize(path)));
	float approach = dot(n,path);
	float denom = (approach<0.0 ? -1.0 : 1.0)*max(abs(approach),0.00001);
	float trans = 1.0;
	vec3 light = vec3(0.0);
	nearest = 0.0;
	for(int k=-1; k<=1; k++) {
		// The sunward and dark photospheres are separated by finite height.
		// March in the actual order of intersection, for either disk face.
		float layer = float(k)*(approach<0.0 ? -1.0 : 1.0);
		float h = 0.040*layer;
		float t = (h - dot(n,eye))/denom;
		vec3 point = eye + t*path;
		float r = max(length(point),0.001);
		vec3 dir = point/r;
		float d = 0.0;
		vec4 surface = gas(dir,lambda_shadow,r,layer,false,true,d);
		float visible = step(0.0005,t)*smoothstep(-0.08,0.08,dir.z);
		visible *= step(stop_z, point.z);
		light += surface.rgb*trans*visible;
		trans *= 1.0 - surface.a*visible;
		nearest = max(nearest,d*visible);
	}
	return vec4(light,1.0-trans);
}

vec4 disc(vec2 ray, vec3 n, float b, float face, float stop_z) {
	float nz = face*max(abs(n.z),0.042);
	float ny = dot(n.xy,ray);
	float phi = mod(atan(-nz,ny),PI);
	float slope = ny*cos(phi)-nz*sin(phi);
	float denom = max(abs(slope),0.03);
	// The cone n·direction=H/r has analytic angle offsets. Sorting by
	// increasing ray angle makes the foreground absorb the far stream.
	float offset = asin(min(0.70,0.021/denom));
	// Rotate the asymptotic ray frame towards this pixel's line of sight.
	// With a finite camera distance the foreground disk opens into a real
	// plane rather than staying a constant flat stripe at every zoom.
	float opt_ratio = observer_ratio*mix(0.20,0.94,smoothstep(0.152,0.235,observer_ratio));
	float ray_tilt = atan(b*apparent*opt_ratio);
	float impact = b*inversesqrt(1.0+(b*b-1.0)*opt_ratio*opt_ratio);
	// L/E is conserved along a Schwarzschild ray, so even its bent/secondary
	// disk crossings use the same axial impact rather than a local straight
	// line to the camera. Face on, n.xy=0 and this longitudinal term vanishes.
	float lambda_shadow = impact*dot(-n.xy,vec2(ray.y,-ray.x));
	float grazing = 1.0-smoothstep(0.13,0.75,abs(n.z));
	vec3 light = vec3(0.0);
	float transmission = 1.0;
	float maxdepth = 0.0;
	for (int img=0; img<2; img++) {
		bool indirect = img==1;
		float base = phi + float(img)*PI;
		for (int k=-1; k<=1; k++) {
			float angle = base + float(k)*offset;
			float near = 0.0;
			float layer = float(k)*sign(slope)*(indirect ? -1.0 : 1.0);
			vec3 dir = vec3(ray*sin(angle),cos(angle));
			float r = orbit_radius(impact,clamp(angle+ray_tilt,0.0,TAU));
			vec4 surf = gas(dir,lambda_shadow,r,layer,indirect,false,near);
			float valid = step(0.0003,angle)*step(angle+ray_tilt,TAU);
			float front = indirect ? 0.0 : smoothstep(-0.08,0.08,dir.z);
			valid *= 1.0-grazing_fore(n)*front;
			valid *= step(stop_z, r * dir.z);
			// Emission behind the opaque horizon cannot leak through the
			// silhouette just because a different sheet is in front of it.
			valid *= mix(smoothstep(1.0,1.013,b),1.0,front);
			// A higher-order ray peers through a grazing column of cooler gas.
			// This optical-depth approximation intentionally leaves a restrained
			// secondary arc, never an equally bright reflected copy.
			float escape = indirect ? exp(-mix(0.85,3.55,grazing)) : 1.0;
			light += surf.rgb*transmission*valid*escape;
			transmission *= 1.0-surf.a*valid;
			if (!indirect) { maxdepth=max(maxdepth,near*valid); }
		}
	}
	return vec4(light,maxdepth);
}

void fragment() {
	vec2 p = vec2(UV.x-0.5, 0.5-UV.y)*14.4/apparent;
	float b = max(length(p),0.0001);
	vec2 ray = p/b;
	vec3 normal = normalize(axis_n);
	float w = smoothstep(-0.042,0.042,normal.z);
	// Reconstruct the actual nearest opaque depth along this pixel. Convert
	// to a signed distance from the hole's image plane, in shadow radii.
	float frame_depth = textureLod(opaque_depth, SCREEN_UV, 0.0).r;
	vec4 vp = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, frame_depth, 1.0);
	float front_z = vp.z / vp.w;
	vec3 to_eye = normalize(VIEW);
	vec3 center = (VIEW_MATRIX * MODEL_MATRIX[3]).xyz;
	// The opaque buffer is in displayed camera depth. Map its stop back to
	// the same uncompressed optical coordinates used by every LUT layer.
	float stop_eye_z = optical_depth_factor < 1.0 ? center.z + (front_z-center.z)/optical_depth_factor : front_z;
	float stop_z = frame_depth > 0.0 ? ((stop_eye_z - VERTEX.z) / max(0.000001, to_eye.z))
		* dot(to_eye, normalize(-center)) / max(1e-20, world_radius) : -1e12;
	// Our opaque sphere is the proxy for the lensed silhouette, not an
	// intervening object. Keep curved paths when depth matches its own skin.
	vec3 line = -to_eye;
	vec3 q = center - line * dot(center, line);
	float det = world_radius * world_radius - dot(q,q);
	if (det >= 0.0) {
		float sh_z = line.z * (dot(center,line) - sqrt(det));
		if (optical_depth_factor < 1.0) { sh_z = mix(center.z,sh_z,optical_depth_factor); }
		if (abs(front_z - sh_z) < max(world_radius * 0.007 * optical_depth_factor, abs(sh_z) * 0.000001)) {
			stop_z = -1e12;
		}
	}
	vec4 images;
	if (w<=0.0) {
		images = disc(ray,normal,b,-1.0,stop_z);
	} else if (w>=1.0) {
		images = disc(ray,normal,b,1.0,stop_z);
	} else {
		images = mix(disc(ray,normal,b,-1.0,stop_z),disc(ray,normal,b,1.0,stop_z),w);
	}
	float foremost = 0.0;
	vec4 fore = foreground(p,normal,stop_z,foremost)*grazing_fore(normal);
	images = vec4(fore.rgb+(1.0-fore.a)*images.rgb,max(images.a,foremost*grazing_fore(normal)));
	float pix = clamp(fwidth(b),0.006,0.13);
	float width = sqrt(0.009*0.009 + 0.42*pix*pix);
	float thin_ring = exp(-pow((b-1.016)/width,2.0))*0.009/width;
	float edge_on = sqrt(max(0.0,1.0-normal.z*normal.z));
	// Radiance only. Source-dependent scatter is a camera operation, not a
	// tint of the horizon or a glow around stars painted into this material.
	vec3 light = images.rgb;
	light += vec3(1.0,0.96,0.87)*thin_ring*(0.003+0.006*edge_on)*step(stop_z,0.0);
	float dz = images.a*world_radius;
	// A near-side disk crossing is in front of the opaque silhouette. Keep
	// its soft tail on the nearer side of the shadow depth instead of
	// cutting away low optical density at the sphere's depth threshold.
	if (b < 1.0 && images.a > 0.0) {
		dz = max(dz,world_radius*sqrt(max(0.0,1.0-b*b))+0.008*world_radius);
	}
	dz = min(dz,length(VERTEX)*0.83);
	light += vec3((hash2(FRAGCOORD.xy)-0.5)*0.007)*smoothstep(0.022,0.075,dot(light,vec3(0.2126,0.7152,0.0722)));
	vec3 ordered = VERTEX + normalize(VIEW)*dz;
	if (optical_depth_factor < 1.0) { ordered.z = mix(center.z,ordered.z,optical_depth_factor); }
	vec4 clip = PROJECTION_MATRIX * vec4(ordered,1.0);
	DEPTH = clamp(clip.z/clip.w,0.0,1.0);
	ALBEDO = max(light,vec3(0.0));
	ALPHA = (1.0-smoothstep(5.65,6.98,b));
}
