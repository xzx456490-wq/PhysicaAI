extends RefCounted
## GPU视觉层：纹理、辐射/散射、云层、日冕、星环。只读取计算层位置。
const PlanetShader = preload("res://shaders/planet.gdshader")
const SunShader = preload("res://shaders/sun.gdshader")
const CoronaShader = preload("res://shaders/corona.gdshader")
const AtmosphereShader = preload("res://shaders/atmosphere.gdshader")
const CloudShader = preload("res://shaders/clouds.gdshader")
const RingShader = preload("res://shaders/rings.gdshader")
var materials: Array = []
var atmosphere_materials: Array = []
var cloud_materials: Array = []
var primary_star: Node3D
var planet_materials: Array = []
var ring_materials: Array = []
var quality: String = "high"

func texture(name: String) -> Texture2D:
	return load("res://assets/textures/" + name)

func sphere(radius: float, segments: int = 128) -> MeshInstance3D:
	var node = MeshInstance3D.new()
	var mesh = SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 2.0
	mesh.radial_segments = segments
	mesh.rings = segments / 2
	node.mesh = mesh
	return node

func clear() -> void:
	materials.clear()
	atmosphere_materials.clear()
	cloud_materials.clear()
	primary_star = null
	planet_materials.clear()
	ring_materials.clear()

func make_body(name: String, radius: float, star: bool = false, variant: int = 0) -> MeshInstance3D:
	var node = sphere(radius, 160 if quality == "ultra" else 96)
	if star:
		if variant == 0:
			primary_star = node
		var sun = ShaderMaterial.new()
		sun.shader = SunShader
		sun.set_shader_parameter("surface_map", texture("sun.jpg"))
		node.material_override = sun
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		materials.append(sun)
		var corona = MeshInstance3D.new()
		var quad = QuadMesh.new()
		quad.size = Vector2.ONE * radius * 6.0
		corona.mesh = quad
		var m = ShaderMaterial.new()
		m.shader = CoronaShader
		m.set_shader_parameter("photosphere_radius", radius)
		if variant > 0:
			m.set_shader_parameter("corona_color", [Vector3(0.25, 0.55, 1.0), Vector3(1.0, 0.22, 0.05)][variant % 2])
		corona.material_override = m
		corona.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.add_child(corona)
		materials.append(m)
	else:
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var planet = ShaderMaterial.new()
		planet.shader = PlanetShader
		var file: String = {"地球": "earth_day.jpg", "火星": "mars.jpg", "木星": "jupiter.jpg", "土星": "saturn.jpg"}.get(name, "mars.jpg")
		planet.set_shader_parameter("day_map", texture(file))
		if name == "地球":
			planet.set_shader_parameter("earth", true)
			planet.set_shader_parameter("night_map", texture("earth_night.jpg"))
			planet.set_shader_parameter("normal_map", texture("earth_normal.png"))
			planet.set_shader_parameter("specular_map", texture("earth_specular.png"))
			var cloud_texture := texture("earth_clouds.jpg")
			planet.set_shader_parameter("cloud_map", cloud_texture)
			var cloud = sphere(radius * 1.005, 160 if quality == "ultra" else 96)
			var c = ShaderMaterial.new()
			c.shader = CloudShader
			c.set_shader_parameter("cloud_map", cloud_texture)
			c.render_priority = 1
			cloud_materials.append({"material": c, "node": node})
			cloud.material_override = c
			cloud.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			node.add_child(cloud)
			materials.append(c)
			add_atmosphere(node, radius, Vector3(0.082, 0.36, 1.0))
		elif name == "火星":
			add_atmosphere(node, radius, Vector3(0.9, 0.32, 0.12), 0.20)
		elif name == "土星":
			var rings = MeshInstance3D.new()
			rings.mesh = ring_mesh(radius * 1.28, radius * 2.35)
			var r = ShaderMaterial.new()
			r.shader = RingShader
			var ring_texture := texture("saturn_ring.png")
			r.set_shader_parameter("ring_map", ring_texture)
			planet.set_shader_parameter("ring_shadow_map", ring_texture)
			planet.set_shader_parameter("ring_shadow", true)
			rings.material_override = r
			rings.rotation_degrees.z = 26.7
			rings.rotation_degrees.x = 22.0
			planet.set_shader_parameter("ring_plane_normal", rings.transform.basis.y.normalized())
			rings.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			r.set_shader_parameter("radius", radius)
			ring_materials.append({"material": r, "node": node})
			node.add_child(rings)
		node.material_override = planet
		materials.append(planet)
		planet_materials.append({"material": planet, "node": node})
	return node

func add_atmosphere(parent: Node3D, radius: float, color: Vector3, strength: float = 1.0) -> void:
	var shell_scale := 1.024 if strength >= 1.0 else 1.032
	var shell = sphere(radius * shell_scale, 160 if quality == "ultra" else 96)
	var m = ShaderMaterial.new()
	m.shader = AtmosphereShader
	m.render_priority = 2
	m.set_shader_parameter("shell_scale", shell_scale)
	m.set_shader_parameter("scale_height", 0.005 if strength >= 1.0 else 0.007)
	m.set_shader_parameter("radius", radius)
	m.set_shader_parameter("rayleigh", color * strength)
	shell.material_override = m
	shell.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(shell)
	atmosphere_materials.append({"material": m, "node": parent})

func update(time: float) -> void:
	for m in materials:
		if m.shader != RingShader:
			m.set_shader_parameter("visual_time", time)
	var sun_center := primary_star.global_position if is_instance_valid(primary_star) and primary_star.is_inside_tree() else Vector3.ZERO
	for item in cloud_materials:
		item.material.set_shader_parameter("sun_direction", (sun_center - item.node.global_position).normalized())
	for item in planet_materials:
		item.material.set_shader_parameter("sun_direction", (sun_center - item.node.global_position).normalized())
	for item in atmosphere_materials:
		item.material.set_shader_parameter("center", item.node.global_position)
		item.material.set_shader_parameter("sun_direction", (sun_center - item.node.global_position).normalized())
		item.material.set_shader_parameter("sample_count", 24 if quality == "ultra" else (12 if quality == "high" else 6))
	for item in ring_materials:
		item.material.set_shader_parameter("center", item.node.global_position)
		item.material.set_shader_parameter("sun_direction", (sun_center - item.node.global_position).normalized())

func ring_mesh(inner: float, outer: float) -> ArrayMesh:
	var vertices = PackedVector3Array()
	var normals = PackedVector3Array()
	var uvs = PackedVector2Array()
	var indices = PackedInt32Array()
	for i in 257:
		var angle: float = TAU * i / 256.0
		for r in [inner, outer]:
			vertices.append(Vector3(cos(angle) * r, 0.0, sin(angle) * r))
			normals.append(Vector3.UP)
			uvs.append(Vector2(0.0 if r == inner else 1.0, float(i) / 256.0))
		if i < 256:
			var base: int = i * 2
			indices.append_array(PackedInt32Array([base, base + 1, base + 2, base + 1, base + 3, base + 2]))
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
