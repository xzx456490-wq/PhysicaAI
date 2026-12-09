extends SceneTree
## Live bottom-chat commands -> actual integration -> screen evidence.
## Capture output is optional; without it the state controls also run headless.
const S = preload("res://scripts/simulation.gd")
var app
var fails:=0
var shots:=OS.get_environment("PHYSICA_STAR_HOLE_SHOTS")
var shader_draws:=0

func _initialize() -> void: run.call_deferred()

func ck(v: bool, label: String, data = null) -> void:
	if not v: fails+=1
	print(("PASS " if v else "FAIL ")+label+" "+str(data))

func cmd(s: String) -> void:
	app.submit_chat(s)
	app.prompt_box.release_focus()
	app.transcript.hide()

func live(m: float, beta: float, radial: bool, dt_model := 0.0) -> Array:
	var batches:=[]
	app.create_experiment("orbit")
	cmd("/暂停")
	cmd("/聚焦 太阳")
	cmd("/跳过")
	var sun: Dictionary=app.sim.bodies[0]
	var sr: float=sun.physical_radius
	var n: Vector3=app.lab.camera.global_basis.z.normalized() if not radial else Vector3.LEFT
	var side: Vector3=app.lab.camera.global_basis.x.normalized() if not radial else Vector3.UP
	var p: Array=sun.p.duplicate()
	var v: Array=sun.v.duplicate()
	for k in 3:
		p[k]+=sr*(n[k]*4.0+side[k]*beta)
		v[k]-=n[k]*900.0
	cmd("/工具 "+JSON.stringify({"name":"spawn_object","arguments":{"kind":"black_hole","name":"穿越验收黑洞","mass":m,"position":p,"velocity":v}}))
	cmd("/继续")
	for i in 120:
		var before: int=app.sim.events.size()
		app._physics_process(dt_model/app.SOLAR_YEARS_PER_SECOND if dt_model>0.0 else ((1.0/120.0) if radial else 3e-7/app.SOLAR_YEARS_PER_SECOND))
		if app.sim.events.size()!=before: batches.append(app.sim.events.size())
		if not app.sim.events.is_empty() or app.sim.paused: break
	cmd("/暂停")
	return batches

func frame(label: String) -> Image:
	var n:=Engine.get_frames_drawn()
	for i in 3: await RenderingServer.frame_post_draw
	var done:=Engine.get_frames_drawn()-n
	shader_draws+=done
	var im: Image=app.viewport3d.get_texture().get_image()
	ck(done>=2 and im!=null and not im.is_empty() and im.save_png(shots.path_join(label+".png"))==OK,"native "+label,done)
	return im

func samples(a: Image,b: Image,threshold: float) -> int:
	var n:=0
	for y in range(0,a.get_height(),2):
		for x in range(0,a.get_width(),2):
			var d:=a.get_pixel(x,y)-b.get_pixel(x,y)
			if maxf(absf(d.r),maxf(absf(d.g),absf(d.b)))>threshold: n+=1
	return n

func run() -> void:
	if not shots.is_empty():
		if DisplayServer.get_name()=="headless" or RenderingServer.get_current_rendering_method()!="forward_plus":
			push_error("Native Forward+ required to take evidence."); quit(2); return
		DirAccess.make_dir_recursive_absolute(shots)
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	app.set_physics_process(false)
	await process_frame
	app.lab.set_process(false)
	live(0.001,0.75,false)
	# Under the black-ball rule the low-mass hole starts inside its own ball
	# (0.0189 AU < 0.0607 AU contact), so the Sun is captured at once: one
	# capture event and one CaptureInfall stream, no surface transit.
	var list: Array=app.lab.find_children("CaptureInfall*","",true,false).filter(func(t):return not t.is_queued_for_deletion())
	ck(app.sim.events.size()==1 and app.sim.events[0].type=="capture" and list.size()==1,"real low-mass hole touching the Sun captures it at the black ball",app.sim.events.size())
	if list.size()!=1: quit(1); return
	var fx=list[0]
	fx.set_process(false)
	ck(fx.ink.get_shader_parameter("matter")==true,"capture stream identifies the swallowed star as matter",fx.ink.get_shader_parameter("matter"))
	if not shots.is_empty():
		fx.hide()
		var before:=await frame("01-real-capture-off")
		fx.show()
		fx.set_phase(0.32)
		var pulse:=await frame("02-real-capture-light")
		var diff:=samples(before,pulse,.045)
		ck(diff>25,"actual capture brightens the scene",diff)
		fx.set_phase(0.64)
		await frame("03-real-capture-late")
	# At the same initial radius the larger central black ball also absorbs
	# the Sun as ONE body; no helper parcels, tidal split or mass left alive.
	for cadence:float in [0.0,0.000012,0.000009]:
		live(10.0,0.0,true,cadence)
		var hits:Array=app.sim.events.filter(func(e):return e.type=="capture" and e.removed=="太阳")
		ck(hits.size()==1 and app.sim.events.filter(func(e):return e.type=="fragment").is_empty(),"one whole solar capture at independent simulation cadence",cadence)
		if hits.is_empty():continue
		var hit: Dictionary=hits[0]
		var slot:int=app.lab._body_index_by_uid(hit.survivor_uid)
		ck(slot>=0 and is_equal_approx(float(app.sim.bodies[slot].m),11.0) and app.lab._body_index_by_uid(hit.removed_uid)<0,"Sun is gone, black hole gained exactly one solar mass")
		var captures:Array=app.lab.find_children("CaptureInfall*","",true,false).filter(func(t):return not t.is_queued_for_deletion())
		var old_exposures:Array=app.lab.find_children("TidalCaptureExposure_*","",true,false).filter(func(t):return not t.is_queued_for_deletion())
		ck(captures.size()==1 and old_exposures.is_empty(),"one visible inward stream, no invented tidal history")
	print("STAR_HOLE_GUI_DRAWS=",shader_draws)
	quit(1 if fails else 0)
