extends Node3D
var contact_scene_serial := 0
var live_display_pins := {}
# Up to 63 consuming events can originate in a single 64-body transaction.
# Don't discard an earlier event before its first rendered opportunity.
const MAX_CONTACT_EXPOSURES := 64
var pending_wave_from := -1
signal selected(id: int)
signal moved(id: int, position: Array)
const Simulation = preload("res://scripts/simulation.gd")
const Celestial = preload("res://scripts/celestial.gd")
const COLORS = [Color("f8bf78"), Color("65e1da"), Color("9c9fff"), Color("ed93c5"), Color("8bdab0")]
# Curated display magnification in the Solar overview only. Neither model
# radii, path coordinates, masses nor the solver are changed.
# One multiplier for the eight planetary discs, a separate stellar one so
# the Sun remains the largest disc without hiding the inner system at map scale.
const OVERVIEW_PLANET_MAG := 460.0
const OVERVIEW_STAR_MAG := 56.0
const ORBIT_COLORS = [Color("e3a46d"), Color("70c5f4"), Color("d39377"), Color("eecca0"), Color("87ccb8"), Color("aba399"), Color("f1d492"), Color("8cdbde"), Color("81aefb"), Color("c4c4bb")]
var edit_encounter = preload("res://scripts/solar_edit_encounter.gd").new()
var orbit_vector = preload("res://scripts/solar_relative_motion.gd").new()
var main_belt = preload("res://scripts/main_belt.gd").new()
var main_belt_follow := false
var main_belt_survey := false
var _point_sprites: Dictionary = {}
var _point_quad: QuadMesh
var _point_ink: ShaderMaterial
# True-scale ghost for an edited pair whose drawn discs overlap on screen
# while the pair is physically separate. The solid discs never shrink on
# approach (the user forbids resizing without a camera zoom, and the scale
# tests lock that in); instead the ghost draws each body's REAL physical
# radius as a ring plus the REAL gap as a line, so "not touching" is visible
# in the scene, not only written in the encounter caption. State is exposed
# for tests: {"visible": bool, "pair": [uid, uid], "ring_radii_world": [f, f],
# "gap_km": float}.
var _ghost_node: MeshInstance3D
var true_scale_ghost: Dictionary = {"visible": false, "pair": [], "ring_radii_world": [], "gap_km": 0.0}
const GHOST_SEGMENTS := 48
const GHOST_AU_KM := 149597870.7
const HOLE_PORTRAIT_LIMIT := 0.40 # world units; does not cap a true horizon
var sim
var camera: Camera3D
var object_root: Node3D
var trail_node: MeshInstance3D
var grid_node: MeshInstance3D
var bodies_visual: Array = []
const TidalStream = preload("res://scripts/solar_tidal_stream.gd")
const TidalExposure = preload("res://scripts/solar_tidal_exposure.gd")
const ImpactShader = preload("res://shaders/sandbox_impact.gdshader")
const TidalParcelShader = preload("res://shaders/sandbox_body_powder.gdshader")
const TIDAL_PARCEL_POINTS := 216
var tidal_parcels: Dictionary = {} # UID -> actual black-hole tide record ONLY
var tidal_revision := -1
const CaptureInfall = preload("res://scripts/solar_capture_fx.gd")
const StellarContact = preload("res://scripts/solar_stellar_impact_fx.gd")
var impact_effects: Array = []
var impact_demo_lighting := false
var last_impact_id := 0
var previous_render_time := -1.0
var render_keys: Array = [] # stable identity for tracking, not current array index
var rigids: Array = []
var paths: Array = [] # Draw cache and existing presentation interface.
var _solar_paths: Array = [] # PackedFloat64Array of absolute AU triples by body UID.
var _solar_path_starts: Array = [] # PackedByteArray; a 1 begins a disconnected stroke.
var _solar_pending_breaks: Dictionary = {} # Stable UID -> position edit awaiting real time.
var _trail_cache_origin_au: Array = [0.0,0.0,0.0]
var _trail_mesh_dirty := false
var _solar_rendered_positions: Dictionary = {} # True positions, for paused teleport detection.
var render_origin_au: Array = [0.0,0.0,0.0] # Never part of a solver snapshot or on-disk save.
var _orbit_origin_changed := false
var pendulum_rods: Array = []
var azimuth: float = 0.65
var elevation: float = 0.55
var distance: float = 18.0
var target = Vector3.ZERO
var selected_id: int = -1
var dragging: bool = false # Non-solar legacy controls only.
const ALT_DRAG_MIN_PIXELS := 5.0
var _alt_drag_uid := -1
var _alt_drag_start_depth := 0.0
var _alt_drag_hit := Vector3.ZERO
var _alt_drag_body_start: Array = []
var _last_placed_uid := -1
var placement_cue = preload("res://scripts/solar_placement_cue.gd").new()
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
var focus_radius: float = 0.1 # authored portrait radius captured when selecting a view
var focus_physical_anchor := 0.0
var focus_map_anchor := 0.0
var view_scale_distance := 18.0 # requested dolly, before mechanical eye clearance
var quality: String = "high"
var visual_time: float = 0.0
var earth_locator: MeshInstance3D
var locator_ink: StandardMaterial3D
var trail_material: ShaderMaterial
# Mirrors the validated 64-body scene limit in storage.gd / tool_router.gd.
const TRAIL_SOURCE_SLOTS := 64
var _compressed_trail_stars := PackedVector4Array()
var overview_sky: ShaderMaterial
var shown_overview_amount := 0.0
var start_overview_amount := 0.0
var shown_planet_amount := 0.0
var start_planet_amount := 0.0
# Presentation state only: no camera, time or trail setting writes to the integrator.
var orbital_closeup := false
var solar_closeup := false
var overview_composed := false
var earth_moon_composed := false
var earth_moon_zoom := 1.0
# Indices change on removal or merging; these are scene-stable identities.
var pair_uids := Vector2i(-1,-1)
var pair_mode := ""
var pair_zoom := 1.0
var pair_art := 0.0 # chosen on entering comparison; the orbit itself cannot change it
var pair_aim_roll := 0.0
var pair_aim_offset := 0.54
var pair_marks: Array[MeshInstance3D] = []
const EARTH_MOON_DRAW_SCALE := 24.0
const WORLD_PER_AU := 5.0
const LOCAL_ORBIT_VIEW_DISTANCE := 0.85
const LOCAL_ORBIT_PIVOT_RADIUS := 0.035
const FOLLOW_MAP_DISTANCE_AU := 3.2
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
var black_hole_psf_enabled := true
var black_hole_psf_rect: ColorRect
var black_hole_psf_material: ShaderMaterial

# The origin is subtracted as GDScript 64-bit scalars BEFORE packing into
# the standard build's float32 Vector3. Translation does not change any
# model position, velocity, physical length, radius, force, or recorded event.
func orbit_world(position_au: Array) -> Vector3:
	if sim == null or sim.mode != "orbit": return Simulation.vector(position_au)*WORLD_PER_AU
	return _orbit_world_in(position_au,render_origin_au)

func _orbit_world_in(p: Array, origin: Array) -> Vector3:
	return Vector3((float(p[0])-float(origin[0]))*WORLD_PER_AU,
		(float(p[1])-float(origin[1]))*WORLD_PER_AU,
		(float(p[2])-float(origin[2]))*WORLD_PER_AU)

func orbit_model(position_world: Vector3) -> Array:
	return [float(render_origin_au[0])+float(position_world.x)/WORLD_PER_AU,
		float(render_origin_au[1])+float(position_world.y)/WORLD_PER_AU,
		float(render_origin_au[2])+float(position_world.z)/WORLD_PER_AU]

func _adopt_orbit_origin(origin_au: Array) -> bool:
	if sim == null or sim.mode != "orbit" or origin_au == render_origin_au: return false
	var translation := -orbit_world(origin_au)
	render_origin_au = origin_au.duplicate()
	_orbit_origin_changed = true
	target += translation
	start_pivot += translation
	shown_pivot += translation
	camera.position += translation
	for i in mini(bodies_visual.size(),sim.bodies.size()):
		bodies_visual[i].position = orbit_world(sim.bodies[i].p)
	sun_light.visible = is_instance_valid(celestial.primary_star)
	if sun_light.visible: sun_light.position = celestial.primary_star.position
	main_belt.render_origin_au = render_origin_au
	main_belt.sync(sim)
	# Hidden ribbons need no O(history) rebuild every time a followed
	# planet walks out of its local cell. Existing vertices still have
	# a precise frame: translate that frame until the ribbons are visible.
	trail_node.position = orbit_world(_trail_cache_origin_au)
	return true

func _maybe_recenter_orbit() -> bool:
	if sim == null or sim.mode != "orbit" or left_gesture in ["edit","edit_blocked"]: return false
	# A survey is normally in barycentric view coordinates. Change back only
	# after the eye is far away, never while it is still starting a dolly out.
	if overview_composed and flight_start_us<0 and shown_distance>LOCAL_ORBIT_VIEW_DISTANCE:
		return _adopt_orbit_origin([0.0,0.0,0.0])
	var extent := shown_pivot.abs()
	if shown_distance>LOCAL_ORBIT_VIEW_DISTANCE or extent[extent.max_axis_index()]<=LOCAL_ORBIT_PIVOT_RADIUS: return false
	# Use the full model target for a newly settled single-body portrait.
	# During a flight or free pan keep the shown pose; its local small offset
	# survives all following moves without quantizing the actual world.
	if flight_start_us<0 and focus_id>=0 and focus_id<sim.bodies.size():
		return _adopt_orbit_origin(sim.bodies[focus_id].p)
	return _adopt_orbit_origin(orbit_model(shown_pivot))

func _update_celestial_light() -> void:
	celestial.update(visual_time)
	if impact_demo_lighting and celestial.star_nodes.is_empty():
		# Artistic visibility for the separate starless demo; never a solver body.
		for item in celestial.planet_materials:
			item.material.set_shader_parameter("sun_direction",camera.global_basis.z.rotated(Vector3.UP,-0.65))

func _refresh_translated_optics() -> void:
	var now := Time.get_ticks_usec()
	_update_celestial_light()
	_update_tidal_parcels()
	_update_impacts(now)
	for child in get_children():
		if child.get_script() in [StellarContact,TidalStream,TidalExposure] and not child.is_queued_for_deletion(): child.present_at(now)
	for child in get_tree().get_nodes_in_group(&"live_capture_marks"):
		if child.lab == self and not child.is_queued_for_deletion(): child.set_phase(child.phase)

func _bookmarked_solar_paths() -> Array:
	var copy := []
	for history: PackedFloat64Array in _solar_paths: copy.append(history.duplicate())
	return copy

func _reproject_solar_paths() -> void:
	if sim.mode != "orbit" or _solar_paths.size()!=paths.size(): return
	var colors := []
	for i in paths.size():
		var line: Array = []
		var raw: PackedFloat64Array = _solar_paths[i]
		for j in range(0,raw.size(),3):
			line.append(orbit_world([raw[j],raw[j+1],raw[j+2]]))
		paths[i] = line
		colors.append(trail_color(i))
	_trail_cache_origin_au = render_origin_au.duplicate()
	trail_node.position = Vector3.ZERO
	trail_node.mesh = ribbon_mesh(paths,colors)
	_trail_mesh_dirty = false

func _refresh_trail_mesh() -> void:
	if sim.mode == "orbit":
		if not trail_node.visible:
			_trail_mesh_dirty = true
			return
		if _trail_cache_origin_au != render_origin_au:
			_reproject_solar_paths()
			return
	var colors := []
	for i in paths.size(): colors.append(trail_color(i))
	trail_node.mesh = ribbon_mesh(paths,colors)
	_trail_mesh_dirty = false

func _ready() -> void:
	add_child(placement_cue)
	add_child(orbit_vector)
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
	_build_earth_locator()
	edit_encounter.name = "PositionEditRuler"
	edit_encounter.lab = self
	edit_encounter.hide()
	add_child(edit_encounter)
	add_child(main_belt)
	grid_node = MeshInstance3D.new()
	add_child(grid_node)
	make_grid()
	_build_black_hole_psf()
	update_camera()

# This canvas is INSIDE the 3-D subviewport; the outer desktop viewport
# composites chat later. It samples resolved scene colour, not the opaque-only
# spatial screen texture, which would miss the transparent disk.
func _build_black_hole_psf() -> void:
	black_hole_psf_material = ShaderMaterial.new()
	black_hole_psf_material.shader = preload("res://shaders/black_hole_camera_psf.gdshader")
	black_hole_psf_rect = ColorRect.new()
	black_hole_psf_rect.name = "BlackHoleLensScatter"
	black_hole_psf_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	black_hole_psf_rect.material = black_hole_psf_material
	black_hole_psf_rect.hide()
	add_child(black_hole_psf_rect)

func set_black_hole_psf_enabled(enabled: bool) -> void:
	black_hole_psf_enabled = enabled
	_update_black_hole_psf()

