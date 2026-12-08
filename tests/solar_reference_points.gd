extends RefCounted
## Test-only independent inversion: actual world mesh + absolute render origin
## must still equal the original solver position. Never call the production map.
static func world_center_error(lab, mesh_world: Vector3, model_au: Array) -> float:
	var o = lab.get("render_origin_au")
	if not o is Array: o = [0.0,0.0,0.0]
	var s: float = lab.WORLD_PER_AU
	return sqrt(pow(float(mesh_world.x)+(float(o[0])-float(model_au[0]))*s,2)
		+pow(float(mesh_world.y)+(float(o[1])-float(model_au[1]))*s,2)
		+pow(float(mesh_world.z)+(float(o[2])-float(model_au[2]))*s,2))
