extends SceneTree
const Sim = preload("res://scripts/simulation.gd")
const Timeline = preload("res://scripts/solar_collision_timeline.gd")
const Storage = preload("res://scripts/storage.gd")
var failures := 0
func _initialize(): call_deferred("run")
func check(ok:bool,label:String) -> void:
	print(("PASS " if ok else "FAIL ")+label)
	if not ok: failures+=1
func near(a:float,b:float) -> bool: return absf(a-b)<=maxf(1e-13,absf(b)*1e-9)
func make_body(s,label:String,kind:String,mass:float,r:float,p:Array,v:Array) -> Dictionary:
	var b:=Sim.body(label,mass,p,v,0.1)
	b.merge({"uid":s.allocate_uid(),"kind":kind,"physical_radius":r},true)
	return b
func semi_axis(body:Dictionary,star:Dictionary,g:float) -> float:
	var r:=Sim.distance64(body.p,star.p)
	var v:=Sim.distance64(body.v,star.v)
	return 1.0/(2.0/r-v*v/(g*(body.m+star.m)))
func run():
	var s=Sim.new()
	s.reset()
	s.capture_collision_frames=true
	s.restore(s.impact_demo_state())
	for i in 2000:
		s.step(0.0003)
		if s.events.size()>=2 or not s.step_issue.is_empty(): break
	var has_chain:bool=s.events.size()>=2 and s.events[0].event_id in s.events[1].parent_event_ids
	check(has_chain,"actual two-impact demo records causal ancestry")
	if not has_chain: quit(1); return
	var e:Dictionary=s.events[0]
	var later:Dictionary=s.events[1]
	check(later.time>e.time and later.impact_speed>0.0 and e.measurement.mass_a_before>0.0,"measured time, relative impact speed and participant mass")
	var before:Dictionary=Timeline.frame(s,e.event_id,"before")
	var after:Dictionary=Timeline.frame(s,e.event_id,"after")
	check(before.ok and after.ok and before.state.time==e.time and after.state.time==e.time and after.state.events.size()==before.state.events.size()+1,"exact bracketing contact snapshots at one instant")
	check(not after.state.has("collision_frames") and Storage.validate(after.state)=="" and Storage.validate(before.state)=="","bounded snapshots nonrecursive and save-schema compatible")
	var preserved:Dictionary=s.snapshot()
	var probe=Sim.new()
	probe.restore(after.state)
	probe.softening=after.softening
	for i in 2000:
		probe.step(0.0003)
		if probe.events.size()>1 or not probe.step_issue.is_empty(): break
	check(probe.events.size()>1 and absf(probe.events[1].time-later.time)<0.00008 and probe.events[1].parent_event_ids==later.parent_event_ids,"reintegrating post-impact snapshot yields downstream contact")
	check(probe.collision_frames.is_empty() and s.snapshot()==preserved,"forecast clone never fills replay history; live sandbox unchanged")
	after.state.bodies[0].m=77
	check(Timeline.frame(s,e.event_id,"after").state.bodies[0].m!=77,"returned replay snapshot cannot mutate history")
	check("无合适的外部参考天体" in Timeline.describe(s,e.event_id),"without meaningful reference no fabricated orbital elements")

	var q=Sim.new()
	q.reset()
	q.capture_collision_frames=true
	q.bodies.clear()
	var star:=make_body(q,"中心","star",1.0,0.004,[0.,0.,0.],[0.,0.,0.])
	var target:=make_body(q,"目标","planet",3e-6,0.00004,[1.,0.,0.],[0.,0.,TAU])
	var bullet:=make_body(q,"小体","asteroid",3e-7,0.00001,[1.000049,0.,0.],[-0.04,0.,TAU-0.1])
	q.bodies.assign([star,target,bullet])
	q.rebaseline()
	var before_a:=semi_axis(target,star,q.g_constant)
	q.step(1e-8)
	var measurement:Dictionary=q.events[0].measurement
	var qa:Dictionary=Timeline.frame(q,1,"after").state
	var after_a:=semi_axis(qa.bodies[1],qa.bodies[0],q.g_constant)
	check(measurement.reference_name=="中心" and near(measurement.before_orbit.a_au,before_a) and near(measurement.after_orbit.a_au,after_a) and not near(before_a,after_a),"two-body pre/post axes match independent vis-viva with same reference")
	check(near(measurement.mass_a_before,3e-6) and near(measurement.mass_b_before,3e-7) and near(measurement.retained_mass,3.3e-6),"individual before masses and surviving mass are actual")
	var txt:=Timeline.describe(q,1)
	check("km/s" in txt and "M☉" in txt and "中心" in txt and "AU" in txt,"chat detail names reference and correct physical units")
	for i in 10:
		q.bodies.append(make_body(q,"新体"+str(i),"asteroid",1e-12,1e-9,star.p,star.v))
		q.step(1e-9)
	check(q.collision_frames.size()==Timeline.FRAME_LIMIT and not Timeline.frame(q,1,"before").ok and Timeline.frame(q,q.events[-1].event_id,"after").ok,"capture is bounded and evicted frames fail honestly")
	var saved:Dictionary=q.snapshot()
	q.restore(saved)
	check(q.collision_frames.is_empty() and not Timeline.frame(q,2,"before").ok and "km/s" in Timeline.describe(q,2),"disk-style restore preserves observations but no synthetic replay")
	var corrupt:Dictionary=saved.duplicate(true)
	corrupt.events[0].measurement.mass_a_before=-1.0
	check(not Storage.validate(corrupt).is_empty(),"negative recorded incoming mass rejected")
	corrupt=saved.duplicate(true)
	corrupt.events[0].measurement.after_orbit.eccentricity=-1.0
	check(not Storage.validate(corrupt).is_empty(),"invalid orbital elements rejected")
	var diskpath: String="user://timeline-regression-%s.json"%Time.get_ticks_usec()
	var disk:Dictionary={}
	if Storage.write_json(diskpath,saved)==OK: disk=Storage.read_experiment(diskpath)
	check(disk.get("ok",false),"new measured events survive actual JSON file round trip")
	q.events[0].erase("measurement")
	check(Storage.validate(q.snapshot())=="","legacy event without measurement remains valid")
	check("旧记录" in Timeline.describe(q,1),"legacy event lacking orbital telemetry remains readable")
	quit(int(failures>0))
