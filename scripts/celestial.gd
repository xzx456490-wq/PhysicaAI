extends RefCounted
## GPU视觉层：纹理、辐射/散射、云层、日冕、星环。只读取计算层位置。
const PlanetShader = preload("res://shaders/planet.gdshader")
const SunShader = preload("res://shaders/sun.gdshader")
const CoronaShader = preload("res://shaders/corona.gdshader")
const AtmosphereShader = preload("res://shaders/atmosphere.gdshader")
const CloudShader = preload("res://shaders/clouds.gdshader")
const RingShader = preload("res://shaders/rings.gdshader")
const SandboxSurface = preload("res://shaders/sandbox_surface.gdshader")
const SandboxAccretion = preload("res://shaders/sandbox_accretion.gdshader")
var star_nodes: Array = []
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
	star_nodes.clear()
	planet_materials.clear()
	ring_materials.clear()

func make_body(name: String, radius: float, star: bool = false, variant: int = 0, kind: String = "planet") -> MeshInstance3D:
	var first_material := materials.size()
	var node = sphere(radius, 160 if quality == "ultra" else 96)
	node.set_meta("mesh_radius", radius)
	if kind == "black_hole":
		# The non-emitting silhouette and illustrative accretion disk do not determine capture.
		var black := ShaderMaterial.new()
		black.shader = preload("res://shaders/sandbox_shadow.gdshader")
		node.material_override = black
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var disk := MeshInstance3D.new()
		disk.mesh = ring_mesh(radius * 1.18, radius * 3.8)
		disk.rotation_degrees = Vector3(20.0, 0.0, 15.0)
		disk.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var emission := ShaderMaterial.new()
		emission.shader = SandboxAccretion
		disk.material_override = emission
		node.add_child(disk)
		materials.append(emission)
	elif star:
		star_nodes.append(node)
		if primary_star == null:
			primary_star = node
		else:
			# Each additional star illuminates nearby PBR surfaces. First star uses the lab light.
			var light := OmniLight3D.new()
			light.light_color = Color(1.0, 0.95, 0.84)
			light.light_energy = 18.0
			light.omni_range = 600.0
			light.omni_attenuation = 1.0
			node.add_child(light)
			light.set_as_top_level(true)
			node.set_meta("fill_star", light)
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
		var surface_name := name if kind != "asteroid" else ""
		var file: String = {"地球": "earth_day.jpg", "火星": "mars.jpg", "木星": "jupiter.jpg", "土星": "saturn.jpg"}.get(surface_name, "")
		if file != "":
			planet.set_shader_parameter("day_map", texture(file))
		else:
			planet.shader = SandboxSurface
			var profile: int = {"金星":1, "天王星":2, "海王星":3, "月球":4}.get(surface_name, 4 if kind == "moon" else 0)
			planet.set_shader_parameter("surface_type", 6 if kind == "asteroid" else profile)
			planet.set_shader_parameter("seed", 0.01 * float(absi(name.hash()) % 551))
		if surface_name == "地球":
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
		elif surface_name == "火星":
			add_atmosphere(node, radius, Vector3(0.9, 0.32, 0.12), 0.20)
		elif surface_name == "土星":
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
	node.set_meta("body_materials", materials.slice(first_material))
	return node

func forget_body(node: Node3D) -> void:
	for m in node.get_meta("body_materials", []):
		materials.erase(m)
	for tracked in [planet_materials, atmosphere_materials, ring_materials, cloud_materials]:
		for i in range(tracked.size()-1, -1, -1):
			if tracked[i].node == node: tracked.remove_at(i)
	star_nodes.erase(node)
	if primary_star == node:
		primary_star = null if star_nodes.is_empty() else star_nodes[0]
		if primary_star != null and primary_star.has_meta("fill_star"):
			primary_star.get_meta("fill_star").queue_free()
			primary_star.remove_meta("fill_star")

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

# Direction used for the atmospheric terminator uses the closest luminous body,
# not a hard-coded name or array slot. A starless world has no direct illumination.
func sun_direction(node: Node3D) -> Vector3:
	var best := INF
	var direction := Vector3.ZERO
	for star in star_nodes:
		var offset: Vector3 = star.position - node.position
		var d := offset.length_squared()
		if d > 1e-15 and d < best:
			best = d
			direction = offset.normalized()
	return direction

func update(time: float) -> void:
	for m in materials:
		if m.shader != RingShader:
			m.set_shader_parameter("visual_time", time)
	for star in star_nodes:
		if star.has_meta("fill_star"):
			star.get_meta("fill_star").global_position = star.global_position
	for item in cloud_materials:
		item.material.set_shader_parameter("sun_direction", sun_direction(item.node))
	for item in planet_materials:
		item.material.set_shader_parameter("sun_direction", sun_direction(item.node))
	for item in atmosphere_materials:
		item.material.set_shader_parameter("center", item.node.global_position)
		item.material.set_shader_parameter("sun_direction", sun_direction(item.node))
		item.material.set_shader_parameter("sample_count", 24 if quality == "ultra" else (12 if quality == "high" else 6))
	for item in ring_materials:
		item.material.set_shader_parameter("center", item.node.global_position)
		item.material.set_shader_parameter("sun_direction", sun_direction(item.node))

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
