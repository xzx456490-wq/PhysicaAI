extends SceneTree
## This test generates the setup in a dry numerical trial, then places every main
## and control body at t=0. Only actual continuous contact may emit an event.
const Sim = preload("res://scripts/simulation.gd")
const Storage = preload("res://scripts/storage.gd")
const STEP := 0.00004
const LIMIT := 0.20
const C_MASS := 0.3e-6
const C_RADIUS := 0.00011
const C_SPEED_Y := 0.125
var failures := 0

func _initialize() -> void: call_deferred("run")

func check(ok: bool, title: String, details = null) -> void:
	if not ok: failures += 1
	print(("PASS " if ok else "FAIL ") + title + " " + JSON.stringify(details))

func make_body(s, label: String, mass: float, r: float, p: Array, v: Array) -> Dictionary:
	var b := Sim.body(label, mass, p, v, 0.09)
	b.merge({"uid":s.allocate_uid(),"kind":"planet","physical_radius":r},true)
	return b

func two_body():
	var s := Sim.new()
	s.reset("orbit")
	s.bodies.clear()
	s.bodies.append(make_body(s,"A",3e-6,4.26e-5,[-0.063,0.0,2.9e-5],[6.0,C_SPEED_Y,0.0]))
	s.bodies.append(make_body(s,"B",2.4e-6,3.7e-5,[0.063,0.0,-1.7e-5],[-5.5,C_SPEED_Y,0.0]))
	s.rebaseline()
	return s

func uid_index(s, uid: int) -> int:
	for i in s.bodies.size():
		if s.bodies[i].uid == uid: return i
	return -1

func totals(bodies: Array) -> Dictionary:
	var mass := 0.0
	var momentum := [0.0,0.0,0.0]
	for b in bodies:
		mass += b.m
		for k in 3: momentum[k] += b.m*b.v[k]
	return {"mass":mass,"momentum":momentum}

func fragment_kinetic(s, event: Dictionary) -> float:
	var pieces: Array = []
	for uid in event.get("fragment_uids",[]):
		var i := uid_index(s,int(uid))
		if i < 0: return -1.0
		pieces.append(s.bodies[i])
	if pieces.size() < 2: return -1.0
	var weight := totals(pieces)
	var center_v := [weight.momentum[0]/weight.mass,weight.momentum[1]/weight.mass,weight.momentum[2]/weight.mass]
	var energy := 0.0
	for b in pieces:
		var speed := Sim.distance64(b.v,center_v)
		energy += 0.5*b.m*speed*speed
	return energy

func instant_ejecta_energy(event: Dictionary) -> float:
	var momentum := [0.0,0.0,0.0]
	var mass := 0.0
	var pieces: Array = event.get("fragment_details", [])
	if pieces.size() < 2: return -1.0
	for piece in pieces:
		mass += piece.mass_solar
		for k in 3: momentum[k] += piece.mass_solar * piece.velocity_au_yr[k]
	var bulk := [momentum[0]/mass,momentum[1]/mass,momentum[2]/mass]
	var energy := 0.0
	for piece in pieces:
		var speed := Sim.distance64(piece.velocity_au_yr,bulk)
		energy += 0.5*piece.mass_solar*speed*speed
	return energy

