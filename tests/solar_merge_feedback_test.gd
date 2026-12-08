extends SceneTree
## Actual application, lower-chat operations and solver, optional native A/B.
const S = preload("res://scripts/simulation.gd")
var app
var lab
var failures := 0
var out := OS.get_environment("PHYSICA_MERGE_SHOTS")

func _initialize() -> void: run.call_deferred()

func check(ok: bool, label: String, value = null) -> void:
	if not ok: failures += 1
	print(("PASS " if ok else "FAIL ")+label+" "+JSON.stringify(value))

func id(label: String) -> int:
	for i in app.sim.bodies.size():
		if app.sim.bodies[i].name == label: return i
	return -1

func arrange(earth: Array, v: Array) -> bool:
	return app.run_tool("apply_scene_edits",{"edits":[
		{"tool":"modify_property","arguments":{"name":"地球","property":"position","value":earth}},
		{"tool":"modify_property","arguments":{"name":"地球","property":"velocity","value":v}}
	]},false).ok

func pose(p: Vector3, bearing: Vector3, d: float) -> void:
	lab.release_view()
	lab.target = p
	lab.distance = d
	lab.azimuth = atan2(bearing.x,bearing.z)
	lab.elevation = asin(clampf(bearing.y,-0.94,0.94))
	lab.update_camera()

func shot(name_: String) -> Image:
	app.transcript.hide()
	app.prompt_box.release_focus()
	for i in 3: await RenderingServer.frame_post_draw
	var im := root.get_texture().get_image()
	check(not im.is_empty() and im.save_png(out.path_join(name_+".png"))==OK,"native frame "+name_)
	return im

func run() -> void:
	if not out.is_empty() and (DisplayServer.get_name()=="headless" or RenderingServer.get_current_rendering_method()!="forward_plus" or not DirAccess.dir_exists_absolute(out)):
		push_error("PHYSICA_MERGE_SHOTS requires an existing directory with native Forward+.")
		quit(2); return
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	app.set_physics_process(false)
	await process_frame
	lab = app.lab
	app.submit_chat("/暂停")
	lab.skip_flight()
	var mercury: Dictionary = app.sim.bodies[id("水星")]
	var earth: Dictionary = app.sim.bodies[id("地球")]
	var span: float = mercury.physical_radius + earth.physical_radius
	var m := S.vector(mercury.p)
	var depth: Vector3 = Vector3(0,0,1)
	pose(m*5.0,depth,0.007)
	check(arrange(mercury.p.map(func(x): return float(x)),mercury.v)==false,"identical centers remain rejected")
	var real_gap_au := 59000.0/149597870.7
	var x := m+depth*(span+real_gap_au)
	check(arrange([x.x,x.y,x.z],mercury.v),"apply actual location and velocity together")
	var screen_a: Vector2 = lab.camera.unproject_position(lab.bodies_visual[id("水星")].global_position)
	var screen_b: Vector2 = lab.camera.unproject_position(lab.bodies_visual[id("地球")].global_position)
	app.submit_chat("/继续")
	app._physics_process(1e-6)
	check(screen_a.distance_to(screen_b)<0.5 and app.sim.events.is_empty() and lab.impact_effects.is_empty(),"same screen coordinates and 59000 km behind do not touch or flash",screen_a.distance_to(screen_b))
	app.submit_chat("/暂停")
	mercury = app.sim.bodies[id("水星")]
	var incoming: Array = mercury.v.duplicate()
	incoming[0] = float(incoming[0])+520.0
	var start := S.vector(mercury.p)-Vector3.RIGHT*float(span)*4.0
	check(arrange([start.x,start.y,start.z],incoming) and lab.impact_effects.is_empty(),"paused setup doesn't fabricate a collision cue")
	var control := S.new()
	control.restore(app.sim.snapshot())
	var dt: float = (10.0*span/520.0)/app.SOLAR_YEARS_PER_SECOND
	app.submit_chat("/继续")
	control.paused = false
	control.capture_collision_frames = true
	control.step(dt*app.SOLAR_YEARS_PER_SECOND)
	app._physics_process(dt)
	var events: Array = app.sim.events
	var matches: bool = events.size()==1 and events[0].type=="merge" and not events[0].has("fragment_uids")
	check(matches and app.sim.bodies.size()==9 and lab.impact_effects.size()==1,"actual high-speed sweep combines two planets, one pulse, and no fragments",events.size())
	if not matches or lab.impact_effects.is_empty():
		quit(1); return
	check(app.sim.snapshot()==control.snapshot(),"visual presentation does not affect the solver")
	var event: Dictionary = events[0]
	var slot: int = lab._body_index_by_uid(int(event.survivor_uid))
	check(slot>=0 and absf(float(app.sim.bodies[slot].m)-(float(mercury.m)+float(earth.m)))<1e-16,"all incoming mass is in the one surviving body")
	check(lab.find_children("FragmentAfterglow*","",true,false).is_empty() and lab.find_children("EjectaGrains*","",true,false).is_empty() and lab.find_children("DustCloud*","",true,false).is_empty(),"no ordinary-collision powder or afterglow node")
	var recorded: Dictionary = app.sim.snapshot()
	lab.set_process(false)
	var pulse: Dictionary = lab.impact_effects[0]
	var normal: Vector3 = pulse.normal
	pose(lab.bodies_visual[slot].position,normal,maxf(0.001,lab.visual_radius(slot)*4.6))
	lab._update_impacts(int(pulse.start_us)+50000)
	if not out.is_empty():
		var changed := 0
		var frame_on: Image = await shot("true-merge-local-flash")
		pulse.node.hide()
		var frame_off: Image = await shot("same-camera-flash-off")
		for y in range(60,frame_on.get_height()-140):
			for x_ in range(60,frame_on.get_width()-60):
				if frame_on.get_pixel(x_,y).r-frame_off.get_pixel(x_,y).r>0.12: changed += 1
		check(changed>22,"contact flash is visible on native pixels without an event log",changed)
	lab._update_impacts(int(pulse.start_us)+900000)
	check(lab.impact_effects.is_empty() and app.sim.snapshot()==recorded,"optical pulse ends without advancing or replaying the event")
	app.submit_chat("/撤销")
	check(lab.impact_effects.is_empty() and app.sim.events.is_empty(),"undo clears the event and the pulse")
	quit(1 if failures else 0)
