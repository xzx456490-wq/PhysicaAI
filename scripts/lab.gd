extends Node3D
signal selected(id: int)
signal moved(id: int, position: Array)
const Simulation = preload("res://scripts/simulation.gd")
const Celestial = preload("res://scripts/celestial.gd")
const COLORS = [Color("f8bf78"), Color("65e1da"), Color("9c9fff"), Color("ed93c5"), Color("8bdab0")]
# Curated display magnification in the Solar overview only. Neither model
# radii, path coordinates, masses nor the solver are changed.
const OVERVIEW_DISC_SCALE := {"太阳": 7.0, "地球": 6.0, "火星": 7.5, "木星": 3.4, "土星": 3.1, "水星": 5.0, "金星": 5.2, "天王星": 5.6, "海王星": 6.0, "月球": 2.3}
const ORBIT_COLORS = [Color("e3a46d"), Color("70c5f4"), Color("d39377"), Color("eecca0"), Color("87ccb8"), Color("aba399"), Color("f1d492"), Color("8cdbde"), Color("81aefb"), Color("c4c4bb")]
var sim
var camera: Camera3D
var object_root: Node3D
var trail_node: MeshInstance3D
var grid_node: MeshInstance3D
var bodies_visual: Array = []
const ImpactShader = preload("res://shaders/sandbox_impact.gdshader")
const EjectaGlintsShader = preload("res://shaders/sandbox_ejecta_glints.gdshader")
const ImpactDustShader = preload("res://shaders/sandbox_impact_dust.gdshader")
const IMPACT_TRAIL_LIMIT := 32
const IMPACT_TRACE_SAMPLES := 40
var impact_effects: Array = []
var queued_impacts: Array = []
var impact_traces: Dictionary = {} # UID -> sampled integrator positions, never extrapolated
var impact_trail_node: MeshInstance3D
var impact_trail_material: ShaderMaterial
var impact_demo_lighting := false
var last_impact_id := 0
var impact_clock := 0
var previous_render_time := -1.0
var render_keys: Array = [] # stable identity for tracking, not current array index
var rigids: Array = []
var paths: Array = []
var pendulum_rods: Array = []
var azimuth: float = 0.65
var elevation: float = 0.55
var distance: float = 18.0
var target = Vector3.ZERO
var selected_id: int = -1
var dragging: bool = false
var solar_navigation := true
var left_gesture := ""
var left_origin := Vector2.ZERO
var left_moved := false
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
var overview_sky: ShaderMaterial
var shown_overview_amount := 0.0
var start_overview_amount := 0.0
# Presentation state only: no camera, time or trail setting writes to the integrator.
var orbital_closeup := false
var solar_closeup := false
var overview_composed := false
var earth_moon_composed := false
var earth_moon_zoom := 1.0
const EARTH_MOON_DRAW_SCALE := 24.0
const WORLD_PER_AU := 5.0
# 2.4% Earth atmosphere inflation plus margin outside the near plane.
const EARTH_MOON_CAMERA_MARGIN := 1.065
var flight_start_us := -1
const FLIGHT_SECONDS := 1.1
const INTRO_SECONDS := 1.65
const REVEAL_SECONDS := 0.32
var startup_flight := false
var has_started := false
var presented_mode := ""
var reveal_start_us := -1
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
	overview_sky = sky_material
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
	impact_trail_node = MeshInstance3D.new()
	impact_trail_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	impact_trail_material = ShaderMaterial.new()
	impact_trail_material.shader = preload("res://shaders/trail.gdshader")
	impact_trail_material.set_shader_parameter("overview_glow", 0.48)
	impact_trail_node.material_override = impact_trail_material
	add_child(impact_trail_node)
	grid_node = MeshInstance3D.new()
	add_child(grid_node)
	make_grid()
	update_camera()

func _process(_delta: float) -> void:
	# Wall time, independent of simulation speed/pause; reset to a local origin for shader precision.
	var now := Time.get_ticks_usec()
	if not impact_effects.is_empty() or not queued_impacts.is_empty() or not impact_traces.is_empty():
		_update_impacts(now)
	if reveal_start_us >= 0: update_reveal(now)
	if art_clock_us == 0: art_clock_us = now
	visual_time = float(now - art_clock_us) / 1000000.0
	if sim != null and sim.mode in ["orbit", "three_body"]:
		celestial.update(visual_time)
		if impact_demo_lighting and celestial.star_nodes.is_empty():
			# Cinematic preview illumination, not a real star, mass or force.
			for item in celestial.planet_materials:
				item.material.set_shader_parameter("sun_direction", camera.global_basis.z.rotated(Vector3.UP, -0.65))
		if focus_id >= 0 and focus_id < bodies_visual.size():
			target = bodies_visual[focus_id].position
		if earth_moon_composed:
			_refresh_earth_moon_framing()
		if focus_id >= 0 or flight_start_us >= 0 or earth_moon_composed:
			update_camera()

# The previous scene has already been committed by the integrator. Only fade
# IN the newly created real scene; never simulate an in-between experiment,
# pause input, read back the screen or draw a full-screen transition layer.
func update_reveal(now: int) -> void:
	if reveal_start_us < 0:
		environment.tonemap_exposure = 1.0
		return
	var seconds := float(now - reveal_start_us) / 1000000.0
	var t := smoothstep(0.0, REVEAL_SECONDS, seconds)
	environment.tonemap_exposure = lerpf(0.10, 1.0, t)
	if seconds >= REVEAL_SECONDS: reveal_start_us = -1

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
	startup_flight = false
	start_pivot = shown_pivot
	start_angles = shown_angles
	start_distance = shown_distance
	start_frame = shown_frame
	start_overview_amount = shown_overview_amount
	flight_start_us = Time.get_ticks_usec()

func sun_heading(id: int) -> float:
	var direction: Vector3 = celestial.sun_direction(bodies_visual[id])
	return atan2(direction.x, direction.z) if direction.length_squared() > 1e-10 else -1.2

