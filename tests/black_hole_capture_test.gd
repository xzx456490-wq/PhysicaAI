extends SceneTree
const Sim = preload("res://scripts/simulation.gd")
const Store = preload("res://scripts/storage.gd")
var failures := 0
func check(name: String, yes: bool, value=null) -> void:
	if not yes: failures += 1
	print(("PASS " if yes else "FAIL ")+name+" "+str(value))
func _initialize(): run.call_deferred()

func planet(uid_: int, tag: String, m: float, p: Array, v: Array, kind := "planet") -> Dictionary:
	var b := Sim.body(tag,m,p,v,0.14)
	b.merge({"uid":uid_,"kind":kind,"physical_radius":Sim.schwarzschild_radius_au(m) if kind=="black_hole" else 0.0})
	return b
func fast_trial(offset: float) -> Dictionary:
	var s := Sim.new()
	s.reset()
	s.bodies=[planet(1,"黑洞",10,[0.,0.,0.],[0.,0.,0.],"black_hole"),planet(2,"掠过体",3e-6,[-0.001,offset,0.],[9000.,0.,0.])]
	var initial_p: float = s.bodies[1].m*s.bodies[1].v[0]
	s.step(3e-7) # Without substep/CCD, both endpoints of the outer request are outside.
	var px := 0.0
	for b in s.bodies: px += b.m*b.v[0]
	return {"n":s.bodies.size(),"events":s.events.size(),"paused":s.paused,"issue":s.step_issue,"mass":s.bodies[0].m,"px_error":absf(px-initial_p),"distance":Sim.distance64(s.bodies[0].p,s.bodies[-1].p),"draw":s.bodies[0].radius,"time":s.time}
func run():
	var app=load("res://main.tscn").instantiate()
	root.add_child(app)
	app.set_physics_process(false)
	await process_frame
	app.local_command("/暂停")
	var prior: Dictionary=app.sim.snapshot()
	var depth: int=app.undo_stack.size()
	app.local_command("/黑洞演示 取消")
	app.local_command("/黑洞状态")
	check("cancel or status does not start a demo",prior==app.sim.snapshot() and app.undo_stack.size()==depth)
	app.local_command("/黑洞演示")
	check("3-body initial conditions, live solver, no seeded event", app.sim.bodies.size()==3 and not app.sim.paused and app.sim.events.is_empty() and is_equal_approx(Sim.distance64(app.sim.bodies[0].p,app.sim.bodies[1].p),1.0))
	app.local_command("/黑洞状态 演示黑洞")
	check("status uses measured black ball and centre distance, not rendered ring","真实" in app.transcript.get_parsed_text() and "中心距 1.0 AU" in app.transcript.get_parsed_text() and "0 次捕获" in app.transcript.get_parsed_text(),app.transcript.get_parsed_text().right(260))
	var uid: int=app.sim.bodies[0].uid
	var old_p: float=app.sim.bodies[2].m*app.sim.bodies[2].v[0]
	var outer_min:=INF
	var outer_max:=0.0
	for i in 1440:
		app._physics_process(1.0/120.0)
		if app.sim.paused: break
		var d:=Sim.distance64(app.sim.bodies[0].p,app.sim.bodies[-1].p)
		outer_min=minf(outer_min,d)
		outer_max=maxf(outer_max,d)
	check("normal app clock: radial infall, not automatic swallowing of neighbouring planets",app.sim.events.size()==1 and app.sim.bodies.size()==2 and not app.sim.paused and app.sim.events[0].type=="capture" and app.sim.events[0].time>0.0 and app.sim.events[0].removed=="直落质点" and app.sim.bodies[-1].name=="绕行行星" and outer_min>1.49 and outer_max<1.51,{"days":float(app.sim.events[0].time)*365.25 if not app.sim.events.is_empty() else -1,"outer_range_au":[outer_min,outer_max],"issue":app.sim.step_issue})
	var px:=0.0
	for b in app.sim.bodies: px+=b.m*b.v[0]
	check("conserved compact remnant mass, momentum and stable UID",app.sim.bodies[0].uid==uid and absf(app.sim.bodies[0].m-10.00000300349)<1e-12 and absf(px-old_p)<1e-10 and app.sim.bodies[0].physical_radius==Sim.schwarzschild_radius_au(app.sim.bodies[0].m),{"mass":app.sim.bodies[0].m,"px_error":absf(px-old_p)})
	app.local_command("/黑洞状态")
	app.local_command("/碰撞详情 1")
	check("recorded capture, measured mass and count visible in actual chat","演示黑洞 捕获 直落质点" in app.transcript.get_parsed_text() and "吞入" in app.transcript.get_parsed_text() and "1 次捕获" in app.transcript.get_parsed_text())
	var snap: Dictionary=app.sim.snapshot()
	var reload:=Sim.new()
	var dir_:String=app.data_directory
	DirAccess.make_dir_recursive_absolute(dir_)
	var saved:bool=Store.write_json(dir_.path_join("bh-regression.json"),snap)==OK
	var got:Dictionary=Store.read_experiment(dir_.path_join("bh-regression.json"))
	if got.ok: reload.restore(got.data)
	check("capture classification, captured UID and remaining mass survive disk reload",saved and got.ok and reload.events.size()==1 and reload.events[0].type=="capture" and reload.events[0].survivor_uid==uid and absf(reload.bodies[0].m-10.00000300349)<1e-12)
	app.local_command("/撤销")
	check("single undo restores exact previous sandbox and original rate",app.sim.snapshot()==prior and app.undo_stack.size()==depth)
	var rs:=Sim.schwarzschild_radius_au(10)
	var hit:=fast_trial(0.0)
	# The flyby body is a point (physical_radius 0), so the ball alone sets
	# the threshold: 0.06 AU is just outside the 0.056 AU black ball. The old
	# 60*Rs offset (1.8e-5 AU) is deep inside the ball under the new rule.
	var miss:=fast_trial(0.06)
	check("fast approach from outside: positive swept capture with mass and momentum",hit.n==1 and hit.events==1 and not hit.paused and hit.px_error<1e-10 and absf(hit.mass-10.000003)<1e-12,hit)
	check("fast off-axis flyby outside the black ball is not captured",miss.n==2 and miss.events==0 and not miss.paused and miss.distance>0.056,miss)
	var twin:=Sim.new(); twin.reset()
	twin.bodies=[planet(1,"A",10,[0.,0.,0.],[0.,0.,0.],"black_hole"),planet(2,"B",10,[2.1*rs,0.,0.],[-10.,0.,0.],"black_hole")]
	twin.step(1e-10)
	check("equal compact masses double physical and display radii without inflating planets",twin.events.size()==1 and twin.bodies.size()==1 and is_equal_approx(twin.bodies[0].radius,0.28) and is_equal_approx(twin.bodies[0].physical_radius,2*rs) and absf(hit.draw-0.14)<1e-6)
	print("BLACK_HOLE_CAPTURE_FAILURES=",failures)
	quit(1 if failures else 0)
