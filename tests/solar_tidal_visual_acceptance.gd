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
	# approach inside the nominal Roche limit without capture. With the default draw every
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
	# Above the configured black ball even a Roche-limit crossing is only
	# gravity. Never invent new gravitating fragments or grant mass early.
	fixture(0.001,20.0)
	var initial:Dictionary=app.sim.snapshot()
	integrate(1e-10,1)
	ck(app.sim.events.is_empty() and app.sim.bodies.size()==2 and active("TidalDebrisStream_*").is_empty() and active("CaptureInfall*").is_empty(),"inside nominal Roche limit but outside solid black ball: no capture, split, glow or credit")
	ck(app.sim.bodies[0].m==HOLE and app.sim.bodies[1].uid==initial.bodies[1].uid,"encounter outside black ball preserves both UIDs and masses")
	app.local_command("/黑洞状态 潮汐验收黑洞")
	ck("0 次捕获" in app.transcript.get_parsed_text(),"status agrees with live zero captures")
	fixture(rs*0.8,0.0)
	integrate(1e-13,1)
	ck(app.sim.events.size()==1 and app.sim.events[0].type=="capture" and app.sim.bodies.size()==1 and absf(app.sim.bodies[0].m-(HOLE+M))<1e-12,"a true black-ball encounter absorbs the entire target with mass conservation")
	ck(active("TidalDebrisStream_*").is_empty() and active("CaptureInfall*").size()==1,"direct absorption has one separate infall and no debris cue")
	if not out.is_empty(): await do_shot("black-ball-direct-infall")
	ck(Storage.validate(app.sim.snapshot()).is_empty(),"whole-object capture can round-trip save validation")
	if draws>0: print("TIDAL_NATIVE_DRAWS=",draws)
	quit(1 if failures else 0)
