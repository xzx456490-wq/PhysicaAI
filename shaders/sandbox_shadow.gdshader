// Intrinsically dark, depth-writing opaque silhouette. Only the camera
// may scatter incident light across this area after scene composition.
shader_type spatial;
render_mode unshaded, fog_disabled;
void fragment() {
	ALBEDO = vec3(0.0);
}
