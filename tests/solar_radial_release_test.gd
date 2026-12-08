extends SceneTree
const S = preload("res://scripts/simulation.gd")
var app
var failures := 0
var results: Array = []
var out := "res://records/local-sun-capture-fix"
var native := false
var draw_times: Array = []

func _initialize(): run.call_deferred()

func ck(label: String, ok: bool, data = null) -> void:
	if not ok: failures += 1
	results.append({"check":label,"passed":ok,"data":data})
	print(("PASS " if ok else "FAIL ")+label+" "+str(data))

func make_seed() -> Dictionary:
	var custom := OS.get_environment("PHYSICA_INFALL_SNAPSHOT")
	if not custom.is_empty():
		return JSON.parse_string(FileAccess.get_file_as_string(custom))
	var sim := S.new()
	sim.reset()
	var star := S.body("太阳",1.0,[0.25,0.,0.],[0.,25.,0.],0.24)
	star.merge({"uid":0,"kind":"star","physical_radius":695700.0/149597870.7})
	var hole := S.body("黑洞",10.0,[0.,0.,0.],[0.,0.,0.],0.14)
	hole.merge({"uid":10,"kind":"black_hole","physical_radius":S.schwarzschild_radius_au(10.)})
	sim.bodies=[star,hole]
	sim.rebaseline()
	sim.paused=true
	return sim.snapshot()

func cmd(text: String) -> void:
	app.local_command(text)
	app.prompt_box.release_focus()

func shot(label: String) -> void:
	if not native: return
	for i in 3: await RenderingServer.frame_post_draw
	var im: Image = root.get_texture().get_image()
	ck("native screenshot "+label,not im.is_empty() and im.save_png(out.path_join(label+".png"))==OK)