# Actual drawn disc radius in world units (excludes corona, rings and disk).
func visual_radius(id: int) -> float:
	if id < 0 or id >= bodies_visual.size(): return 0.0
	var node: Node3D = bodies_visual[id]
	return float(node.get_meta("mesh_radius", 0.0)) * node.scale.x

# The geocentric pair uses a single world-space scale in all modes.
# Its centers, trail vertices, drag coordinates and collision distances remain physical.
func _earth_moon_ids() -> Vector2i:
	var ids := Vector2i(-1,-1)
	if sim == null or sim.mode != "orbit": return ids
	for i in sim.bodies.size():
		var b: Dictionary = sim.bodies[i]
		if b.name == "地球" and b.get("kind", "planet") == "planet": ids.x = i
		if b.name == "月球" and b.get("kind", "moon") == "moon": ids.y = i
	return ids

func _earth_moon_scale(ids: Vector2i) -> float:
	if ids.x < 0 or ids.y < 0: return EARTH_MOON_DRAW_SCALE
	var earth: Dictionary = sim.bodies[ids.x]
	var moon: Dictionary = sim.bodies[ids.y]
	var physical_span := float(earth.get("physical_radius", 0.0)) * 1.032 + float(moon.get("physical_radius", 0.0))
	if physical_span <= 0.0: return EARTH_MOON_DRAW_SCALE
	var separation := Simulation.distance64(earth.p, moon.p)
	# Artistic enlargement cannot invent contact. When radii really meet,
	# use physical scale (never shrink below actual size to hide a collision).
	return clampf(0.83 * separation / physical_span, 1.0, EARTH_MOON_DRAW_SCALE)

func _uses_earth_moon_radius(id: int, ids: Vector2i) -> bool:
	return (id == ids.x or id == ids.y) and float(sim.bodies[id].get("physical_radius", 0.0)) > 0.0

func close_radius(id: int) -> float:
	var ids := _earth_moon_ids()
	if _uses_earth_moon_radius(id, ids):
		return float(sim.bodies[id].physical_radius) * WORLD_PER_AU * _earth_moon_scale(ids)
	return float(sim.bodies[id].radius) * 2.0

func _earth_moon_side(ids: Vector2i) -> Vector3:
	var earth: Node3D = bodies_visual[ids.x]
	var offset: Vector3 = bodies_visual[ids.y].position - earth.position
	var side := Vector3(-offset.z, 0.0, offset.x).normalized()
	if side.length_squared() < 0.5: side = Vector3.RIGHT
	if side.dot(celestial.sun_direction(earth)) < 0.0: side = -side
	return side

func _refresh_earth_moon_framing() -> void:
	var ids := _earth_moon_ids()
	if ids.x < 0 or ids.y < 0 or maxi(ids.x, ids.y) >= bodies_visual.size():
		earth_moon_composed = false
		return
	var earth: Vector3 = bodies_visual[ids.x].position
	var moon: Vector3 = bodies_visual[ids.y].position
	target = (earth + moon) * 0.5
	var view := get_viewport().get_visible_rect().size
	var aspect := view.x / maxf(view.y, 1.0)
	var extent := earth.distance_to(moon)
	distance = maxf(extent * maxf(1.55, 1.55*1.6/aspect), maxf(close_radius(ids.x), close_radius(ids.y)) * 3.2) * earth_moon_zoom

func earth_moon_view() -> bool:
	var ids := _earth_moon_ids()
	if ids.x < 0 or ids.y < 0 or maxi(ids.x, ids.y) >= bodies_visual.size(): return false
	start_flight()
	focus_id = -1
	focus_radius = 0.1
	orbital_closeup = false
	solar_closeup = false
	overview_composed = false
	earth_moon_composed = true
	earth_moon_zoom = 1.0
	var side := _earth_moon_side(ids)
	azimuth = atan2(side.x, side.z)
	elevation = 0.18
	_refresh_earth_moon_framing()
	update_camera()
	return true

func focus_body(id: int) -> bool:
	if not sim.mode in ["orbit", "three_body"] or id < 0 or id >= bodies_visual.size():
		return false
	start_flight()
	orbital_closeup = false
	solar_closeup = false
	overview_composed = false
	earth_moon_composed = false
	focus_id = id
	focus_radius = close_radius(id)
	target = bodies_visual[id].position
	distance = focus_radius * (9.5 if sim.bodies[id].get("kind") == "black_hole" else (7.0 if sim.bodies[id].name == "土星" else 3.8))
	azimuth = sun_heading(id) + 0.7
	elevation = 0.24
	var pair := _earth_moon_ids()
	if id == pair.y and pair.x >= 0:
		var side := _earth_moon_side(pair)
		azimuth = atan2(side.x, side.z)
	if sim.bodies[id].get("kind") == "black_hole":
		# Showcase the disk obliquely rather than accidentally edge-on.
		azimuth = 0.85
		elevation = 0.64
	update_camera()
	return true

# Explicit horizon study, separate from full-disc focus and independent of display resolution.
func near_earth(animate: bool = true, dusk: bool = false) -> bool:
	if sim.mode != "orbit": return false
	for id in mini(sim.bodies.size(), bodies_visual.size()):
		if sim.bodies[id].name != "地球": continue
		if animate: start_flight()
		else:
			flight_start_us = -1
			startup_flight = false
		focus_id = id
		focus_radius = close_radius(id)
		target = bodies_visual[id].position
		distance = focus_radius * 1.52
		orbital_closeup = true
		solar_closeup = false
		overview_composed = false
		earth_moon_composed = false
		# Pick the light-facing longitude once; follow the body center without
		# rolling the camera as its orbit changes (including in a multi-sun scene).
		azimuth = sun_heading(id) + (1.42 if dusk else 1.04)
		elevation = 0.20
		update_camera()
		return true
	return false

