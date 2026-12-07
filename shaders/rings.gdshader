shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never;
uniform sampler2D ring_map : source_color, filter_linear_mipmap_anisotropic;
uniform vec3 center = vec3(0.0);
uniform vec3 sun_direction = vec3(0.0,0.0,-1.0);
uniform float radius = 1.0;
varying vec3 world_position;
varying vec3 world_normal;
void vertex() {
	world_position=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz;
	world_normal=normalize(MODEL_NORMAL_MATRIX*NORMAL);
}
void fragment() {
	vec4 rings=texture(ring_map, vec2(UV.x,0.5));
	vec3 p=world_position-center;
	vec3 sun=normalize(sun_direction);
	float b=dot(p,sun); float c=dot(p,p)-radius*radius; float h=b*b-c;
	float shadow=1.0;
	if(h>0.0 && -b-sqrt(h)>0.0) shadow=0.08;
	float illumination=(0.14+0.85*abs(dot(normalize(world_normal),sun)))*shadow;
	ALBEDO=rings.rgb*illumination;
	ALPHA=rings.a * 0.94;
}
