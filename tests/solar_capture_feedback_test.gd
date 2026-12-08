extends SceneTree
## Exercises the real chat command, live solver and transient, not a fabricated capture.
## Headless verifies event gating + cleanup. Native additionally takes identical-camera
## stills; pass -- --capture-output=/absolute/existing/directory to save them.
const Sim = preload("res://scripts/simulation.gd")
var failed := 0
var out := ""
var app
var frames := 0
func _initialize() -> void: run.call_deferred()
func check(label: String, passed: bool) -> void:
	print(("PASS " if passed else "FAIL ")+label)
	if not passed: failed += 1

func snap(label: String) -> Image:
	for i in 2:
		await RenderingServer.frame_post_draw
		frames += 1
	var image: Image = app.lab.get_viewport().get_texture().get_image()
	if not out.is_empty(): check("save "+label,image.save_png(out.path_join(label+".png")) == OK)
	return image

func marks() -> Array[Node]: return get_nodes_in_group(&"live_capture_marks")

func run() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--capture-output="): out=a.trim_prefix("--capture-output=")
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	app.set_physics_process(false)
	await process_frame
	app.local_command("/黑洞演示 确认")
	app.lab.skip_flight()
	app.transcript.hide()
	app.lab.set_process(false)
	app.lab.celestial.update(1.0)
	check("unconfirmed intersection/nearby orbit cannot activate capture light",marks().is_empty() and app.sim.events.is_empty())
	for i in 1440:
		app._physics_process(1.0/120.0)
		if not marks().is_empty(): break
	var nodes := marks()
	check("exactly one live capture stream and physical event",nodes.size()==1 and app.sim.events.size()==1 and app.sim.events[0].type=="capture" and app.sim.bodies.size()==2)
	if nodes.is_empty():
		quit(1)
		return
	var cue = nodes[0]
	cue.set_process(false)
	cue.set_phase(0.32)
	check("stream follows surviving compact mesh only and identifies accreted matter",cue.get_parent()==app.lab.bodies_visual[0] and cue.ink.get_shader_parameter("matter")==true)
	var native := DisplayServer.get_name() != "headless"
	if native:
		check("native Forward+ renderer", RenderingServer.get_current_rendering_method()=="forward_plus")
		if "--capture-sequence" in OS.get_cmdline_user_args() and not out.is_empty():
			for i in 28:
				cue.set_phase(float(i)/27.0)
				await snap("phase_%02d" % i)
			cue.set_phase(0.32)
		var on: Image = await snap("capture-wide-infall")
		cue.hide()
		var off: Image = await snap("capture-wide-same-camera-off")
		var n := 0
		for y in on.get_height():
			for x in on.get_width():
				var c:=on.get_pixel(x,y)
				var d:=off.get_pixel(x,y)
				if maxf(maxf(absf(c.r-d.r),absf(c.g-d.g)),absf(c.b-d.b))>0.05: n+=1
		check("visible photons differ in overview on/off: %d px" % n,n>=70)
		cue.set_phase(0.76)
		await snap("capture-wide-rim")
		app.local_command("/聚焦 演示黑洞")
		app.lab.skip_flight()
		app.transcript.hide()
		cue.set_phase(0.32)
		await snap("capture-close")
	var state: Dictionary = app.sim.snapshot()
	app.lab.update_visuals()
	check("viewing or revisiting same event cannot create a second stream or change simulation",marks().size()==1 and app.sim.snapshot()==state)
	cue.set_process(true)
	app.sim.paused=false
	for i in 36:
		if not is_instance_valid(cue) or cue.is_queued_for_deletion(): break
		cue._process(0.10)
	await process_frame
	check("infall faded without advancing physics or leaving a persistent marker",marks().is_empty() and app.sim.events.size()==1)
	app.lab.rebuild_visuals()
	app.lab.update_visuals()
	check("historical capture not replayed as a fresh one",marks().is_empty())
	app.local_command("/撤销")
	check("undo clears all effects and restores original system",marks().is_empty() and app.sim.events.is_empty())
	# Fast centre crossing the depicted disc but missing the physical horizon:
	# use the existing physics regression's offset and then sync the real renderer.
	app.local_command("/黑洞演示 确认")
	var hole: Dictionary = app.sim.bodies[0]
	var near_miss: Dictionary = app.sim.bodies[1]
	var rs := Sim.schwarzschild_radius_au(hole.m)
	near_miss.p=[-0.001,60.0*rs,0.0]
	near_miss.v=[9000.0,0.0,0.0]
	app.sim.bodies=[hole, near_miss]
	app.lab.rebuild_visuals()
	app.sim.step(3e-7)
	app.lab.update_visuals()
	check("off-axis flyby across the displayed ring: two bodies, no physical event, no optical stream", app.sim.bodies.size()==2 and not app.sim.paused and app.sim.events.is_empty() and marks().is_empty() and near_miss.p[0] > 0)
	print("CAPTURE_FEEDBACK failures=%d native_frames=%d" % [failed,frames])
	quit(1 if failed else 0)
