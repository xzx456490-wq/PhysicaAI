extends SceneTree
const S = preload("res://scripts/simulation.gd")
const Store = preload("res://scripts/storage.gd")
const M := 1.66012e-7
const R := 2439.7/149597870.7
var failures := 0
func ck(name_:String, ok:bool, data=null) -> void:
	if not ok: failures+=1
	print(("PASS " if ok else "FAIL ")+name_+" "+str(data))
func _initialize(): _run.call_deferred()
func scene(separation:float, tangent:float, radius:=R):
	var s:=S.new()
	s.reset()
	# Small draw radius (0.0001): the black ball (4e-5 AU) stays smaller than
	# Rt (0.0064 AU) so tidal disruption can be observed first. With the
	# default draw (0.1 -> ball 0.04 AU) every case below would be captured
	# by the ball before reaching Rt, under the 2026-12-09 black-ball rule.
	var h:=S.body("试验黑洞",10.0,[0.,0.,0.],[0.,0.,0.],0.0001)
	h.merge({"uid":s.allocate_uid(),"kind":"black_hole","physical_radius":S.schwarzschild_radius_au(10.0)})
	var p:=S.body("类水星",M,[separation,0.,0.],[0.,tangent,0.])
	p.merge({"uid":s.allocate_uid(),"kind":"planet","physical_radius":radius})
	s.bodies=[h,p]
	s.rebaseline()
	return s
