// Opaque silhouette: respects foreground depth and masks background stars.
// The lensed emission belongs to the disk, never to the black hole itself.
shader_type spatial;
render_mode unshaded, fog_disabled;
void fragment() {
	ALBEDO = vec3(0.0);
}
