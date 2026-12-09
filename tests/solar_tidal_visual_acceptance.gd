extends SceneTree
# Integration of solver -> event -> 3-D cue, plus a distinct physical
# capture control. Optional native images: PHYSICA_TIDAL_SHOTS=/output/dir
const S = preload("res://scripts/simulation.gd")
const Storage = preload("res://scripts/storage.gd")
const M := 1.66012e-7 # Mercury in solar masses
const R := 2439.7 / 149597870.7
const HOLE := 10.0
var failures := 0
var app
var out := OS.get_environment("PHYSICA_TIDAL_SHOTS")
var draws := 0
var anchor_au := float(OS.get_environment("PHYSICA_TIDAL_AT_AU"))

func _initialize(): run.call_deferred()

func ck(ok: bool, desc: String, info = null):
	if not ok: failures += 1
	print(("PASS " if ok else "FAIL ")+desc+" "+str(info))

func fixture(distance: float, tangent: float) -> void:
	app.create_experiment("orbit")
	app.sim.bodies.clear()
	# Small draw radius (0.0001): the black ball (4e-5 AU) stays smaller than
	# Rt (0.0064 AU) so the 0.01 AU passes and the 0.001 AU release can still
	# disrupt first. With the default draw (0.14 -> ball 0.056 AU) every
	# fixture below would be captured by the ball before reaching Rt.
	var bh := S.body("潮汐验收黑洞",HOLE,[anchor_au,0.,0.],[0.,0.,0.],0.0001)
	bh.merge({"kind":"black_hole","physical_radius":S.schwarzschild_radius_au(HOLE),"uid":app.sim.allocate_uid()})
	var p := S.body("水星类天体",M,[anchor_au+distance,0.0,0.0],[0.0,0.0,tangent],0.085)
	p.merge({"kind":"planet","physical_radius":R,"uid":app.sim.allocate_uid()})
	app.sim.bodies.append(bh)
	app.sim.bodies.append(p)
	app.sim.rebaseline()
	app.sim.paused = true
	app.lab.setup()
	app.lab.update_visuals()
	if absf(anchor_au)>=1.0:
		# The model can be anywhere. Move the actual camera to the fixture
		# before testing whether an optical event is visible in that frame.
		app.submit_chat("/聚焦 潮汐验收黑洞")
		app.lab.distance = 0.034
	app.lab.skip_flight()
	app.lab.update_camera()

func integrate(seconds_model: float, step_count: int) -> void:
	app.sim.paused=false
	for _i in step_count:
		app._physics_process(seconds_model/step_count/app.SOLAR_YEARS_PER_SECOND)
		if app.sim.paused: break
	app.sim.paused=true

func active(pattern: String) -> Array:
	return app.lab.find_children(pattern,"",true,false).filter(func(n): return not n.is_queued_for_deletion() and n.visible)

func do_shot(label: String) -> Image:
	if out.is_empty(): return null
	await RenderingServer.frame_post_draw
	var before := Engine.get_frames_drawn()
	for i in 4: await RenderingServer.frame_post_draw
	var observed := Engine.get_frames_drawn()-before
	draws += observed
	var im:Image=app.viewport3d.get_texture().get_image()
	if im==null or im.is_empty():
		ck(false,"native image "+label)
	else:
		ck(observed>=3 and im.save_png(out.path_join(label+".png"))==OK,"native image "+label,{"draws":observed,"size":im.get_size()})
	return im

