extends RefCounted
## GPU视觉层：纹理、辐射/散射、云层、日冕、星环。只读取计算层位置。
const PlanetShader = preload("res://shaders/planet.gdshader")
# Non-Earth bodies have no samplers for terrestrial cities, oceans, relief or clouds.
const CatalogPlanetShader = preload("res://shaders/catalog_planet.gdshader")
const PLANET_MAPS := {
	"水星": "mercury.jpg", "金星": "venus_atmosphere.jpg", "地球": "earth_day.jpg",
	"火星": "mars.jpg", "木星": "jupiter.jpg", "土星": "saturn.jpg",
	"天王星": "uranus.jpg", "海王星": "neptune.jpg",
}
const SunShader = preload("res://shaders/sun.gdshader")
const CoronaShader = preload("res://shaders/corona.gdshader")
const AtmosphereShader = preload("res://shaders/atmosphere.gdshader")
const CloudShader = preload("res://shaders/clouds.gdshader")
const RingShader = preload("res://shaders/rings.gdshader")
const LunarSurface = preload("res://shaders/lunar_surface.gdshader")
const SandboxSurface = preload("res://shaders/sandbox_surface.gdshader")
const SandboxDebris = preload("res://shaders/sandbox_debris.gdshader")
const SandboxAccretion = preload("res://shaders/sandbox_accretion.gdshader")
var star_nodes: Array = []
var debris_nodes: Array = []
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
	debris_nodes.clear()
	planet_materials.clear()
	ring_materials.clear()

func make_body(name: String, radius: float, star: bool = false, variant: int = 0, kind: String = "planet", fracture: int = 0) -> MeshInstance3D:
	var first_material := materials.size()
	var node := make_debris(radius, variant, fracture) if kind == "asteroid" else sphere(radius, 160 if quality == "ultra" else 96)
	node.set_meta("mesh_radius", radius)
	if kind == "asteroid":
		pass # Dedicated shaped mesh and material already installed.
	elif kind == "black_hole":
		# The non-emitting silhouette and illustrative accretion disk do not determine capture.
		var black := ShaderMaterial.new()
		black.shader = preload("res://shaders/sandbox_shadow.gdshader")
		node.material_override = black
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var disk := MeshInstance3D.new()
		disk.name = "AccretionEmission"
		# A bounded image plane evaluates only this hole's rays, not a
		# full-screen effect. Disk orientation remains fixed in world space.
		var patch := QuadMesh.new()
		patch.size = Vector2.ONE * radius * 14.4
		disk.mesh = patch
		disk.rotation_degrees.z = 3.0
		disk.custom_aabb = AABB(Vector3.ONE * -7.2 * radius, Vector3.ONE * 14.4 * radius)
		disk.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var emission := ShaderMaterial.new()
		emission.shader = SandboxAccretion
		emission.set_shader_parameter("light_lut", preload("res://assets/black_hole_light_lut.png"))
		emission.set_shader_parameter("shadow_radius", radius)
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
		var surface_name := name
		var file: String = PLANET_MAPS.get(surface_name, "") if kind == "planet" else ""
		if file != "":
			planet.shader = PlanetShader if surface_name == "地球" else CatalogPlanetShader
			planet.set_shader_parameter("day_map", texture(file))
		elif surface_name == "月球" and kind == "moon":
			planet.shader = LunarSurface
			planet.set_shader_parameter("albedo_map", texture("moon_surface_lroc.webp"))
			planet.set_shader_parameter("height_map", texture("moon_surface_lola.jpg"))
		else:
			planet.shader = SandboxSurface
			var profile := 4 if kind == "moon" else 0
			planet.set_shader_parameter("surface_type", profile)
			planet.set_shader_parameter("seed", 0.01 * float(absi(name.hash()) % 551))
		if kind == "planet" and surface_name == "地球":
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
		elif kind == "planet" and surface_name == "火星":
			add_atmosphere(node, radius, Vector3(0.9, 0.32, 0.12), 0.20)
		elif kind == "planet" and surface_name == "土星":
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