func _update_black_hole_psf() -> void:
	if black_hole_psf_rect == null: return
	black_hole_psf_rect.hide()
	if not black_hole_psf_enabled or sim == null or focus_id < 0 or focus_id >= mini(bodies_visual.size(), sim.bodies.size()): return
	if sim.mode not in ["orbit", "three_body"] or sim.bodies[focus_id].get("kind") != "black_hole": return
	var hole: Node3D = bodies_visual[focus_id]
	var disk := hole.get_node_or_null("AccretionEmission") as MeshInstance3D
	if disk == null or not disk.is_visible_in_tree(): return
	var center_world := hole.global_position
	if camera.is_position_behind(center_world): return
	var center_px := camera.unproject_position(center_world)
	# Project a radius measured in camera space. Adding a microscopic
	# horizon to a many-AU world position first can round the entire radius away.
	var depth := -camera.to_local(center_world).z
	var px_per_world := get_viewport().get_visible_rect().size.y / (2.0*tan(deg_to_rad(camera.fov)*0.5)*maxf(camera.near,depth))
	var radius_px := visual_radius(focus_id)*px_per_world
	if radius_px <= 3.0: return
	var viewport_rect := get_viewport().get_visible_rect()
	var box := Rect2(center_px,Vector2.ZERO).grow(ceilf(radius_px * 8.25)).intersection(viewport_rect)
	if not box.has_area(): return
	black_hole_psf_rect.position = box.position
	black_hole_psf_rect.size = box.size
	black_hole_psf_material.set_shader_parameter("source_center_px", center_px)
	black_hole_psf_material.set_shader_parameter("shadow_px", radius_px)
	# Only a frame-filling source justifies the veiling wings of the lens.
	# Keep the wide shot crisp; interpolation avoids a jump during a dolly.
	var proximity := smoothstep(0.09, 0.175, radius_px / maxf(1.0,viewport_rect.size.y))
	var wing_px := radius_px * lerpf(0.31,0.57,proximity)
	black_hole_psf_material.set_shader_parameter("lens_width_px", clampf(wing_px,2.0,maxf(3.0,viewport_rect.size.y*0.112)))
	# This optional lens pass only has resolved colour, not an isolated
	# disk-emission buffer. Do not treat an unrelated star as a source.
	# Only lens scatter fades during a conjunction: per-ray 3-D emission,
	# opaque geometry and normal HDR bloom are unaffected.
	var source_weight := 1.0
	for i in mini(sim.bodies.size(),bodies_visual.size()):
		if i == focus_id or sim.bodies[i].get("kind") != "star": continue
		var star: Node3D = bodies_visual[i]
		if not star.is_visible_in_tree(): continue
		var p: Vector3 = camera.to_local(star.global_position)
		var r := visual_radius(i)
		if -p.z+r <= camera.near: continue
		if -p.z <= r:
			source_weight = 0.0
			break
		var px_scale := viewport_rect.size.y / (2.0*tan(deg_to_rad(camera.fov)*0.5))
		var screen_r := px_scale*r/maxf(camera.near,-p.z-r)*p.length()/(-p.z)
		var edge_px := center_px.distance_to(camera.unproject_position(star.global_position))-screen_r
		var overlap := 1.0-smoothstep(6.5,8.5,edge_px/radius_px)
		source_weight = minf(source_weight,1.0-overlap*smoothstep(0.4,1.1,screen_r))
	if source_weight <= 0.0001: return
	black_hole_psf_material.set_shader_parameter("gain", lerpf(0.42,1.32,proximity) * smoothstep(3.0,12.0,radius_px)*source_weight)
	black_hole_psf_rect.show()

func _process(_delta: float) -> void:
	# Wall time, independent of simulation speed/pause; reset to a local origin for shader precision.
	var now := Time.get_ticks_usec()
	if not impact_effects.is_empty():
		_update_impacts(now)
	if reveal_start_us >= 0: update_reveal(now)
	if art_clock_us == 0: art_clock_us = now
	visual_time = float(now - art_clock_us) / 1000000.0
	if sim != null and sim.mode in ["orbit", "three_body"]:
		_update_celestial_light()
		_update_tidal_parcels()
		if focus_id >= 0 and focus_id < bodies_visual.size():
			target = bodies_visual[focus_id].position
		if earth_moon_composed:
			_refresh_earth_moon_framing()
		if focus_id >= 0 or flight_start_us >= 0 or earth_moon_composed or not pair_mode.is_empty() or main_belt_follow:
			if not _is_solar_dragging(): update_camera()
		if orbit_vector.pair[0] >= 0: orbit_vector.refresh(self)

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
	_update_tidal_parcels()

func start_flight() -> void:
	startup_flight = false
	start_pivot = shown_pivot
	start_angles = shown_angles
	start_distance = shown_distance
	start_frame = shown_frame
	start_overview_amount = shown_overview_amount
	start_planet_amount = shown_planet_amount
	flight_start_us = Time.get_ticks_usec()

func sun_heading(id: int) -> float:
	var direction: Vector3 = celestial.sun_direction(bodies_visual[id])
	return atan2(direction.x, direction.z) if direction.length_squared() > 1e-10 else -1.2

# Actual projected opaque solids. No stars' coronas, marks, rings, belts or accretion light.
# Read model scalars only. No viewport dependence, mutable reference aliases, or
# single-precision rounding of AU positions. An unchanged paused view never
# enters the O(n²) contact tracker, even while orbiting the camera.
func contact_model_state() -> Dictionary:
	var state := {}
	if sim==null or sim.mode!="orbit": return state
	for body:Dictionary in sim.bodies:
		state[int(body.uid)]=[body.p[0],body.p[1],body.p[2],body.get("physical_radius",0.0),body.radius]
	return state

# Changes which alter a body's projection without changing its physical
# model. Conservative: any difference requires rebasing the previous model.
func contact_view_signature() -> Array:
	if camera==null or camera.get_viewport()==null:return []
	var masks:=[]
	for obj in bodies_visual:
		masks.append([obj.is_visible_in_tree(),obj.transparency<0.999,obj.get_meta("contact_style",[])])
	return [camera.get_camera_transform(),camera.get_camera_projection(),camera.projection,camera.near,camera.far,
		camera.get_viewport().get_visible_rect(),render_origin_au.duplicate(),masks]

# Project either current solids or previous model geometry into this *same*
# camera and draw policy. The latter is only a comparison for an actual
# change, never a displayed preview or an extra simulation step.
func contact_discs(previous:Dictionary={}, prior:=false) -> Array:
	var result := []
	if sim == null or camera == null or camera.get_viewport() == null or sim.mode != "orbit": return result
	var view := camera.get_viewport().get_visible_rect()
	if view.size.x < 2 or view.size.y < 2: return result
	var ids := _earth_moon_ids()
	var cam:=camera.get_camera_transform()
	var cam_inv:=cam.affine_inverse()
	var principal:=camera.unproject_position(cam.origin-cam.basis.z)
	var fxx:=camera.unproject_position(cam.origin-cam.basis.z+cam.basis.x).x-principal.x
	var fyy:=principal.y-camera.unproject_position(cam.origin-cam.basis.z+cam.basis.y).y
	var focal:=Vector2(fxx,fyy)
	for i in mini(sim.bodies.size(),bodies_visual.size()):
		var b: Dictionary = sim.bodies[i]
		var uid:=int(b.uid)
		if prior and not previous.has(uid): continue # A new object didn't exist before the edit.
		var node: MeshInstance3D = bodies_visual[i]
		var kind := str(b.get("kind","planet"))
		var parent_uid := int(b.get("parent_uid",-1))
		if parent_uid < 0 and kind=="moon" and i==ids.y and ids.x>=0:
			parent_uid=int(sim.bodies[ids.x].uid)
		var rec := {"uid":uid,"kind":kind,"parent_uid":parent_uid,"viewport_rect":view,
			"center":Vector2.ZERO,"radius":0.0,"visible":false,"satellite_visible":false}
		var radius:float=float(node.get_meta("mesh_radius",0.0))*node.global_basis.x.length()
		var p:=node.global_position
		if prior:
			var old:Array=previous[uid]
			p=orbit_world(old)
			if old[3]!=b.get("physical_radius",0.0) or old[4]!=b.radius:
				var old_body:=b.duplicate()
				old_body.physical_radius=old[3]
				old_body.radius=old[4]
				# Use the same style coefficients as the current rendered mesh.
				var style:Array=node.get_meta("contact_style",[])
				if style.size()==5:
					radius=_disc_radius_at(i,ids,style[0],style[1],style[2],style[3],style[4],old_body)
		if radius>0.0 and not camera.is_position_behind(p):
			var c:=camera.unproject_position(p)
			var local:=cam_inv*p
			var depth:float=-local.z
			var edge:=camera.unproject_position(p+camera.global_basis.x*radius)
			var r:=c.distance_to(edge)
			if camera.projection==Camera3D.PROJECTION_PERSPECTIVE and depth>radius:
				r*=depth/sqrt(maxf(1e-20,depth*depth-radius*radius))
			if r>0 and is_finite(r) and c.is_finite():
				rec.center=c
				rec.radius=r
				rec.camera_space=local
				rec.world_radius=radius
				rec.focal_px=focal
				rec.principal_px=principal
				rec.projection=camera.projection
				# Off-axis perspective spheres have elliptical silhouettes. The
				# tangent cone's exact per-axis extrema are a conservative broad
				# phase; the tracker intersects two true cones inside the window.
				var bounds:=Rect2(c-Vector2.ONE*r,Vector2.ONE*(2.0*r))
				if camera.projection==Camera3D.PROJECTION_PERSPECTIVE:
					var den:=depth*depth-radius*radius
					if den>0.0:
						var mid:=principal+focal*Vector2(local.x,-local.y)*depth/den
						var half:=focal*radius/den*Vector2(sqrt(den+local.x*local.x),sqrt(den+local.y*local.y))
						bounds=Rect2(mid-half,half*2.0)
					else: bounds=view
				rec.bounds=bounds
				var within:=depth+radius>camera.near and depth-radius<camera.far and bounds.intersects(view,true)
				rec.visible=within and node.is_visible_in_tree() and node.transparency<0.999
				rec.satellite_visible=within and kind=="moon" and parent_uid>=0
		result.append(rec)
	return result

# Actual drawn disc radius in world units (excludes corona, rings and disk).
func visual_radius(id: int) -> float:
	if id < 0 or id >= bodies_visual.size(): return 0.0
	var node: Node3D = bodies_visual[id]
	return float(node.get_meta("mesh_radius", 0.0)) * node.scale.x if node.visible else 0.0

# The resolved geocentric pair uses a single world-space magnification.
# Its centers, trail vertices, drag coordinates and collision distances remain physical.
func _earth_moon_ids() -> Vector2i:
	var ids := Vector2i(-1,-1)
	if sim == null or sim.mode != "orbit": return ids
	for i in sim.bodies.size():
		var b: Dictionary = sim.bodies[i]
		if b.name == "地球" and b.get("kind", "planet") == "planet": ids.x = i
		if b.name == "月球" and b.get("kind", "moon") == "moon": ids.y = i
	return ids

func _uses_earth_moon_radius(id: int, ids: Vector2i) -> bool:
	return (id == ids.x or id == ids.y) and float(sim.bodies[id].get("physical_radius", 0.0)) > 0.0

# Old saves may contain radius latches from prior encounter rendering. Read
# them for compatibility, but never restore them into the new view policy.
func capture_scale_policy() -> Array:
	return []

func restore_scale_policy(_saved: Array) -> void:
	pass

func _prune_point_sprites() -> void:
	var live := {}
	if sim!=null and sim.mode=="orbit":
		for b:Dictionary in sim.bodies:
			if b.has("uid"): live[int(b.uid)]=true
	for uid in _point_sprites.keys():
		if not live.has(uid):
			_point_sprites[uid].queue_free()
			_point_sprites.erase(uid)

# A real solver point can be followed without pretending its tracer is a
# sphere. This depth-tested mark never participates in physics or ruler math.
func _point_tracer(i: int, enabled: bool, horizon: float) -> void:
	if sim==null or sim.mode!="orbit" or i<0 or i>=sim.bodies.size() or not sim.bodies[i].has("uid"): return
	var uid := int(sim.bodies[i].uid)
	var mark: MeshInstance3D = _point_sprites.get(uid)
	if not enabled:
		if is_instance_valid(mark): mark.hide()
		return
	if not is_instance_valid(mark):
		if _point_quad == null:
			_point_quad = QuadMesh.new()
			_point_ink = ShaderMaterial.new()
			_point_ink.shader = preload("res://shaders/encounter_point.gdshader")
		mark = MeshInstance3D.new()
		mark.name = "PointTracer_%d" % uid
		mark.mesh = _point_quad
		mark.material_override = _point_ink
		mark.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		object_root.add_child(mark)
		_point_sprites[uid] = mark
	mark.position = bodies_visual[i].position
	mark.set_instance_shader_parameter("horizon_world",horizon)
	mark.show()