func run():
	if not out.is_empty():
		if not out.is_absolute_path() or DisplayServer.get_name()=="headless" or RenderingServer.get_current_rendering_method()!="forward_plus":
			push_error("Native Forward+ and absolute PHYSICA_TIDAL_SHOTS required")
			quit(2); return
		DirAccess.make_dir_recursive_absolute(out)
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	app.set_physics_process(false)
	await process_frame
	fixture(0.01,400.0)
	var rs := S.schwarzschild_radius_au(HOLE)
	var rt := R * pow(HOLE/M,1.0/3.0)
	var escape := sqrt(2.0*app.sim.g_constant*HOLE/0.01)
	ck(rt>0.006 and rt<0.007 and 400.0>escape,"lab uses Mercury-scale expected tide limit and unbound comparison speed",{"rt_au":rt,"rs_au":rs,"v_escape_au_yr":escape})
	integrate(0.00025,500)
	ck(app.sim.events.is_empty() and app.sim.bodies.size()==2 and absf(app.sim.bodies[0].m-HOLE)<1e-12
		and S.distance64(app.sim.bodies[0].p,app.sim.bodies[1].p)>0.05 and active("TidalDebrisStream_*").is_empty(),
		"actual 400 AU/yr tangential pass at 0.01 AU escapes without a false cue")
	var circ := sqrt(app.sim.g_constant*(HOLE+M)/0.01)
	fixture(0.01,circ)
	integrate(TAU*0.01/circ*2.0,1200)
	ck(app.sim.events.is_empty() and app.sim.bodies.size()==2 and S.distance64(app.sim.bodies[0].p,app.sim.bodies[1].p)>0.0098,
		"two physically integrated close outside orbits do not disrupt or capture")
	fixture(0.001,20.0)
	var initial_epoch: float=app.sim.time
	var unbroken_uid: int=app.sim.bodies[1].uid
	ck(app.sim.events.is_empty() and active("TidalDebrisStream_*").is_empty(),"initial paused setup does not trigger a tidal event")
	integrate(1e-10,1)
	var event: Dictionary={} if app.sim.events.is_empty() else app.sim.events[0]
	var event_is_tidal: bool=event.get("cause","")=="tidal_disruption" and event.get("type","")=="fragment"
	ck(event_is_tidal and int(event.get("removed_uid",-1))==unbroken_uid and app.sim.time>=initial_epoch,"actual close release disrupts the whole object outside the black ball",event.get("cause","none"))
	if not event_is_tidal:
		quit(1); return
	var mass := 0.0
	var momentum := Vector3.ZERO
	for b in app.sim.bodies:
		mass += b.m
		momentum += float(b.m)*S.vector(b.v)
	ck(app.sim.bodies.size()>2 and absf(mass-HOLE-M)<1e-12 and (momentum-Vector3(0,0,M*20.0)).length()<1e-8
		and app.sim.bodies[0].m==HOLE,"tide creates real debris; total mass and linear momentum conserved; BH not credited",{"body_count":app.sim.bodies.size(),"total_mass":mass})
	ck(active("CaptureInfall*").is_empty() and active("ContactFlash").is_empty() and active("TidalDebrisStream_*").size()==1,
		"new tidal event uses a dust cue but neither false horizon animation nor impact flash")
	app.local_command("/黑洞状态 潮汐验收黑洞")
	var status: String=app.transcript.get_parsed_text()
	ck("潮汐" in status and "0 次捕获" in status,"actual status command distinguishes tide from zero black-ball captures")
	app.transcript.hide()
	app.prompt_box.release_focus()
	var frozen: Dictionary=app.sim.snapshot()
	if not out.is_empty() and active("TidalDebrisStream_*").size()==1:
		# Close inspect the actual stream, not a shot through the enlarged
		# hole portrait's obscuring, overexposed foreground disc.
		var fx=active("TidalDebrisStream_*")[0]
		var a_slot: int = app.lab._body_index_by_uid(int(event.fragment_uids[0]))
		var b_slot: int = app.lab._body_index_by_uid(int(event.fragment_uids[1]))
		app.lab.release_view()
		var a_center: Vector3 = app.lab.bodies_visual[a_slot].position
		var b_center: Vector3 = app.lab.bodies_visual[b_slot].position
		app.lab.target = (a_center+b_center)*0.5
		app.lab.azimuth=0.88
		app.lab.elevation=0.22
		app.lab.distance=0.002
		app.lab.update_camera()
		if absf(anchor_au)>=1.0:
			ck(absf(float(app.lab.render_origin_au[0])-anchor_au)<0.01,
				"native tide camera is rebased with BOTH actual parcel anchors",app.lab.render_origin_au)
		app.lab.set_process(false)
		app.lab.celestial.update(1.5)
		fx.set_process(false)
		fx.hide()
		var a := await do_shot("tidal-01-off")
		fx.present_at(fx.started+400000)
		var b := await do_shot("tidal-02-early")
		fx.present_at(fx.started+940000)
		await do_shot("tidal-03-late")
		if a!=null and b!=null:
			var gain := 0
			for y in range(0,b.get_height(),2):
				for x in range(0,b.get_width(),2):
					var d := b.get_pixel(x,y)-a.get_pixel(x,y)
					if maxf(absf(d.r),maxf(absf(d.g),absf(d.b)))>0.13 and d.r-d.b>0.05: gain+=1
			ck(gain>20,"tidal dust visibly changes pixels at the same camera without text",{"bright_samples":gain})
	ck(frozen==app.sim.snapshot(),"same physics after presentation/camera updates")
	ck(Storage.validate(frozen).is_empty(),"real tide event and fragment lineage are serializable",Storage.validate(frozen))
	fixture(rs*0.8,0.0)
	integrate(1e-13,1)
	ck(app.sim.events.size()==1 and app.sim.events[0].type=="capture" and app.sim.bodies.size()==1
		and absf(app.sim.bodies[0].m-(HOLE+M))<1e-12,"a centre inside the black ball really captures and increases mass")
	ck(active("TidalDebrisStream_*").is_empty() and active("CaptureInfall*").size()==1,"black ball keeps its separate visible capture cue")
	if draws>0: print("TIDAL_NATIVE_DRAWS=",draws)
	quit(1 if failures else 0)
