extends SceneTree
## All three bodies are present at t=0. Ordinary contact combines the two
## physical bodies; only the resulting remnant's trajectory can cause hit #2.
const Sim = preload("res://scripts/simulation.gd")
const Storage = preload("res://scripts/storage.gd")
const STEP := 0.00004
const LIMIT := 0.20
var failures := 0

func check(ok: bool, title: String, details = null) -> void:
	if not ok: failures += 1
	print(("PASS " if ok else "FAIL ") + title + " " + JSON.stringify(details))

func make_body(s, label: String, mass: float, r: float, p: Array, v: Array) -> Dictionary:
	var b := Sim.body(label,mass,p,v,0.09)
	b.merge({"uid":s.allocate_uid(),"kind":"planet","physical_radius":r},true)
	return b

func totals(bodies: Array) -> Dictionary:
	var mass := 0.0
	var momentum := [0.0,0.0,0.0]
	for b in bodies:
		mass += b.m
		for k in 3: momentum[k] += b.m*b.v[k]
	return {"mass":mass,"momentum":momentum}

func integrated_case(miss: bool) -> Dictionary:
	var s := Sim.new()
	s.reset("orbit")
	var a := make_body(s,"A",3e-6,4.26e-5,[-0.063,0.0,2.9e-5],[6.0,0.125,0.0])
	var b := make_body(s,"B",2.4e-6,3.7e-5,[0.063,0.0,-1.7e-5],[-5.5,0.125,0.0])
	var c := make_body(s,"C",3e-7,0.00011,[0.102,0.04 if miss else 0.0,8.55e-6],[0.0,0.125,0.0])
	s.bodies=[a,b,c]
	s.rebaseline()
	var pre := totals(s.bodies)
	var first_state := {}
	while s.time < LIMIT and s.step_issue.is_empty():
		var count := s.events.size()
		s.step(STEP)
		if count == 0 and s.events.size()==1: first_state=s.snapshot()
	return {"s":s,"a":a.uid,"b":b.uid,"c":c.uid,"start":pre,"end":totals(s.bodies),"first_state":first_state}

func chain_matches(events: Array, a:int,b:int,c:int) -> bool:
	if events.size()!=2: return false
	var e:Dictionary=events[0]
	var f:Dictionary=events[1]
	return e.type=="merge" and e.survivor_uid==a and e.removed_uid==b and f.type=="merge" and f.survivor_uid==a and f.removed_uid==c and f.time>e.time+0.001 and f.parent_event_ids==[e.event_id] and f.generation==e.generation+1

func run() -> void:
	var hit := integrated_case(false)
	var miss := integrated_case(true)
	var s:RefCounted=hit.s
	check(s.step_issue.is_empty() and s.bodies.size()==1 and chain_matches(s.events,hit.a,hit.b,hit.c),"two real contacts A+B, then AB+C with stable UID/timestamps/ancestry",s.events.map(func(e):return [e.time,e.type,e.parent_event_ids]))
	check(miss.s.step_issue.is_empty() and miss.s.events.size()==1 and miss.s.events[0].removed_uid==miss.b and miss.s.bodies.size()==2,"moving target sideways at t=0 eliminates the second hit")
	for model in [hit,miss]:
		var mass_error:=absf(model.end.mass-model.start.mass)
		var impulse:=Sim.distance64(model.start.momentum,model.end.momentum)
		check(mass_error<1e-13*model.start.mass and impulse<1e-10*model.start.mass,"all live mass and vector momentum accounted for",[mass_error,impulse])
	for e in s.events:
		check(e.type=="merge" and not e.has("fragment_uids") and not e.has("fragment_details") and e.measurement.retained_mass==e.mass_after and e.impact_energy>0,"contact loses relative translation energy, retains the full mass, creates no ejecta",e.event_id)
	var snapshot:Dictionary=s.snapshot()
	check(Storage.validate(snapshot).is_empty(),"merge events and ancestry validate in save schema")
	var args:=OS.get_cmdline_user_args()
	var dir:="user://impact-chain"
	for arg in args:
		if arg.begins_with("--data-dir="): dir=arg.trim_prefix("--data-dir=")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	for stage in ["final","between"]:
		var path:=dir.path_join("merge-chain-%s.json"%stage)
		var data:Dictionary=snapshot if stage=="final" else hit.first_state
		if data.is_empty() or Storage.write_json(path,data)!=OK:
			check(false,"could not write "+stage)
			continue
		var saved:=Storage.read_experiment(path)
		if not saved.ok:
			check(false,"could not reopen "+stage,saved.get("error",""))
			continue
		var replay:=Sim.new()
		replay.restore(saved.data)
		while replay.time < LIMIT and replay.step_issue.is_empty(): replay.step(STEP)
		var matches:=chain_matches(replay.events,hit.a,hit.b,hit.c) and chain_matches(s.events,hit.a,hit.b,hit.c)
		check(matches and absf(replay.events[1].time-s.events[1].time)<1e-8,"real disk restore of "+stage+" state retains or reproduces subsequent merge with same timestamp")
	var old:=snapshot.duplicate(true)
	for key in ["events","next_event","step_issue","collision_mode"]: old.erase(key)
	for body_ in old.bodies:
		for key in ["last_impact_id","impact_generation"]: body_.erase(key)
	check(Storage.validate(old).is_empty(),"legacy snapshots without ancestry remain accepted")
	print("IMPACT_CHAIN_FAILURES=",failures)
	quit(1 if failures else 0)

func _initialize() -> void: call_deferred("run")