# Halfspace intersection builds actual fractured silhouettes. This artist geometry is
# always centered and normalized to the simulated body's existing display radius;
# only the solver's separate physical_radius decides contact.
func make_debris(radius: float, uid: int, fracture: int = 0) -> MeshInstance3D:
	var rng := RandomNumberGenerator.new()
	rng.seed = uid*98317+fracture*338143+702659
	var family := posmod(uid+fracture,3)
	var profile: Vector3 = [Vector3(1.33,0.42,0.64), Vector3(1.16,0.24,0.78), Vector3(0.82,0.76,1.08)][family]
	var cuts: Array[Dictionary] = []
	var faces := 6+int(posmod(uid,4))
	var turn := rng.randf_range(-0.65,0.65)
	# Slating, oblique cleavage or deeper wedges. Two major freshly exposed
	# planes remain large enough to read against a bright intact round body.
	var upper: Vector3 = [Vector3(0.44,0.88,-0.18),Vector3(0.08,0.99,-0.14),Vector3(-0.31,0.79,0.31)][family]
	var lower: Vector3 = [Vector3(-0.16,-0.95,-0.28),Vector3(0.10,-1.0,0.16),Vector3(0.33,-0.87,-0.27)][family]
	cuts.append({"p":Plane(upper.normalized(),rng.randf_range(0.58,0.72)), "fresh":1.0})
	cuts.append({"p":Plane(lower.normalized(),rng.randf_range(0.59,0.82)), "fresh":0.82})
	for i in faces:
		var theta := turn + TAU*float(i)/faces + rng.randf_range(-0.19,0.19)
		var n := Vector3(cos(theta),rng.randf_range(-0.39,0.40),sin(theta)).normalized()
		var width := rng.randf_range(0.64,1.14)
		# Orient additional deep cuts across the sides instead of making
		# every face an evenly spaced triangle on an inflated sphere.
		if i == 1: width *= 0.65
		if i == faces-2: width *= 0.80
		cuts.append({"p":Plane(n,width),"fresh":0.62 if i in [1,faces-2] else 0.08})
	for i in (5 if family==2 else 3):
		var angle := turn + TAU*float(i)/(5.0 if family==2 else 3.0) + rng.randf_range(-0.31,0.31)
		var n := Vector3(cos(angle),-0.79 if i%2 else 0.87,sin(angle)).normalized()
		cuts.append({"p":Plane(n,rng.randf_range(0.53,0.88)), "fresh":0.20 if i%2 else 0.77})
	var hull: Array[Vector3] = []
	for i in cuts.size():
		var a: Plane = cuts[i].p
		for j in range(i+1,cuts.size()):
			var b: Plane = cuts[j].p
			for k in range(j+1,cuts.size()):
				var c: Plane = cuts[k].p
				var point = a.intersect_3(b,c)
				if point == null: continue
				var q: Vector3 = point
				var inside := true
				for cut in cuts:
					var p: Plane = cut.p
					if p.distance_to(q)>0.0001:
						inside=false
						break
				if not inside: continue
				var duplicate := false
				for found in hull:
					if found.distance_squared_to(q)<0.00000010:
						duplicate=true
						break
				if not duplicate: hull.append(q)
	var center := Vector3.ZERO
	for point in hull: center+=point
	center /= maxi(1,hull.size())
	var bound := 0.0
	for point in hull: bound=maxf(bound,((point-center)*profile).length())
	var unit_scale := radius/maxf(0.000001,bound)
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var mineral := PackedColorArray()
	for cut in cuts:
		var plane: Plane = cut.p
		var corners: Array[Vector3] = []
		var midpoint := Vector3.ZERO
		for q in hull:
			if absf(plane.distance_to(q))<0.00016:
				corners.append(q)
				midpoint+=q
		if corners.size()<3: continue
		midpoint/=corners.size()
		var u := plane.normal.cross(Vector3.UP if absf(plane.normal.y)<0.92 else Vector3.RIGHT).normalized()
		var v := plane.normal.cross(u)
		corners.sort_custom(func(q: Vector3,r: Vector3)->bool:
			var x := q-midpoint
			var y := r-midpoint
			return atan2(x.dot(v),x.dot(u)) > atan2(y.dot(v),y.dot(u)))
		# Shared keyed edge samples make narrow angular chips without opening
		# seams across adjacent faces. Every chip and bevel stays within the hull.
		var rim: Array[Vector3] = []
		for j in corners.size():
			var q := corners[j]
			var r := corners[(j+1)%corners.size()]
			var qa := hull.find(q)
			var ra := hull.find(r)
			var edge_rng := RandomNumberGenerator.new()
			edge_rng.seed = rng.seed ^ (mini(qa,ra)*617+maxi(qa,ra)*3889+929)
			var t0 := edge_rng.randf_range(0.18,0.37)
			var t1 := edge_rng.randf_range(0.59,0.80)
			var pull0 := edge_rng.randf_range(0.018,0.11)
			var pull1 := edge_rng.randf_range(0.007,0.075)
			if qa > ra:
				t0 = 1.0-t0
				t1 = 1.0-t1
			var chip0 := q.lerp(r,t0).lerp(center,pull0)
			var chip1 := q.lerp(r,t1).lerp(center,pull1)
			rim.append(q)
			rim.append(chip0 if qa<ra else chip1)
			rim.append(chip1 if qa<ra else chip0)
		var bias := rng.randf_range(0.18,0.92)
		var melting := rng.randf_range(0.24,0.89)
		var fresh: float = cut.fresh
		var pit := midpoint.lerp(corners[0],0.12) - plane.normal*rng.randf_range(0.019,0.054)
		var p0 := (pit-center)*profile*unit_scale
		var inner: Array[Vector3] = []
		for edge in rim:
			var bevel := edge.lerp(midpoint,rng.randf_range(0.08,0.15)) - plane.normal*rng.randf_range(0.012,0.032)
			inner.append((bevel-center)*profile*unit_scale)
		for j in rim.size():
			var k := (j+1)%rim.size()
			var p1 := (rim[j]-center)*profile*unit_scale
			var p2 := (rim[k]-center)*profile*unit_scale
			var weathered := Color(fresh*0.25,bias*0.84,0.0,1.0)
			var core := Color(fresh,bias*rng.randf_range(0.82,1.0),melting,1.0)
			_debris_triangle(vertices,normals,mineral,p0,inner[j],inner[k],core)
			_debris_triangle(vertices,normals,mineral,p1,p2,inner[j],weathered)
			_debris_triangle(vertices,normals,mineral,inner[j],p2,inner[k],weathered)
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX]=vertices
	arrays[Mesh.ARRAY_NORMAL]=normals
	arrays[Mesh.ARRAY_COLOR]=mineral
	var geom := ArrayMesh.new()
	geom.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
	var node := MeshInstance3D.new()
	node.mesh=geom
	node.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var material := ShaderMaterial.new()
	material.shader=SandboxDebris
	material.set_shader_parameter("seed",rng.randf_range(0.0,53.0))
	material.set_shader_parameter("authored_radius",radius)
	node.material_override=material
	var axis := Vector3(rng.randf_range(0.32,0.88),rng.randf_range(0.26,0.70),rng.randf_range(0.16,0.67)).normalized()
	var start_pose := Quaternion.from_euler(Vector3(rng.randf_range(-0.72,0.85),rng.randf_range(-0.60,0.62),rng.randf_range(-0.92,0.97)))
	debris_nodes.append({"node":node, "material":material, "axis":axis,"start":start_pose,
		"speed":rng.randf_range(0.40,0.76), "hot_since":-1.0})
	planet_materials.append({"node":node,"material":material})
	materials.append(material)
	node.set_meta("debris_uid",uid)
	return node

