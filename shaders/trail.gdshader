shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled;
void vertex() {
	vec3 world=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz;
	vec3 tangent=normalize(MODEL_NORMAL_MATRIX*NORMAL);
	vec3 view_direction=normalize(CAMERA_POSITION_WORLD-world);
	vec3 side=normalize(cross(tangent,view_direction));
	float width=clamp(distance(CAMERA_POSITION_WORLD,world)*0.00065,0.0004,0.045);
	VERTEX+=(inverse(MODEL_MATRIX)*vec4(side*UV.x*width,0.0)).xyz;
}
void fragment() {
	float edge=1.0-smoothstep(0.15,1.0,abs(UV.x));
	ALBEDO=COLOR.rgb*2.0;
	ALPHA=COLOR.a*edge*0.8;
}
