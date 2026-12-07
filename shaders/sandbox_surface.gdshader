// Original procedural surface illustrations, not photographic terrain or weather measurements.
// Object-space sampling avoids UV seams and polar stretching.
shader_type spatial;
render_mode unshaded;
uniform int surface_type = 0; // 0 rocky, 1 Venus, 2 Uranus, 3 Neptune, 4 Moon, 5 generic gas, 6 irregular fragment
uniform float seed = 0.0;
uniform vec3 sun_direction = vec3(1.0, 0.0, 0.0);
uniform float visual_time = 0.0;
varying vec3 surface_point;
varying vec3 normal_world;
float hash3(vec3 p) {
	p = fract(p * vec3(0.1031, 0.11369, 0.13787));
	p += dot(p, p.yzx + 19.19);
	return fract((p.x+p.y)*p.z);
}
float field(vec3 p) {
	vec3 i = floor(p), t = fract(p); t *= t*(3.0-2.0*t);
	return mix(mix(mix(hash3(i), hash3(i+vec3(1,0,0)),t.x),mix(hash3(i+vec3(0,1,0)),hash3(i+vec3(1,1,0)),t.x),t.y),
		mix(mix(hash3(i+vec3(0,0,1)),hash3(i+vec3(1,0,1)),t.x),mix(hash3(i+vec3(0,1,1)),hash3(i+vec3(1,1,1)),t.x),t.y),t.z);
}
float fbm(vec3 p) { return field(p)*0.55+field(p*2.02)*0.27+field(p*4.13)*0.12+field(p*8.1)*0.06; }
// Spherical crater stamps at jittered tangent positions; shading and ejecta are illustrative.
vec2 craters(vec3 p, float freq) {
	vec3 v=p*freq, cell=floor(v);
	float basin=0.0, rim=0.0;
	for(int z=-1;z<=1;z++){for(int y=-1;y<=1;y++){for(int x=-1;x<=1;x++){
		vec3 c=cell+vec3(float(x),float(y),float(z));
		vec3 jitter=vec3(hash3(c),hash3(c+7.23),hash3(c+13.17));
		vec3 ctr=(c+0.16+0.68*jitter)/freq;
		if(abs(length(ctr)-1.0)<0.38/freq){
			float d=distance(p,normalize(ctr))*freq/(0.18+0.31*jitter.z);
			basin=max(basin,1.0-smoothstep(0.68,1.03,d));
			rim=max(rim,exp(-23.0*abs(d-0.91)));
		}
	}}}
	return vec2(basin,rim);
}
void vertex(){
	surface_point=NORMAL; normal_world=MODEL_NORMAL_MATRIX*NORMAL;
	if(surface_type==6){
		vec3 d=normalize(NORMAL);
		// The integrator owns each independent fragment. This asymmetric shape only
		// illustrates the unresolved remnant, not an inferred surface or collision hull.
		float lobe=0.77+0.18*field(d*3.1+seed)+0.05*field(d*7.3+seed);
		VERTEX*=vec3(1.0,0.82,0.91)*lobe;
	}
}
void fragment() {
	vec3 n=normalize(surface_point); float a=0.009*visual_time+seed;
	vec3 p=vec3(cos(a)*n.x-sin(a)*n.z,n.y,sin(a)*n.x+cos(a)*n.z);
	float fine=fbm(p*13.8+seed); float broad=fbm(p*3.7+seed);
	vec3 col;
	if(surface_type==0 || surface_type==4 || surface_type==6) {
		vec2 c=craters(p,7.0)+0.45*craters(p,18.0);
		float maria=smoothstep(0.41,0.6,fbm(p*2.6+vec3(1.7,2.4,0.5)));
		vec3 low=surface_type==4?vec3(0.13,0.15,0.16):vec3(0.13,0.095,0.077);
		vec3 high=surface_type==4?vec3(0.58,0.56,0.51):vec3(0.48,0.40,0.33);
		col=mix(low,high,clamp(maria*0.54+fine*0.51,0.0,1.0))*(0.96-0.31*c.x)+0.19*c.y;
	} else {
		float shear=sin(p.y*5.0+1.8*broad)+1.5*(fine-0.5);
		float swirls=fbm(vec3(p.x*6.0,shear+18.0*p.y,p.z*6.0)+5.0*(broad-0.5));
		float belts=0.5+0.5*sin(p.y*(surface_type==1?20.0:37.0)+4.3*swirls+shear);
		float tone=clamp(0.48*belts+0.38*swirls+0.25*broad,0.0,1.0);
		if(surface_type==1)col=mix(vec3(0.48,0.24,0.085),vec3(1.0,0.84,0.51),tone);
		else if(surface_type==2)col=mix(vec3(0.23,0.55,0.58),vec3(0.54,0.81,0.80),0.2+0.65*tone);
		else if(surface_type==3)col=mix(vec3(0.034,0.115,0.31),vec3(0.24,0.52,0.78),tone);
		else col=mix(vec3(0.22,0.16,0.11),vec3(0.84,0.63,0.39),tone);
		if(surface_type==3)col+=0.14*smoothstep(0.74,0.88,swirls)*smoothstep(0.05,0.52,abs(n.y));
	}
	float diffuse=max(dot(normalize(normal_world),sun_direction),0.0);
	ALBEDO=max(vec3(0.0),col)*(0.046+1.14*pow(diffuse,0.88));
}
