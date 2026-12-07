shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled;
uniform float visual_time = 0.0;
uniform vec3 corona_color : source_color = vec3(1.0, 0.30, 0.035);
void vertex() {
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	MODELVIEW_MATRIX[0].xyz *= length(MODEL_MATRIX[0].xyz);
	MODELVIEW_MATRIX[1].xyz *= length(MODEL_MATRIX[1].xyz);
}
void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p) * 3.0;
	float angle = atan(p.y, p.x);
	float rays = 0.6 + 0.22 * sin(angle*11.0+visual_time*0.33) + 0.15*sin(angle*27.0-visual_time*0.44) + 0.08*sin(angle*53.0+visual_time);
	float outer = exp(-max(r-1.0,0.0) * (6.5-rays*2.2));
	float mask = smoothstep(0.96, 1.03, r);
	ALBEDO = corona_color * outer * rays * 0.8;
	EMISSION = ALBEDO;
	ALPHA = mask * smoothstep(3.0, 2.2, r);
}