func dry_setup() -> Dictionary:
	var dry = two_body()
	while dry.time < 0.025 and dry.events.is_empty() and dry.step_issue.is_empty(): dry.step(STEP)
	if dry.events.is_empty() or dry.events[0].type != "fragment": return {}
	var event: Dictionary = dry.events[0]
	var ejection := fragment_kinetic(dry,event)
	var deadline: float = event.time + 0.075
	while dry.time < deadline and dry.events.size()==1 and dry.step_issue.is_empty(): dry.step(minf(STEP,deadline-dry.time))
	if dry.events.size()!=1 or not dry.step_issue.is_empty(): return {}
	# As in a physical test rig, calculate a target placement in advance. Re-run
	# from the beginning with C at this position; never inject a later event.
	var uid := -1
	var best := -1.0
	for n in event.get("fragment_uids",[]):
		if n == event.survivor_uid: continue
		var idx := uid_index(dry,int(n))
		if idx < 0: continue
		var range_from_impact := Sim.distance64(dry.bodies[idx].p,event.position)
		if range_from_impact > best:
			best = range_from_impact
			uid = int(n)
	if uid < 0 or best < 0.02: return {}
	var p: Array = dry.bodies[uid_index(dry,uid)].p.duplicate()
	p[1] -= C_SPEED_Y * deadline
	return {"position":p,"ancestor":event,"kinetic":ejection,"planned_uid":uid,"deadline":deadline}

func case_with_target(position: Array, miss: bool) -> Dictionary:
	var s = two_body()
	var p := position.duplicate()
	if miss: p[1] += 0.04
	var target := make_body(s,"C",C_MASS,C_RADIUS,p,[0.0,C_SPEED_Y,0.0])
	s.bodies.append(target)
	s.rebaseline()
	var pre := totals(s.bodies)
	var at_first := -1.0
	var first_state := {}
	while s.time < LIMIT and s.step_issue.is_empty():
		var old_count: int = s.events.size()
		s.step(STEP)
		if old_count == 0 and s.events.size() == 1 and s.events[0].type == "fragment":
			at_first = fragment_kinetic(s,s.events[0])
			first_state = s.snapshot()
	return {"system":s,"start":pre,"end":totals(s.bodies),"target_uid":target.uid,"ejecta_kinetic":at_first,"first_state":first_state}

func chain_into(events: Array, target_uid: int) -> Dictionary:
	if events.is_empty() or events[0].type != "fragment": return {}
	var first: Dictionary = events[0]
	# JSON renders integral numbers faithfully but Godot parses them as floats.
	var fragment_uids: Array = first.get("fragment_uids",[]).map(func(uid): return int(uid))
	for event in events.slice(1):
		var pair := [int(event.survivor_uid),int(event.removed_uid)]
		if not target_uid in pair or float(event.time)-float(first.time) <= 0.0001:
			continue
		var other: int = pair[1] if target_uid == pair[0] else pair[0]
		# Target's collision partner must be an actual body created by the
		# first impact, not merely the old stable UID of one of A or B.
		if other == int(first.survivor_uid) or not other in fragment_uids: continue
		var parents: Array = event.get("parent_event_ids",[]).map(func(uid): return int(uid))
		if int(first.event_id) in parents and int(event.get("generation",-1)) > int(first.get("generation",0)):
			return {"event":event,"uid":other,"earlier":first}
	return {}

func main_state(s) -> Dictionary:
	return s.snapshot()