# A photographic study of the existing photosphere: the silhouette and
# prominences are rendered by the same star as the full-disc view.
func solar_limb(animate: bool = true) -> bool:
	if sim.mode != "orbit" or bodies_visual.is_empty(): return false
	var id := bodies_visual.find(celestial.primary_star)
	if id < 0 or id >= sim.bodies.size(): return false
	if animate: start_flight()
	else:
		flight_start_us = -1
		startup_flight = false
	focus_id = id
	focus_radius = close_radius(id)
	target = bodies_visual[id].position
	orbital_closeup = false
	solar_closeup = true
	overview_composed = false
	earth_moon_composed = false
	distance = focus_radius * 1.66
	azimuth = -0.08
	elevation = 0.27
	update_camera()
	return true

# Space -> Earth, once per session. Both ends are built in the moving
# Earth's reference frame; even an accelerated experiment cannot leave
# the camera interpolating toward an obsolete world-space position.
func begin_arrival() -> void:
	start_flight()
	startup_flight = true
	start_distance = focus_radius * 15.0
	start_frame = Vector3.ZERO
	update_camera()

# Skip finishes the current move. A manual orbit/zoom instead takes over
# the currently visible camera, without snapping to its destination.
func skip_flight() -> bool:
	if flight_start_us < 0: return false
	flight_start_us = -1
	startup_flight = false
	if focus_id >= 0 and focus_id < bodies_visual.size():
		target = bodies_visual[focus_id].position
	update_camera()
	return true

# Ephemeral undo bookmark, not a simulation save. Store elapsed wall time
# instead of a raw timestamp so restoring cannot resume an expired flight.
func capture_view() -> Dictionary:
	return {"focus_id": focus_id, "radius": focus_radius, "target": target,
		"distance": distance, "azimuth": azimuth, "elevation": elevation,
		"earth": orbital_closeup, "solar": solar_closeup, "overview": overview_composed,
		"earth_moon": earth_moon_composed, "earth_moon_zoom": earth_moon_zoom,
		"startup": startup_flight, "elapsed_us": Time.get_ticks_usec() - flight_start_us if flight_start_us >= 0 else -1,
		"reveal_us": Time.get_ticks_usec() - reveal_start_us if reveal_start_us >= 0 else -1,
		"start_pivot": start_pivot, "start_angles": start_angles,
		"start_distance": start_distance, "start_frame": start_frame, "start_overview_amount": start_overview_amount}

func restore_view(saved: Dictionary) -> void:
	if saved.is_empty(): return
	focus_id = saved.focus_id if saved.focus_id >= 0 and saved.focus_id < bodies_visual.size() else -1
	focus_radius = saved.radius
	target = bodies_visual[focus_id].position if focus_id >= 0 else saved.target
	distance = saved.distance
	azimuth = saved.azimuth
	elevation = saved.elevation
	orbital_closeup = saved.earth and focus_id >= 0
	solar_closeup = saved.solar and focus_id >= 0
	overview_composed = saved.overview
	earth_moon_composed = saved.get("earth_moon",false)
	earth_moon_zoom = saved.get("earth_moon_zoom",1.0)
	if earth_moon_composed: _refresh_earth_moon_framing()
	startup_flight = saved.startup and orbital_closeup
	flight_start_us = Time.get_ticks_usec() - int(saved.elapsed_us) if saved.elapsed_us >= 0 else -1
	start_pivot = saved.start_pivot
	start_angles = saved.start_angles
	start_distance = saved.start_distance
	start_frame = saved.start_frame
	start_overview_amount = saved.get("start_overview_amount", 0.0)
	reveal_start_us = Time.get_ticks_usec() - int(saved.reveal_us) if saved.get("reveal_us", -1) >= 0 else -1
	update_reveal(Time.get_ticks_usec())
	update_camera()

func overview() -> void:
	start_flight()
	earth_moon_composed = false
	focus_id = -1
	orbital_closeup = false
	solar_closeup = false
	focus_radius = 0.1
	target = Vector3.ZERO
	distance = 18.0
	azimuth = 0.43
	elevation = 0.65
	overview_composed = sim.mode in ["orbit", "three_body"] and not bodies_visual.is_empty()
	if overview_composed:
		# Fit an envelope around measured extents, not an invented orbit.
		if sim.mode == "orbit" and is_instance_valid(celestial.primary_star): target = celestial.primary_star.position
		var horizontal := 1.0
		var height := 0.0
		for i in bodies_visual.size():
			var relative: Vector3 = bodies_visual[i].position - target
			var radius: float = sim.bodies[i].radius * (4.7 if sim.bodies[i].name == "土星" else 2.0)
			if sim.mode == "orbit":
				radius *= float(OVERVIEW_DISC_SCALE.get(sim.bodies[i].name, 2.0))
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
	render_keys.clear()
	rigids.clear()
	pendulum_rods.clear()
	paths.clear()
	trail_node.mesh = null
	selected_id = -1
	focus_id = -1
	orbital_closeup = false
	solar_closeup = false
	startup_flight = false
	overview_composed = false
	earth_moon_composed = false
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
	sun_light.visible = sim.mode == "orbit" and is_instance_valid(celestial.primary_star)
	grid_node.visible = sim.mode == "rigid"
	environment.ambient_light_energy = 0.035 if sim.mode in ["orbit", "three_body"] else 0.35
	if sim.mode == "orbit" and not has_started and solar_navigation:
		overview()
		skip_flight()
	elif sim.mode == "orbit":
		if near_earth(false) and not has_started:
			begin_arrival()
	var now := Time.get_ticks_usec()
	reveal_start_us = now if has_started and presented_mode != sim.mode else -1
	presented_mode = sim.mode
	update_reveal(now)
	has_started = true
	update_camera()

func rebuild_visuals() -> void:
	_reset_impacts()
	if sim.mode == "rigid":
		return
	for n in object_root.get_children():
		object_root.remove_child(n)
		n.queue_free()
	bodies_visual.clear()
	render_keys.clear()
	pendulum_rods.clear()
	paths.clear()
	celestial.clear()
	if sim.mode in ["orbit", "three_body"]:
		_sync_body_nodes()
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