func _debris_triangle(vertices: PackedVector3Array, normals: PackedVector3Array, mineral: PackedColorArray,
		a: Vector3, b: Vector3, c: Vector3, color: Color) -> void:
	var n := (c-a).cross(b-a).normalized()
	if n.length_squared()<0.5: return
	vertices.append_array(PackedVector3Array([a,b,c]))
	normals.append_array(PackedVector3Array([n,n,n]))
	mineral.append_array(PackedColorArray([color,color,color]))

func heat_fragment(node: Node3D, now: float) -> void:
	for debris in debris_nodes:
		if debris.node==node:
			debris.hot_since=now
			debris.material.set_shader_parameter("heat",0.95)
			return

func forget_body(node: Node3D) -> void:
	for m in node.get_meta("body_materials", []):
		materials.erase(m)
	for tracked in [planet_materials, atmosphere_materials, ring_materials, cloud_materials, debris_nodes]:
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
func _nearest_star_offset(node: Node3D) -> Vector3:
	var best := INF
	var direction := Vector3.ZERO
	for star in star_nodes:
		var offset: Vector3 = star.position - node.position
		var d := offset.length_squared()
		if d > 1e-15 and d < best:
			best = d
			direction = offset
	return direction

func sun_direction(node: Node3D) -> Vector3:
	return _nearest_star_offset(node).normalized()

func update(time: float) -> void:
	for debris in debris_nodes:
		debris.node.quaternion = Quaternion(debris.axis,time*debris.speed) * debris.start
		if float(debris.hot_since)>=0.0:
			var elapsed: float = maxf(0.0,time-float(debris.hot_since))
			debris.material.set_shader_parameter("heat",0.95*exp(-0.76*elapsed)*(1.0-smoothstep(2.5,5.0,elapsed)))
	for m in materials:
		if m.shader != RingShader and m.shader != LunarSurface:
			m.set_shader_parameter("visual_time", time)
	for star in star_nodes:
		if star.has_meta("fill_star"):
			star.get_meta("fill_star").global_position = star.global_position
	for item in cloud_materials:
		item.material.set_shader_parameter("sun_direction", sun_direction(item.node))
	for item in planet_materials:
		var to_light := _nearest_star_offset(item.node)
		item.material.set_shader_parameter("sun_direction", to_light.normalized())
		if item.material.shader == CatalogPlanetShader:
			# Camera-like exposure to read a resolved portrait at wide distances;
			# no additional lights, night emission, new color or physics changes.
			var gain := clampf(to_light.length() / 12.0, 0.12, 10.0) if to_light.length_squared()>0.0 else 1.0
			item.material.set_shader_parameter("portrait_gain", gain)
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
