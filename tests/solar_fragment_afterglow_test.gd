extends SceneTree
const S = preload("res://scripts/simulation.gd")
var app
var failures := 0
var output_dir := ""
var lab
var fx
var drawn_frames := 0

func _initialize() -> void:
	run.call_deferred()

func ck(ok: bool, title: String, value=null) -> void:
	print(("PASS " if ok else "FAIL ") + title + " " + str(value))
	if not ok: failures += 1

func body(name_: String) -> Dictionary:
	for b in app.sim.bodies:
		if b.name==name_: return b
	return {}

func put(prop: String, value: Array) -> bool:
	return app.run_tool("modify_property",{"name":"地球","property":prop,"value":value},false).ok

func nodes() -> Array:
	return lab.find_children("FragmentAfterglow_*","",false,false).filter(func(n): return n.visible and not n.is_queued_for_deletion())

func snapshot_frame(tag: String) -> Image:
	await process_frame
	await RenderingServer.frame_post_draw
	drawn_frames += 1
	await process_frame
	await RenderingServer.frame_post_draw
	drawn_frames += 1
	var im: Image = app.viewport3d.get_texture().get_image()
	ck(not im.is_empty() and im.save_png(output_dir.path_join(tag+".png"))==OK,"native png "+tag)
	return im

func validate_pixels(off: Image, on: Image, center: Vector2, prefix: String) -> void:
	var warm := 0
	var changed := 0
	var max_delta := 0.0
	var outer := 0
	for y in range(maxi(0,roundi(center.y-225)),mini(on.get_height(),roundi(center.y+225))):
		for x in range(maxi(0,roundi(center.x-225)),mini(on.get_width(),roundi(center.x+225))):
			var prev := off.get_pixel(x,y)
			var delta := on.get_pixel(x,y)-prev
			if delta.r>0.15 and delta.r>delta.b+0.04:
				warm += 1
				if Vector2(x,y).distance_to(center)>12.0: outer += 1
			if delta.r>0.07: changed += 1
			max_delta=maxf(max_delta,delta.r)
	ck(warm>55 and outer>25 and max_delta>0.35,prefix+" textured warm ejecta visible without any text",{"warm":warm,"outer":outer,"increased":changed,"max_r_increase":max_delta,"center":center})

func run() -> void:
	output_dir=OS.get_environment("AFTERGLOW_SHOTS")
	if not output_dir.is_empty(): DirAccess.make_dir_recursive_absolute(output_dir)
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	app.set_physics_process(false)
	await process_frame
	lab=app.lab
	app.local_command("/暂停")
	app.local_command("/总览")
	lab.skip_flight()
	lab.update_camera()
	ck(lab.overview_composed and lab.flight_start_us<0,"original overview composed and fully settled")
	var mercury := body("水星")
	var earth := body("地球")
	var sum_r: float=earth.physical_radius+mercury.physical_radius
	var center: Array=mercury.p.duplicate()
	var fast: Array=mercury.v.duplicate()
	fast[0]=float(fast[0])+520.0
	# First arrange equal screen projection + real depth difference.
	var v: Vector3 = lab.camera.global_basis.z
	ck(put("position",[center[0]+v.x*3.0*sum_r,center[1]+v.y*3.0*sum_r,center[2]+v.z*3.0*sum_r]),"set physically separated projected overlap using actual tool")
	ck(nodes().is_empty() and app.sim.events.is_empty(),"paused projected overlap does not emit dust")
	app.local_command("/继续")
	app._physics_process(1e-6)
	ck(nodes().is_empty() and app.sim.events.is_empty(),"projected overlap remains negative after real solver runs")
	app.local_command("/暂停")
	center=body("水星").p.duplicate()
	ck(put("position",[center[0]-4.0*sum_r,center[1]+0.16*sum_r,center[2]]) and put("velocity",fast) and nodes().is_empty(),"set incoming Earth through actual position/velocity tools; no paused emission")
	var baseline: Dictionary=app.sim.snapshot()
	var model=S.new()
	model.restore(baseline)
	app.local_command("/继续")
	model.paused=false
	var dt: float=(10.0*sum_r/520.0)/app.SOLAR_YEARS_PER_SECOND
	model.step(dt*app.SOLAR_YEARS_PER_SECOND)
	app._physics_process(dt)
	var event: Dictionary={} if app.sim.events.is_empty() else app.sim.events.back()
	var expected: bool = event.get("type","")=="fragment" and event.get("fragment_details",[]).size()>=2
	ck(expected and nodes().size()==1,"ordinary solver path; one overlay only for real fragmentation",event.get("type",""))
	ck(app.sim.snapshot()==model.snapshot(),"same bodies, physical time, events, and data as solver without rendering")
	if not expected or nodes().is_empty():
		quit(1)
		return
	fx=nodes()[0]
	var snap: Dictionary=app.sim.snapshot()
	var p: Vector3=S.vector(event.contact_position)*lab.WORLD_PER_AU
	ck(fx.global_position.distance_to(p)<1e-7 and fx.samples>400,"dust anchored at recorded contact, assembled from real fragment families",{"particles":fx.samples})
	lab.update_visuals()
	ck(nodes().size()==1,"resynchronizing a committed event never replays it")
	fx.set_process(false)
	fx.present_at(fx.started+400000)
	ck(fx.visible and app.sim.snapshot()==snap,"optical time preserves exact physical state")
	if not output_dir.is_empty():
		lab.set_process(false)
		lab.edit_encounter.set_process(false)
		lab.edit_encounter.hide()
		fx.hide()
		var off := await snapshot_frame("overview-a-no-afterglow")
		fx.present_at(fx.started+400000)
		var on := await snapshot_frame("overview-b-afterglow-400ms")
		validate_pixels(off,on,lab.camera.unproject_position(p),"original overview")
		fx.present_at(fx.started+900000)
		await snapshot_frame("overview-c-afterglow-900ms")
		lab.release_view()
		lab.skip_flight()
		lab.target=p
		lab.distance=0.0060
		lab.azimuth=1.25
		lab.elevation=0.33
		lab.update_camera()
		fx.hide()
		off=await snapshot_frame("close-a-no-afterglow")
		fx.present_at(fx.started+400000)
		on=await snapshot_frame("close-b-afterglow-400ms")
		validate_pixels(off,on,lab.camera.unproject_position(p),"native near contact")
		fx.present_at(fx.started+900000)
		await snapshot_frame("close-c-afterglow-900ms")
		ck(drawn_frames==12,"completed six independently drawn phase images",drawn_frames)
	fx.present_at(fx.started+2500000)
	ck(nodes().is_empty() and app.sim.snapshot()==snap,"finite lifetime and no model mutation")
	lab._reset_impacts()
	lab.update_visuals()
	ck(nodes().is_empty(),"history restoration has no phantom afterglow")
	var module = fx.get_script()
	for i in 10:
		var test_event := event.duplicate(true)
		test_event.event_id=int(event.event_id)+100+i
		module.show_event(lab,test_event,Time.get_ticks_usec())
	ck(nodes().size()==module.MAX_ACTIVE,"stress fixture: hard cap on active GPU effects",nodes().size())
	lab._reset_impacts()
	ck(nodes().is_empty() and app.sim.snapshot()==snap,"clearing visual instances leaves physical snapshot exact")
	app.queue_free()
	await process_frame
	quit(1 if failures else 0)
