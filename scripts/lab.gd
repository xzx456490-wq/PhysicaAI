extends Node3D
signal selected(id: int)
signal moved(id: int, position: Array)
const Simulation = preload("res://scripts/simulation.gd")
const Celestial = preload("res://scripts/celestial.gd")
const COLORS = [Color("f8bf78"), Color("65e1da"), Color("9c9fff"), Color("ed93c5"), Color("8bdab0")]
var sim
var camera: Camera3D
var object_root: Node3D
var trail_node: MeshInstance3D
var grid_node: MeshInstance3D
var bodies_visual: Array = []
var rigids: Array = []
var paths: Array = []
var pendulum_rods: Array = []
var azimuth: float = 0.65
var elevation: float = 0.55
var distance: float = 18.0
var target = Vector3.ZERO
var selected_id: int = -1
var dragging: bool = false
var tick: int = 0
var celestial = Celestial.new()
var environment: Environment
var key_light: DirectionalLight3D
var fill_light: OmniLight3D
var sun_light: OmniLight3D
var focus_id: int = -1
var focus_radius: float = 0.1
var quality: String = "high"
var visual_time: float = 0.0
var trail_material: ShaderMaterial
# Presentation state only: no camera, time or trail setting writes to the integrator.
var orbital_closeup := false
var overview_composed := false
var flight_start_us := -1
const FLIGHT_SECONDS := 1.1
var start_pivot := Vector3.ZERO
var start_angles := Vector2.ZERO
var start_distance := 18.0
var start_frame := Vector3.ZERO
var shown_pivot := Vector3.ZERO
var shown_angles := Vector2.ZERO
var shown_distance := 18.0
var shown_frame := Vector3.ZERO
var art_clock_us := 0

func _ready() -> void:
	var env = WorldEnvironment.new()
	var settings = Environment.new()
	settings.background_mode = Environment.BG_SKY
	var sky = Sky.new()
	var sky_material = ShaderMaterial.new()
	sky_material.shader = load("res://shaders/sky.gdshader")
	sky_material.set_shader_parameter("panorama", load("res://assets/textures/milky_way.jpg"))
	sky.sky_material = sky_material
	sky.radiance_size = Sky.RADIANCE_SIZE_256
	settings.sky = sky
	settings.sky_rotation = Vector3(0.4, 0.5, -0.55)
	settings.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	settings.ambient_light_color = Color("839bc0")
	settings.ambient_light_energy = 0.035
	settings.tonemap_mode = Environment.TONE_MAPPER_ACES
	settings.tonemap_exposure = 1.0
	settings.tonemap_white = 6.0
	settings.glow_enabled = true
	settings.glow_intensity = 0.7
	settings.glow_strength = 1.0
	settings.glow_bloom = 0.05
	settings.glow_hdr_threshold = 1.2
	settings.ssao_enabled = true
	environment = settings
	env.environment = settings
	add_child(env)
	var light = DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-55, -25, 0)
	light.light_energy = 1.7
	light.shadow_enabled = true
	add_child(light)
	key_light = light
	var fill = OmniLight3D.new()
	fill.position = Vector3(-7, 6, 5)
	fill.light_color = Color("72a9ff")
	fill.light_energy = 2.0
	fill.omni_range = 28.0
	add_child(fill)
	fill_light = fill
	sun_light = OmniLight3D.new()
	sun_light.light_color = Color(1.0, 0.95, 0.84)
	sun_light.light_energy = 18.0
	sun_light.omni_range = 600.0
	sun_light.omni_attenuation = 1.0
	sun_light.shadow_enabled = true
	sun_light.shadow_bias = 0.015
	add_child(sun_light)
	camera = Camera3D.new()
	camera.fov = 48.0
	camera.near = 0.002
	camera.far = 2500.0
	add_child(camera)
	camera.current = true
	object_root = Node3D.new()
	add_child(object_root)
	trail_node = MeshInstance3D.new()
	trail_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	trail_material = ShaderMaterial.new()
	trail_material.shader = preload("res://shaders/trail.gdshader")
	trail_node.material_override = trail_material
	add_child(trail_node)
	grid_node = MeshInstance3D.new()
	add_child(grid_node)
	make_grid()
	update_camera()

