extends SceneTree
const Sim=preload("res://scripts/simulation.gd")
const Store=preload("res://scripts/storage.gd")
var fails:=0
func ck(label:String,ok:bool,data=null):
	if not ok: fails+=1
	print(("PASS " if ok else "FAIL ")+label+" "+str(data))
func _initialize(): go.call_deferred()
func go():
	var app=load("res://main.tscn").instantiate()
	root.add_child(app);app.set_physics_process(false)
	await process_frame
	app.submit_chat("/暂停")
	var sun:Dictionary=app.sim.bodies[0]
	var r:float=sun.physical_radius
	var cmd:="/添加 黑洞 径向黑洞 10 %.13f %.13f %.13f %.13f %.13f %.13f"%[float(sun.p[0])+3.*r,sun.p[1],sun.p[2],sun.v[0],sun.v[1],sun.v[2]]
	app.submit_chat(cmd)
	# Small draw radius (0.0001): the black ball (4e-5 AU) stays smaller than
	# Rt, so the Sun is still disrupted before capture. With the default draw
	# (0.14 -> ball 0.056 AU) the hole starts inside its own ball and the Sun
	# would be captured whole at once, under the 2026-12-09 black-ball rule.
	app.sim.bodies.back().radius = 0.0001
	var seed:Dictionary=app.sim.snapshot();var n:int=app.sim.bodies.size()
	ck("paused bottom command created hole, no fabricated event",n==11 and app.sim.paused and app.sim.events.is_empty(),app.transcript.get_parsed_text().right(150))
	if n!=11: quit(1);return
	var uid:int=app.sim.bodies.back().uid
	var dt:=3./365.25/60.
	# Caller-requested elapsed time is strict; ordinary experiments still stop and report partial progress.
	var strict:=Sim.new();strict.restore(seed);strict.paused=false
	for i in 12:
		strict.step(dt)
		if strict.paused: break
	# The radial infall no longer stresses the substep budget: the black ball
	# (4e-5 AU) stops the fall 135x farther out than Rs, so disruption plus
	# both captures finish in 157 substeps, inside the 256 cap. The infall
	# must therefore complete its full requested time instead of pausing.
	ck("black-ball infall fits the substep budget and completes full requested time",not strict.paused and strict.step_issue.is_empty() and absf(strict.time-12.*dt)<1e-12 and strict.events.size()==3,{"time":strict.time,"issue":strict.step_issue})
	# The explicit guard itself is covered by a tight circular orbit just
	# outside the ball: ~1200 orbits per 3-minute step need far more than
	# 256 substeps, so the step must pause and report partial progress.
	var guard:=Sim.new();guard.reset()
	var guard_hole:=Sim.body("预算黑洞",10.0,[0.,0.,0.],[0.,0.,0.],0.0001)
	guard_hole.merge({"kind":"black_hole","uid":guard.allocate_uid(),"physical_radius":Sim.schwarzschild_radius_au(10.0)})
	var guard_r:=5e-5
	var guard_v:=sqrt(4.*PI*PI*10./guard_r)
	var guard_p:=Sim.body("预算质点",1e-9,[guard_r,0.,0.],[0.,guard_v,0.],0.085)
	guard_p.merge({"kind":"body","uid":guard.allocate_uid(),"physical_radius":0.0})
	guard.bodies=[guard_hole,guard_p];guard.rebaseline();guard.paused=false
	guard.step(dt)
	ck("fixed-duration scientific step retains explicit guard",guard.paused and "子步预算" in guard.step_issue and guard.last_orbit_work==Sim.LIMIT_STEPS and guard.time>0. and guard.time<dt and guard.events.is_empty() and guard.bodies.size()==2,{"time":guard.time,"issue":guard.step_issue})
	app.submit_chat("/继续")
	var ticks:=0;var per_tick_zero:=0
	for i in 18:
		var t:float=app.sim.time
		app._physics_process(1./60.)
		var delta:float=app.sim.time-t
		if delta<=0.: per_tick_zero+=1
		ticks+=1
		if app.sim.paused or app.sim.bodies.size()==10 and not app.sim.events.is_empty() and app.sim.events[-1].type=="capture": break
	var captured:=0;var born:=0;var hole:Dictionary={}
	for e in app.sim.events:
		if e.type=="capture": captured+=1
		if e.get("cause")=="tidal_disruption": born+=1
	for b in app.sim.bodies:
		if b.uid==uid: hole=b
	ck("real /continue ticks advance exact time without hard-pause at the black-ball capture",not app.sim.paused and app.sim.step_issue.is_empty() and per_tick_zero==0 and ticks>=1 and absf(app.sim.time-dt*ticks)<1e-9,{"ticks":ticks,"time":app.sim.time,"cap":Sim.LIMIT_STEPS,"issue":app.sim.step_issue})
	ck("slow radial infall advances to both physical captures in actual app",born==1 and captured==2 and app.sim.bodies.size()==9+1 and not hole.is_empty() and absf(float(hole.m)-11.0)<1e-10 and Store.validate(app.sim.snapshot()).is_empty(),{"captures":captured,"remaining":app.sim.bodies.size(),"hole_m":hole.get("m")})
	app._physics_process(-1.)
	ck("live path still hard-stops a negative step",app.sim.paused and not app.sim.step_issue.is_empty(),app.sim.step_issue)
	print("BLACK_HOLE_LIVE_BUDGET_FAILURES=",fails);quit(1 if fails else 0)