func _body_key(b: Dictionary, i: int) -> String:
	var kind: String = b.get("kind", "star" if sim.mode == "three_body" or i == 0 else "planet")
	return "%s:%s:%s:%s" % [b.get("uid", i), kind, int(b.get("last_impact_id",0)) if kind=="asteroid" else 0, b.name]

func _sync_body_nodes() -> void:
	var keys: Array = []
	for i in sim.bodies.size(): keys.append(_body_key(sim.bodies[i], i))
	if keys == render_keys: return
	var old_nodes := {}
	var old_paths := {}
	var follow: String = render_keys[focus_id] if focus_id >= 0 and focus_id < render_keys.size() else ""
	var selected_key: String = render_keys[selected_id] if selected_id >= 0 and selected_id < render_keys.size() else ""
	for i in render_keys.size():
		old_nodes[render_keys[i]] = bodies_visual[i]
		old_paths[render_keys[i].get_slice(":",0)] = paths[i]
		if not keys.has(render_keys[i]):
			celestial.forget_body(bodies_visual[i])
			object_root.remove_child(bodies_visual[i])
			bodies_visual[i].queue_free()
	bodies_visual = []
	paths = []
	for i in sim.bodies.size():
		var b: Dictionary = sim.bodies[i]
		var key: String = keys[i]
		var node: MeshInstance3D = old_nodes.get(key)
		if node == null:
			var kind: String = b.get("kind", "star" if sim.mode == "three_body" or i == 0 else "planet")
			var remesh_seed := int(b.get("last_impact_id",0)) if int(b.get("impact_generation",0))>0 else 0
			node = celestial.make_body(b.name, float(b.radius)*2.0, kind == "star", int(b.get("uid", i)), kind, remesh_seed)
			node.position = Simulation.vector(b.p)*WORLD_PER_AU
			object_root.add_child(node)
		bodies_visual.append(node)
		paths.append(old_paths.get(key.get_slice(":",0), []))
	focus_id = keys.find(follow)
	selected_id = keys.find(selected_key)
	# A surviving UID may change its material class (a planet becoming a shard).
	# Retain that object's camera and selection across this intentional mesh replacement.
	for i in keys.size():
		var uid: String = keys[i].get_slice(":", 0)
		if focus_id < 0 and not follow.is_empty() and uid == follow.get_slice(":", 0): focus_id=i
		if selected_id < 0 and not selected_key.is_empty() and uid == selected_key.get_slice(":", 0): selected_id=i
	if focus_id < 0 and not follow.is_empty():
		orbital_closeup = false
		solar_closeup = false
		flight_start_us = -1
		startup_flight = false
	render_keys = keys
	var colors: Array = []
	for i in paths.size(): colors.append(trail_color(i))
	trail_node.mesh = ribbon_mesh(paths, colors)

func impact_demo_view(center_au: Array, width_au: float, heading: float = 0.0) -> bool:
	if sim == null or sim.mode != "orbit" or center_au.size() != 3 or not is_finite(width_au) or width_au <= 0.0: return false
	focus_id = -1
	flight_start_us = -1
	orbital_closeup = false
	solar_closeup = false
	overview_composed = false
	earth_moon_composed = false
	target = Simulation.vector(center_au) * WORLD_PER_AU
	var aspect := get_viewport().get_visible_rect().size.aspect()
	distance = maxf(0.0003, width_au * WORLD_PER_AU * 0.76 / (2.0 * tan(deg_to_rad(camera.fov*0.5)) * clampf(aspect,0.4,2.4)))
	azimuth = heading
	elevation = 0.17
	impact_demo_lighting = true
	key_light.visible = celestial.star_nodes.is_empty()
	update_camera()
	return true

func _reset_impacts() -> void:
	for effect in impact_effects:
		if is_instance_valid(effect.node):
			effect.node.visible = false
			effect.node.queue_free()
	impact_effects.clear()
	queued_impacts.clear()
	impact_traces.clear()
	impact_trail_node.mesh = null
	impact_demo_lighting = false
	# A saved event log is history, not a new visible impact.
	last_impact_id = int(sim.events.back().get("event_id", 0)) if sim != null and not sim.events.is_empty() else 0

func _track_new_fragments(event: Dictionary) -> void:
	var details: Dictionary = {}
	var ids: Array = event.get("fragment_uids", [])
	for part in event.get("fragment_details", []):
		details[int(part.get("uid", -1))] = part
	# Do not extend old trails across a new impact of the retained UID.
	for raw_uid in ids:
		var uid := int(raw_uid)
		for i in sim.bodies.size():
			if int(sim.bodies[i].get("uid",-1)) == uid:
				celestial.heat_fragment(bodies_visual[i],visual_time)
				break
		while impact_traces.size() >= IMPACT_TRAIL_LIMIT:
			impact_traces.erase(impact_traces.keys()[0])
		var p: Array = details.get(uid, {}).get("position_au", [])
		impact_traces[uid] = {"points": [Simulation.vector(p)*WORLD_PER_AU] if p.size()==3 else [],
			"end": false, "last_t": float(event.get("time", sim.time)), "age": 0.0, "generation": event.get("generation",0)}

func _sample_impact_traces() -> void:
	if impact_traces.is_empty(): return
	var live := {}
	for i in sim.bodies.size():
		var uid := int(sim.bodies[i].get("uid", -1))
		if impact_traces.has(uid): live[uid] = bodies_visual[i].position
	for uid in impact_traces:
		var trace: Dictionary = impact_traces[uid]
		if not live.has(uid):
			trace.end = true
			continue
		var p: Vector3 = live[uid]
		if trace.points.is_empty():
			trace.points.append(p)
		elif sim.time > trace.last_t:
			if not trace.points.back().is_equal_approx(p):
				trace.points.append(p)
				if trace.points.size() > IMPACT_TRACE_SAMPLES: trace.points.pop_front()
		elif sim.time == trace.last_t and trace.points.back() != p:
			# A user editing position is not a physical flight segment.
			trace.points = [p]
		trace.last_t = sim.time