func _process(_delta: float) -> void:
	# Wall time, independent of simulation speed/pause; reset to a local origin for shader precision.
	var now := Time.get_ticks_usec()
	if art_clock_us == 0: art_clock_us = now
	visual_time = float(now - art_clock_us) / 1000000.0
	if sim != null and sim.mode in ["orbit", "three_body"]:
		celestial.update(visual_time)
		if focus_id >= 0 and focus_id < bodies_visual.size():
			target = bodies_visual[focus_id].position
		if focus_id >= 0 or flight_start_us >= 0:
			update_camera()

func set_quality(level: String) -> void:
	quality = level
	celestial.quality = level
	var viewport: SubViewport = get_viewport()
	viewport.scaling_3d_scale = 0.75 if level == "eco" else 1.0
	viewport.msaa_3d = Viewport.MSAA_4X if level == "ultra" else Viewport.MSAA_2X
	environment.ssao_enabled = level != "eco"
	sun_light.shadow_enabled = level != "eco"
	celestial.update(visual_time)

func start_flight() -> void:
	start_pivot = shown_pivot
	start_angles = shown_angles
	start_distance = shown_distance
	start_frame = shown_frame
	flight_start_us = Time.get_ticks_usec()

func sun_heading(id: int) -> float:
	var direction: Vector3 = bodies_visual[0].position - bodies_visual[id].position
	return atan2(direction.x, direction.z) if direction.length_squared() > 1e-10 else -1.2

func focus_body(id: int) -> bool:
	if not sim.mode in ["orbit", "three_body"] or id < 0 or id >= bodies_visual.size():
		return false
	start_flight()
	orbital_closeup = false
	overview_composed = false
	focus_id = id
	focus_radius = sim.bodies[id].radius * 2.0
	target = bodies_visual[id].position
	distance = focus_radius * (7.0 if sim.bodies[id].name == "土星" else 3.8)
	azimuth = sun_heading(id) + 0.7
	elevation = 0.24
	update_camera()
	return true

# Explicit horizon study, separate from full-disc focus and independent of display resolution.
func near_earth(animate: bool = true, dusk: bool = false) -> bool:
	if sim.mode != "orbit": return false
	for id in mini(sim.bodies.size(), bodies_visual.size()):
		if sim.bodies[id].name != "地球": continue
		if animate: start_flight()
		else: flight_start_us = -1
		focus_id = id
		focus_radius = sim.bodies[id].radius * 2.0
		target = bodies_visual[id].position
		distance = focus_radius * 1.52
		orbital_closeup = true
		overview_composed = false
		azimuth = 1.42 if dusk else 1.04 # offset from current sun-facing longitude
		elevation = 0.20
		update_camera()
		return true
	return false

func overview() -> void:
	start_flight()
	focus_id = -1
	orbital_closeup = false
	focus_radius = 0.1
	target = Vector3.ZERO
	distance = 18.0
	azimuth = 0.82
	elevation = 0.42
	overview_composed = sim.mode in ["orbit", "three_body"] and not bodies_visual.is_empty()
	if overview_composed:
		# Fit an envelope around measured extents, not an invented orbit.
		if sim.mode == "orbit": target = bodies_visual[0].position
		var horizontal := 1.0
		var height := 0.0
		for i in bodies_visual.size():
			var relative: Vector3 = bodies_visual[i].position - target
			var radius: float = sim.bodies[i].radius * (4.7 if sim.bodies[i].name == "土星" else 2.0)
			horizontal = maxf(horizontal, Vector2(relative.x, relative.z).length() + radius)
			height = maxf(height, absf(relative.y) + radius)
			for position_sample: Vector3 in paths[i]:
				var v: Vector3 = position_sample - target
				horizontal = maxf(horizontal, Vector2(v.x, v.z).length())
				height = maxf(height, absf(v.y))
		var view := get_viewport().get_visible_rect().size
		var half_y := tan(deg_to_rad(camera.fov * 0.5))
		var half_x := half_y * view.x / maxf(1.0, view.y)
		var side_limit := Vector2(1.0 / maxf(0.05, half_x), cos(elevation)).length()
		var vertical_limit := Vector2(sin(elevation) / half_y, cos(elevation)).length()
		distance = maxf(5.0, horizontal * maxf(side_limit, vertical_limit) + height / half_y) * 1.08
	else:
		flight_start_us = -1
	update_camera()

