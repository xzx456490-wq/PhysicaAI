// Opaque silhouette still masks the starfield and respects foreground depth.
// Faint close-up tint represents camera veiling glare over that silhouette,
// not light leaving the horizon. Tapers out as the camera pulls back.
shader_type spatial;
render_mode unshaded, fog_disabled;
uniform float shadow_radius = 1.0;
varying vec3 center_view;
varying float radius_world;
varying float close_lens;
void vertex() {
	center_view = MODELVIEW_MATRIX[3].xyz;
	radius_world = shadow_radius*length(MODEL_MATRIX[0].xyz);
	close_lens = smoothstep(0.092,0.153,radius_world/max(1e-5,length(center_view)));
}
void fragment() {
	vec2 p = (VERTEX.xy-center_view.xy)/max(1e-6,radius_world);
	float r = clamp(length(p),0.0,1.0);
	float lens_veil = close_lens*(0.142+0.036*smoothstep(0.25,0.98,r)+0.094*exp(-5.0*p.y*p.y));
	ALBEDO = vec3(0.68,0.75,0.98)*lens_veil;
}