func run() -> void:
	native = OS.get_environment("PHYSICA_INFALL_NATIVE")=="1"
	if native and (DisplayServer.get_name()=="headless" or RenderingServer.get_current_rendering_method()!="forward_plus"):
		push_error("Native Forward+ required");quit(2);return
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	app.set_physics_process(false)
	await process_frame
	app.sim.restore(make_seed())
	app.sim.paused=true
	app.lab.setup()
	app.reset_solar_notices()
	cmd("/同框 太阳 黑洞")
	cmd("/跳过")
	app.lab.edit_encounter.refresh(true)
	app.refresh_encounter_hint()
	app.refresh_chat_actions()
	ck("paused pair offers a labelled velocity edit inside bottom chat",app.actions.get_parsed_text().contains("落入准备（改速度）"))
	cmd("/黑洞状态 黑洞")
	ck("status explains actual separation and offers an explicit edit",app.transcript.get_parsed_text().contains("双方真实外层还相隔") and app.transcript.get_parsed_text().contains("/落入 太阳 黑洞"))
	await shot("01-before-real-separation")
	var original: Dictionary=app.sim.snapshot()
	var n: int=app.undo_stack.size()
	cmd("/落入 不存在 黑洞")
	ck("unknown target leaves model and undo unchanged",app.sim.snapshot()==original and app.undo_stack.size()==n)
	cmd("/落入 黑洞 太阳")
	ck("reversed kinds are rejected without mutation",app.sim.snapshot()==original and app.undo_stack.size()==n)
	app.ai.busy=true
	cmd("/落入 太阳 黑洞")
	app.ai.busy=false
	ck("active model request blocks local edit",app.sim.snapshot()==original and app.undo_stack.size()==n)
	app.replay_source=S.new()
	cmd("/落入 太阳 黑洞")
	app.replay_source=null
	ck("replay remains read-only",app.sim.snapshot()==original and app.undo_stack.size()==n)
	cmd("/落入 太阳 黑洞")
	var sun: Dictionary=app.sim.bodies[0]
	var hole: Dictionary={}
	for b in app.sim.bodies:
		if b.name=="黑洞":hole=b
	var momentum_error:=0.0
	for k in 3:
		var old_p:=0.0;var new_p:=0.0
		for b in original.bodies: old_p+=float(b.m)*float(b.v[k])
		for b in app.sim.bodies: new_p+=float(b.m)*float(b.v[k])
		momentum_error=maxf(momentum_error,absf(new_p-old_p))
	var fixed:=true
	for i in original.bodies.size():
		for key in ["uid","p","m","physical_radius","radius"]:
			fixed=fixed and app.sim.bodies[i][key]==original.bodies[i][key]
	ck("only velocities change; no movement, event, time, radius or mass fiction",fixed and app.sim.time==original.time and app.sim.paused and app.sim.events==original.events)
	ck("relative velocity zero with conserved total linear momentum",sun.v==hole.v and momentum_error<1e-10,momentum_error)
	ck("both edits share validated tool route and one undo",app.undo_stack.size()==n+1 and app.router.audit[-1].tool=="apply_scene_edits" and app.router.audit[-1].ok)
	ck("explanation labels changed initial energy and keeps paused state",app.transcript.get_parsed_text().contains("相对轨道动能") and app.transcript.get_parsed_text().contains("仍处于暂停"))
	await shot("02-prepared-new-initial-state")
	cmd("/撤销")
	ck("one undo restores exact starting model",app.sim.snapshot()==original and app.undo_stack.size()==n)
	app.lab.edit_encounter.refresh(true)
	app._on_chat_action("/落入")
	ck("bottom-chat action performs the same validated edit",app.undo_stack.size()==n+1 and app.sim.bodies[0].v==app.sim.bodies[app.Router.lookup_name(app.sim.bodies,"黑洞")].v)
	var hole_uid: int=hole.uid
	var initial_mass: float=hole.m+sun.m
	var split_id := -1
	var captured := 0
	var ticks := 0
	# Exercise the actual application's live clock; stop after measured captures.
	app.sim.paused=false
	for i in 7200:
		app._physics_process(1./120.)
		ticks+=1
		for e in app.sim.events:
			if e.get("removed_uid")==0 and e.get("cause")=="tidal_disruption":split_id=int(e.event_id)
		captured=0
		for e in app.sim.events:
			if e.type=="capture" and split_id in e.get("parent_event_ids",[]):captured+=1
		if captured==2 or app.sim.paused:break
		if native: await RenderingServer.frame_post_draw
	var survivor: Dictionary={}
	for b in app.sim.bodies:
		if b.uid==hole_uid:survivor=b
	ck("actual live solver tidally splits Sun then captures both real parcels",split_id>=0 and captured==2 and not app.sim.paused,{"ticks":ticks,"split":split_id,"captures":captured,"issue":app.sim.step_issue,"elapsed_days":(app.sim.time-original.time)*365.25})
	ck("black-hole mass gains exactly original Sun; state remains save-valid",not survivor.is_empty() and absf(float(survivor.m)-initial_mass)<1e-10 and app.Storage.validate(app.sim.snapshot()).is_empty(),survivor.get("m"))
	ck("actual capture notice includes measured mass",app.transcript.get_parsed_text().contains("吞入") and app.transcript.get_parsed_text().contains("黑洞现为"))
	cmd("/暂停")
	cmd("/聚焦 黑洞")
	cmd("/跳过")
	await shot("03-real-capture-result")
	var rendering: Dictionary={}
	if native:
		var previous := Time.get_ticks_usec()
		for i in 120:
			await RenderingServer.frame_post_draw
			var now:=Time.get_ticks_usec()
			if i>0:draw_times.append((now-previous)/1000.)
			previous=now
		var total:=0.0
		for ms in draw_times:total+=ms
		draw_times.sort()
		rendering={"driver":RenderingServer.get_current_rendering_driver_name(),"method":RenderingServer.get_current_rendering_method(),"gpu":RenderingServer.get_video_adapter_name(),"viewport":str(app.viewport3d.size),"draw_intervals":draw_times.size(),"mean_fps":1000.*draw_times.size()/total,"p95_ms":draw_times[int(draw_times.size()*.95)],"note":"Short paused post-capture scene; not full-workload or sustained benchmark"}
		ck("actual local Metal completed-draw measurement",rendering.driver=="metal" and rendering.method=="forward_plus",rendering)
	app.Storage.write_json(out.path_join("native-results.json" if native else "command-results.json"),{"checks":results,"failures":failures,"rendering":rendering})
	print("SOLAR_RADIAL_RELEASE_FAILURES=",failures)
	quit(1 if failures else 0)
