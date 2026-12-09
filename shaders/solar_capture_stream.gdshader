// Short exposure of incoming material after a *confirmed* compact capture.
// No emission from inside the shadow, no outward blast, no jet or force term.
shader_type spatial;
render_mode unshaded, cull_disabled, blend_mix, depth_draw_never, shadows_disabled, fog_disabled;
uniform float phase = 0.0;
uniform vec2 approach_axis = vec2(1.0,0.0);
uniform float bend = 0.55;
uniform float shadow = 0.12;
uniform bool matter = true;
float gauss(float x) { return exp(-min(x*x,50.0)); }
void fragment() {
	vec2 point = vec2(UV.x*2.0-1.0,1.0-UV.y*2.0);
	vec2 p = vec2(dot(point,approach_axis), dot(point,vec2(-approach_axis.y,approach_axis.x)));
	float r = length(p);
	float rim = shadow+0.011;
	float theta = atan(p.y,p.x+1e-8);
	float progress = smoothstep(0.0,0.84,phase);
	float head = mix(0.84,rim,progress);
	// A coherent packet with a knot at the leading (inner) edge and a long
	// sheared outer tail. The packet drains onto the rim and extinguishes.
	float radius_t = clamp((r-rim)/max(0.01,0.87-rim),0.0,1.0);
	float curve = bend * pow(1.0-radius_t,2.15);
	float perp = r*sin(theta-curve);
	float side = smoothstep(-0.1,0.35,cos(theta-curve));
	float spread = 0.013+0.030*radius_t;
	float aa = clamp(fwidth(r)*0.66,0.001,0.019);
	float rr = r-head;
	float tail = smoothstep(-0.059,0.018,rr) * exp(-max(rr,0.0)*5.6) * (1.0-smoothstep(0.82,0.985,r));
	float tips = 0.4 + 0.6*gauss((rr-0.025)/0.17);
	float st = 0.0;
	for(int i=0;i<5;i++){
		float j=float(i)-2.0;
		float warp = spread*(j*0.58 + 0.28*sin(24.0*r+0.95*j-2.1*phase) + 0.12*cos(43.0*r-1.22*j+4.7*phase));
		float strand = gauss((perp-warp)/(aa+0.0044+0.0015*abs(j)));
		float tuft = 0.53+0.32*sin(26.0*r+j*1.9-7.0*phase)+0.15*cos(57.0*r-j*1.6-13.0*phase);
		st += strand*(0.40+0.54*gauss(j*0.72))*tuft;
	}
	float core = gauss(rr/(0.042+aa)) * gauss(perp/(0.019+aa));
	float diffuse = gauss(perp/(spread*2.2+aa)) * tail;
	float envelope = (0.35 + 0.65*smoothstep(0.0,0.09,phase))*(1.0-smoothstep(0.65,0.92,phase));
	float stream = matter ? side*envelope*(1.9*core+1.15*st*tail*tips+0.31*diffuse) : 0.0;
	// A short azimuthally local glint, not an isotropic expanding shock.
	float wrap = atan(sin(theta-bend-0.55*phase), cos(theta-bend-0.55*phase));
	float glow = gauss((r-rim-0.018)/(0.014+aa)) * gauss(wrap/0.96);
	float response = smoothstep(0.43,0.76,phase)*(1.0-smoothstep(0.78,1.0,phase))*glow;
	if (!matter) { // neutral contraction mark only, no gas for vacuum coalescence
		float ring = mix(0.43,rim+0.018,progress);
		response = gauss((r-ring)/(aa+0.009))*(0.27+0.40*pow(cos(theta)*cos(theta),2.0))*(1.0-smoothstep(0.66,1.0,phase));
	}
	float glow_power = stream+response*0.9;
	float alpha = (1.0-exp(-glow_power*1.7))*smoothstep(shadow-0.004,shadow+0.008,r);
	if(alpha < 0.003) discard;
	vec3 copper = vec3(1.18,0.27,0.085);
	vec3 gold = vec3(2.3,1.18,0.40);
	vec3 hot = vec3(3.6,2.65,1.72);
	vec3 source = mix(copper,gold,clamp(stream*0.82+response*0.45,0.0,1.0));
	source = mix(source,hot,clamp(core*side*envelope+response*0.40,0.0,1.0));
	ALBEDO = matter ? source : vec3(0.83,0.91,1.0);
	ALPHA = alpha;
}