func material(color: Color, emissive: bool = false) -> StandardMaterial3D:
	var m = StandardMaterial3D.new()
	m.albedo_color = color
	m.metallic = 0.25
	m.roughness = 0.35
	if emissive:
		m.emission_enabled = true
		m.emission = color
		m.emission_energy_multiplier = 0.8
	return m

func make_grid() -> void:
	var mesh = ImmediateMesh.new()
	var m = material(Color("192a3d"))
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mesh.surface_begin(Mesh.PRIMITIVE_LINES, m)
	for i in range(-12, 13):
		mesh.surface_add_vertex(Vector3(i, -0.06, -12))
		mesh.surface_add_vertex(Vector3(i, -0.06, 12))
		mesh.surface_add_vertex(Vector3(-12, -0.06, i))
		mesh.surface_add_vertex(Vector3(12, -0.06, i))
	mesh.surface_end()
	grid_node.mesh = mesh

func make_stars() -> void:
	var rng = RandomNumberGenerator.new()
	rng.seed = 15473
	var star_mesh = SphereMesh.new()
	star_mesh.radius = 0.035
	star_mesh.height = 0.07
	star_mesh.radial_segments = 4
	star_mesh.rings = 2
	var multi = MultiMesh.new()
	multi.transform_format = MultiMesh.TRANSFORM_3D
	multi.mesh = star_mesh
	multi.instance_count = 450
	for i in multi.instance_count:
		var p = Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1)).normalized() * 90
		multi.set_instance_transform(i, Transform3D(Basis.IDENTITY, p))
	var node = MultiMeshInstance3D.new()
	node.multimesh = multi
	node.material_override = material(Color("7b8da9"), true)
	add_child(node)

func clear_objects() -> void:
	celestial.clear()
	for n in object_root.get_children():
		object_root.remove_child(n)
		n.queue_free()
	bodies_visual.clear()
	rigids.clear()
	pendulum_rods.clear()
	paths.clear()
	trail_node.mesh = null
	selected_id = -1
	focus_id = -1
	orbital_closeup = false
	overview_composed = false
	flight_start_us = -1

func setup() -> void:
	clear_objects()
	target = Vector3.ZERO
	distance = 18.0
	azimuth = 0.65
	elevation = 0.55
	if sim.mode == "rigid":
		target = Vector3(0, 2, 0)
		distance = 15.0
		make_floor()
		add_rigid([-2.0, 2.5, 0.0], [2.0, 0.0, 0.0], 1.0, 0.5, "sphere")
		add_rigid([2.0, 2.5, 0.0], [-2.0, 0.0, 0.0], 1.0, 0.5, "sphere")
		for i in 4:
			add_rigid([float(i) - 1.5, 4.5 + i * 0.9, -2.0], [0.0, 0.0, 0.0], 1.0, 0.4, "box")
	elif sim.mode == "lorenz":
		distance = 23.0
	elif sim.mode == "double_pendulum":
		target = Vector3(0, -0.6, 0)
		distance = 7.5
		azimuth = 0.12
		elevation = 0.12
	rebuild_visuals()
	key_light.visible = sim.mode not in ["orbit", "three_body"]
	fill_light.visible = key_light.visible
	sun_light.visible = sim.mode == "orbit"
	grid_node.visible = sim.mode == "rigid"
	environment.ambient_light_energy = 0.035 if sim.mode in ["orbit", "three_body"] else 0.35
	if sim.mode == "orbit":
		near_earth(false)
	update_camera()