# Draw the true-scale ghost for the encounter ruler's live pair: a ring at
# each body's real physical radius (camera-facing, so the ring reads at any
# angle) plus the real surface-to-surface gap as a line. The rings use true
# world size with no minimum-pixel boost: at overview distance the true
# geometry is sub-pixel by nature and the caption carries the pair, while at
# a close camera the separation is directly visible. Never resizes the solid
# discs themselves.
func _refresh_true_scale_ghost() -> void:
	var state := {"visible": false, "pair": [], "ring_radii_world": [], "gap_km": 0.0}
	if sim != null and sim.mode == "orbit" and solar_navigation and camera != null and edit_encounter != null and edit_encounter.ghost_wanted:
		var slots: Vector2i = edit_encounter.slots
		if slots.x >= 0 and slots.y >= 0 and slots.x < sim.bodies.size() and slots.y < sim.bodies.size() and slots.x < bodies_visual.size() and slots.y < bodies_visual.size():
			var a: Dictionary = sim.bodies[slots.x]
			var b: Dictionary = sim.bodies[slots.y]
			var ra := float(a.get("physical_radius", 0.0)) * WORLD_PER_AU
			var rb := float(b.get("physical_radius", 0.0)) * WORLD_PER_AU
			if ra > 0.0 and rb > 0.0:
				var ca: Vector3 = bodies_visual[slots.x].global_position
				var cb: Vector3 = bodies_visual[slots.y].global_position
				var axis: Vector3 = cb - ca
				var dist := axis.length()
				if dist > ra + rb:
					state = {"visible": true, "pair": [int(a.uid), int(b.uid)],
						"ring_radii_world": [ra, rb], "gap_km": (dist - ra - rb) / WORLD_PER_AU * GHOST_AU_KM}
					_draw_true_scale_ghost(ca, cb, ra, rb)
	if not bool(state.visible) and _ghost_node != null:
		_ghost_node.visible = false
	true_scale_ghost = state

func _draw_true_scale_ghost(ca: Vector3, cb: Vector3, ra: float, rb: float) -> void:
	if _ghost_node == null:
		_ghost_node = MeshInstance3D.new()
		_ghost_node.name = "TrueScaleGhost"
		_ghost_node.top_level = true
		_ghost_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var ink := StandardMaterial3D.new()
		ink.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		ink.albedo_color = Color(0.49, 0.88, 0.82)
		# The rings sit INSIDE the enlarged discs by design (that is the
		# point: the true size is smaller than the drawn size), so depth
		# testing would hide them behind the disc fronts. This is an
		# annotation overlay, like the placement cue: it draws through.
		ink.no_depth_test = true
		_ghost_node.material_override = ink
		add_child(_ghost_node)
	var mesh := ImmediateMesh.new()
	var x: Vector3 = camera.global_basis.x
	var y: Vector3 = camera.global_basis.y
	mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	for pair in [[ca, ra], [cb, rb]]:
		var center: Vector3 = pair[0]
		var radius: float = pair[1]
		var prev := center + x * radius
		for s in range(1, GHOST_SEGMENTS + 1):
			var ang := TAU * float(s) / float(GHOST_SEGMENTS)
			var pt := center + (x * cos(ang) + y * sin(ang)) * radius
			mesh.surface_add_vertex(prev)
			mesh.surface_add_vertex(pt)
			prev = pt
	var dir: Vector3 = (cb - ca).normalized()
	mesh.surface_add_vertex(ca + dir * ra)
	mesh.surface_add_vertex(cb - dir * rb)
	mesh.surface_end()
	_ghost_node.mesh = mesh
	_ghost_node.visible = true

# A photographic-to-map dolly traverses orders of magnitude. Blend radius
# ratios in log space so Earth's 24x to 920x handoff does not make its disc
# grow in screen space while the observer backs away.
func _display_radius_mix(near: float, wide: float, amount: float, geometric: bool) -> float:
	if geometric and near > 0.0 and wide > 0.0:
		return near*pow(wide/near,amount)
	return lerpf(near,wide,amount)

func _disc_radius_at(id: int, ids: Vector2i, gallery: float, planet_amount: float, earth_amount: float,
		geometric := false, photo_mix := 1.0, historical:Dictionary={}) -> float:
	var b: Dictionary = sim.bodies[id] if historical.is_empty() else historical
	var physical := float(b.get("physical_radius", 0.0)) * WORLD_PER_AU
	var parcel_draw := float(tidal_parcels.get(int(b.get("uid",-1)),{}).get("parcel_draw",0.0))
	if parcel_draw>0.0: return parcel_draw
	if b.get("kind") == "asteroid" and physical > 0.0: return physical
	var wanted := float(b.radius) * 2.0
	if b.get("kind") == "black_hole":
		# Bound the *illustrative* shadow and accretion sheet as well, so
		# removing an erroneous scale lock cannot turn a massive draw-size
		# edit into an opaque mask over unrelated planets. A large physical
		# horizon still wins, and the default close portrait is unchanged.
		wanted = minf(wanted,HOLE_PORTRAIT_LIMIT)
	if (id==ids.x or id==ids.y) and physical>0.0:
		wanted = physical * _display_radius_mix(EARTH_MOON_DRAW_SCALE, OVERVIEW_PLANET_MAG, earth_amount, geometric)
	elif b.get("kind") == "planet" and physical > 0.0:
		wanted = _display_radius_mix(wanted, physical * OVERVIEW_PLANET_MAG, planet_amount, geometric)
	elif b.get("kind") == "star" and physical > 0.0:
		wanted = _display_radius_mix(wanted,physical*OVERVIEW_STAR_MAG,gallery,geometric)
	elif b.get("kind") != "star":
		wanted *= lerpf(1.0,3.3,gallery)
	if b.get("kind") == "moon" and id != ids.y and physical > 0.0:
		wanted = minf(wanted,physical*EARTH_MOON_DRAW_SCALE)
	wanted = maxf(physical,wanted)
	return _display_radius_mix(physical,wanted,photo_mix,true) if physical > 0.0 else wanted

func _select_focus_scale(i: int) -> void:
	focus_radius = close_radius(i)
	focus_physical_anchor = float(sim.bodies[i].get("physical_radius",0.0))*WORLD_PER_AU
	focus_map_anchor = _disc_radius_at(i,_earth_moon_ids(),1.0,1.0,1.0)

func _minimum_focus_distance() -> float:
	if focus_id < 0: return 1e-5
	return 1.12*(focus_physical_anchor if focus_physical_anchor > 0.0 and not orbital_closeup and not solar_closeup else focus_radius)

# Zoom may blend authoring radius into the real 1:1 sphere while following
# one body. A two-body framing is a different view: keep its entry scale
# through the whole dolly so a 24× reduction cannot outpace a 2× zoom-in.
func _photo_art_amount(zoom: float) -> float:
	if orbital_closeup or solar_closeup or not pair_mode.is_empty() or earth_moon_composed: return 1.0
	if focus_id >= 0 and focus_physical_anchor > 0.0:
		var inner := maxf(1e-9,focus_physical_anchor*2.6)
		var outer := maxf(inner*1.01,focus_radius*3.8)
		return clampf(log(maxf(inner,zoom)/inner)/log(outer/inner),0.0,1.0)
	return smoothstep(0.00025,0.0015,zoom)

func close_radius(id: int) -> float:
	var ids := _earth_moon_ids()
	return _disc_radius_at(id, ids, 0.0, 0.0, 0.0)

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
	_clear_pair()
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
	_clear_pair()
	start_flight()
	orbital_closeup = false
	solar_closeup = false
	overview_composed = false
	earth_moon_composed = false
	focus_id = id
	_select_focus_scale(id)
	target = bodies_visual[id].position
	var is_hole: bool = sim.bodies[id].get("kind") == "black_hole"
	distance = focus_radius * (6.35 if is_hole else (7.0 if sim.bodies[id].name == "土星" else 3.8))
	azimuth = sun_heading(id) + 0.7
	elevation = 0.24
	var pair := _earth_moon_ids()
	if id == pair.x and pair.y >= 0:
		# Choose the Earth portrait *once*. Do not slave the camera to the
		# orbit: after arrival the viewer is free to rotate, zoom or see an eclipse.
		var axis: Vector3 = bodies_visual[pair.y].position - target
		var separation := axis.length()
		if separation > 0.0 and separation < focus_radius * 5.5:
			var side := _earth_moon_side(pair)
			# side is perpendicular to the separation; tilt towards the
			# orbital normal to keep the Moon nearly horizontal in the shot.
			var normal := side.cross(axis.normalized()).normalized()
			if normal.y < 0.0: normal = -normal
			var eye_dir := (side + 0.16 * normal).normalized()
			azimuth = atan2(eye_dir.x, eye_dir.z)
			elevation = asin(clampf(eye_dir.y, -0.995, 0.995))
			var aspect := get_viewport().get_visible_rect().size.aspect()
			var ty := tan(deg_to_rad(camera.fov * 0.5))
			var right := Vector3.UP.cross(eye_dir).normalized()
			var up := eye_dir.cross(right)
			var limb := close_radius(pair.y)
			# Earth remains the subject and its center stays at the pivot.
			# Fit the satellite too, unless the user moved it far out of this system.
			var fit_x := (absf(axis.dot(right)) + limb) / (ty * aspect)
			var fit_y := (absf(axis.dot(up)) + limb) / ty
			distance = maxf(distance, maxf(fit_x, fit_y) * 1.13 + limb)
	if id == pair.y and pair.x >= 0:
		var side := _earth_moon_side(pair)
		azimuth = atan2(side.x, side.z)
	if is_hole:
		# A shallow angle shows the thin near-side stripe and both lensed arcs.
		# This is only the initial framing; the orbit camera remains free.
		azimuth = 0.55
		elevation = 0.097
	update_camera()
	return true

# Explicit horizon study, separate from full-disc focus and independent of display resolution.
func near_earth(animate: bool = true, dusk: bool = false) -> bool:
	if sim.mode != "orbit": return false
	for id in mini(sim.bodies.size(), bodies_visual.size()):
		if sim.bodies[id].name != "地球": continue
		_clear_pair()
		if animate: start_flight()
		else:
			flight_start_us = -1
			startup_flight = false
		focus_id = id
		_select_focus_scale(id)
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
	_clear_pair()
	if animate: start_flight()
	else:
		flight_start_us = -1
		startup_flight = false
	focus_id = id
	_select_focus_scale(id)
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
func capture_view(include_solar_history := false) -> Dictionary:
	var saved: Dictionary = {"focus_id": focus_id, "radius": focus_radius, "target": target, "focus_physical_anchor": focus_physical_anchor, "focus_map_anchor": focus_map_anchor,
		"distance": distance, "azimuth": azimuth, "elevation": elevation,
		"earth": orbital_closeup, "solar": solar_closeup, "overview": overview_composed,
		"render_origin_au": render_origin_au.duplicate(), "relative_motion": orbit_vector.pair.duplicate(),
		"earth_moon": earth_moon_composed, "earth_moon_zoom": earth_moon_zoom,
		"pair_mode":pair_mode, "pair_uids":pair_uids, "pair_zoom":pair_zoom, "pair_art":pair_art, "pair_aim_roll":pair_aim_roll, "pair_aim_offset":pair_aim_offset, "belt_follow":main_belt_follow, "belt_survey":main_belt_survey, "last_placed_uid":_last_placed_uid,
		"startup": startup_flight, "elapsed_us": Time.get_ticks_usec() - flight_start_us if flight_start_us >= 0 else -1,
		"reveal_us": Time.get_ticks_usec() - reveal_start_us if reveal_start_us >= 0 else -1,
		"start_pivot": start_pivot, "start_angles": start_angles,
		"start_distance": start_distance, "start_frame": start_frame, "start_overview_amount": start_overview_amount, "start_planet_amount": start_planet_amount}
	if include_solar_history and sim.mode=="orbit":
		saved["solar_paths_au"] = _bookmarked_solar_paths()
		var starts := []
		for flags: PackedByteArray in _solar_path_starts: starts.append(flags.duplicate())
		saved["solar_path_starts"] = starts
		saved["solar_pending_breaks"] = _solar_pending_breaks.duplicate()
	return saved

func restore_view(saved: Dictionary) -> void:
	if saved.is_empty(): return
	if sim.mode == "orbit":
		_adopt_orbit_origin(saved.get("render_origin_au", [0.0,0.0,0.0]))
		var motion_pair: PackedInt64Array = saved.get("relative_motion",PackedInt64Array([-1,-1]))
		if motion_pair[0]<0: orbit_vector.clear()
		else: orbit_vector.pair = motion_pair.duplicate()
		if saved.has("solar_paths_au"):
			_solar_paths = saved.solar_paths_au
			_solar_path_starts = saved.get("solar_path_starts",[])
			_solar_pending_breaks = saved.get("solar_pending_breaks",{})
			# Undo/replay can restore histories from a different origin.
			# Rebuild from their immutable AU samples, never from old cached xyz.
			_reproject_solar_paths()
	focus_id = saved.focus_id if saved.focus_id >= 0 and saved.focus_id < bodies_visual.size() else -1
	focus_radius = saved.radius
	focus_physical_anchor = saved.get("focus_physical_anchor",0.0)
	focus_map_anchor = saved.get("focus_map_anchor",focus_radius)
	target = bodies_visual[focus_id].position if focus_id >= 0 else saved.target
	distance = saved.distance
	azimuth = saved.azimuth
	elevation = saved.elevation
	orbital_closeup = saved.earth and focus_id >= 0
	solar_closeup = saved.solar and focus_id >= 0
	overview_composed = saved.overview
	pair_mode = saved.get("pair_mode","")
	pair_uids = saved.get("pair_uids",Vector2i(-1,-1))
	pair_zoom = saved.get("pair_zoom",1.0)
	pair_art = saved.get("pair_art",0.0)
	pair_aim_roll = saved.get("pair_aim_roll",0.0)
	pair_aim_offset = saved.get("pair_aim_offset",0.54)
	main_belt_follow = saved.get("belt_follow",false)
	_set_main_belt_survey(saved.get("belt_survey",false))
	_last_placed_uid = int(saved.get("last_placed_uid",-1))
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
	start_planet_amount = saved.get("start_planet_amount", start_overview_amount)
	reveal_start_us = Time.get_ticks_usec() - int(saved.reveal_us) if saved.get("reveal_us", -1) >= 0 else -1
	update_reveal(Time.get_ticks_usec())
	update_camera()

