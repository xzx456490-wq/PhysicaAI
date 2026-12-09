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
	# Isolate the two participants; a third planet projected onto them could
	# legitimately produce a second event under the all-pairs rule.
	app.sim.bodies=[earth.duplicate(true),mercury.duplicate(true)]
	app.sim.rebaseline();lab.setup();lab.update_visuals();app._seed_disc_contacts()
	var span: float = mercury.physical_radius + earth.physical_radius
	var m := S.vector(mercury.p)
	var depth: Vector3 = Vector3(0,0,1)
	pose(lab.orbit_world(mercury.p),depth,1.65)
	app._seed_disc_contacts()
	check(arrange(mercury.p.map(func(x): return float(x)),mercury.v)==false,"identical centers remain rejected")
	var real_gap_au := 59000.0/149597870.7
	var x := m+depth*(span+real_gap_au)
	var near_px:Vector2=lab.camera.unproject_position(lab.orbit_world([m.x,m.y,m.z]))
	var moved_px:Vector2=lab.camera.unproject_position(lab.orbit_world([x.x,x.y,x.z]))
	var mass_sum:float=float(earth.m)+float(mercury.m)
	check(near_px.distance_to(moved_px)<.5 and absf((m.distance_to(x)-span)*149597870.7-59000.)<6., "separate real surfaces project to one point",[near_px,moved_px])
	check(arrange([x.x,x.y,x.z],mercury.v),"apply visible projection edit through real batch tool")
	var events:Array=app.sim.events
	var matches:bool=events.size()==1 and events[0].type=="merge" and events[0].get("cause")=="display_disc_contact" and not events[0].has("fragment_uids")
	check(matches and app.sim.bodies.size()==1 and lab.impact_effects.size()==1,"first visible projected overlap in a paused edit coalesces once, flashes and makes no fragments",events.size())
	if not matches or lab.impact_effects.is_empty(): quit(1);return
	var event:Dictionary=events[0]
	# An independent offline physical integration at that very same gap must
	# not spuriously report an overlap; display settlement is a sandbox rule.
	var control:=S.new()
	var left:Dictionary=earth.duplicate(true);var right:Dictionary=mercury.duplicate(true)
	control.reset("orbit");control.bodies=[left,right]
	left.p=[x.x,x.y,x.z];left.v=right.v.duplicate();control.rebaseline();control.step(1e-8)
	check(control.bodies.size()==2 and control.events.is_empty(),"offline physical bodies remain separate at the measured 59000 km gap")
	var slot: int = lab._body_index_by_uid(int(event.survivor_uid))
	check(slot>=0 and absf(float(app.sim.bodies[slot].m)-mass_sum)<1e-16,"all incoming mass is in the one surviving body")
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