func rebuild_visuals() -> void:
	if sim.mode == "rigid":
		return
	for n in object_root.get_children():
		object_root.remove_child(n)
		n.queue_free()
	bodies_visual.clear()
	pendulum_rods.clear()
	paths.clear()
	celestial.clear()
	if sim.mode in ["orbit", "three_body"]:
		for i in sim.bodies.size():
			var node = celestial.make_body(sim.bodies[i].name, sim.bodies[i].radius * 2.0, (i == 0 and sim.mode == "orbit") or sim.mode == "three_body", i)
			object_root.add_child(node)
			bodies_visual.append(node)
			paths.append([])
	elif sim.mode == "lorenz":
		for i in 2:
			var node = sphere(0.12, COLORS[i + 1], true)
			object_root.add_child(node)
			bodies_visual.append(node)
			paths.append([])
	elif sim.mode == "double_pendulum":
		for i in 2:
			for j in 2:
				var node = sphere(0.075, COLORS[i + 1], true)
				object_root.add_child(node)
				bodies_visual.append(node)
			var line = MeshInstance3D.new()
			object_root.add_child(line)
			pendulum_rods.append(line)
			paths.append([])
	update_visuals()
	celestial.update(visual_time)

func sphere(radius: float, color: Color, emissive: bool = false) -> MeshInstance3D:
	var node = MeshInstance3D.new()
	var mesh = SphereMesh.new()
	mesh.radius = radius
	mesh.height = 2.0 * radius
	mesh.radial_segments = 32
	mesh.rings = 16
	node.mesh = mesh
	node.material_override = material(color, emissive)
	return node

func make_floor() -> void:
	var floor_body = StaticBody3D.new()
	var collider = CollisionShape3D.new()
	var shape = BoxShape3D.new()
	shape.size = Vector3(24, 1, 24)
	collider.shape = shape
	floor_body.add_child(collider)
	floor_body.position.y = -0.5
	var mesh_node = MeshInstance3D.new()
	var mesh = BoxMesh.new()
	mesh.size = shape.size
	mesh_node.mesh = mesh
	mesh_node.material_override = material(Color("162239"))
	floor_body.add_child(mesh_node)
	floor_body.physics_material_override = PhysicsMaterial.new()
	# Godot默认取接触双方较小的摩擦值，地面设1让物体自身的μ生效。
	floor_body.physics_material_override.friction = 1.0
	floor_body.physics_material_override.bounce = 0.0
	object_root.add_child(floor_body)
	grid_node.position.y = 0.065

func add_rigid(p: Array, v: Array, mass: float, radius: float, shape_name: String = "sphere") -> RigidBody3D:
	var body = RigidBody3D.new()
	body.mass = mass
	body.position = Simulation.vector(p)
	body.linear_velocity = Simulation.vector(v)
	body.linear_damp = 0.0
	body.angular_damp = 0.0
	body.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	body.angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	body.continuous_cd = true
	body.can_sleep = true
	body.gravity_scale = sim.gravity / 9.81
	body.physics_material_override = PhysicsMaterial.new()
	body.physics_material_override.friction = 0.35
	body.physics_material_override.bounce = 0.75
	body.set_meta("shape", shape_name)
	body.set_meta("radius", radius)
	var collider = CollisionShape3D.new()
	var visual: MeshInstance3D
	if shape_name == "box":
		var shape = BoxShape3D.new()
		shape.size = Vector3.ONE * radius * 2
		collider.shape = shape
		visual = MeshInstance3D.new()
		var mesh = BoxMesh.new()
		mesh.size = shape.size
		visual.mesh = mesh
		visual.material_override = material(COLORS[rigids.size() % COLORS.size()])
	else:
		var shape = SphereShape3D.new()
		shape.radius = radius
		collider.shape = shape
		visual = sphere(radius, COLORS[rigids.size() % COLORS.size()])
	body.add_child(collider)
	body.add_child(visual)
	object_root.add_child(body)
	rigids.append(body)
	if sim.paused:
		body.set_meta("paused_velocity", Simulation.vector(v))
		body.set_meta("paused_angular", Vector3.ZERO)
	body.freeze = sim.paused
	return body

func modify_rigid(id: int, property: String, value) -> void:
	var body: RigidBody3D = rigids[id]
	body.sleeping = false
	match property:
		"mass": body.mass = value
		"position": body.position = Simulation.vector(value)
		"velocity":
			body.linear_velocity = Simulation.vector(value)
			if body.freeze: body.set_meta("paused_velocity", Simulation.vector(value))
		"friction": body.physics_material_override.friction = value
		"bounce": body.physics_material_override.bounce = value

