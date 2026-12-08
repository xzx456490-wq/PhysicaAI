uniform float optical_depth_factor = 1.0;

// Change only clip-space depth; preserve the projected body size, lighting
// normals and perspective interpolation of its original surface.
vec4 optical_solid_clip(vec4 eye, float centre_z, mat4 proj) {
	vec4 raw = proj * eye;
	if (optical_depth_factor >= 1.0) { return raw; }
	float z = mix(centre_z,eye.z,optical_depth_factor);
	vec4 ordered = proj * vec4(eye.xy,z,1.0);
	float w = max(abs(ordered.w),1e-8) * (ordered.w < 0.0 ? -1.0 : 1.0);
	raw.z = (ordered.z/w)*raw.w;
	return raw;
}
