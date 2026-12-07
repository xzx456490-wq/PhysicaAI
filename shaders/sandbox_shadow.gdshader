// Shadow and narrow illustrative photon rim, not a geodesic lensing solution.
shader_type spatial;
render_mode unshaded;
void fragment(){
	float mu=clamp(dot(normalize(NORMAL),normalize(VIEW)),0.0,1.0);
	float band=1.0-smoothstep(0.07,0.23,mu);
	ALBEDO=vec3(0.0006,0.0005,0.0004)+vec3(1.28,0.57,0.18)*band*band;
}
