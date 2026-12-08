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
	ck("fixed-duration scientific step retains explicit guard",strict.paused and "子步预算" in strict.step_issue and strict.last_orbit_work==Sim.LIMIT_STEPS and strict.time>0.,{"time":strict.time,"issue":strict.step_issue})
	app.submit_chat("/继续")
	var limited:=false;var ticks:=0;var per_tick_zero:=0
	for i in 18:
		var t:float=app.sim.time
		app._physics_process(1./60.)
		var delta:float=app.sim.time-t
		if delta<=0.: per_tick_zero+=1
		limited=limited or (delta>0. and delta<dt*(1.-1e-6) and app.sim.last_orbit_work==Sim.LIMIT_STEPS)
		ticks+=1
		if app.sim.paused or app.sim.bodies.size()==10 and not app.sim.events.is_empty() and app.sim.events[-1].type=="capture": break
	var captured:=0;var born:=0;var hole:Dictionary={}
	for e in app.sim.events:
		if e.type=="capture": captured+=1
		if e.get("cause")=="tidal_disruption": born+=1
	for b in app.sim.bodies:
		if b.uid==uid: hole=b
	ck("real /continue ticks do not hard-pause or invent time at close-infall frame cap",limited and not app.sim.paused and app.sim.step_issue.is_empty() and per_tick_zero==0 and ticks>1 and app.sim.time<dt*ticks,{"ticks":ticks,"time":app.sim.time,"cap":Sim.LIMIT_STEPS,"issue":app.sim.step_issue})
	ck("slow radial infall advances to both physical captures in actual app",born==1 and captured==2 and app.sim.bodies.size()==9+1 and not hole.is_empty() and absf(float(hole.m)-11.0)<1e-10 and Store.validate(app.sim.snapshot()).is_empty(),{"captures":captured,"remaining":app.sim.bodies.size(),"hole_m":hole.get("m")})
	app._physics_process(-1.)
	ck("live path still hard-stops a negative step",app.sim.paused and not app.sim.step_issue.is_empty(),app.sim.step_issue)
	print("BLACK_HOLE_LIVE_BUDGET_FAILURES=",fails);quit(1 if fails else 0)
