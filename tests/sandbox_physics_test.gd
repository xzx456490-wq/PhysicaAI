extends SceneTree
const Sim = preload("res://scripts/simulation.gd")
const Store = preload("res://scripts/storage.gd")
var failures := 0

func ck(title: String, ok: bool, value = null) -> void:
	print(("PASS " if ok else "FAIL ") + title + ": " + str(value))
	if not ok: failures += 1

func entity(uid: int, name_: String, m: float, x: float, vx: float, r: float, kind := "planet") -> Dictionary:
	var b := Sim.body(name_,m,[x,0.0,0.0],[vx,0.0,0.0],0.2)
	b.merge({"uid":uid,"kind":kind,"physical_radius": r})
	return b

func _initialize() -> void:
	var sim := Sim.new()
	sim.reset("orbit")
	var ids := {}
	for b in sim.bodies: ids[b.uid] = b.name
	ck("Sun + 8 distinct planets + Moon", ids.size() == 10 and ids[0] == "太阳" and ids[9] == "月球", ids)
	var lo := INF
	var hi := 0.0
	for i in 365:
		sim.step(1.0/365.0)
		var d := Sim.distance64(sim.bodies[1].p,sim.bodies[9].p)
		lo = minf(lo,d)
		hi = maxf(hi,d)
	ck("integrated Earth–Moon bound separation through one model year", lo > 0.0022 and hi < 0.0030 and sim.step_issue == "" and absf(sim.time - 1) < 1e-10, [lo,hi,sim.time])
	var base := sim.snapshot()
	var pristine := base.duplicate(true)
	for b in base.bodies:
		for key in ["uid","kind","physical_radius"]: b.erase(key)
	for key in ["next_uid","step_issue","collision_mode","events","next_event"]: base.erase(key)
	base.bodies[9].name = "旧自定义"
	var before := JSON.stringify(base)
	ck("legacy save schema valid", Store.validate(base).is_empty())
	sim.restore(base)
	ck("legacy migration never reinterprets a draw radius", sim.bodies[9].physical_radius == 0.0 and sim.bodies[0].physical_radius < 0.005 and JSON.stringify(base) == before and sim.allocate_uid() == 10)
	sim.restore(pristine)
	sim.bodies = [entity(0,"A",3e-6,-0.0011,0.15,0.001),entity(1,"B",1e-6,0.0011,-0.05,0.001)]
	sim.step(0.0001)
	ck("overlapping visual meshes do not collide", sim.bodies.size() == 2 and sim.events.is_empty())
	sim.step(0.01)
	ck("inelastic merger conserves mass and momentum", sim.bodies.size()==1 and sim.events.size()==1 and sim.events[0].type=="merge" and sim.events[0].removed_uid==1 and absf(sim.bodies[0].m-4e-6)<1e-17 and absf(sim.bodies[0].v[0]-0.1)<1e-12, sim.events)
	ck("merged physical volume is additive", absf(pow(sim.bodies[0].physical_radius,3)-2e-9)<1e-20)
	before = JSON.stringify(sim.snapshot())
	var tmp := Sim.new()
	tmp.restore(sim.snapshot())
	ck("post-impact save/load retains state & event counters", Store.validate(sim.snapshot()) == "" and JSON.stringify(tmp.snapshot())==before)
	sim.reset("orbit")
	sim.bodies = [entity(0,"A",3e-6,-0.002,5.0,0.001),entity(1,"B",1e-6,0.002,-2.0,0.001)]
	sim.step(0.001)
	var mt := 0.0
	var momentum := [0.0,0.0,0.0]
	for b in sim.bodies:
		mt += b.m
		for k in 3: momentum[k] += b.m * b.v[k]
	ck("high-energy contact resolves to one gravitating remnant and no ejecta", sim.bodies.size()==1 and sim.events.size()==1 and sim.events[0].type=="merge" and not sim.events[0].has("fragment_uids") and sim.step_issue.is_empty(), sim.events)
	ck("high-speed merge conserves mass and vector momentum", absf(mt-4e-6)<1e-17 and Sim.distance64(momentum,[13e-6,0.0,0.0])<1e-15, momentum)
	ck("merged state and history reload", Store.validate(sim.snapshot()).is_empty(), Store.validate(sim.snapshot()))
	sim.reset("orbit")
	sim.bodies = [entity(100,"微体 A",1e-15,0,0,0.005),entity(101,"微体 B",1e-15,-0.0006,1,0.005)]
	sim.bodies[1].p[1] = 0.009995
	sim.step(0.0012)
	ck("swept grazing impact detected even with both straight-line endpoints outside", sim.events.size()==1 and sim.events[0].time>0.0 and sim.events[0].time<0.0012 and sim.events[0].type=="merge", sim.events)
	sim.reset("orbit")
	sim.bodies = [entity(0,"小 A",2e-16,0,2,0.001),entity(1,"小 B",2e-16,0.0005,0,0.001)]
	for id in range(2,64):
		sim.bodies.append(entity(id,"陪体"+str(id),1e-15,10.0*id,0,0.0001))
	# Mimic IDs issued by the live spawn router.
	for id in range(10,64): sim.allocate_uid()
	sim.step(1e-10)
	ck("at 64 bodies, a contact frees exactly one slot", sim.bodies.size()==63 and sim.events.size()==1 and sim.events[0].type=="merge" and not sim.events[0].has("fragment_details") and Store.validate(sim.snapshot()).is_empty())
	var snapshot_before := sim.snapshot()
	sim.step(NAN)
	ck("invalid dt pauses without moving bodies or advancing time", sim.paused and not sim.step_issue.is_empty() and sim.time==snapshot_before.time and sim.bodies==snapshot_before.bodies)
	sim.reset("orbit")
	# Same image-plane centre, real surfaces separated along the line of sight.
	var au_km := 149597870.7
	var earth := entity(7,"地球",3.00349e-6,0.0,0.0,6371.0084/au_km)
	var mercury := entity(8,"水星",1.6601e-7,0.0,0.0,2439.7/au_km)
	mercury.p[2] = (59000.0+6371.0084+2439.7)/au_km
	sim.bodies = [earth,mercury]
	sim.step(1e-8)
	ck("Earth/Mercury projected overlap with real 59000 km gap produces no contact",sim.events.is_empty() and sim.bodies.size()==2)
	sim.reset("orbit")
	var small_mass := 1e-16
	var small_rs := Sim.schwarzschild_radius_au(small_mass)
	sim.bodies.append(entity(sim.allocate_uid(), "最小质量黑洞", small_mass, 40.0, 0.0, small_rs, "black_hole"))
	var path := "user://sandbox-min-bh-%d.json" % Time.get_ticks_usec()
	var save_ok := Store.write_json(path, sim.snapshot()) == OK
	var reloaded := Store.read_experiment(path)
	if reloaded.ok: tmp.restore(reloaded.data)
	ck("minimum-mass black hole survives actual serialized round trip with exact inferred horizon", save_ok and reloaded.ok and tmp.bodies[-1].m == small_mass and tmp.bodies[-1].physical_radius == small_rs, reloaded.get("error", ""))
	if FileAccess.file_exists(path): DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	var launch := sim.impact_demo_state()
	sim.restore(launch)
	for _i in 322:
		sim.step(0.1 / 120.0)
	var events_copy: Array = sim.events
	var first: Dictionary = events_copy[0] if events_copy.size() > 0 else {}
	var second: Dictionary = events_copy[1] if events_copy.size() > 1 else {}
	ck("physical demo reproduces two separated impacts at 120 Hz/0.1× with no scripted trigger",
		events_copy.size() == 2 and first.get("type") == "merge" and second.get("type") == "merge" and first.time > 0.05 and second.time - first.time > 0.1 and second.time < 0.26,
		events_copy.map(func(e): return [e.time,e.type,e.generation,e.parent_event_ids]))
	ck("second real collision hits original C with the moving A+B remnant",
		second.get("removed_uid") == 2 and second.get("survivor_uid") == first.get("survivor_uid") and second.get("generation") == 1 and second.get("parent_event_ids") == [1])
	ck("two contacts leave exactly one remnant and no ejecta",sim.bodies.size() == 1 and not first.has("fragment_details") and not second.has("fragment_uids"))
	ck("oblique impact derives incidence and coupled energy from contact vectors",first.get("incidence",0.0) > 0.85 and first.get("incidence",1.0) < 0.99 and first.get("coupled_energy",0.0) < first.get("impact_energy",0.0))
	var chain_mass := 0.0
	var chain_momentum := [0.0,0.0,0.0]
	for b in sim.bodies:
		chain_mass += b.m
		for k in 3: chain_momentum[k] += b.m * b.v[k]
	var unperturbed_momentum := [13.06e-6 / sqrt(20.0),0.0,0.0]
	ck("entire two-impact chain retains total mass and vector momentum",
		absf(chain_mass - 4.6e-6)<1e-17 and Sim.distance64(chain_momentum, unperturbed_momentum) < 5e-18,chain_momentum)
	var path2 := "user://sandbox-chain-%d.json" % Time.get_ticks_usec()
	var saved_ok := Store.write_json(path2,sim.snapshot()) == OK
	var saved := Store.read_experiment(path2)
	if saved.ok: tmp.restore(saved.data)
	ck("disk reload preserves chained event provenance and live remnant state",
		saved_ok and saved.ok and tmp.events.size()==2 and tmp.events[-1].parent_event_ids == [1] and tmp.bodies[-1].last_impact_id == 2,
		saved.get("error",""))
	if FileAccess.file_exists(path2): DirAccess.remove_absolute(ProjectSettings.globalize_path(path2))
	var miss := launch.duplicate(true)
	miss.bodies[2].p[2] += 0.2
	sim.restore(miss)
	for _i in 322: sim.step(0.1 / 120.0)
	ck("moving C aside prevents the follow-on hit (negative control)",sim.events.size()==1 and sim.events[0].generation==0,sim.events.size())
	sim.restore(launch)
	sim.orbit_pair_limit = 2
	sim.step(0.001)
	ck("strict pair work limit stops before any overrunning substep",sim.time==0.0 and sim.last_orbit_pairs==0 and sim.paused and not sim.step_issue.is_empty())
	sim.orbit_pair_limit = 9223372036854775807
	sim.reset("orbit")
	sim.bodies = [entity(0,"高能 A",1e-7,-0.01,75.0,0.001),entity(1,"高能 B",1e-7,0.01,-75.0,0.001)]
	sim.step(0.0002)
	ck("extreme head-on contact still produces exactly one merge and no ejecta",sim.events.size()==1 and sim.bodies.size()==1 and sim.events[0].type=="merge" and not sim.events[0].has("fragment_details"))
	sim.reset("orbit")
	var rs := Sim.schwarzschild_radius_au(1e4)
	# The old 2*Rs probe sat deep inside the 0.08 AU black ball (draw 0.2):
	# under the 2026-12-09 rule its premise is inverted, so the probe now
	# starts just outside the ball instead.
	sim.bodies = [entity(11,"BH",1e4,0,0,rs,"black_hole"),entity(12,"P",1e-9,0.081,-100.0,0.0)]
	sim.step(1e-12)
	ck("point probe just outside the black ball does not falsely trigger BH capture", sim.bodies.size()==2 and sim.events.is_empty(), rs)
	sim.step(3e-5)
	ck("falling centre touches the black ball, BH remains and grows", sim.step_issue.is_empty() and sim.bodies.size()==1 and sim.bodies[0].uid==11 and sim.events.size()==1 and sim.events[0].type=="capture" and sim.bodies[0].physical_radius == Sim.schwarzschild_radius_au(sim.bodies[0].m), sim.events)
	sim.reset("orbit")
	sim.bodies = [entity(0,"A",1.0,0,0,1e-6,"star"),entity(1,"B",2.0,2,0,1e-6,"star"),entity(2,"P",1e-12,1,0,1e-6)]
	var accel: Array = sim.accelerations()
	ck("second star exerts actual Newtonian force", absf(accel[2][0]-sim.g_constant)<1e-8 and accel[0][0]>0 and accel[1][0]<0, accel[2][0])
	sim.bodies[0].p[0] = 1
	sim.bodies[2].v[0] = 2
	sim.collision_mode = "ignore"
	sim.step(1e-5)
	ck("unresolvable coincident bodies halt with finite state and no made-up elapsed time", sim.paused and not sim.step_issue.is_empty() and sim.time<1e-5 and sim.bodies.size()==3 and is_finite(sim.energy()), [sim.time,sim.step_issue])
	var invalid := pristine.duplicate(true)
	invalid.bodies[1].uid = invalid.bodies[0].uid
	ck("reject duplicate uid", not Store.validate(invalid).is_empty())
	invalid = pristine.duplicate(true)
	invalid.bodies[0].physical_radius = -1
	ck("reject negative physical radius", not Store.validate(invalid).is_empty())
	print("SANDBOX_PHYSICS_FAILURES=",failures)
	quit(1 if failures else 0)