func _consume_impacts() -> void:
	if sim.events.is_empty() or int(sim.events.back().get("event_id", 0)) <= last_impact_id: return
	var now := Time.get_ticks_usec()
	for event in sim.events:
		var id := int(event.get("event_id", 0))
		if id <= last_impact_id: continue
		last_impact_id = id
		if event.get("type", "") not in ["merge", "fragment", "capture"] or not event.has("position"): continue
		if impact_effects.is_empty(): impact_clock = now
		_track_new_fragments(event)
		var earliest := now
		if int(event.get("generation", 0)) > 0:
			# A chain resolved in one physics tick still has distinct, auditable
			# optical flashes. Only presentation is staggered, never the solver.
			for active in impact_effects:
				if active.event_id in event.get("parent_event_ids", []):
					earliest = maxi(earliest, int(active.start_us)+260000)
			if not queued_impacts.is_empty():
				earliest = maxi(earliest, int(queued_impacts.back().start_us)+260000)
		if earliest <= now and queued_impacts.is_empty():
			_draw_impact(event, now)
		else:
			queued_impacts.append({"event": event, "start_us": earliest})
			if queued_impacts.size() > 12: queued_impacts.pop_front()

# Directions are velocity samples for unresolved optical grains, not additional bodies.
# Derive the fan plane from the real contact; stratify into unequal jets so it does
# not read as uniformly spaced radial sparks. All per-instance data is immutable.
func _impact_spray(parent: Node3D, label: String, shader: Shader, count: int, span: float, axes: Array[Vector3], weights: Array[float], rng: RandomNumberGenerator, cloud: bool) -> ShaderMaterial:
	var node := MultiMeshInstance3D.new()
	node.name = label
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	var q := QuadMesh.new()
	q.size = Vector2.ONE * 2.0
	mm.mesh = q
	mm.instance_count = count
	mm.custom_aabb = AABB(-Vector3.ONE * span * 3.0, Vector3.ONE * span * 6.0)
	for i in count:
		var roll := rng.randf()
		var k := 0
		while k < weights.size()-1 and roll > weights[k]: k += 1
		var axis := axes[k]
		var side := axis.cross(Vector3.UP if absf(axis.y)<0.94 else Vector3.RIGHT).normalized()
		var cross_axis := axis.cross(side).normalized()
		var broad := (0.27 if k<2 else 0.47) * (0.83 if cloud else 1.0)
		var theta := rng.randf()*TAU
		var offset := sqrt(rng.randf())*(0.23 + broad * rng.randf_range(0.40,1.7))
		var v := (axis + side*cos(theta)*offset + cross_axis*sin(theta)*offset*0.82).normalized()
		var speed := 0.13 + pow(rng.randf(),1.65) * (1.26 if k<2 else 0.96)
		if cloud: speed *= 0.76
		v *= speed/1.55
		mm.set_instance_transform(i,Transform3D.IDENTITY)
		mm.set_instance_custom_data(i,Color(v.x*0.5+0.5,v.y*0.5+0.5,v.z*0.5+0.5,rng.randf()))
	node.multimesh = mm
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var material := ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter("effect_size",span)
	material.render_priority = 2 if cloud else 3
	node.material_override = material
	parent.add_child(node)
	return material