func apply_gravity() -> void:
	for b in rigids:
		b.gravity_scale = sim.gravity / 9.81
		b.sleeping = false

func freeze_rigids(value: bool) -> void:
	for body in rigids:
		if value and not body.freeze:
			body.set_meta("paused_velocity", body.linear_velocity)
			body.set_meta("paused_angular", body.angular_velocity)
			body.freeze = true
		elif not value and body.freeze:
			body.freeze = false
			body.linear_velocity = body.get_meta("paused_velocity", Vector3.ZERO)
			body.angular_velocity = body.get_meta("paused_angular", Vector3.ZERO)
			body.sleeping = false

func capture_rigids() -> void:
	if sim.mode != "rigid":
		return
	sim.rigid_state.clear()
	for b in rigids:
		var velocity: Vector3 = b.get_meta("paused_velocity", b.linear_velocity) if b.freeze else b.linear_velocity
		var angular: Vector3 = b.get_meta("paused_angular", b.angular_velocity) if b.freeze else b.angular_velocity
		var r: float = b.get_meta("radius")
		var inertia: float = (0.4 if b.get_meta("shape") == "sphere" else 2.0 / 3.0) * b.mass * r * r
		sim.rigid_state.append({"mass": b.mass, "radius": r, "shape": b.get_meta("shape"), "position": arr(b.position), "velocity": arr(velocity), "rotation": arr(b.rotation), "angular_velocity": arr(angular), "friction": b.physics_material_override.friction, "bounce": b.physics_material_override.bounce, "speed": velocity.length(), "rotational_energy": 0.5 * inertia * angular.length_squared()})

func restore_rigids(states: Array) -> void:
	clear_objects()
	make_floor()
	for state in states:
		var b = add_rigid(state.position, state.velocity, state.mass, state.radius, state.shape)
		b.rotation = Simulation.vector(state.rotation)
		b.angular_velocity = Simulation.vector(state.angular_velocity)
		if sim.paused:
			b.set_meta("paused_angular", Simulation.vector(state.angular_velocity))
		b.physics_material_override.friction = state.friction
		b.physics_material_override.bounce = state.bounce

static func arr(v: Vector3) -> Array:
	return [float(v.x), float(v.y), float(v.z)]

func update_visuals() -> void:
	grid_node.position.y = 0.065 if sim.mode == "rigid" else 0.0
	if sim.mode in ["orbit", "three_body"]:
		for i in mini(bodies_visual.size(), sim.bodies.size()):
			bodies_visual[i].position = Simulation.vector(sim.bodies[i].p) * 5.0
		if sim.mode == "orbit" and not sim.bodies.is_empty():
			sun_light.position = bodies_visual[0].position
	elif sim.mode == "lorenz":
		for i in 2:
			var s: Array = sim.chaos[i]
			bodies_visual[i].position = Vector3(s[0] / 4.0, (s[2] - 25.0) / 4.0, s[1] / 4.0)
	elif sim.mode == "double_pendulum":
		for i in 2:
			var a: Array = sim.pendulum[i]
			var offset = Vector3(0, 0, i * 0.08)
			var p = Vector3(sin(a[0]), -cos(a[0]), 0.0) + offset
			var q = sim.pendulum_tip(i) + offset
			bodies_visual[i * 2].position = p
			bodies_visual[i * 2 + 1].position = q
			pendulum_rods[i].mesh = line_mesh([[offset, p, q]], [COLORS[i + 1]])

func record_trails() -> void:
	if sim.mode == "rigid":
		return
	for i in paths.size():
		var p: Vector3 = bodies_visual[i * 2 + 1].position if sim.mode == "double_pendulum" else bodies_visual[i].position
		paths[i].append(p)
		if paths[i].size() > 2400:
			paths[i].pop_front()
	tick += 1
	if tick % 3 == 0:
		var colors: Array = []
		for i in paths.size():
			colors.append(COLORS[(i + (1 if sim.mode in ["lorenz", "double_pendulum"] else 0)) % COLORS.size()])
		trail_node.mesh = ribbon_mesh(paths, colors)

