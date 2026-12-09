shader_type spatial;
render_mode unshaded, cull_back;
// Nominal solar-mass, independent Kepler tracers. This vertex displacement is
// visual only; no solver mass, collisions, UI target IDs or save data are created.
uniform float years = 0.0;
uniform bool survey_contrast = false;
varying vec3 rock_p;
varying vec3 rock_n;
varying vec3 sunward;
varying vec3 local_sun;
varying float grain_seed;

vec3 spin(vec3 axis, float angle, vec3 p) {
	float c = cos(angle);
	return p*c + cross(axis,p)*sin(angle) + axis*dot(axis,p)*(1.0-c);
}

void vertex() {
	float a = INSTANCE_CUSTOM.r;
	float e = INSTANCE_CUSTOM.g;
	float phase = INSTANCE_CUSTOM.b;
	float m = mod(phase + TAU * years / (a*sqrt(a)) + PI, TAU)-PI;
	float ek = m;
	for (int i=0; i<3; ++i) {
		ek -= (ek-e*sin(ek)-m)/(1.0-e*cos(ek));
	}
	vec3 orbit = vec3(cos(ek)-e, 0.0, sqrt(1.0-e*e)*sin(ek))*(a*5.0);
	vec3 axis = normalize(vec3(cos(phase),0.6+e,sin(phase)));
	float angle = phase*2.3 + mod(years*(2.4+e*7.0), TAU);
	grain_seed = fract(phase/TAU+a);
	rock_p = VERTEX;
	rock_n = spin(axis,angle,NORMAL);
	sunward = normalize(-orbit);
	local_sun = spin(axis,-angle,sunward);
	VERTEX = orbit + spin(axis,angle,VERTEX)*INSTANCE_CUSTOM.a;
}
float hash3(vec3 p) {
	p = fract(p*vec3(0.1031,0.11369,0.13787));
	p += dot(p,p.yzx+19.19);
	return fract((p.x+p.y)*p.z);
}
float noise3(vec3 p) {
	vec3 i=floor(p),f=fract(p);
	f=f*f*(3.0-2.0*f);
	return mix(mix(mix(hash3(i),hash3(i+vec3(1,0,0)),f.x),mix(hash3(i+vec3(0,1,0)),hash3(i+vec3(1,1,0)),f.x),f.y),
		mix(mix(hash3(i+vec3(0,0,1)),hash3(i+vec3(1,0,1)),f.x),mix(hash3(i+vec3(0,1,1)),hash3(i+vec3(1)),f.x),f.y),f.z);
}
void fragment() {
	vec3 p = rock_p + grain_seed*31.0;
	float px = max(length(dFdx(rock_p)),length(dFdy(rock_p)));
	// Filter detail rather than letting subpixel pebbles shimmer as the eye moves.
	vec3 regolith = mix(vec3(0.16,0.155,0.148),vec3(0.38,0.31,0.245),grain_seed);
	float mu = dot(normalize(rock_n),normalize(sunward));
	float relief = 1.07;
	float slope = 0.0;
	// Most belt rocks cover a pixel or less. Skip every noise calculation
	// once its entire contribution is filtered out.
	if (px < 0.45) {
		float coarse = mix(noise3(p*3.6),0.5,smoothstep(0.10,0.45,px));
		float fine = mix(noise3(p*18.0),0.5,smoothstep(0.025,0.12,px));
		float grain = mix(noise3(p*69.0),0.5,smoothstep(0.005,0.035,px));
		// Soft relief at two scales, entirely in object space (no UV poles or seams).
		// The derivative of the noise toward sunlight shades ridges and pockets.
		vec3 tangent_sun = local_sun - normalize(rock_p)*dot(normalize(rock_p),local_sun);
		float ledges = (noise3((p+0.016*tangent_sun)*12.0)-noise3((p-0.016*tangent_sun)*12.0))*0.74;
		float pits = (noise3((p+0.010*tangent_sun)*34.0)-noise3((p-0.010*tangent_sun)*34.0))*0.40;
		slope = mix(ledges,0.0,smoothstep(0.015,0.06,px)) + mix(pits,0.0,smoothstep(0.008,0.028,px));
		relief = 0.35 + coarse*0.77 + fine*0.42 + grain*0.22;
	}
	float illum = 0.048 + 1.35*max(0.0,mu - slope * smoothstep(-0.2,0.4,mu));
	vec3 color = regolith * relief * illum;
	if (survey_contrast) {
		// Explicit survey exposure for unresolved dark rocks against background
		// stars. NO halo, emissive strip, positional change or size change.
		vec3 lifted = regolith*vec3(3.2,2.15,1.30)*relief*(0.46 + 1.35*max(0.0,mu));
		color = mix(color,lifted,smoothstep(0.035,0.50,px));
	}
	ALBEDO = color;
}