func _draw_impact(event: Dictionary, now: int) -> void:
	var id := int(event.event_id)
	var kind: String = event.type
	var center: Vector3 = Simulation.vector(event.get("contact_position", event.position)) * WORLD_PER_AU
	var normal := Simulation.vector(event.get("contact_normal", [0.0,0.0,0.0])).normalized()
	var approach := Simulation.vector(event.get("impact_direction", [0.0,0.0,0.0])).normalized()
	if normal.length_squared()<0.5: normal = -approach if approach.length_squared()>0.5 else Vector3.RIGHT
	var plane := approach - approach.dot(normal)*normal
	var nozzle := (normal + plane*0.58).normalized()
	var radius := 0.000012
	for i in sim.bodies.size():
		if sim.bodies[i].get("uid", -1) == event.get("survivor_uid", -2):
			radius = maxf(radius, visual_radius(i))
			break
	var speed := float(event.get("impact_speed",0.0))
	var intensity := clampf(0.72+0.14*log(1.0+maxf(0.0,speed)), 0.70, 1.7)
	var span := maxf(radius*(5.2 if kind=="fragment" else 3.6),shown_distance*0.16)
	# Do not screen-fill off-camera micro impacts, including tiny dust at overview scale.
	span = minf(span,minf(radius*9.0,maxf(radius*3.0,shown_distance*0.34)))
	var anchor := Node3D.new()
	add_child(anchor)
	anchor.position = center
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE * span
	var flash := MeshInstance3D.new()
	flash.name = "ContactFlash"
	flash.mesh = quad
	flash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var flash_mat := ShaderMaterial.new()
	flash_mat.shader = ImpactShader
	flash_mat.set_shader_parameter("impact_kind",1 if kind=="fragment" else (2 if kind=="capture" else 0))
	flash_mat.set_shader_parameter("impact_axis", nozzle)
	flash_mat.set_shader_parameter("variant",float(id % 97)*0.39)
	flash_mat.set_shader_parameter("intensity",intensity)
	flash_mat.render_priority = 4
	flash.material_override = flash_mat
	anchor.add_child(flash)
	var rng := RandomNumberGenerator.new()
	rng.seed = id*9137 + 53
	var tan_axis := plane.normalized()
	if tan_axis.length_squared()<0.5:
		tan_axis = nozzle.cross(Vector3.UP if absf(nozzle.y)<0.94 else Vector3.RIGHT).normalized()
	var side_axis := nozzle.cross(tan_axis).normalized()
	var debris_axis: Array[Vector3] = []
	var com_velocity := Vector3.ZERO
	var ejected_mass := 0.0
	for part in event.get("fragment_details",[]):
		var m := float(part.get("mass_solar",0.0))
		com_velocity += Simulation.vector(part.velocity_au_yr) * m
		ejected_mass += m
	if ejected_mass > 0.0: com_velocity /= ejected_mass
	for part in event.get("fragment_details",[]):
		var out := Simulation.vector(part.velocity_au_yr) - com_velocity
		if out.length_squared()>0.000000000001: debris_axis.append(out.normalized())
	var v1 := (nozzle*0.70 + tan_axis*0.77 + side_axis*0.24).normalized()
	var v2 := (nozzle*0.81 - tan_axis*0.64 - side_axis*0.27).normalized()
	# Align the strongest lobes to the departing numerical remnants if present.
	for v in debris_axis:
		if v.dot(nozzle)>0.1:
			if v.dot(tan_axis)>0.0: v1 = (v1*0.45+v).normalized()
			else: v2 = (v2*0.45+v).normalized()
	var axes: Array[Vector3] = [v1,v2,(-nozzle*0.67-tan_axis*0.6+side_axis*0.55).normalized(),(side_axis*0.83+tan_axis*0.58).normalized(),(-side_axis*0.9-nozzle*0.45).normalized(),-nozzle]
	var weights: Array[float] = [0.34,0.59,0.73,0.84,0.93,1.0]
	var energy_ratio := maxf(0.0,float(event.get("coupled_energy",0.0))) / maxf(1e-30,float(event.get("binding_estimate",0.0)))
	var strength := clampf(log(1.0+energy_ratio)/log(65.0),0.0,1.0)
	var shattered := kind=="fragment"
	var grain_count := roundi(lerpf(680.0,1580.0,strength)) if shattered else (20 if kind=="capture" else 30)
	if quality=="eco": grain_count = maxi(12,roundi(grain_count*0.28))
	var spray_span := span*(lerpf(0.86,1.46,strength) if shattered else 0.25)
	var sparks_mat := _impact_spray(anchor,"EjectaGrains",EjectaGlintsShader,grain_count,spray_span,axes,weights,rng,false)
	var cloud_mat: ShaderMaterial = null
	if shattered:
		cloud_mat = _impact_spray(anchor,"DustCloud",ImpactDustShader,18 if quality=="eco" else roundi(lerpf(33.0,57.0,strength)),spray_span,axes,weights,rng,true)
	if kind=="capture": sparks_mat.set_shader_parameter("palette",Vector3(0.62,0.36,2.05))
	impact_effects.append({"node":anchor,"flash":flash_mat,"sparks":sparks_mat,"dust":cloud_mat,"age":0.0,"event_id":id,"type":kind,
		"start_us":now,"center":center,"surface_normal":normal,"axis":nozzle,"grain_count":grain_count,
		"contact_t":float(event.get("time",sim.time)), "drift":com_velocity*WORLD_PER_AU,"span":spray_span})
	if impact_effects.size()>8:
		var expired: Dictionary=impact_effects.pop_front()
		expired.node.visible=false
		expired.node.queue_free()

func _update_impacts(now: int) -> void:
	# Don't lose an entire short exposure to one frame of shader warm-up.
	var elapsed := clampf(float(now-impact_clock)/1000000.0,0.0,0.085)
	impact_clock=now
	for i in range(impact_effects.size()-1,-1,-1):
		var effect: Dictionary=impact_effects[i]
		effect.age += elapsed
		var phase: float = effect.age / (2.65 if effect.type=="fragment" else 0.96)
		if phase>=1.0:
			effect.node.visible=false
			effect.node.queue_free()
			impact_effects.remove_at(i)
		else:
			# The flash stays at the actual point of contact. The unresolved dust cloud
			# follows bulk momentum, bounded if an observer fast-forwards the solver.
			var drift: Vector3 = (effect.drift*maxf(0.0,sim.time-float(effect.contact_t))).limit_length(float(effect.span)*0.92)
			effect.sparks.set_shader_parameter("bulk_offset",drift)
			if effect.dust != null:
				effect.dust.set_shader_parameter("phase",phase)
				effect.dust.set_shader_parameter("bulk_offset",drift)
			effect.flash.set_shader_parameter("phase",minf(1.0,phase*(2.0 if effect.type=="fragment" else 1.0)))
			effect.sparks.set_shader_parameter("phase",phase)
	if not queued_impacts.is_empty() and now >= int(queued_impacts.front().start_us):
		var pending: Dictionary=queued_impacts.pop_front()
		_draw_impact(pending.event,now)
	var lines: Array=[]
	var colors: Array=[]
	for uid in impact_traces.keys():
		var trace: Dictionary=impact_traces[uid]
		trace.age += elapsed
		if trace.age>4.2:
			impact_traces.erase(uid)
			continue
		if trace.points.size()<2: continue
		lines.append(trace.points)
		var glow := Color("ffc98f") if int(trace.generation)==0 else Color("ffc2a1")
		glow.a = 0.36*(1.0-smoothstep(2.2,4.2,float(trace.age)))
		colors.append(glow)
	impact_trail_node.mesh = null if lines.is_empty() else ribbon_mesh(lines,colors)

func sync_sandbox_visuals() -> void:
	update_visuals()

