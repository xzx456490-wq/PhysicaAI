extends SceneTree
## The test steers through actual viewport mouse/pan events without selecting Earth
## or Moon. PHYSICA_LUNAR_APPROACH_SHOTS adds raw native framebuffer evidence.
var app
var lab
var camera: Camera3D
var ids := Vector2i(-1,-1)
var failures := 0
var out := OS.get_environment("PHYSICA_LUNAR_APPROACH_SHOTS")
var baseline := OS.get_environment("PHYSICA_LUNAR_BASELINE")=="1"

func _initialize() -> void: call_deferred("run")

func check(label: String, ok: bool, details = null) -> void:
	print(("PASS " if ok else "FAIL ") + label + " " + JSON.stringify(details))
	if not ok: failures += 1

func view_motion(mask: int, relative: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.button_mask = mask
	event.relative = relative
	app.viewport_box.gui_input.emit(event)

func orbit_to(azimuth: float, elevation: float) -> void:
	var before: Vector2 = lab.shown_angles
	view_motion(MOUSE_BUTTON_MASK_RIGHT,Vector2(-angle_difference(before.x,azimuth)/0.008,(elevation-before.y)/0.008))

# Pan translates the free pivot in its viewing plane. Before retargeting,
# rotate the current orbit until the true body lies on that plane, then pan
# it to the centre. All motion still uses the app's mouse events.
func bring_to_pivot(body: int) -> void:
	var pivot: Vector3 = lab.shown_pivot
	var target_: Vector3 = lab.bodies_visual[body].global_position
	var delta := target_-pivot
	if delta.length()<0.00001: return
	var broadside := Vector3(-delta.z,0.0,delta.x).normalized()
	if broadside.length_squared()<0.5: broadside=Vector3.RIGHT
	if broadside.dot(camera.global_basis.z)<0.0: broadside=-broadside
	orbit_to(atan2(broadside.x,broadside.z),0.0)
	center_by_pan(body)

func center_by_pan(body: int) -> void:
	for i in 5:
		var p: Vector3 = lab.bodies_visual[body].global_position
		var vp := camera.get_viewport().get_visible_rect()
		if camera.is_position_behind(p): return
		var delta := camera.unproject_position(lab.shown_pivot) - camera.unproject_position(p)
		if delta.length()<0.15: break
		var depth := maxf(0.00001,-camera.to_local(p).z)
		var wpp := 2.0*depth*tan(deg_to_rad(camera.fov*0.5))/vp.size.y
		view_motion(MOUSE_BUTTON_MASK_MIDDLE,delta*wpp/maxf(lab.distance*0.0015,1e-9))

func wheel_toward(body: int, limit: float) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_WHEEL_UP
	event.factor = 1.0
	event.pressed = true
	for i in 100:
		var p: Vector3 = lab.bodies_visual[body].global_position
		if camera.global_position.distance_to(p)<=limit: return
		center_by_pan(body)
		event.position = camera.unproject_position(p)
		app.viewport_box.gui_input.emit(event)
	center_by_pan(body)

func measurement() -> Dictionary:
	var ep: Vector3 = lab.bodies_visual[ids.x].global_position
	var mp: Vector3 = lab.bodies_visual[ids.y].global_position
	var earth := camera.unproject_position(ep)
	var moon := camera.unproject_position(mp)
	var r1: float = lab.visual_radius(ids.x)
	var r2: float = lab.visual_radius(ids.y)
	var px1 := earth.distance_to(camera.unproject_position(ep+camera.global_basis.x*r1))
	var px2 := moon.distance_to(camera.unproject_position(mp+camera.global_basis.x*r2))
	return {"camera_earth":camera.global_position.distance_to(ep),"camera_moon":camera.global_position.distance_to(mp),
		"earth_px":2.0*px1,"moon_px":2.0*px2,"earth_vis":not camera.is_position_behind(ep),
		"moon_vis":lab.bodies_visual[ids.y].visible and camera.get_viewport().get_visible_rect().grow(-px2).has_point(moon) and not camera.is_position_behind(mp),
		"world_gap":ep.distance_to(mp)-1.032*r1-r2,"screen_gap":earth.distance_to(moon)-px1-px2,
		"no_target":lab.focus_id<0 and not lab.earth_moon_composed and lab.pair_mode.is_empty()}

func capture(label: String) -> void:
	if out.is_empty(): return
	app.transcript.hide()
	app.prompt_box.release_focus()
	await RenderingServer.frame_post_draw
	var start := Time.get_ticks_usec()
	for i in 4: await RenderingServer.frame_post_draw
	var dt := float(Time.get_ticks_usec()-start)/1e6
	var im := root.get_texture().get_image()
	check("native " + label, not im.is_empty() and im.save_png(out.path_join(label+".png"))==OK,
		{"resolution":str(im.get_size()), "elapsed":dt, "drawn_frames":4, "renderer":RenderingServer.get_video_adapter_name()})

func run() -> void:
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	app.run_tool("set_paused",{"paused":true},false)
	lab = app.lab
	camera = lab.camera
	# First actual pan interrupts the theatrical startup flight.
	view_motion(MOUSE_BUTTON_MASK_MIDDLE, Vector2(0.001,0.0))
	ids = lab._earth_moon_ids()
	var frozen: Dictionary = app.sim.snapshot()
	var earth: Vector3 = lab.bodies_visual[ids.x].global_position
	var moon: Vector3 = lab.bodies_visual[ids.y].global_position
	var offset: Vector3 = earth.direction_to(moon)
	# Steer from the default overlook to a sunlit broadside, not a physical
	# occultation. This right-drag neither aims at nor selects a body.
	var tangent := Vector3(-offset.z,0.0,offset.x).normalized()
	if tangent.dot(lab.celestial.sun_direction(lab.bodies_visual[ids.y]))<0.0: tangent=-tangent
	var az := atan2(tangent.x,tangent.z)
	bring_to_pivot(ids.x)
	orbit_to(az,0.12)
	center_by_pan(ids.x)
	wheel_toward(ids.x,0.50)
	var handoff := measurement()
	check("manual approach retains exact camera control/no selection",handoff.no_target)
	if baseline:
		check("baseline: enlarged Earth still suppresses the lunar mesh at the same point",not handoff.moon_vis and handoff.moon_px==0.0,handoff)
	else:
		check("Moon becomes readable before system-map Earth obscures it",handoff.moon_vis and handoff.moon_px>4.0 and handoff.world_gap>0 and handoff.screen_gap>0,handoff)
	await capture("free-approach-handoff")
	wheel_toward(ids.x,0.07)
	var pair := measurement()
	check("manual wheel plus pan frame both real bodies",pair.no_target and pair.earth_vis and pair.moon_vis and pair.moon_px>23.0 and pair.screen_gap>4.0 and pair.world_gap>0,pair)
	await capture("free-earth-moon-close")
	bring_to_pivot(ids.y)
	orbit_to(az,0.12)
	center_by_pan(ids.y)
	wheel_toward(ids.y,0.006)
	var surface := measurement()
	check("manual approach renders lunar surface widely without focusing",surface.moon_vis and surface.moon_px>230.0 and surface.no_target,surface)
	var m: ShaderMaterial = lab.bodies_visual[ids.y].material_override
	if not baseline:
		var albedo = m.get_shader_parameter("albedo_map")
		var lola = m.get_shader_parameter("height_map")
		check("Moon uses high-resolution measurement textures",albedo is Texture2D and albedo.get_width()==2048 and lola is Texture2D and lola.get_width()==1024)
	check("actual camera and lunar depiction never write simulation state",frozen==app.sim.snapshot())
	await capture("free-lunar-surface")
	quit(1 if failures else 0)
