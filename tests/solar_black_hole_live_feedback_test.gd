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
		if (radial and app.sim.events.size()>=3) or (not radial and not app.sim.events.is_empty()) or app.sim.paused: break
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
	var list: Array=app.lab.find_children("StellarContact_*","",false,false).filter(func(t):return not t.is_queued_for_deletion())
	ck(app.sim.events.size()==1 and app.sim.events[0].type=="surface_transit" and list.size()==1,"real low-mass penetration creates one physical surface cue",app.sim.events.size())
	if list.size()!=1: quit(1); return
	var fx=list[0]
	fx.set_process(false)
	fx.present_at(fx.born+450000)
	ck(fx.transit and not fx.solid_transit and fx.annotation.hit_line.contains("未吞入"),"actual flux is localized on surviving star; not labeled capture",fx.annotation.hit_line)
	if not shots.is_empty():
		fx.annotation.hide()
		fx.hide()
		var before:=await frame("01-real-envelope-off")
		fx.show()
		var pulse:=await frame("02-real-envelope-light")
		var diff:=samples(before,pulse,.045)
		ck(diff>25,"actual stellar entry brightens the scene with ALL annotation hidden",diff)
		fx.annotation.show()
		fx.present_at(fx.born+900000)
		await frame("03-real-envelope-receding-wave")
	live(10.0,0.0,true)
	var exposures: Array=app.lab.find_children("TidalCaptureExposure_*","",false,false).filter(func(n):return not n.is_queued_for_deletion())
	ck(app.sim.events.size()>=3 and exposures.size()==1,"tidal split followed by both captures before next draw retains measured afterimage",app.sim.events.size())
	if exposures.is_empty(): quit(1); return
	var mark=exposures[0]
	mark.set_process(false)
	var split: Dictionary=app.sim.events[0]
	var hole_index: int=app.lab._body_index_by_uid(mark.hole_uid)
	ck(hole_index>=0 and mark.split_id==int(split.event_id) and mark.origin_au==split.position and mark.endpoints.size()==2 and mark.releases.size()==2,"afterimage has true origin, both parcel releases and capture endpoints")
	for hit: Dictionary in app.sim.events.slice(1):
		var uid: int=hit.removed_uid
		ck(mark.endpoints.get(uid)==hit.contact_position and app.lab._body_index_by_uid(uid)==-1,"accreted parcel cannot reappear as a live body",uid)
	# Confirm per-event positions project correctly even after camera change,
	# instead of assuming all old points follow the translated survivor.
	cmd("/同框 穿越验收黑洞 地球")
	cmd("/跳过")
	app.lab.impact_demo_view(split.position,0.20,0.18)
	app.lab.celestial.update(1.0)
	mark.present_at(mark.born+420000)
	ck(mark.visible and mark.label_text.contains("2/2") and mark.pins.size()==4,"both fragments are marked as accreted, not still orbiting",mark.label_text)
	if not shots.is_empty():
		for fl in app.lab.find_children("CaptureInfall*","",true,false):
			fl.set_process(false)
			fl.set_phase(0.28)
		mark.hide()
		var no_trace:=await frame("04-true-capture-flow-only")
		mark.show()
		mark.present_at(mark.born+420000)
		var with_trace:=await frame("05-true-capture-with-tidal-exposure")
		var changed:=samples(no_trace,with_trace,.05)
		ck(changed>20,"measured origin and capture add a visible short exposure",changed)
	mark.present_at(mark.born+2500001)
	ck(not mark.visible and mark.is_queued_for_deletion(),"temporal evidence expires without changing the solver")
	for cadence: float in [0.000012,0.000009]:
		var batches:=live(10.0,0.0,true,cadence)
		var marks: Array=app.lab.find_children("TidalCaptureExposure_*","",false,false).filter(func(n):return not n.is_queued_for_deletion())
		ck(batches.size()>1 and marks.size()==1 and marks[0].endpoints.size()==2 and marks[0].label_text.contains("2/2"),"accretion count catches up across physics ticks before a drawn frame",batches)
	print("STAR_HOLE_GUI_DRAWS=",shader_draws)
	quit(1 if fails else 0)
