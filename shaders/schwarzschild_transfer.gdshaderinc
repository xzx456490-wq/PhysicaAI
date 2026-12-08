// Distant-observer thin-disk approximation; lengths passed to this function
// are in apparent shadow radii, bcrit=3*sqrt(3)*GM/c^2. Not a capture radius.
// Luminet (1979), A&A 75, 228-235, eqs. 18-20. Geometric units with M=1.
// lambda = photon L about the gas rotation axis / E; positive = approaching.
float disk_bolometric_transfer(float radius_shadow, float lambda_shadow) {
	const float B_CRIT = 5.196152423;
	float r = max(6.0, radius_shadow * B_CRIT); // stable circular orbits: r >= 6M
	float omega = inversesqrt(r*r*r);
	// Finite camera & foreground slab are artist approximations. Enforce
	// the locally attainable direction cosine even for extrapolated rim rays.
	float beta = inversesqrt(r - 2.0); // local circular speed / c
	float los = clamp(omega * lambda_shadow * B_CRIT, -beta, beta);
	float g = sqrt(1.0 - 3.0/r) / (1.0 - los);
	float g2 = g*g;
	return g2*g2; // frequency-integrated radiance, not a single-frequency g^3
}