# Camera-only poses for deterministic belt samples. The close camera follows
# one representative optical sample; no solver body or undo entry is added.
func focus_main_belt(mode: String) -> bool:
	var pose: Dictionary = main_belt.view_pose(sim,mode)
	if pose.is_empty(): return false
	_clear_pair()
	start_flight()
	orbital_closeup = false
	solar_closeup = false
	overview_composed = false
	earth_moon_composed = false
	focus_id = -1
	focus_radius = 0.1
	target = pose.target
	distance = pose.distance
	azimuth = pose.azimuth
	elevation = pose.elevation
	main_belt_follow = mode == "close"
	_set_main_belt_survey(mode != "close")
	update_camera()
	return true

func overview() -> void:
	_clear_pair()
	start_flight()
	earth_moon_composed = false
	focus_id = -1
	orbital_closeup = false
	solar_closeup = false
	focus_radius = 0.1
	# With no primary star, the historic survey still centers on model zero.
	target = orbit_world([0.0,0.0,0.0])
	distance = 18.0
	azimuth = 0.43
	elevation = 0.65
	overview_composed = sim.mode in ["orbit", "three_body"] and not bodies_visual.is_empty()
	if overview_composed:
		# Fit an envelope around measured extents, not an invented orbit.
		if sim.mode == "orbit" and is_instance_valid(celestial.primary_star): target = celestial.primary_star.position
		var horizontal := 1.0
		var height := 0.0
		var pair := _earth_moon_ids()
		for i in bodies_visual.size():
			var relative: Vector3 = bodies_visual[i].position - target
			var radius: float = sim.bodies[i].radius * (4.7 if sim.bodies[i].name == "土星" else 2.0)
			if sim.mode == "orbit":
				radius = _disc_radius_at(i,pair,1.0,1.0,1.0) * (2.35 if sim.bodies[i].name == "土星" else 1.0)
			horizontal = maxf(horizontal, Vector2(relative.x, relative.z).length() + radius)
			height = maxf(height, absf(relative.y) + radius)
			for position_sample: Vector3 in paths[i]:
				var v: Vector3 = position_sample + trail_node.position - target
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
	_set_compressed_trail_stars(PackedVector4Array())
	cancel_solar_edit()
	orbit_vector.clear()
	_last_placed_uid = -1
	placement_cue.hide()
	_point_sprites.clear()
	if earth_locator != null: earth_locator.visible = false
	_clear_pair()
	celestial.clear()
	for n in object_root.get_children():
		object_root.remove_child(n)
		n.queue_free()
	bodies_visual.clear()
	render_keys.clear()
	rigids.clear()
	pendulum_rods.clear()
	paths.clear()
	_solar_paths.clear()
	_solar_path_starts.clear()
	_solar_pending_breaks.clear()
	_solar_rendered_positions.clear()
	render_origin_au = [0.0,0.0,0.0]
	main_belt.render_origin_au = render_origin_au
	_trail_cache_origin_au = render_origin_au.duplicate()
	_trail_mesh_dirty = false
	trail_node.position = Vector3.ZERO
	trail_node.visible = true
	trail_node.mesh = null
	selected_id = -1
	focus_id = -1
	orbital_closeup = false
	solar_closeup = false
	startup_flight = false
	overview_composed = false
	earth_moon_composed = false
	flight_start_us = -1
	_orbit_origin_changed = false

func setup() -> void:
	contact_scene_serial+=1
	live_display_pins.clear()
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
	_point_sprites.clear()
	edit_encounter.clear()
	_reset_impacts()
	tidal_parcels.clear()
	tidal_revision = -1
	if sim.mode == "rigid":
		return
	for n in object_root.get_children():
		object_root.remove_child(n)
		n.queue_free()
	bodies_visual.clear()
	render_keys.clear()
	pendulum_rods.clear()
	paths.clear()
	_solar_paths.clear()
	_solar_path_starts.clear()
	_solar_pending_breaks.clear()
	_solar_rendered_positions.clear()
	celestial.clear()
	if sim.mode in ["orbit", "three_body"]:
		_sync_body_nodes()
		_prune_point_sprites()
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

func _collect_tidal_parcels() -> void:
	if tidal_revision == sim.topology_revision: return
	tidal_revision = sim.topology_revision
	var live := {}
	for body in sim.bodies:
		if body.get("kind","")=="asteroid": live[int(body.get("uid",-1))] = body
	for uid in tidal_parcels.keys():
		if not live.has(uid): tidal_parcels.erase(uid)
	for event in sim.events:
		if event.get("cause","")!="tidal_disruption": continue
		var id := int(event.event_id)
		for value in event.get("fragment_uids",[]):
			var uid := int(value)
			if not live.has(uid) or id>int(live[uid].get("last_impact_id",0)): continue
			if id<=int(tidal_parcels.get(uid,{}).get("id",0)): continue
			var speed := float(event.get("impact_speed",0.0))*WORLD_PER_AU
			var physical: float = live[uid].get("physical_radius",0.0)*WORLD_PER_AU
			tidal_parcels[uid] = {"id":id,"t":float(event.time),"crossing":maxf(1e-9,physical/maxf(1e-10,speed))}
			# Unresolved tidal parcels have zero collision radius. Their progenitor
			# sets an optical footprint, not a solid body or a capture threshold.
			tidal_parcels[uid]["parcel_draw"] = maxf(1e-7,2.0*WORLD_PER_AU*float(event.get("progenitor_radius_au",0.0)))
	# Legacy impact fragments live on as ordinary small rocks, not recurring
	# particle effects. A saved body or collision log is never discarded.

func _body_key(b: Dictionary, i: int) -> String:
	var kind: String = b.get("kind", "star" if sim.mode == "three_body" or i == 0 else "planet")
	var uid := int(b.get("uid",i))
	var source: Dictionary = tidal_parcels.get(uid,{})
	var appearance := "tidal_%d" % int(source.id) if not source.is_empty() else str(int(b.get("last_impact_id",0)) if kind=="asteroid" else 0)
	return "%s:%s:%s:%s" % [uid,kind,appearance,b.name]

func _make_tidal_parcel(body: Dictionary, source: Dictionary) -> MeshInstance3D:
	# Keep the anchor and pick radius for UID/focus compatibility; there are
	# no hidden solid draw surfaces. Only the solver still represents one mass.
	var center := MeshInstance3D.new()
	var radius: float = float(body.radius)*2.0
	center.set_meta("mesh_radius",radius)
	center.set_meta("tidal_parcel_uid",int(body.uid))
	center.set_meta("tidal_parcel_event_id",int(source.id))
	center.set_meta("tidal_parcel_t",float(source.t))
	center.set_meta("tidal_parcel_crossing",float(source.crossing))
	var dust := MultiMeshInstance3D.new()
	dust.name = "TidalParcel"
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE * 2.0
	mm.mesh = quad
	mm.instance_count = TIDAL_PARCEL_POINTS
	mm.custom_aabb = AABB(-Vector3.ONE * radius * 2.0,Vector3.ONE * radius * 4.0)
	var rng := RandomNumberGenerator.new()
	rng.seed = int(body.uid)*29983 + int(source.id)*7963 + 941
	var pose := Basis.from_euler(Vector3(rng.randf_range(-0.6,0.6),rng.randf_range(-0.7,0.7),rng.randf_range(-PI,PI)))
	for i in TIDAL_PARCEL_POINTS:
		var phi := rng.randf()*TAU
		var z := rng.randf_range(-1.0,1.0)
		var flat := sqrt(maxf(0.0,1.0-z*z))
		var shell := pow(rng.randf(),0.67)
		var w := 0.74+0.19*sin(3.0*phi+0.72*z)+0.09*cos(5.0*phi-2.2*z)
		var point := pose * Vector3(cos(phi)*flat*1.26,sin(phi)*flat*0.94,z*0.82)*shell*w*radius
		mm.set_instance_transform(i,Transform3D(Basis.IDENTITY,point))
		mm.set_instance_custom_data(i,Color(rng.randf(),rng.randf(),0.0,0.0))
	dust.multimesh = mm
	dust.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var material := ShaderMaterial.new()
	material.shader = TidalParcelShader
	material.set_shader_parameter("authored_radius",radius)
	material.render_priority = 2
	dust.material_override = material
	center.add_child(dust)
	return center

func _update_tidal_parcels() -> void:
	if tidal_parcels.is_empty(): return
	for center in bodies_visual:
		if not center.has_meta("tidal_parcel_uid"): continue
		var dust: MultiMeshInstance3D = center.get_child(0)
		var point_budget := 76 if quality=="eco" else TIDAL_PARCEL_POINTS
		if dust.multimesh.visible_instance_count!=point_budget:
			dust.multimesh.visible_instance_count=point_budget
		var t := maxf(0.0,sim.time-float(center.get_meta("tidal_parcel_t")))/float(center.get_meta("tidal_parcel_crossing"))
		var direction := Vector3.ZERO
		if is_instance_valid(celestial.primary_star):
			direction=(celestial.primary_star.position-center.position).normalized()
		elif impact_demo_lighting:
			direction=camera.global_basis.z.rotated(Vector3.UP,-0.65)
		dust.material_override.set_shader_parameter("cloud_age", t)
		dust.material_override.set_shader_parameter("light_direction",direction)

func _sync_body_nodes() -> void:
	_collect_tidal_parcels()
	var keys: Array = []
	for i in sim.bodies.size(): keys.append(_body_key(sim.bodies[i], i))
	if keys == render_keys: return
	var old_nodes := {}
	var old_paths := {}
	var old_solar_paths := {}
	var old_solar_starts := {}
	var follow: String = render_keys[focus_id] if focus_id >= 0 and focus_id < render_keys.size() else ""
	var selected_key: String = render_keys[selected_id] if selected_id >= 0 and selected_id < render_keys.size() else ""
	for i in render_keys.size():
		old_nodes[render_keys[i]] = bodies_visual[i]
		var uid_key: String = render_keys[i].get_slice(":",0)
		old_paths[uid_key] = paths[i]
		if i < _solar_paths.size(): old_solar_paths[uid_key] = _solar_paths[i]
		if i < _solar_path_starts.size(): old_solar_starts[uid_key] = _solar_path_starts[i]
		if not keys.has(render_keys[i]):
			celestial.forget_body(bodies_visual[i])
			object_root.remove_child(bodies_visual[i])
			bodies_visual[i].queue_free()
	bodies_visual = []
	paths = []
	_solar_paths = []
	_solar_path_starts = []
	for i in sim.bodies.size():
		var b: Dictionary = sim.bodies[i]
		var key: String = keys[i]
		var node: MeshInstance3D = old_nodes.get(key)
		if node == null:
			var kind: String = b.get("kind", "star" if sim.mode == "three_body" or i == 0 else "planet")
			var source: Dictionary = tidal_parcels.get(int(b.get("uid",i)),{})
			if source.is_empty():
				var remesh_seed := int(b.get("last_impact_id",0)) if int(b.get("impact_generation",0))>0 else 0
				node = celestial.make_body(b.name,float(b.radius)*2.0,kind=="star",int(b.get("uid",i)),kind,remesh_seed)
			else:
				node = _make_tidal_parcel(b,source)
			node.position = orbit_world(b.p)
			object_root.add_child(node)
		bodies_visual.append(node)
		var uid_key: String = key.get_slice(":",0)
		paths.append(old_paths.get(uid_key, []))
		if sim.mode == "orbit":
			_solar_paths.append(old_solar_paths.get(uid_key,PackedFloat64Array()))
			_solar_path_starts.append(old_solar_starts.get(uid_key,PackedByteArray()))
	for uid in _solar_pending_breaks.keys():
		if _body_index_by_uid(int(uid))<0: _solar_pending_breaks.erase(uid)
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
	_refresh_trail_mesh()

func impact_demo_view(center_au: Array, width_au: float, heading: float = 0.0) -> bool:
	if sim == null or sim.mode != "orbit" or center_au.size() != 3 or not is_finite(width_au) or width_au <= 0.0: return false
	_clear_pair()
	focus_id = -1
	flight_start_us = -1
	orbital_closeup = false
	solar_closeup = false
	overview_composed = false
	earth_moon_composed = false
	_adopt_orbit_origin(center_au)
	target = orbit_world(center_au)
	var aspect := get_viewport().get_visible_rect().size.aspect()
	distance = maxf(0.0003, width_au * WORLD_PER_AU * 0.76 / (2.0 * tan(deg_to_rad(camera.fov*0.5)) * clampf(aspect,0.4,2.4)))
	azimuth = heading
	elevation = 0.17
	impact_demo_lighting = true
	key_light.visible = celestial.star_nodes.is_empty()
	update_camera()
	return true

