shader_type sky;
uniform sampler2D panorama : source_color, filter_linear_mipmap, repeat_enable;
uniform float brightness = 0.65;
void sky() {
	vec2 uv=vec2(atan(EYEDIR.x,EYEDIR.z)/(2.0*PI)+0.5,acos(clamp(EYEDIR.y,-1.0,1.0))/PI);
	vec3 base=texture(panorama,uv).rgb;
	vec3 dust=base*vec3(0.78,0.85,1.0)*brightness;
	vec3 stars=pow(base,vec3(3.0))*1.4;
	COLOR=dust+stars;
}
