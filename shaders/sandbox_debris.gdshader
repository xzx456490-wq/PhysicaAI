// Real angular triangle geometry; shader adds only unresolved mineral detail.
shader_type spatial;
render_mode unshaded, cull_back;
uniform vec3 sun_direction = vec3(0.0, 0.0, 0.0);
uniform float visual_time = 0.0;
uniform float seed = 0.0;
uniform float authored_radius = 1.0;
uniform float heat = 0.0;
varying vec3 rock;
varying vec3 surface_normal;
varying vec4 face_class;
varying float world_radius;

float hash3(vec3 p) {
	p=fract(p*vec3(0.1013,0.1173,0.1361));
	p+=dot(p,p.yzx+19.19);
	return fract((p.x+p.y)*p.z);
}
float stone(vec3 p) {
	vec3 i=floor(p), f=fract(p); f=f*f*(3.0-2.0*f);
	return mix(mix(mix(hash3(i),hash3(i+vec3(1,0,0)),f.x),mix(hash3(i+vec3(0,1,0)),hash3(i+vec3(1,1,0)),f.x),f.y),
		mix(mix(hash3(i+vec3(0,0,1)),hash3(i+vec3(1,0,1)),f.x),mix(hash3(i+vec3(0,1,1)),hash3(i+vec3(1,1,1)),f.x),f.y),f.z);
}
void vertex() {
	rock=VERTEX/max(authored_radius,0.000001);
	surface_normal=MODEL_NORMAL_MATRIX*NORMAL;
	world_radius=authored_radius*length(MODEL_MATRIX[0].xyz);
	face_class=COLOR; // fresh facet weight, per-face hue, small-scale melt potential
}
void fragment() {
	vec3 p=rock;
	float coarse=stone(p*7.1+seed);
	float grain=stone(p*32.0+coarse*1.2);
	float speck=stone(p*93.5+seed*3.0);
	float seams=p.y*15.5 + dot(p.xz,vec2(3.6,4.9))+1.2*coarse+0.22*grain;
	float layer=0.5+0.5*sin(seams+0.93*stone(p*41.0));
	float lamination=smoothstep(0.12,0.62,layer)*0.14;
	float ridge=(coarse*0.56+grain*0.29+speck*0.15);
	float break_face=face_class.r;
	vec3 slate=mix(vec3(0.035,0.032,0.028),vec3(0.156,0.121,0.088),ridge);
	vec3 contrast=mix(vec3(0.151,0.192,0.231),vec3(0.37,0.256,0.147),face_class.g*0.84);
	vec3 fresh=contrast*(0.42+0.84*ridge+lamination)+0.065*vec3(1.0,0.90,0.74)*smoothstep(0.74,0.95,speck);
	vec3 base=mix(slate,fresh,break_face)*(0.86+0.23*face_class.g);
	// Subtle surface-grain bump, without displacing the actual fractured silhouette.
	vec3 nrm=normalize(surface_normal);
	vec3 pos_world=(INV_VIEW_MATRIX*vec4(VERTEX,1.0)).xyz;
	vec3 dx=dFdx(pos_world), dy=dFdy(pos_world);
	vec3 rx=cross(dy,nrm), ry=cross(nrm,dx);
	float area=dot(dx,rx);
	float relief=0.58*grain+0.30*ridge+0.12*layer;
	vec3 bump=(rx*dFdx(relief)+ry*dFdy(relief))/max(0.000000000000001,abs(area));
	nrm=normalize(nrm-bump*sign(area)*world_radius*0.021);
	vec3 to_eye=normalize(CAMERA_POSITION_WORLD-pos_world);
	float light=max(0.0,dot(nrm,sun_direction));
	float broad_fill=0.22+0.14*max(0.0,dot(nrm,to_eye));
	vec3 shaded=base*(broad_fill+1.40*light)*(0.79+0.28*grain);
	// New fracture faces retain isolated narrow hot seams, not a luminous shell.
	float vein=abs(sin(seams*0.76+5.0*stone(p*4.8+vec3(seed,1.1,4.3))));
	float fissures=(1.0-smoothstep(0.035,0.14,vein))*smoothstep(0.52,0.78,coarse)*break_face*face_class.b;
	vec3 radiance=vec3(1.85,0.28,0.036)*fissures*clamp(heat,0.0,1.0);
	ALBEDO=shaded+radiance;
}