func _reset_impacts() -> void:
	pending_wave_from=-1
	live_display_pins.clear()
	if RenderingServer.frame_post_draw.is_connected(_flush_pending_waves):
		RenderingServer.frame_post_draw.disconnect(_flush_pending_waves)
	for child in get_children():
		if child is EventWave or child.get_script() in [StellarContact,TidalStream,TidalExposure]:
			child.hide()
			# A new experiment may reuse event IDs before deferred deletion.
			remove_child(child)
			child.queue_free()
	for effect in impact_effects:
		if is_instance_valid(effect.node):
			effect.node.visible = false
			effect.node.queue_free()
	impact_effects.clear()
	impact_demo_lighting = false
	# A saved event log is history, not a new visible impact.
	last_impact_id = int(sim.events.back().get("event_id", 0)) if sim != null and not sim.events.is_empty() else 0

func _consume_impacts() -> void:
	if sim.events.is_empty() or int(sim.events.back().get("event_id", 0)) <= last_impact_id: return
	var now := Time.get_ticks_usec()
	var first_new := last_impact_id+1
	for event in sim.events:
		var id := int(event.get("event_id", 0))
		if id <= last_impact_id: continue
		last_impact_id = id
		if event.get("type", "") not in ["merge", "fragment", "capture", "surface_transit"] or not event.has("position"): continue
		_draw_impact(event,now)
		if event.type == "capture": TidalExposure.on_capture(self,event,first_new,now)

# Returns false only when every one of the bounded slots was born before
# this SAME draw. At overflow keep our cursor into the existing event stream;
# no per-event scene nodes, cloned history or callbacks while waiting.
func _emit_contact_wave(event:Dictionary)->bool:
	if get_tree().get_node_count_in_group(&"confirmed_contact_waves")>=MAX_CONTACT_EXPOSURES:
		var ours:Array=get_tree().get_nodes_in_group(&"confirmed_contact_waves").filter(func(w):return w.get_parent()==self and not w.is_queued_for_deletion())
		if ours.size()>=MAX_CONTACT_EXPOSURES:
			var retired:=false
			for item in ours:
				if item.drawn_at_birth<Engine.get_frames_drawn():
					item.hide()
					remove_child(item)
					item.queue_free()
					retired=true
					break
			if not retired:return false
	var wave:=EventWave.new()
	add_child(wave)
	var id:=int(event.event_id)
	wave.begin(self,event,live_display_pins.get(id,{}))
	live_display_pins.erase(id)
	wave.add_to_group(&"confirmed_contact_waves")
	return true

func _flush_pending_waves()->void:
	if pending_wave_from<0:return
	var first:=pending_wave_from
	pending_wave_from=-1
	if not sim.events.is_empty():
		var oldest:=int(sim.events[0].get("event_id",-1))
		for id in live_display_pins.keys():
			if int(id)<oldest:live_display_pins.erase(id)
	for e:Dictionary in sim.events:
		var id:=int(e.get("event_id",-1))
		if id<first or id>last_impact_id or e.get("type") not in ["merge","capture"]:continue
		if not _emit_contact_wave(e):
			pending_wave_from=id
			break
	if pending_wave_from>=0: _schedule_wave_flush.call_deferred()

func _schedule_wave_flush()->void:
	if pending_wave_from>=0 and not RenderingServer.frame_post_draw.is_connected(_flush_pending_waves):
		RenderingServer.frame_post_draw.connect(_flush_pending_waves,CONNECT_ONE_SHOT)

func _draw_impact(event: Dictionary, now: int) -> void:
	var kind: String = event.type
	if kind in ["merge","capture"] and pending_wave_from<0 and not _emit_contact_wave(event):
		pending_wave_from=int(event.event_id)
		_schedule_wave_flush()
	if kind == "fragment":
		# Tides outside a horizon are not ordinary contact. Historical
		# collision fragmentation remains readable but never emits dust here.
		if event.get("cause","") == "tidal_disruption":
			TidalStream.show_event(self,event,now)
		return
	if kind == "capture":
		CaptureInfall.show_event(self,event)
		return
	if kind not in ["merge","surface_transit"]: return
	if kind == "merge": _clear_post_merge_eye(event)
	if StellarContact.accepts(self,event):
		var surface_fx = StellarContact.new()
		add_child(surface_fx)
		surface_fx.start(self,event,now)
		return
	if kind != "merge": return
	var uid := int(event.get("survivor_uid",-1))
	var slot := _body_index_by_uid(uid)
	if slot < 0 or visual_radius(slot) <= 0.0: return
	# Show only one short contact flash. Project the strike direction to
	# the surface of the merged body, so a new combined radius cannot bury
	# the pulse. It has no particles, impulse, delayed hit, or temperature.
	var normal := Simulation.vector(event.get("contact_normal",[0.0,0.0,0.0])).normalized()
	if normal.length_squared()<0.5:
		normal = -Simulation.vector(event.get("impact_direction",[1.0,0.0,0.0])).normalized()
	if normal.length_squared()<0.5: normal = Vector3.RIGHT
	var strength := clampf(log(1.0+maxf(0.0,float(event.get("coupled_energy",0.0)))/maxf(1e-30,float(event.get("binding_estimate",0.0))))/log(65.0),0.0,1.0)
	var flash := MeshInstance3D.new()
	flash.name = "ContactFlash_%d" % int(event.event_id)
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	flash.mesh = quad
	flash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var ink := ShaderMaterial.new()
	ink.shader = ImpactShader
	ink.set_shader_parameter("intensity",lerpf(0.42,0.96,strength))
	ink.render_priority = 3
	flash.material_override = ink
	add_child(flash)
	var effect := {"node":flash,"flash":ink,"start_us":now,"uid":uid,"normal":normal}
	impact_effects.append(effect)
	_place_contact_flash(effect,slot)
	if impact_effects.size()>8:
		var expired: Dictionary=impact_effects.pop_front()
		expired.node.hide()
		expired.node.queue_free()

func _body_index_by_uid(uid: int) -> int:
	for i in mini(sim.bodies.size(),bodies_visual.size()):
		if int(sim.bodies[i].get("uid",-1)) == uid: return i
	return -1

func _place_contact_flash(effect: Dictionary, slot: int) -> void:
	var flash: MeshInstance3D = effect.node
	var radius := visual_radius(slot)
	flash.position = bodies_visual[slot].position + effect.normal * radius * 1.065
	(flash.mesh as QuadMesh).size = Vector2.ONE * radius * 1.65

# A genuine merger or physical resize can put the old eye inside a survivor.
# Keep the same view if outside it. If the camera is inside, restore an
# ordinary focus distance along the same bearing (never move a body).
func _clear_post_merge_eye(event: Dictionary) -> void:
	if focus_id < 0 or focus_id >= mini(sim.bodies.size(),bodies_visual.size()): return
	if int(sim.bodies[focus_id].get("uid",-1)) != int(event.get("survivor_uid",-2)): return
	var radius := visual_radius(focus_id)
	var center: Vector3 = bodies_visual[focus_id].global_position
	if radius <= 0.0 or camera.global_position.distance_to(center) > radius+camera.near: return
	target = bodies_visual[focus_id].position
	distance = maxf(distance, radius*3.8)
	skip_flight()
	update_camera()

func _update_impacts(now: int) -> void:
	for i in range(impact_effects.size()-1,-1,-1):
		var effect: Dictionary=impact_effects[i]
		var progress := maxf(0.0,float(now - int(effect.start_us)) / 820000.0)
		var slot := _body_index_by_uid(int(effect.uid))
		if progress >= 1.0 or slot < 0:
			effect.node.hide()
			effect.node.queue_free()
			impact_effects.remove_at(i)
			continue
		_place_contact_flash(effect,slot)
		effect.flash.set_shader_parameter("travel",progress)

func sync_sandbox_visuals() -> void:
	update_visuals()

func update_visuals() -> void:
	main_belt.sync(sim)
	grid_node.position.y = 0.065 if sim.mode == "rigid" else 0.0
	if sim.mode in ["orbit", "three_body"]:
		_sync_body_nodes()
		_prune_point_sprites()
		var remove_teleport := false
		var rendered_now := {}
		for i in mini(bodies_visual.size(), sim.bodies.size()):
			var b: Dictionary = sim.bodies[i]
			var new_position := orbit_world(b.p)
			var changed: bool = bodies_visual[i].position != new_position
			if sim.mode == "orbit":
				var uid := int(b.uid)
				changed = _solar_rendered_positions.has(uid) and _solar_rendered_positions[uid] != b.p
				rendered_now[uid] = b.p.duplicate()
			if sim.time == previous_render_time and not paths[i].is_empty() and changed:
				if sim.mode == "orbit":
					# Keep the actual old samples. Only the first new solver
					# sample starts a fresh stroke; pausing/drags draw no motion.
					var old: PackedFloat64Array = _solar_paths[i]
					var last := old.size()-3
					var uid := int(b.uid)
					if last>=0 and b.p==[old[last],old[last+1],old[last+2]]:
						_solar_pending_breaks.erase(uid) # A→B→A had no elapsed motion.
					else: _solar_pending_breaks[uid] = true
				else:
					paths[i].clear()
					remove_teleport = true
			bodies_visual[i].position = new_position
		_solar_rendered_positions = rendered_now
		if orbit_vector.pair[0] >= 0: orbit_vector.refresh(self)
		previous_render_time = sim.time
		if remove_teleport: _refresh_trail_mesh()
		if sim.mode == "orbit":
			edit_encounter.refresh()
			_refresh_true_scale_ghost()
			sun_light.visible = is_instance_valid(celestial.primary_star)
			if sun_light.visible: sun_light.position = celestial.primary_star.position
			apply_overview_style(shown_overview_amount, shown_planet_amount, camera.position)
			_update_earth_locator()
			if focus_id >= 0:
				# Resizing changes the disc, not the observer distance.
				focus_radius = close_radius(focus_id)
			_consume_impacts()
		_update_tidal_parcels()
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
		if i<_solar_paths.size():
			var model_p: Array = sim.bodies[i].p
			if _trail_cache_origin_au != render_origin_au: p = _orbit_world_in(model_p,_trail_cache_origin_au)
			var raw: PackedFloat64Array = _solar_paths[i]
			var starts: PackedByteArray = _solar_path_starts[i]
			var uid := int(sim.bodies[i].uid)
			var edited := _solar_pending_breaks.erase(uid)
			starts.append(1 if raw.is_empty() or edited else 0)
			raw.append(float(model_p[0]))
			raw.append(float(model_p[1]))
			raw.append(float(model_p[2]))
			if raw.size() > 7200:
				raw.remove_at(0)
				raw.remove_at(0)
				raw.remove_at(0)
				starts.remove_at(0)
				starts[0] = 1
			_solar_paths[i] = raw
			_solar_path_starts[i] = starts
		paths[i].append(p)
		if paths[i].size() > 2400:
			paths[i].pop_front()
	tick += 1
	if tick % 3 == 0: _refresh_trail_mesh()

func trail_color(i: int) -> Color:
	if sim.mode == "orbit": return ORBIT_COLORS[i % ORBIT_COLORS.size()]
	return COLORS[(i + (1 if sim.mode in ["lorenz", "double_pendulum"] else 0)) % COLORS.size()]

func ribbon_mesh(lines: Array, colors: Array) -> ArrayMesh:
	var vertices = PackedVector3Array()
	var normals = PackedVector3Array()
	var uvs = PackedVector2Array()
	var owners := PackedVector2Array()
	var vertex_colors = PackedColorArray()
	var indices = PackedInt32Array()
	var body_history: bool = is_same(lines,paths) and sim != null and sim.mode in ["orbit","three_body"]
	for i in lines.size():
		# Historic orbital samples are kept for diagnostics/undo, not presented
		# as glowing physical lines through diffuse powder.
		if body_history and i<bodies_visual.size() and bodies_visual[i].has_meta("tidal_parcel_uid"): continue
		var points: Array = lines[i]
		if points.size() < 2: continue
		var offset: int = vertices.size()
		# These are the UID-reconciled history slots in _sync_body_nodes.
		# Arbitrary diagnostic ribbons and other bodies must not acquire a
		# star's visual clipping rule merely by crossing it on screen.
		var source_star: bool = body_history and sim.mode=="orbit" and i < mini(TRAIL_SOURCE_SLOTS,sim.bodies.size()) and str(sim.bodies[i].get("kind",""))=="star"
		var owner := Vector2(float(i+1),0.0) if source_star else Vector2.ZERO
		var starts := PackedByteArray()
		if body_history and sim.mode=="orbit" and i<_solar_path_starts.size(): starts = _solar_path_starts[i]
		var aligned := starts.size()==points.size()
		for j in points.size():
			var has_before := j>0 and (not aligned or starts[j]==0)
			var has_after := j+1<points.size() and (not aligned or starts[j+1]==0)
			var tangent: Vector3 = points[j+1 if has_after else j]-points[j-1 if has_before else j]
			if tangent.length_squared() < 1e-15: tangent = Vector3.RIGHT
			var c: Color = colors[i]
			c.a *= lerpf(0.02, 0.80, float(j) / (points.size() - 1))
			for side in [-1.0, 1.0]:
				vertices.append(points[j])
				normals.append(tangent.normalized())
				uvs.append(Vector2(side, float(j) / points.size()))
				owners.append(owner)
				vertex_colors.append(c)
			if has_after:
				var base: int = offset + j * 2
				indices.append_array(PackedInt32Array([base, base + 1, base + 2, base + 1, base + 3, base + 2]))
	var mesh = ArrayMesh.new()
	if vertices.is_empty() or indices.is_empty(): return mesh
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_TEX_UV2] = owners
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