func ribbon_mesh(lines: Array, colors: Array) -> ArrayMesh:
	var vertices = PackedVector3Array()
	var normals = PackedVector3Array()
	var uvs = PackedVector2Array()
	var vertex_colors = PackedColorArray()
	var indices = PackedInt32Array()
	for i in lines.size():
		var points: Array = lines[i]
		if points.size() < 2: continue
		var offset: int = vertices.size()
		for j in points.size():
			var tangent: Vector3 = points[mini(j + 1, points.size() - 1)] - points[maxi(0, j - 1)]
			if tangent.length_squared() < 1e-15: tangent = Vector3.RIGHT
			var c: Color = colors[i]
			c.a = lerpf(0.02, 0.80, float(j) / (points.size() - 1))
			for side in [-1.0, 1.0]:
				vertices.append(points[j])
				normals.append(tangent.normalized())
				uvs.append(Vector2(side, float(j) / points.size()))
				vertex_colors.append(c)
			if j < points.size() - 1:
				var base: int = offset + j * 2
				indices.append_array(PackedInt32Array([base, base + 1, base + 2, base + 1, base + 3, base + 2]))
	var mesh = ArrayMesh.new()
	if vertices.is_empty(): return mesh
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_COLOR] = vertex_colors
	arrays[Mesh.ARRAY_INDEX] = indices
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

func line_mesh(lines: Array, colors: Array) -> ImmediateMesh:
	var mesh = ImmediateMesh.new()
	var m = StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.vertex_color_use_as_albedo = true
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	for i in lines.size():
		if lines[i].size() < 2:
			continue
		mesh.surface_begin(Mesh.PRIMITIVE_LINE_STRIP, m)
		for j in lines[i].size():
			var c: Color = colors[i]
			c.a = lerpf(0.12, 0.95, float(j) / maxf(1, lines[i].size() - 1))
			mesh.surface_set_color(c)
			mesh.surface_add_vertex(lines[i][j])
		mesh.surface_end()
	return mesh

func update_camera() -> void:
	var bearing := azimuth
	var framing := Vector3.ZERO # yaw, pitch and roll relative to the body-centred view
	if orbital_closeup and focus_id >= 0 and focus_id < bodies_visual.size():
		bearing += sun_heading(focus_id)
		var limb_angle := asin(clampf(focus_radius / maxf(distance, 0.001), 0.0, 0.999))
		framing = Vector3(limb_angle * -0.26, limb_angle * 0.62, limb_angle * 0.16)
	elif overview_composed:
		# Aim slightly below the envelope so no outer trail is hidden by the bottom composer.
		framing.y = -0.065
	shown_pivot = target
	shown_angles = Vector2(bearing, elevation)
	shown_distance = distance
	shown_frame = framing
	if flight_start_us >= 0:
		var elapsed := float(Time.get_ticks_usec() - flight_start_us) / 1000000.0
		var t := smoothstep(0.0, FLIGHT_SECONDS, elapsed)
		shown_pivot = start_pivot.lerp(target, t)
		shown_angles = Vector2(lerp_angle(start_angles.x, bearing, t), lerpf(start_angles.y, elevation, t))
		# Logarithmic dolly plus clearance while crossing the space between bodies.
		shown_distance = exp(lerpf(log(maxf(0.001, start_distance)), log(maxf(0.001, distance)), t))
		shown_distance += start_pivot.distance_to(target) * 0.34 * sin(PI * t)
		shown_frame = start_frame.lerp(framing, t)
		if elapsed >= FLIGHT_SECONDS: flight_start_us = -1
	var a := shown_angles.x
	var e := shown_angles.y
	camera.position = shown_pivot + Vector3(sin(a) * cos(e), sin(e), cos(a) * cos(e)) * shown_distance
	camera.look_at(shown_pivot, Vector3.UP)
	camera.rotate_object_local(Vector3.UP, shown_frame.x)
	camera.rotate_object_local(Vector3.RIGHT, shown_frame.y)
	camera.rotate_object_local(Vector3.BACK, shown_frame.z)
	# The history is still sampled in a closeup, but it shouldn't stripe the photographed surface.
	var close_fade := smoothstep(0.0, 0.45, absf(shown_frame.y))
	trail_material.set_shader_parameter("view_opacity", lerpf(1.0, 0.18, close_fade))

