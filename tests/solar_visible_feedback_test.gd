extends SceneTree
# Native Forward+ frames are optional; all contact classification/negative
# controls also run headless. Starting states are real solver bodies, never
# injected events. The fixture advances normal _physics_process.
const Sim = preload("res://scripts/simulation.gd")
var app
var failures := 0
var out := ""
var baseline := false

func _initialize() -> void:
	call_deferred("run")

func ck(ok: bool, label: String, detail = null) -> void:
	if not ok: failures += 1
	print(("PASS " if ok else "FAIL ")+label+" "+str(detail))

func shot(label: String) -> void:
	if out.is_empty(): return
	app.transcript.hide()
	app.prompt_box.release_focus()
	var before := Engine.get_frames_drawn()
	for i in 4: await RenderingServer.frame_post_draw
	var drawn := Engine.get_frames_drawn()-before
	var pic := root.get_texture().get_image()
	ck(drawn >= 3 and pic != null and not pic.is_empty() and pic.save_png(out.path_join(label+".png"))==OK,
		"native "+label, {"drawn":drawn,"gpu":RenderingServer.get_video_adapter_name()})

func body(label: String, uid_: int, kind: String, mass: float, r: float, p: Array, v: Array) -> Dictionary:
	var b := Sim.body(label,mass,p,v,0.14 if kind=="black_hole" else (0.3168 if kind=="star" else 0.085))
	b.merge({"uid":uid_,"kind":kind,"physical_radius":r},true)
	return b

func install(conditions: Array) -> void:
	app.create_experiment("orbit")
	app.sim.bodies.clear()
	for seeded in conditions:
		var b: Dictionary = seeded.duplicate(true)
		b.uid = app.sim.allocate_uid()
		app.sim.bodies.append(b)
	app.sim.rebaseline()
	app.lab.setup()
	app.lab.update_visuals()
	app.lab.skip_flight()
	app.lab.update_camera()
	app.sim.paused = true

func integrate(frames: int, step: float, stop_on_contact := true) -> void:
	app.sim.paused = false
	for _i in frames:
		app._physics_process(step)
		if app.sim.paused or (stop_on_contact and not app.sim.events.is_empty()): break
	app.sim.paused = true

func named(group: String) -> Array[Node]:
	return app.lab.find_children(group, "", true, false).filter(func(n): return not n.is_queued_for_deletion())

func aim(body_id: int, azimuth: float, elevation: float, distance: float = -1.0) -> void:
	app.lab.focus_body(body_id)
	app.lab.azimuth = azimuth
	app.lab.elevation = elevation
	if distance > 0.0: app.lab.distance = distance
	app.lab.skip_flight()
	app.lab.update_camera()

func black_hole() -> void:
	app.local_command("/黑洞演示 确认")
	app.lab.skip_flight()
	app.lab.update_camera()
	app.sim.paused = true
	await shot("capture_before_demo")
	integrate(1440, 1.0/120.0)
	var e: Dictionary = app.sim.events[0] if app.sim.events.size()==1 else {}
	ck(e.get("type")=="capture" and e.get("removed")=="直落质点" and app.sim.bodies.size()==2 and app.sim.bodies[-1].name=="绕行行星", "live black-hole capture, tangential companion survives", e.get("time",0.0))
	var fx := named("CaptureInfall*")
	ck(fx.is_empty() == baseline, "new event creates non-history capture feedback", fx.size())
	var frozen: Dictionary = app.sim.snapshot()
	app.lab.set_process(false)
	app.lab.celestial.update(1.5)
	for n in fx:
		if n.has_method("set_phase"):
			n.set_process(false)
			n.set_phase(0.32)
	await shot("capture_live_demo")
	aim(0, 0.56, 0.13)
	for n in fx:
		if n.has_method("set_phase"): n.set_phase(0.32)
	await shot("capture_live_close")
	if not fx.is_empty():
		for n in fx:
			if n.has_method("set_phase"): n.set_phase(0.64)
		await shot("capture_late_close")
		for n in fx: n.hide()
		await shot("capture_same_camera_effect_off")
	ck(app.sim.snapshot()==frozen,"render and focus after capture do not mutate the solver")
	app.local_command("/撤销")
	await process_frame
	ck(named("CaptureInfall*").is_empty(),"undo removes live capture presentation")

	var rs := Sim.schwarzschild_radius_au(10.0)
	# 0.06 AU is just outside the 0.056 AU black ball (draw 0.14). The old
	# 60*Rs offset (1.8e-5 AU) is deep inside the ball under the new rule.
	install([body("黑洞", 1, "black_hole", 10., rs, [0.,0.,0.], [0.,0.,0.]),
		body("擦过质点",2,"body",3e-6,0.0,[-0.001,0.06,0.],[9000.,0.,0.]) ])
	aim(0,0.63,0.13)
	integrate(1,3e-7/app.SOLAR_YEARS_PER_SECOND)
	ck(app.sim.events.is_empty() and app.sim.bodies.size()==2 and named("CaptureInfall*").is_empty(), "fast pass just outside the black ball must not show a capture")
	await shot("capture_negative_flyby")