func _has_single_follow_map() -> bool:
	return (sim != null and sim.mode == "orbit" and focus_id >= 0 and focus_id < sim.bodies.size()
		and not impact_demo_lighting and not earth_moon_composed and pair_mode.is_empty()
		and sim.bodies[focus_id].get("kind") in ["planet","moon","star"])

# Change the display policy, not the camera's target. Preserve the normal
# initial portraits and allow enough travel to unfold larger map radii.
func _follow_map_amount(eye_distance: float) -> float:
	if not _has_single_follow_map(): return 0.0
	var b: Dictionary = sim.bodies[focus_id]
	var start := maxf(0.06,focus_radius*(7.25 if b.name == "土星" else 4.0))
	var growth := maxf(1.0,focus_map_anchor/maxf(1e-9,focus_radius))
	var finish := maxf(FOLLOW_MAP_DISTANCE_AU*WORLD_PER_AU,start*maxf(2.0,pow(growth,1.52)))
	return smoothstep(log(start),log(finish),log(maxf(start,eye_distance)))

func apply_overview_style(amount: float, planet_amount: float, eye: Vector3, defer_optics := false) -> void:
	if not is_equal_approx(shown_overview_amount, amount):
		overview_sky.set_shader_parameter("overview_light", amount)
		trail_material.set_shader_parameter("overview_glow", amount)
	shown_overview_amount = amount
	shown_planet_amount = planet_amount
	if sim != null and sim.mode in ["orbit", "three_body"]:
		environment.ambient_light_energy = lerpf(0.035, 0.18, amount)
	if sim != null and sim.mode == "orbit":
		var ids := _earth_moon_ids()
		var earth_amount := planet_amount
		var follow_dolly := _has_single_follow_map()
		# The viewing distance is the user's dolly or requested flight. Never
		# derive size from the distance BETWEEN celestial bodies or from their
		# new world positions following an edit.
		if focus_id < 0 and pair_mode.is_empty() and not earth_moon_composed and not impact_demo_lighting:
			earth_amount *= pow(smoothstep(0.32,0.76,view_scale_distance),3.5)
		if mini(ids.x,ids.y) >= 0 and maxi(ids.x,ids.y) < bodies_visual.size():
			var earth: Node3D = bodies_visual[ids.x]
			var moon: MeshInstance3D = bodies_visual[ids.y]
			var offset: Vector3 = moon.position-earth.position
			var near_side := Vector3(-offset.x,0.0,-offset.z).normalized()
			if near_side.length_squared()>0.5 and moon.material_override is ShaderMaterial:
				moon.material_override.set_shader_parameter("near_side",near_side)
		var ordinary_dolly := pair_mode.is_empty() and not earth_moon_composed
		var photo := _photo_art_amount(view_scale_distance)
		for i in mini(bodies_visual.size(), sim.bodies.size()):
			var base: float = bodies_visual[i].get_meta("mesh_radius")
			var art := amount
			if sim.bodies[i].get("kind") == "star":
				art = maxf(amount,planet_amount)
				if ordinary_dolly: art *= smoothstep(0.9,3.5,view_scale_distance)
			var body_photo := photo
			# Free-camera navigation can also reach individual nearby solids.
			# Use the close renderer for catalog planets at that zoom without
			# shrinking the photographically enlarged local Earth–Moon pair.
			if focus_id < 0 and ordinary_dolly and not impact_demo_lighting and i != ids.x and i != ids.y:
				body_photo = smoothstep(0.01,0.20,view_scale_distance)
			var radius := _disc_radius_at(i,ids,art,planet_amount,earth_amount,follow_dolly,body_photo)
			bodies_visual[i].set_meta("contact_style",[art,planet_amount,earth_amount,follow_dolly,body_photo])
			# A true point probe has no solid to draw. Do not install a
			# singular transform on it; resolved dust uses its optically
			# separate parcel footprint above.
			bodies_visual[i].visible = radius > 0.0
			var uid := int(sim.bodies[i].uid)
			var hole_locator: bool = radius > 0.0 and sim.bodies[i].get("kind") == "black_hole"
			var submitted_marker: bool = sim.paused and (uid == _last_placed_uid or (_is_solar_dragging() and uid == _alt_drag_uid))
			_point_tracer(i,(radius <= 0.0 or hole_locator) and not submitted_marker,radius if hole_locator else 0.0)
			if radius > 0.0: bodies_visual[i].scale = Vector3.ONE * (radius / base)
		if not defer_optics: _update_encounter_optical_depth(eye,camera.basis.z)
		_update_moon_lod(ids,earth_amount)
		placement_cue.refresh(self)

# In the map a perfectly separated hole can sit *inside* a magnified star.
# Keep both true centres and the photographic XY projection; spend only their
# illustrated depth thickness when the volumes would otherwise intersect.
# The ratio is 1 outside an overlapping pair, for an actual physical contact,
# or when the observer is immersed. Several close partners take the tightest
# bound; ordinary bodies never have their materials, coordinates or sizes set.
func _update_encounter_optical_depth(eye: Vector3, view_back: Vector3) -> void:
	var stars: Array[int] = []
	var holes: Array[int] = []
	var count := mini(sim.bodies.size(),bodies_visual.size())
	for i in count:
		match String(sim.bodies[i].get("kind","")):
			"star": stars.append(i)
			"black_hole": holes.append(i)
	var factors := {}
	for h in holes:
		var hole: MeshInstance3D = bodies_visual[h]
		var rh := visual_radius(h)
		if rh <= 0.0: continue
		for i in stars:
			var star: MeshInstance3D = bodies_visual[i]
			var rs := visual_radius(i)
			if rs <= 0.0: continue
			var sep := star.position.distance_to(hole.position)
			var extent := rs + 7.15 * rh # support of the finite emitting gas
			if sep >= extent: continue
			var material_contact := (float(sim.bodies[i].get("physical_radius",0.0)) + float(sim.bodies[h].get("physical_radius",0.0))) * WORLD_PER_AU
			var detached := smoothstep(material_contact, maxf(1e-12,2.0*material_contact),sep)
			var exterior := smoothstep(1.10,1.7,minf(eye.distance_to(star.position)/rs,eye.distance_to(hole.position)/rh))
			# Oblique views have even less *line-of-sight* separation to
			# spend. Use the magnitude continuously, never a signed front/
			# back order switch. Keep each solid's real physical thickness.
			var crowd := 1.0-smoothstep(0.88,1.0,sep/extent)
			var axial := absf((hole.position-star.position).dot(view_back))
			var ratio := clampf(axial/extent,0.0,1.0)
			var f := lerpf(1.0,maxf(0.0001,ratio*lerpf(0.80,1.0,ratio)),detached*exterior*crowd)
			var physical_s := float(sim.bodies[i].get("physical_radius",0.0))*WORLD_PER_AU
			var physical_h := float(sim.bodies[h].get("physical_radius",0.0))*WORLD_PER_AU
			factors[i] = minf(float(factors.get(i,1.0)),maxf(physical_s/rs,f))
			factors[h] = minf(float(factors.get(h,1.0)),maxf(physical_h/rh,f))
	var own_shells := PackedVector4Array()
	for i in stars + holes:
		var node: MeshInstance3D = bodies_visual[i]
		var f := float(factors.get(i,1.0))
		if f < 1.0 and i < TRAIL_SOURCE_SLOTS and sim.bodies[i].get("kind") == "star":
			if own_shells.is_empty(): own_shells.resize(TRAIL_SOURCE_SLOTS)
			var p := node.global_position
			own_shells[i] = Vector4(p.x,p.y,p.z,visual_radius(i))
		if is_equal_approx(float(node.get_meta("optical_depth_factor",1.0)),f): continue
		node.set_meta("optical_depth_factor",f)
		var solid := node.material_override as ShaderMaterial
		if solid != null: solid.set_shader_parameter("optical_depth_factor",f)
		var disk := node.get_node_or_null("AccretionEmission") as MeshInstance3D
		if disk != null:
			var gas := disk.material_override as ShaderMaterial
			if gas != null: gas.set_shader_parameter("optical_depth_factor",f)
	_set_compressed_trail_stars(own_shells)

func _set_compressed_trail_stars(shells: PackedVector4Array) -> void:
	if _compressed_trail_stars == shells: return
	_compressed_trail_stars = shells
	# A zero radius disables a slot. Clear stale owners after a reset, a
	# topology change, or when an encounter stops compressing a photosphere.
	if trail_material == null: return
	if shells.is_empty():
		var empty := PackedVector4Array()
		empty.resize(TRAIL_SOURCE_SLOTS)
		trail_material.set_shader_parameter("source_star_spheres",empty)
	else:
		trail_material.set_shader_parameter("source_star_spheres",shells)

# The ordinary far chart has no lunar substitute. Fade a distant Moon by
# VIEW scale only, never because the real Earth–Moon spacing changed.
func _update_moon_lod(ids: Vector2i, earth_amount: float) -> void:
	if ids.y < 0 or ids.y >= bodies_visual.size(): return
	var moon: MeshInstance3D = bodies_visual[ids.y]
	var opacity := 1.0-smoothstep(0.018,0.040,earth_amount)
	moon.visible = opacity > 0.001
	moon.transparency = 1.0-opacity

func _build_earth_locator() -> void:
	earth_locator = MeshInstance3D.new()
	earth_locator.name = "EarthMoonLocator"
	earth_locator.visible = false
	earth_locator.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	locator_ink = StandardMaterial3D.new()
	locator_ink.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	locator_ink.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var glyph := ImmediateMesh.new()
	glyph.surface_begin(Mesh.PRIMITIVE_LINES, locator_ink)
	for x: float in [-1.0, 1.0]:
		for y: float in [-1.0, 1.0]:
			var corner := Vector3(3.6*x, 3.6*y, 0)
			glyph.surface_add_vertex(corner)
			glyph.surface_add_vertex(Vector3(1.8*x, 3.6*y, 0))
			glyph.surface_add_vertex(corner)
			glyph.surface_add_vertex(Vector3(3.6*x, 1.8*y, 0))
	glyph.surface_end()
	earth_locator.mesh = glyph
	add_child(earth_locator)
	for i in 2:
		var mark := MeshInstance3D.new()
		mark.mesh = glyph
		var ink := locator_ink.duplicate() as StandardMaterial3D
		ink.albedo_color = Color("74caf1") if i == 0 else Color("efac73")
		mark.material_override = ink
		mark.visible = false
		mark.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mark)
		pair_marks.append(mark)

# Bottom-composer context, not a second Moon or an always-on map overlay.
# Read projected *real centers* from the current camera; never shift them.
func lunar_view_hint() -> String:
	if sim == null or camera == null or earth_moon_composed or not pair_mode.is_empty(): return ""
	var ids := _earth_moon_ids()
	if mini(ids.x, ids.y) < 0 or maxi(ids.x, ids.y) >= bodies_visual.size(): return ""
	if focus_id >= 0 and focus_id != ids.x: return ""
	var earth: Vector3 = bodies_visual[ids.x].position
	var moon: Vector3 = bodies_visual[ids.y].position
	var vp := get_viewport().get_visible_rect()
	if camera.is_position_behind(earth): return ""
	var ep := camera.unproject_position(earth)
	var er := visual_radius(ids.x)
	var ep_radius := ep.distance_to(camera.unproject_position(earth + camera.basis.x * er))
	if focus_id != ids.x and (ep_radius < vp.size.y * 0.06 or not vp.has_point(ep)): return ""
	if camera.is_position_behind(moon): return "月球在镜头后方"
	var mp := camera.unproject_position(moon)
	if not vp.has_point(mp):
		var rp := mp.distance_to(camera.unproject_position(moon + camera.basis.x * visual_radius(ids.y)))
		var edge := Vector2(clampf(mp.x, vp.position.x, vp.end.x), clampf(mp.y, vp.position.y, vp.end.y))
		var where := _screen_direction(mp - vp.get_center())
		return "月球在画面%s边缘" % where if edge.distance_to(mp) < rp else "月球在画外" + where
	if not bodies_visual[ids.y].visible: return "地月在此尺度未分开"
	var sight := moon - camera.position
	var depth := sight.length()
	if depth <= camera.near: return "月球在近裁切面内"
	var mr := visual_radius(ids.y)
	# Compare angular silhouettes to distinguish a genuine *full* occultation
	# from a grazing limb. Do not draw through the foreground body.
	for i in bodies_visual.size():
		if i == ids.y or bodies_visual[i].has_meta("tidal_parcel_uid"): continue
		var front: Vector3 = bodies_visual[i].position - camera.position
		var d := front.length()
		var fr := visual_radius(i)
		if fr <= 0.0 or d <= fr or d + fr >= depth - mr: continue
		if front.angle_to(sight) + asin(clampf(mr/depth, 0.0, 1.0)) <= asin(clampf(fr/d, 0.0, 1.0)):
			return "月球被" + str(sim.bodies[i].name) + "遮挡"
	return "月球在地球" + _screen_direction(mp - ep)

