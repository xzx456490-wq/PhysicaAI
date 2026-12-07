shader_type sky;
uniform sampler2D panorama : source_color, filter_linear_mipmap, repeat_enable;
uniform float brightness = 0.65;
uniform float overview_light : hint_range(0.0, 1.0) = 0.0;
void sky() {
	vec2 uv=vec2(atan(EYEDIR.x,EYEDIR.z)/(2.0*PI)+0.5,acos(clamp(EYEDIR.y,-1.0,1.0))/PI);
	// Art-direction rotation is confined to the immersive overview.
	uv.x -= 0.14 * overview_light;
	vec3 base=texture(panorama,uv).rgb;
	vec3 dust=base*vec3(0.78,0.85,1.0)*brightness;
	vec3 stars=pow(base,vec3(3.0))*1.4;
	// A restrained blue-black floor and low-frequency dust, only in overview.
	// Bright stars still come from the credited panorama.
	float plane = abs(dot(normalize(EYEDIR), normalize(vec3(0.23, 0.86, 0.45))));
	float band = exp(-plane * plane * 9.0);
	vec3 gallery = vec3(0.0018, 0.0042, 0.0110) * (0.30 + band);
	gallery += pow(max(base, vec3(0.0)), vec3(0.56)) * vec3(0.067, 0.079, 0.113);
	COLOR=dust+stars+overview_light*gallery;
}