func stellar_collision() -> void:
	var sr := 695700.0/149597870.7
	var er := 6371.0084/149597870.7
	install([body("验证太阳",1,"star",1.0,sr,[0.,0.,0.],[0.,0.,0.]),
		body("来袭行星",2,"planet",3e-6,er,[0.020,0.,0.],[-40.,0.,0.])])
	aim(0,PI*0.47,0.32)
	await shot("star_before")
	integrate(240,1.0/120.0)
	var e: Dictionary = app.sim.events[0] if app.sim.events.size()==1 else {}
	ck(e.get("type")=="merge" and e.get("survivor")=="验证太阳" and e.get("removed")=="来袭行星" and app.sim.bodies.size()==1,
		"real stellar impact preserves star and consumes incoming planet without invented fragmentation", {"event":e.get("type"), "m":app.sim.bodies[0].m})
	var fx := named("StellarContact_*")
	ck(fx.is_empty()==baseline,"real star contact has a visible presentation node",fx.size())
	if not baseline:
		ck(app.lab.camera.global_position.distance_to(app.lab.bodies_visual[0].global_position)
			> app.lab.visual_radius(0)+app.lab.camera.near and app.lab.focus_id==0,
			"post-impact camera no longer stranded inside rebounding display shell")
	var frozen: Dictionary = app.sim.snapshot()
	app.lab.set_process(false)
	app.lab.celestial.update(1.5)
	for n in fx:
		if n.has_method("present_at"):
			n.set_process(false)
			n.present_at(n.born+800000)
	await shot("star_after_visible")
	if not fx.is_empty():
		for n in fx:
			if n.has_method("present_at"): n.present_at(n.born+1750000)
		await shot("star_after_late")
		for n in fx: n.hide()
		await shot("star_same_camera_effect_off")
		for n in fx: n.show()
	aim(0,1.52+PI,0.32)
	for n in fx:
		if n.has_method("present_at"): n.present_at(n.born+800000)
	await shot("star_after_behind")
	ck(app.sim.snapshot()==frozen,"render, rotate toward rear of star: solver unchanged")
	install([body("验证太阳",1,"star",1.0,sr,[0.,0.,0.],[0.,0.,0.]),
		body("擦太阳外层",2,"planet",3e-6,er,[0.020,0.009,0.],[-45.,0.,0.])])
	integrate(160,0.0002, false)
	ck(app.sim.events.is_empty() and app.sim.bodies.size()==2 and named("StellarContact_*").is_empty(),
		"miss at projected stellar glow must not show a stellar impact",app.sim.step_issue)
	await shot("star_negative_flyby")

func run() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--feedback-output="): out = arg.trim_prefix("--feedback-output=")
		if arg == "--feedback-baseline": baseline = true
	if not out.is_empty() and (not out.is_absolute_path() or not DirAccess.dir_exists_absolute(out) or DisplayServer.get_name()=="headless" or RenderingServer.get_current_rendering_method()!="forward_plus"):
		push_error("Native Forward+ and an already-existing output directory are required")
		quit(2)
		return
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	app.set_physics_process(false)
	await process_frame
	app.sim.paused = true
	app.local_command("/总览")
	app.lab.skip_flight()
	app.lab.update_camera()
	await shot("overview_moon")
	if not out.is_empty() and not baseline:
		# Draw only actual integrated path samples, then use the real /总览.
		integrate(124,1.0,false)
		app.local_command("/总览")
		app.lab.skip_flight()
		app.lab.update_camera()
		await shot("overview_moon_live_paths")
		app.create_experiment("orbit")
		app.sim.paused = true
	app.local_command("/地月")
	app.lab.skip_flight()
	app.lab.update_camera()
	await shot("local_earth_moon")
	await black_hole()
	await stellar_collision()
	quit(1 if failures else 0)