func _screen_direction(delta: Vector2) -> String:
	if delta.length_squared() < 4.0: return "同一视线"
	var d := delta.normalized()
	var dx := ("左" if d.x < 0.0 else "右") if absf(d.x) > 0.45 else ""
	var dy := ("上" if d.y < 0.0 else "下") if absf(d.y) > 0.45 else ""
	return dx + dy + "方"

func _update_earth_locator() -> void:
	if earth_locator == null: return
	earth_locator.visible = false
	for mark in pair_marks: mark.visible = false
	if not pair_mode.is_empty():
		var slots := _pair_indices(pair_uids)
		for k in 2:
			var mark: MeshInstance3D = pair_marks[k]
			var id: int = slots[k]
			if id < 0 or not bodies_visual[id].visible: continue
			var center: Vector3 = bodies_visual[id].position
			var z := -camera.to_local(center).z
			if z <= camera.near or z >= camera.far: continue
			var px := camera.unproject_position(center)
			if not get_viewport().get_visible_rect().has_point(px): continue
			var wpp := camera.project_position(px,z).distance_to(camera.project_position(px + Vector2.RIGHT,z))
			if wpp <= 1e-8 or visual_radius(id) / wpp > 2.0: continue
			var ray := camera.position.direction_to(center)
			var depth := camera.position.distance_to(center)
			var occluded := false
			for j in bodies_visual.size():
				if j == id or bodies_visual[j].has_meta("tidal_parcel_uid"): continue
				var offset: Vector3 = bodies_visual[j].position - camera.position
				var along := offset.dot(ray)
				var radial := visual_radius(j)
				var chord2 := radial*radial - offset.cross(ray).length_squared()
				if along>0 and chord2>0 and along-sqrt(chord2)<depth:
					occluded=true
					break
			if not occluded:
				mark.transform = Transform3D(camera.basis.scaled(Vector3.ONE*wpp),center)
				mark.visible = true
		return
	if sim == null or sim.mode != "orbit" or focus_id >= 0 or earth_moon_composed: return
	var ids := _earth_moon_ids()
	if mini(ids.x, ids.y) < 0 or maxi(ids.x, ids.y) >= bodies_visual.size(): return
	var p: Vector3 = bodies_visual[ids.x].position
	var moon: Vector3 = bodies_visual[ids.y].position
	var depth := -camera.to_local(p).z
	if depth <= camera.near or camera.is_position_behind(moon): return
	var screen := camera.unproject_position(p)
	if not get_viewport().get_visible_rect().has_point(screen): return
	var units_per_pixel := camera.project_position(screen, depth).distance_to(camera.project_position(screen + Vector2.RIGHT, depth))
	if units_per_pixel <= 0.00000001: return
	# Reserve the locator for a genuinely subpixel *diameter*. A readable
	# Earth disc must not be painted over with a larger cyan reticle.
	var fade := (1.0 - smoothstep(0.35, 0.65, visual_radius(ids.x) / units_per_pixel)) * (1.0 - smoothstep(4.0, 9.0, screen.distance_to(camera.unproject_position(moon))))
	if fade < 0.03: return
	# A reticle is larger than its subpixel target. Suppress all four corners
	# if its center actually lies behind a solid body (not merely its halo).
	var eye := camera.position
	var sight := p - eye
	var length_to_earth := sight.length()
	if length_to_earth <= 0.0: return
	var ray := sight / length_to_earth
	for i in bodies_visual.size():
		if i == ids.x or i == ids.y or bodies_visual[i].has_meta("tidal_parcel_uid"): continue
		var offset: Vector3 = bodies_visual[i].position - eye
		var along := offset.dot(ray)
		if along <= 0.0: continue
		var radius := visual_radius(i)
		var perp2 := offset.cross(ray).length_squared()
		if perp2 < radius*radius and along - sqrt(radius*radius - perp2) < length_to_earth: return
	earth_locator.transform = Transform3D(camera.basis.scaled(Vector3.ONE * units_per_pixel), p)
	locator_ink.albedo_color = Color(0.32, 0.74, 0.98, 0.82 * fade)
	earth_locator.visible = true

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
	return maxf(1e-9,limit)

# Screen-space fit uses the smaller frustum angle. All positions come from
# live world transforms; pair mode has no write access to the simulation.
func _pair_indices(ids: Vector2i) -> Vector2i:
	var found := Vector2i(-1,-1)
	if sim == null or sim.mode != "orbit" or ids.x < 0 or ids.y < 0 or ids.x == ids.y: return found
	for i in mini(sim.bodies.size(), bodies_visual.size()):
		var uid := int(sim.bodies[i].get("uid",-1))
		if uid == ids.x: found.x = i
		if uid == ids.y: found.y = i
	return found

func _set_main_belt_survey(active: bool) -> void:
	main_belt_survey = active
	main_belt.set_survey_active(active)

func _clear_pair() -> void:
	main_belt_follow = false
	_set_main_belt_survey(false)
	pair_mode = ""
	pair_art = 0.0
	pair_uids = Vector2i(-1,-1)
	for m in pair_marks: m.visible = false

func focus_pair_uids(first_uid: int, second_uid: int, mode: String = "frame") -> bool:
	var ids := Vector2i(first_uid, second_uid)
	var slots := _pair_indices(ids)
	if mini(slots.x, slots.y) < 0 or mode not in ["frame","aim"]: return false
	start_flight()
	focus_id = -1
	focus_radius = 0.1
	orbital_closeup = false
	solar_closeup = false
	overview_composed = false
	earth_moon_composed = false
	pair_uids = ids
	pair_mode = mode
	pair_zoom = 1.0
	var moon_slot := _earth_moon_ids().y
	var span: float = bodies_visual[slots.x].position.distance_to(bodies_visual[slots.y].position)
	pair_art = smoothstep(0.20,1.0,span) if mode == "frame" and slots.x != moon_slot and slots.y != moon_slot else 0.0
	pair_aim_roll = 0.0
	pair_aim_offset = 0.54
	var axis: Vector3 = bodies_visual[slots.y].position - bodies_visual[slots.x].position
	var side := axis.cross(Vector3.UP).normalized()
	if side.length_squared() < 0.5: side = Vector3.RIGHT
	if side.dot(camera.basis.z) < 0: side = -side
	azimuth = atan2(side.x, side.z)
	elevation = 0.22
	update_camera()
	return true

func _framing_radius(id: int, desired: float = -1.0) -> float:
	var extra := 2.45 if sim.bodies[id].name == "土星" or sim.bodies[id].get("kind") == "black_hole" else 1.08
	return (visual_radius(id) if desired < 0.0 else desired) * extra

func _refresh_pair_view() -> float:
	var slots := _pair_indices(pair_uids)
	if mini(slots.x, slots.y) < 0:
		# Lost subjects are not silently replaced by whichever index moved up.
		release_view()
		return 0.0
	var a: Vector3 = bodies_visual[slots.x].position
	var b: Vector3 = bodies_visual[slots.y].position
	var sep := a.distance_to(b)
	var ids := _earth_moon_ids()
	var survey := pair_art
	var star_a := survey if sim.bodies[slots.x].get("kind") == "star" else 0.0
	var star_b := survey if sim.bodies[slots.y].get("kind") == "star" else 0.0
	var detail := _photo_art_amount(0.0)
	var ra := _framing_radius(slots.x, _disc_radius_at(slots.x,ids,star_a,survey,survey,false,detail))
	var rb := _framing_radius(slots.y, _disc_radius_at(slots.y,ids,star_b,survey,survey,false,detail))
	if pair_mode == "aim":
		# Ride above the first body's limb, with the second body on-axis.
		# Physical occlusions by a third body remain possible.
		var dir := a.direction_to(b)
		if dir.length_squared() < 0.5: dir = Vector3.FORWARD
		var up := Vector3.UP-dir*dir.y
		if up.length_squared() < 0.01: up = Vector3.RIGHT-dir*dir.x
		var offset := maxf(maxf(ra * 2.6, rb*1.3-sep),0.0002) * pair_zoom
		var eye := a + (up.normalized().rotated(dir,pair_aim_roll)*pair_aim_offset-dir*0.84)*offset
		target = b
		var ray := b.direction_to(eye)
		azimuth = atan2(ray.x,ray.z)
		elevation = asin(clampf(ray.y,-0.9999999,0.9999999))
		distance = maxf(0.00001,b.distance_to(eye))
	else:
		target = (a+b)*0.5
		var half_v := deg_to_rad(camera.fov*0.5)
		var aspect := maxf(0.01, get_viewport().get_visible_rect().size.aspect())
		var half_angle := atan(tan(half_v)*minf(aspect,1.0))
		distance = maxf(0.0001,(0.5*sep+maxf(ra,rb))/sin(half_angle)*1.18*pair_zoom)

	return survey

func update_camera() -> void:
	if main_belt_follow:
		var belt_pose: Dictionary = main_belt.view_pose(sim,"close")
		if belt_pose.is_empty(): main_belt_follow = false
		else: target = belt_pose.target
	var pair_survey := _refresh_pair_view() if not pair_mode.is_empty() else 0.0
	var bearing := azimuth
	var gallery := 1.0 if overview_composed and sim != null and sim.mode == "orbit" else 0.0
	var free_survey := focus_id < 0 and pair_mode.is_empty() and not earth_moon_composed and not impact_demo_lighting
	var planet_amount := 1.0 if gallery > 0.0 or free_survey else pair_survey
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
		shown_distance = exp(lerpf(log(maxf(1e-8, start_distance)), log(maxf(1e-8, distance)), t))
		if not startup_flight:
			shown_distance += start_pivot.distance_to(target) * 0.34 * sin(PI * t)
		shown_frame = start_frame.lerp(framing, t)
		gallery = lerpf(start_overview_amount, gallery, t)
		planet_amount = lerpf(start_planet_amount, planet_amount, t)
		if elapsed >= seconds:
			flight_start_us = -1
			startup_flight = false
	var translated := _maybe_recenter_orbit()
	if translated and flight_start_us<0:
		# Rebuild the exact local pivot, not the quantized large Vector3 that
		# was used to approximate this placement in the survey.
		if focus_id>=0 and focus_id<bodies_visual.size(): target = bodies_visual[focus_id].position
		elif earth_moon_composed: _refresh_earth_moon_framing()
		elif not pair_mode.is_empty():
			_refresh_pair_view()
			shown_angles = Vector2(azimuth,elevation)
		shown_pivot = target
		shown_distance = distance
	var a := shown_angles.x
	var e := shown_angles.y
	var ray := Vector3(sin(a) * cos(e), sin(e), cos(a) * cos(e))
	view_scale_distance = shown_distance
	var follow_map := _follow_map_amount(view_scale_distance)
	gallery = maxf(gallery,follow_map)
	planet_amount = maxf(planet_amount,follow_map)
	apply_overview_style(gallery, planet_amount, shown_pivot + ray * shown_distance,true)
	_clear_earth_moon_eye(ray)
	# Keep the eye representably outside a microscopic focus target when
	# its world origin is many AU away on a float32 desktop build. This is
	# a camera precision limit, never a minimum body or capture radius.
	var extent := shown_pivot.abs()
	shown_distance = maxf(shown_distance,maxf(2e-8,extent[extent.max_axis_index()]*2.4e-7))
	var eye := shown_pivot + ray * shown_distance
	# Small local objects need a bounded near/far ratio: a sub-millimetric
	# near plane with the overview far plane collapses the float frustum.
	var near_limit := clampf(shown_distance * 0.20, 1e-9, maxf(0.002, shown_distance/10000.0))
	var near_clip := _earth_moon_near(near_limit, eye)
	camera.near = near_clip
	camera.far = minf(maxf(2500.0, shown_distance*3.0), near_clip*240000.0)
	if not pair_mode.is_empty():
		# Wide custom systems must not clip the selected distant subject.
		camera.far = maxf(camera.far, shown_distance * 1.6)
	# The ray is already normalized; avoid subtracting two almost equal
	# float32 world coordinates a second time to reconstruct orientation.
	camera.transform = Transform3D(Basis.looking_at(-ray,Vector3.UP),eye)
	camera.rotate_object_local(Vector3.UP, shown_frame.x)
	camera.rotate_object_local(Vector3.RIGHT, shown_frame.y)
	camera.rotate_object_local(Vector3.BACK, shown_frame.z)
	if sim != null and sim.mode == "orbit": _update_encounter_optical_depth(eye,camera.basis.z)
	if _orbit_origin_changed:
		_orbit_origin_changed = false
		_refresh_translated_optics()
	_update_black_hole_psf()
	_update_earth_locator()
	placement_cue.refresh(self)
	if orbit_vector.pair[0] >= 0: orbit_vector.refresh(self)
	# Close celestial views are photographic, not path overlays. The real
	# history keeps sampling; it is fully visible in the overview.
	var focused_celestial: bool = (focus_id >= 0 or earth_moon_composed or not pair_mode.is_empty()) and sim != null and sim.mode in ["orbit", "three_body"]
	var trail_opacity := gallery if focused_celestial else (0.08 if impact_demo_lighting else 1.0)
	trail_material.set_shader_parameter("view_opacity", trail_opacity)
	trail_node.visible = trail_opacity>0.0
	if sim != null and sim.mode=="orbit" and trail_node.visible and (_trail_mesh_dirty or _trail_cache_origin_au != render_origin_au):
		_refresh_trail_mesh()