func update_visuals() -> void:
	grid_node.position.y = 0.065 if sim.mode == "rigid" else 0.0
	if sim.mode in ["orbit", "three_body"]:
		_sync_body_nodes()
		var remove_teleport := false
		for i in mini(bodies_visual.size(), sim.bodies.size()):
			var new_position := Simulation.vector(sim.bodies[i].p) * 5.0
			if sim.time == previous_render_time and not paths[i].is_empty() and bodies_visual[i].position != new_position:
				# An edit teleported this body without elapsed physical time.
				# Do not join its old trail to the new initial conditions.
				paths[i].clear()
				remove_teleport = true
			bodies_visual[i].position = new_position
		previous_render_time = sim.time
		if remove_teleport:
			var colors: Array = []
			for i in paths.size(): colors.append(trail_color(i))
			trail_node.mesh = ribbon_mesh(paths, colors)
		if sim.mode == "orbit":
			sun_light.visible = is_instance_valid(celestial.primary_star)
			if sun_light.visible: sun_light.position = celestial.primary_star.position
			apply_overview_style(shown_overview_amount)
			if focus_id >= 0:
				# Resizing changes the disc, not the observer distance.
				focus_radius = close_radius(focus_id)
			_consume_impacts()
			_sample_impact_traces()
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
			colors.append(trail_color(i))
		trail_node.mesh = ribbon_mesh(paths, colors)

func trail_color(i: int) -> Color:
	if sim.mode == "orbit": return ORBIT_COLORS[i % ORBIT_COLORS.size()]
	return COLORS[(i + (1 if sim.mode in ["lorenz", "double_pendulum"] else 0)) % COLORS.size()]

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
			c.a *= lerpf(0.02, 0.80, float(j) / (points.size() - 1))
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

func apply_overview_style(amount: float) -> void:
	if not is_equal_approx(shown_overview_amount, amount):
		overview_sky.set_shader_parameter("overview_light", amount)
		trail_material.set_shader_parameter("overview_glow", amount)
	shown_overview_amount = amount
	if sim != null and sim.mode in ["orbit", "three_body"]:
		environment.ambient_light_energy = lerpf(0.035, 0.18, amount)
	if sim != null and sim.mode == "orbit":
		var ids := _earth_moon_ids()
		var pair_scale := _earth_moon_scale(ids)
		for i in mini(bodies_visual.size(), sim.bodies.size()):
			var base: float = bodies_visual[i].get_meta("mesh_radius")
			var radius: float = sim.bodies[i].radius * 2.0
			if _uses_earth_moon_radius(i, ids):
				radius = float(sim.bodies[i].physical_radius) * WORLD_PER_AU * pair_scale
			else:
				radius *= lerpf(1.0, float(OVERVIEW_DISC_SCALE.get(sim.bodies[i].name, 3.3)), amount)
			bodies_visual[i].scale = Vector3.ONE * (radius / base)

# If either real world would surround the eye, exit its inflated sphere along
# the current view ray. Bodies never move and their natural occlusion remains.
func _clear_earth_moon_eye(ray: Vector3) -> void:
	var ids := _earth_moon_ids()
	for _pass in 2:
		for id in [ids.x, ids.y]:
			if id < 0 or id >= bodies_visual.size(): continue
			var off: Vector3 = bodies_visual[id].position - shown_pivot
			var r := visual_radius(id) * EARTH_MOON_CAMERA_MARGIN
			var along := off.dot(ray)
			var lateral := (off - ray * along).length_squared()
			if lateral >= r*r: continue
			var chord := sqrt(r*r - lateral)
			if shown_distance > along - chord and shown_distance < along + chord:
				shown_distance = along + chord + maxf(0.00001,r * 0.025)

func _earth_moon_near(limit: float, eye: Vector3) -> float:
	var ids := _earth_moon_ids()
	for id in [ids.x, ids.y]:
		if id < 0 or id >= bodies_visual.size(): continue
		var gap := eye.distance_to(bodies_visual[id].position) - visual_radius(id) * 1.032
		# Only tighten the clip at a very small surface clearance. It must
		# never cut through a visible disc which is right in front of the eye.
		if gap > 0.0: limit = minf(limit, 0.80*gap)
	return maxf(0.000001,limit)

func update_camera() -> void:
	var bearing := azimuth
	var gallery := 1.0 if overview_composed and sim != null and sim.mode == "orbit" else 0.0
	var framing := Vector3.ZERO # yaw, pitch and roll relative to the body-centred view
	if orbital_closeup and focus_id >= 0 and focus_id < bodies_visual.size():
		var limb_angle := asin(clampf(focus_radius / maxf(distance, 0.001), 0.0, 0.999))
		framing = Vector3(limb_angle * -0.26, limb_angle * 0.62, limb_angle * 0.16)
	elif solar_closeup:
		# Moderate crop on the left/bottom; the upper-right limb and open
		# corona remain clear of the composer across aspect ratios.
		var limb_angle := asin(clampf(focus_radius / maxf(distance, 0.001), 0.0, 0.999))
		framing = Vector3(-0.66, 0.54, 0.11) * limb_angle
	elif overview_composed:
		# Aim slightly below the envelope so no outer trail is hidden by the bottom composer.
		framing.y = -0.126
		framing.z = -0.105
	shown_pivot = target
	shown_angles = Vector2(bearing, elevation)
	shown_distance = distance
	shown_frame = framing
	if flight_start_us >= 0:
		var elapsed := float(Time.get_ticks_usec() - flight_start_us) / 1000000.0
		var seconds := INTRO_SECONDS if startup_flight else FLIGHT_SECONDS
		var t := smoothstep(0.0, seconds, elapsed)
		if startup_flight:
			shown_angles = Vector2(bearing - (1.0 - t) * 0.32, elevation + (1.0 - t) * 0.10)
		else:
			shown_pivot = start_pivot.lerp(target, t)
			shown_angles = Vector2(lerp_angle(start_angles.x, bearing, t), lerpf(start_angles.y, elevation, t))
		# Logarithmic dolly plus clearance while crossing the space between bodies.
		shown_distance = exp(lerpf(log(maxf(0.001, start_distance)), log(maxf(0.001, distance)), t))
		if not startup_flight:
			shown_distance += start_pivot.distance_to(target) * 0.34 * sin(PI * t)
		shown_frame = start_frame.lerp(framing, t)
		gallery = lerpf(start_overview_amount, gallery, t)
		if elapsed >= seconds:
			flight_start_us = -1
			startup_flight = false
	var a := shown_angles.x
	var e := shown_angles.y
	var ray := Vector3(sin(a) * cos(e), sin(e), cos(a) * cos(e))
	apply_overview_style(gallery)
	_clear_earth_moon_eye(ray)
	var eye := shown_pivot + ray * shown_distance
	# Small local objects need a bounded near/far ratio: a sub-millimetric
	# near plane with the overview far plane collapses the float frustum.
	var near_limit := clampf(shown_distance * 0.20, 0.000001, maxf(0.002, shown_distance/10000.0))
	var near_clip := _earth_moon_near(near_limit, eye)
	camera.near = near_clip
	camera.far = minf(maxf(2500.0, shown_distance*3.0), near_clip*240000.0)
	camera.position = eye
	camera.look_at(shown_pivot, Vector3.UP)
	camera.rotate_object_local(Vector3.UP, shown_frame.x)
	camera.rotate_object_local(Vector3.RIGHT, shown_frame.y)
	camera.rotate_object_local(Vector3.BACK, shown_frame.z)
	if gallery > 0.001 and is_instance_valid(celestial.primary_star):
		var primary: Node3D = celestial.primary_star
		var view_size := get_viewport().get_visible_rect().size
		var screen_center := camera.unproject_position(primary.global_position)
		var display_radius: float = visual_radius(bodies_visual.find(primary))
		var screen_edge := camera.unproject_position(primary.global_position + camera.global_basis.x * display_radius)
		trail_material.set_shader_parameter("overview_star", Vector3(screen_center.x / view_size.x, screen_center.y / view_size.y, screen_edge.distance_to(screen_center) / view_size.x))
	# Close celestial views are photographic, not path overlays. The real
	# history keeps sampling; it is fully visible in the overview.
	var focused_celestial: bool = (focus_id >= 0 or earth_moon_composed) and sim != null and sim.mode in ["orbit", "three_body"]
	trail_material.set_shader_parameter("view_opacity", gallery if focused_celestial else (0.30 if impact_demo_lighting else 1.0))