func interrupt_flight() -> void:
	if flight_start_us < 0: return
	flight_start_us = -1
	focus_id = -1
	orbital_closeup = false
	overview_composed = false
	focus_radius = 0.1
	# Keep the exact drawn eye and sightline; don't jump to the previous destination.
	distance = shown_distance
	var back := camera.basis.z.normalized()
	target = camera.position - back * distance
	azimuth = atan2(back.x, back.z)
	elevation = asin(clampf(back.y, -0.9999, 0.9999))

func handle_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.pressed: interrupt_flight()
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			distance = maxf(focus_radius * 1.12 if focus_id >= 0 else 0.3, distance * 0.9)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			distance = minf(600.0, distance * 1.1)
		elif event.button_index == MOUSE_BUTTON_LEFT:
			dragging = event.pressed
			if event.pressed:
				pick(event.position)
				if event.double_click and selected_id >= 0:
					dragging = false
					focus_body(selected_id)
		update_camera()
	if event is InputEventMouseMotion:
		if event.button_mask & MOUSE_BUTTON_MASK_RIGHT:
			interrupt_flight()
			var sensitivity := 0.012 if orbital_closeup else 0.007
			azimuth -= event.relative.x * sensitivity
			elevation = clampf(elevation + event.relative.y * sensitivity, -1.45, 1.45)
		elif event.button_mask & MOUSE_BUTTON_MASK_MIDDLE:
			# Rebase the oblique shot before panning so the first drag doesn't snap the view.
			if (orbital_closeup or overview_composed) and flight_start_us < 0: start_flight()
			interrupt_flight()
			focus_id = -1
			target += (-camera.global_basis.x * event.relative.x + camera.global_basis.y * event.relative.y) * distance * 0.0015
		elif dragging and sim.paused and selected_id >= 0:
			var items: Array = rigids if sim.mode == "rigid" else bodies_visual
			if selected_id < items.size() and sim.mode in ["orbit", "three_body", "rigid"]:
				var p: Vector3 = items[selected_id].position
				var plane = Plane(camera.global_basis.z, camera.global_basis.z.dot(p))
				var hit = plane.intersects_ray(camera.project_ray_origin(event.position), camera.project_ray_normal(event.position))
				if hit != null:
					var new_p: Vector3 = hit / (1.0 if sim.mode == "rigid" else 5.0)
					if sim.mode == "rigid":
						new_p.y = maxf(rigids[selected_id].get_meta("radius"), new_p.y)
					moved.emit(selected_id, arr(new_p))
		update_camera()

func pick(screen: Vector2) -> void:
	if not sim.mode in ["orbit", "three_body", "rigid"]:
		return
	var items: Array = rigids if sim.mode == "rigid" else bodies_visual
	# The centre of the Earth is outside the viewport during a horizon closeup.
	# Intersect visible spheres first; keep a small screen-space target for distant planets.
	var origin := camera.project_ray_origin(screen)
	var ray := camera.project_ray_normal(screen)
	var hit_id := -1
	var hit_depth := INF
	var near_id := -1
	var near_pixels := 24.0
	for i in items.size():
		if camera.is_position_behind(items[i].position): continue
		if sim.mode in ["orbit", "three_body"]:
			var v: Vector3 = items[i].position - origin
			var along := v.dot(ray)
			var r: float = sim.bodies[i].radius * 2.0
			var chord2 := r * r - (v - ray * along).length_squared()
			if chord2 >= 0.0 and along > 0.0:
				var depth := along - sqrt(chord2)
				if depth < hit_depth:
					hit_id = i
					hit_depth = depth
		var d := screen.distance_to(camera.unproject_position(items[i].position))
		if d < near_pixels:
			near_id = i
			near_pixels = d
	selected_id = hit_id if hit_id >= 0 else near_id
	selected.emit(selected_id)