func interrupt_flight() -> void:
	if flight_start_us >= 0: release_view()

func release_view() -> void:
	if black_hole_psf_rect != null: black_hole_psf_rect.hide()
	if flight_start_us < 0 and focus_id < 0 and not earth_moon_composed and pair_mode.is_empty() and not main_belt_follow and not main_belt_survey: return
	_clear_pair()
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

func _has_follow_target() -> bool:
	return focus_id >= 0 or earth_moon_composed or not pair_mode.is_empty() or main_belt_follow

func _settle_before_follow_gesture() -> void:
	if flight_start_us < 0: return
	# Finish the in-progress camera approach without clearing the requested
	# target. The gesture changes the followed camera, not the view mode.
	if _has_follow_target(): skip_flight()
	else: interrupt_flight()

func solar_rotate(delta: Vector2) -> void:
	_settle_before_follow_gesture()
	var sensitivity := 0.008
	if pair_mode == "aim":
		pair_aim_roll = wrapf(pair_aim_roll-delta.x*sensitivity,-PI,PI)
		pair_aim_offset = clampf(pair_aim_offset+delta.y*sensitivity,0.22,1.60)
	else:
		azimuth -= delta.x * sensitivity
		elevation = clampf(elevation + delta.y * sensitivity, -1.45, 1.45)
	update_camera()

func solar_zoom(multiplier: float) -> void:
	# During an active follow flight, adjust its destination without dropping
	# the current interpolation. Finishing first would jump from the displayed
	# camera to the distant destination on even a small first pinch or wheel.
	if flight_start_us >= 0 and not _has_follow_target():
		interrupt_flight()
	if not pair_mode.is_empty():
		pair_zoom = clampf(pair_zoom * multiplier, 0.5 if pair_mode == "aim" else 0.36, 50.0)
	elif earth_moon_composed:
		earth_moon_zoom = clampf(earth_moon_zoom * multiplier, 0.42, 100.0)
		_refresh_earth_moon_framing()
	else:
		distance = clampf(distance * multiplier,_minimum_focus_distance(),2.0e6)
	update_camera()

func cancel_solar_edit() -> void:
	_alt_drag_uid = -1
	_alt_drag_body_start.clear()
	if left_gesture == "edit" or left_gesture == "edit_blocked":
		left_gesture = ""
		left_moved = false
	if placement_cue.is_inside_tree(): placement_cue.refresh(self)

func _is_solar_dragging() -> bool:
	return left_gesture == "edit" and left_moved and _alt_drag_uid >= 0

func note_position_edit(uid: int) -> void:
	# User/tool placement can be reacquired from its exact-position cue as
	# well. A live Alt gesture takes ownership after its move is accepted.
	if not _is_solar_dragging(): _last_placed_uid = uid

func mark_manual_placement(uid: int) -> void:
	_last_placed_uid = uid
	apply_overview_style(shown_overview_amount,shown_planet_amount,camera.position)

func _arm_solar_edit(at: Vector2, can_edit: bool) -> void:
	cancel_solar_edit()
	if not sim.paused or not can_edit or sim.mode != "orbit":
		left_gesture = "edit_blocked"
		return
	left_gesture = "edit"
	pick(at,true)
	if selected_id < 0: return
	_alt_drag_uid = int(sim.bodies[selected_id].uid)

# Intersect the fixed view-depth plane in camera-local space; subtract
# the two short local offsets, not two potentially huge world points.
func _edit_ray_offset(at: Vector2, depth: float) -> Vector3:
	var ray := camera.project_local_ray_normal(at)
	return ray * (depth/maxf(1e-12,-ray.z))

func _move_solar_edit(at: Vector2, can_edit: bool) -> void:
	if _alt_drag_uid < 0 or not sim.paused or not can_edit: return
	var slot := _body_index_by_uid(_alt_drag_uid)
	if slot < 0: return
	if not left_moved:
		if at.distance_to(left_origin) < ALT_DRAG_MIN_PIXELS: return
		var center: Vector3 = bodies_visual[slot].global_position
		_alt_drag_start_depth = -camera.to_local(center).z
		if _alt_drag_start_depth <= camera.near: return
		# Pin both cursor rays to the same plane and keep the grab offset.
		# Updating the focus camera while editing would feed its motion back
		# into the ray; _process leaves the displayed camera fixed until release.
		_alt_drag_hit = _edit_ray_offset(left_origin,_alt_drag_start_depth)
		_alt_drag_body_start = sim.bodies[slot].p.duplicate()
		left_moved = true
	var delta := camera.global_basis*(_edit_ray_offset(at,_alt_drag_start_depth)-_alt_drag_hit)/WORLD_PER_AU
	if not delta.is_finite(): return
	var p := _alt_drag_body_start.duplicate()
	for axis in 3: p[axis] = float(p[axis])+float(delta[axis])
	if Simulation.distance64(p,sim.bodies[slot].p)>1e-13: moved.emit(slot,p)

func handle_solar_navigation(event: InputEvent, can_edit := true) -> bool:
	if event is InputEventMagnifyGesture:
		if left_gesture in ["edit","edit_blocked"]: return true
		if is_finite(event.factor) and event.factor > 0.0:
			solar_zoom(1.0 / clampf(event.factor, 0.5, 2.0))
		return true
	if event is InputEventPanGesture:
		if left_gesture in ["edit","edit_blocked"]: return true
		# A trackpad can deliver stray pan packets around a pinch on either
		# side of the magnify event. Only explicit pan can leave follow mode.
		if not _has_follow_target() or event.shift_pressed:
			solar_pan(-event.delta.limit_length(8.0) * 14.0)
		return true
	if event is InputEventMouseButton:
		match event.button_index:
			MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
				if event.pressed and not left_gesture in ["edit","edit_blocked"]:
					var step := clampf(event.factor, 0.25, 4.0) if event.factor > 0.0 else 1.0
					solar_zoom(pow(0.88, step if event.button_index == MOUSE_BUTTON_WHEEL_UP else -step))
				return true
			MOUSE_BUTTON_LEFT:
				if event.pressed:
					left_origin = event.position
					left_moved = false
					if event.alt_pressed:
						_arm_solar_edit(event.position,can_edit)
						return true
					cancel_solar_edit()
					left_gesture = "pan" if event.shift_pressed else "orbit"
					if event.double_click and left_gesture == "orbit":
						pick(event.position)
						if selected_id >= 0 and focus_body(selected_id): left_moved = true
				else:
					var mode := left_gesture
					left_gesture = ""
					if mode in ["edit","edit_blocked"]:
						cancel_solar_edit()
						return true
					if mode == "orbit" and not left_moved:
						pick(event.position)
						if selected_id < 0: release_view()
				return true
			MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE:
				return true
	if event is InputEventMouseMotion:
		if left_gesture in ["edit","edit_blocked"]:
			if not (event.button_mask & MOUSE_BUTTON_MASK_LEFT):
				cancel_solar_edit()
			elif left_gesture == "edit":
				_move_solar_edit(event.position,can_edit)
			return true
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

func handle_input(event: InputEvent, can_edit := true) -> void:
	if solar_navigation and handle_solar_navigation(event,can_edit): return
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
					moved.emit(selected_id, orbit_model(hit) if sim.mode=="orbit" else arr(new_p))
		update_camera()

func pick(screen: Vector2, precise := false) -> void:
	if not sim.mode in ["orbit", "three_body", "rigid"]:
		return
	var items: Array = rigids if sim.mode == "rigid" else bodies_visual
	# An explicitly clicked placement reticle can be re-grabbed with Alt,
	# even after dropping it behind another disc. Ordinary clicks retain
	# the physical nearest-surface ordering, including actual occultation.
	if precise and placement_cue.visible and placement_cue.at.distance_to(screen) <= 8.0:
		var placed := _body_index_by_uid(placement_cue.uid)
		if placed >= 0:
			selected_id = placed
			selected.emit(selected_id)
			return
	# The centre of the Earth is outside the viewport during a horizon closeup.
	# Intersect visible spheres first; keep a small screen-space target for distant planets.
	var origin := camera.project_ray_origin(screen)
	var ray := camera.project_ray_normal(screen)
	var hit_id := -1
	var hit_depth := INF
	var near_id := -1
	var near_pixels := 8.0 if precise else 24.0
	var marker_id := -1
	var marker_pixels := 7.0
	var marker_depth := INF
	for i in items.size():
		if camera.is_position_behind(items[i].position): continue
		var marker: MeshInstance3D = _point_sprites.get(int(sim.bodies[i].uid)) if sim.mode == "orbit" else null
		if is_instance_valid(marker) and marker.visible:
			var offset: Vector3 = marker.global_position - origin
			var z := -camera.to_local(marker.global_position).z
			var screen_radius := visual_radius(i)*get_viewport().get_visible_rect().size.y/(2.0*tan(deg_to_rad(camera.fov)*0.5)*maxf(camera.near,z))
			var px := screen.distance_to(camera.unproject_position(marker.global_position))
			if z > camera.near and screen_radius < 1.5 and px < marker_pixels:
				marker_id = i
				marker_pixels = px
				marker_depth = offset.dot(ray)
		if not items[i].visible: continue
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
	if hit_id < 0 and is_instance_valid(earth_locator) and earth_locator.visible and screen.distance_to(camera.unproject_position(earth_locator.position)) <= 5.0:
		near_id = _earth_moon_ids().x
	# A visible unresolved body can be grabbed, but not through a nearer
	# opaque planet. Marker dimensions are never used as contact radii.
	if marker_id >= 0 and marker_depth < hit_depth: hit_id = marker_id
	selected_id = hit_id if hit_id >= 0 else near_id
	selected.emit(selected_id)

# Optical readout attached to the viewport where an actual event just
# happened. Its minimum pixel footprint is a presentation size, not a new
# body, gas simulation or interaction radius. No events => no visual burst.
class EventWave extends ColorRect:
	var drawn_at_birth:=0
	const LIFE := 3.6
	var scene
	var event_id := -1
	var survivor_uid := -1
	var epoch_au: Array = []
	var offset := Vector3.ZERO
	var progress := 0.0
	var capture := false
	var life_seconds:=0.0
	var last_us:=0
	func begin(lab, e:Dictionary, disk_hit:Dictionary) -> void:
		drawn_at_birth=Engine.get_frames_drawn()
		scene=lab
		event_id=int(e.event_id)
		survivor_uid=int(e.get("survivor_uid",-1))
		capture=e.type=="capture"
		epoch_au=e.position.duplicate()
		if disk_hit.has("pin") and scene.camera!=null:
			var center:Vector3=scene.orbit_world(epoch_au)
			var depth:float=-scene.camera.to_local(center).z
			if depth>scene.camera.near:
				offset=scene.camera.project_position(disk_hit.pin,depth)-center
		name="ConfirmedCaptureWave_%d"%event_id if capture else "ConfirmedMergeWave_%d"%event_id
		mouse_filter=Control.MOUSE_FILTER_IGNORE
		z_index=1
		var m:=ShaderMaterial.new()
		m.shader=preload("res://shaders/solar_confirmed_wave.gdshader")
		m.set_shader_parameter("capture",capture)
		m.set_shader_parameter("variation",float(event_id%97)*0.57)
		material=m
		last_us=Time.get_ticks_usec()
		present()
	func _process(_dt:float) -> void:
		var now:=Time.get_ticks_usec()
		life_seconds+=minf(0.15,(now-last_us)/1.0e6)
		last_us=now
		progress=clampf(life_seconds/LIFE,0.0,1.0)
		if progress>=1.0: hide();queue_free();return
		present()
	func present() -> void:
		var cam:Camera3D=scene.camera
		if cam==null: hide();return
		var idx:int=scene._body_index_by_uid(survivor_uid)
		var center:Vector3=scene.orbit_world(epoch_au) if idx<0 else scene.bodies_visual[idx].global_position
		# Over the exposure the initial contact follows the coalesced survivor.
		var world:=center+offset*(1.0-smoothstep(0.08,0.8,progress))
		if cam.is_position_behind(world):hide();return
		var p:=cam.unproject_position(world)
		var r:float=scene.visual_radius(idx) if idx>=0 else 0.0
		var px:=p.distance_to(cam.unproject_position(world+cam.global_basis.x*r))
		var diam:=clampf(2.55*px,100.0,270.0)
		size=Vector2.ONE*diam
		position=p-size*.5
		visible=cam.get_viewport().get_visible_rect().intersects(Rect2(position,size))
		(material as ShaderMaterial).set_shader_parameter("phase",progress)