func run() -> void:
	var setup := dry_setup()
	check(not setup.is_empty(),"two real bodies fragment and yield a controllable moving fragment")
	if setup.is_empty():
		quit(failures)
		return
	var hit := case_with_target(setup.position,false)
	var miss := case_with_target(setup.position,true)
	var s = hit.system
	var shadow = miss.system
	var record := chain_into(s.events,hit.target_uid)
	check(s.step_issue.is_empty() and not record.is_empty(),"physically integrated second contact links a new fragment UID and its first ancestor across finite time",{"planned":setup.planned_uid,"target":hit.target_uid,"events":s.events,"position_at_t0":setup.position})
	check(shadow.step_issue.is_empty() and not shadow.events.is_empty() and shadow.events[0].type=="fragment" and chain_into(shadow.events,miss.target_uid).is_empty(),"moving C sideways at t=0 still causes A+B but never fabricates the same chain",{"target":miss.target_uid,"events":shadow.events})
	for pair in [hit,miss]:
		var symbol: String = "hit" if pair.target_uid == hit.target_uid and pair.system == hit.system else "miss"
		var mass_error := absf(float(pair.end.mass) - float(pair.start.mass))
		var impulse := Sim.distance64(pair.start.momentum,pair.end.momentum)
		var data := {"mass_error":mass_error,"momentum_error":impulse}
		check(mass_error < 1e-13*float(pair.start.mass) and impulse < 1e-10*float(pair.start.mass),"total mass and linear momentum accounted for: "+symbol,data)
	var K: float = hit.ejecta_kinetic
	var initial_q: float = s.events[0].get("impact_energy",0.0) if not s.events.is_empty() else 0.0
	check(initial_q>0.0 and K>0.0 and K<=1.05*initial_q,"ejecta carry only part of actual incident COM kinetic energy",{"ejecta":K,"incident":initial_q})
	var budget_ok := true
	for event in s.events:
		if event.type != "fragment": continue
		var declared_budget: float = 0.3 * maxf(0.0,float(event.get("coupled_energy",0.0))-2.0*float(event.get("binding_estimate",0.0)))
		var outgoing := instant_ejecta_energy(event)
		budget_ok = budget_ok and outgoing >= 0.0 and outgoing <= declared_budget * (1.0 + 1e-9)
	check(budget_ok,"each event's real fragment velocities obey the declared coupled-energy budget")
	var snapshot := main_state(s)
	check(Storage.validate(snapshot).is_empty(),"new ancestry and events pass real save schema validation")
	var shell := OS.get_cmdline_user_args()
	var dir := ""
	for arg in shell:
		if arg.begins_with("--data-dir="): dir = arg.trim_prefix("--data-dir=")
	if not dir.is_empty():
		DirAccess.make_dir_recursive_absolute(dir)
		var path := dir.path_join("chain.json")
		var ok := Storage.write_json(path,snapshot)==OK
		var loaded := Storage.read_experiment(path)
		var restored := Sim.new()
		if loaded.ok: restored.restore(loaded.data)
		var restored_chain := chain_into(restored.events,hit.target_uid)
		check(ok and loaded.ok and not restored_chain.is_empty() and not record.is_empty() and absf(restored_chain.event.time-record.event.time)<1e-12,"saved actual chain reopens with matching timing, stable IDs and ancestry",{"read_error":loaded.get("error","")})
		path = dir.path_join("first-only.json")
		var before_second_save := Storage.write_json(path,hit.first_state)==OK
		var before_second_load := Storage.read_experiment(path)
		var replay := Sim.new()
		if before_second_load.ok:
			replay.restore(before_second_load.data)
			while replay.time < LIMIT and replay.step_issue.is_empty(): replay.step(STEP)
		var replay_chain := chain_into(replay.events,hit.target_uid)
		check(before_second_save and before_second_load.ok and not replay_chain.is_empty() and not record.is_empty() and absf(replay_chain.event.time-record.event.time)<1e-8,"save between impacts then resume: same fragment strikes C with preserved ancestry",{"read_error":before_second_load.get("error","")})
		# A low-energy merge has no fragment_uids; its survivor still has lineage.
		var merge := Sim.new()
		merge.reset("orbit")
		merge.bodies = [make_body(merge,"A",1e-9,2e-6,[-2.02e-6,0,0],[0.22,0,0]),make_body(merge,"B",2e-9,2e-6,[2.02e-6,0,0],[0.19,0,0])]
		merge.step(2e-6)
		path = dir.path_join("merge.json")
		var merge_save := Storage.write_json(path,merge.snapshot())==OK
		var merge_load := Storage.read_experiment(path)
		check(not merge.events.is_empty() and merge.events[0].type=="merge" and merge_save and merge_load.ok,"merged bodies with direct ancestry can save and reopen",{"read_error":merge_load.get("error","")})
	var old := two_body().snapshot()
	for key in ["events","next_event","step_issue","collision_mode"]:
		old.erase(key)
	check(Storage.validate(old).is_empty(),"legacy version-one snapshots without ancestry still load")
	quit(failures)