func _run():
	var s=scene(0.001,20.0)
	var rt:=S.tidal_radius_au(s.bodies[0],s.bodies[1])
	var rs:=S.schwarzschild_radius_au(10)
	var big:Dictionary=s.bodies[0].duplicate(true); big.m*=8.0
	var dense:Dictionary=s.bodies[1].duplicate(true); dense.m*=8.0
	ck("Mercury/10Msun Roche estimate; mass and density scale continuously", absf(rt-.0064)<.0001 and absf(S.tidal_radius_au(big,s.bodies[1])/rt-2.)<1e-10 and absf(S.tidal_radius_au(s.bodies[0],dense)/rt-.5)<1e-10,rt)
	s.capture_collision_frames=true
	var uid:int=s.bodies[1].uid
	s.step(1e-10)
	ck("actual tangential release 0.001 AU outside the black ball disrupts, not a capture", s.events.size()==1 and s.events[0].get("cause")=="tidal_disruption" and s.events[0].type=="fragment" and s.bodies.size()==3 and s.bodies[0].m==10.0 and not s.paused)
	if s.events.is_empty(): quit(1); return
	var e:Dictionary=s.events[0]
	var total:=0.0;var px:=0.0;var py:=0.0
	for piece in e.fragment_details:
		total+=float(piece.mass_solar)
		px+=float(piece.mass_solar)*float(piece.position_au[0])
		py+=float(piece.mass_solar)*float(piece.velocity_au_yr[1])
	ck("debris birth COM, linear momentum, source mass and radius, and stable independent IDs",absf(total-M)<1e-20 and absf(px/M-.001)<1e-14 and absf(py/M-20.)<1e-12 and e.source_uid==s.bodies[0].uid and e.removed_uid==uid and not uid in e.fragment_uids and e.horizon_au==rs and e.separation_au>rs*1000)
	var v_before:float=s.bodies[1].v[0]-s.bodies[2].v[0]
	s.step(1e-8)
	ck("independent parcels develop a solver-driven velocity gradient",absf(float(s.bodies[1].v[0]-s.bodies[2].v[0])-v_before)>1e-3 and s.events.size()==1 and s.bodies[0].m==10.)
	var snap:Dictionary=s.snapshot()
	var before:Dictionary=S.CollisionTimeline.frame(s,1,"before")
	var after:Dictionary=S.CollisionTimeline.frame(s,1,"after")
	ck("actual before/after snapshots and distinct timeline description",before.ok and before.state.bodies.size()==2 and after.ok and after.state.bodies.size()==3 and "潮汐解体" in S.CollisionTimeline.describe(s,1) and "未计入吞并" in S.CollisionTimeline.describe(s))
	var path_="user://tidal-regression-%s.json"%Time.get_ticks_usec()
	var ok:bool=Store.write_json(path_,snap)==OK
	var saved:Dictionary=Store.read_experiment(path_)
	if FileAccess.file_exists(path_): DirAccess.remove_absolute(ProjectSettings.globalize_path(path_))
	ck("save/JSON reload retains source, true threshold and mass ledger",ok and saved.ok and saved.data.events[0].cause=="tidal_disruption",saved.get("error",""))
	snap.events[0].source_uid=snap.events[0].fragment_uids[0]
	ck("save rejects impossible source/parcel overlap",not Store.validate(snap).is_empty())
	snap=s.snapshot();snap.events[0].tidal_radius_au*=2.0
	ck("save rejects inconsistent tidal metadata",not Store.validate(snap).is_empty())
	s=scene(.01,400.)
	var start_e:float=s.energy()
	var min_r:=.01
	for _i in 100:
		s.step(2e-6)
		min_r=minf(min_r,S.distance64(s.bodies[0].p,s.bodies[-1].p))
	var end_r:=S.distance64(s.bodies[0].p,s.bodies[-1].p)
	ck("0.01 AU 400 AU/yr tangential unbound flight escapes intact",start_e>0.0 and not s.paused and s.events.is_empty() and min_r>rt and end_r>.035,{"periapsis_sample":min_r,"last_au":end_r})
	s=scene(.012,sqrt(4.*PI*PI*(10.+M)/.012))
	min_r=.012
	for _i in 300:
		s.step(1.5e-6)
		min_r=minf(min_r,S.distance64(s.bodies[0].p,s.bodies[-1].p))
	ck("bound near-circular orbit outside Roche zone completes >one orbit intact",s.energy()<0. and not s.paused and s.events.is_empty() and absf(min_r-.012)<1e-5 and s.time>0.00042,min_r)
	s=scene(.007,0.)
	s.bodies[1].v=[-9000.,0.,0.]
	s.step(1e-7)
	ck("inbound solver localizes first crossing to Roche boundary, not the black ball",s.events.size()==1 and absf(float(s.events[0].separation_au)-rt)<1e-9 and s.events[0].time>0.0 and s.bodies[0].m==10.0,s.events[0].get("separation_au") if not s.events.is_empty() else null)
	# A second, radial trajectory allows the independently integrated parcels
	# actually to cross later; this is not an assigned "accreted fraction".
	s=scene(.001,0.)
	var parent_event:=0
	var captured:=0
	for step_i in 1000:
		if s.bodies.size()==1 or s.paused: break
		var nearest:=INF
		for j in range(1,s.bodies.size()): nearest=minf(nearest,S.distance64(s.bodies[0].p,s.bodies[j].p))
		s.step(minf(2e-8,0.12*sqrt(pow(nearest,3.)/(s.g_constant*10.))))
	for event in s.events:
		if event.get("cause")=="tidal_disruption": parent_event=event.event_id
		if event.type=="capture" and parent_event in event.parent_event_ids and event.time>0.: captured+=1
	ck("radial debris really crosses later: independent captures with progenitor lineage",parent_event==1 and captured==2 and s.bodies.size()==1 and absf(s.bodies[0].m-10.-M)<1e-14 and Store.validate(s.snapshot()).is_empty(),{"captures":captured,"years":s.time,"issue":s.step_issue})
	s=scene(.01,20.)
	for step_i in 100:
		if not s.events.is_empty() or s.paused: break
		s.step(1e-6)
	ck("slow outer tangential launch is not an escape: later tidal entry",not s.events.is_empty() and s.events[0].get("cause")=="tidal_disruption" and s.events[0].time>0. and absf(s.events[0].separation_au-rt)<1e-8)
	s=scene(.5*rs,0.)
	s.step(1e-15)
	ck("seeded actual black-ball penetration takes precedence and conserves mass",s.events.size()==1 and s.events[0].type=="capture" and s.bodies.size()==1 and absf(s.bodies[0].m-10.-M)<1e-14)
	s=scene(.001,20.)
	s.collision_mode="ignore"
	s.step(1e-9)
	ck("disabled contacts do not manufacture tidal events",s.events.is_empty() and s.bodies.size()==2)
	s=scene(.001,20.)
	for i in 62:
		var small:=S.body("容量占位%d"%i,1e-10,[100.+i,0.,0.],[0.,0.,0.])
		small.merge({"uid":s.allocate_uid(),"kind":"body","physical_radius":0.0})
		s.bodies.append(small)
	s.step(1e-9)
	ck("at cap pause with no mass loss, partial break or bogus capture",s.paused and s.time==0.0 and s.events.is_empty() and s.bodies.size()==64 and "64" in s.step_issue)
	print("BLACK_HOLE_TIDES_FAILURES=",failures)
	quit(1 if failures else 0)
