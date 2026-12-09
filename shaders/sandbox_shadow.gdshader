// Intrinsically dark, depth-writing opaque silhouette. Only the camera
// may scatter incident light across this area after scene composition.
shader_type spatial;
render_mode unshaded, fog_disabled;
#include "res://shaders/illustrated_solid_depth.gdshaderinc"

void vertex() {
	POSITION = optical_solid_clip(MODELVIEW_MATRIX * vec4(VERTEX,1.0), MODELVIEW_MATRIX[3].z,PROJECTION_MATRIX);
}

void fragment() {
	ALBEDO = vec3(0.0);
}