func interrupt_flight() -> void:
	if flight_start_us >= 0: release_view()

func release_view() -> void:
	if flight_start_us < 0 and focus_id < 0 and not earth_moon_composed: return
	flight_start_us = -1
	startup_flight = false
	focus_id = -1
	orbital_closeup = false
	solar_closeup = false
	overview_composed = false
	earth_moon_composed = false
	focus_radius = 0.1
	# Keep the exact drawn eye and sightline; don't jump to the previous destination.
	distance = shown_distance
	var back := camera.basis.z.normalized()
	target = camera.position - back * distance
	azimuth = atan2(back.x, back.z)
	elevation = asin(clampf(back.y, -0.9999, 0.9999))

func solar_pan(delta: Vector2) -> void:
	release_view()
	target += (-camera.global_basis.x * delta.x + camera.global_basis.y * delta.y) * distance * 0.0015
	update_camera()

func solar_rotate(delta: Vector2) -> void:
	interrupt_flight()
	var sensitivity := 0.008
	azimuth -= delta.x * sensitivity
	elevation = clampf(elevation + delta.y * sensitivity, -1.45, 1.45)
	update_camera()

func solar_zoom(multiplier: float) -> void:
	interrupt_flight()
	if earth_moon_composed:
		earth_moon_zoom = clampf(earth_moon_zoom * multiplier, 0.42, 100.0)
		_refresh_earth_moon_framing()
	else:
		distance = clampf(shown_distance * multiplier, focus_radius * 1.12 if focus_id >= 0 else 0.00001, 2.0e6)
	update_camera()

func handle_solar_navigation(event: InputEvent) -> bool:
	if event is InputEventMagnifyGesture:
		if is_finite(event.factor) and event.factor > 0.0:
			solar_zoom(1.0 / clampf(event.factor, 0.5, 2.0))
		return true
	if event is InputEventPanGesture:
		solar_pan(-event.delta.limit_length(8.0) * 14.0)
		return true
	if event is InputEventMouseButton:
		match event.button_index:
			MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
				if event.pressed:
					var step := clampf(event.factor, 0.25, 4.0) if event.factor > 0.0 else 1.0
					solar_zoom(pow(0.88, step if event.button_index == MOUSE_BUTTON_WHEEL_UP else -step))
				return true
			MOUSE_BUTTON_LEFT:
				if event.pressed:
					left_origin = event.position
					left_moved = false
					left_gesture = "edit" if event.alt_pressed and sim.paused else ("pan" if event.shift_pressed else "orbit")
					if left_gesture == "edit": return false
					if event.double_click and left_gesture == "orbit":
						pick(event.position)
						if selected_id >= 0 and focus_body(selected_id): left_moved = true
				else:
					var mode := left_gesture
					left_gesture = ""
					if mode == "edit":
						dragging = false
						return true
					if mode == "orbit" and not left_moved:
						pick(event.position)
						if selected_id < 0: release_view()
				return true
			MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE:
				return true
	if event is InputEventMouseMotion:
		if event.button_mask & MOUSE_BUTTON_MASK_MIDDLE:
			solar_pan(event.relative)
			return true
		if event.button_mask & MOUSE_BUTTON_MASK_RIGHT:
			solar_rotate(event.relative)
			return true
		if event.button_mask & MOUSE_BUTTON_MASK_LEFT and left_gesture in ["orbit", "pan"]:
			if not left_moved and event.position.distance_to(left_origin) < 5.0: return true
			left_moved = true
			if left_gesture == "pan": solar_pan(event.relative)
			else: solar_rotate(event.relative)
			return true
	return false

func handle_input(event: InputEvent) -> void:
	if solar_navigation and handle_solar_navigation(event): return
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
			if (orbital_closeup or solar_closeup or overview_composed) and flight_start_us < 0: start_flight()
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
			var r := visual_radius(i)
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
