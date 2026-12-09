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
	# Keep both the black ball and the legacy Roche estimate measurable.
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
	s.step(1e-9)
	ck("entering only the old tidal zone keeps the intact body and source mass",s.events.is_empty() and s.bodies.size()==2 and s.bodies[1].uid==uid and s.bodies[0].m==10. and s.bodies[1].m==M)
	# Captured on the unmodified f670ebf3 interpreter, not emitted by new code.
	var saved:=Store.read_experiment("res://tests/fixtures/pre_disc_policy_tide.json")
	ck("old tidal archive still validates",saved.ok,saved.get("error",""))
	if not saved.ok:quit(1);return
	var historical:=S.new();historical.restore(saved.data)
	# Decimal values in legacy JSON are rounded on reload; compare the barycentre
	# and velocity against the mass actually reloaded, not an unrounded constant.
	var e:Dictionary=historical.events[0];var total:=0.;var px:=0.;var py:=0.
	for piece in e.fragment_details:
		total+=float(piece.mass_solar);px+=float(piece.mass_solar)*float(piece.position_au[0]);py+=float(piece.mass_solar)*float(piece.velocity_au_yr[1])
	ck("old archive keeps fragment lineage, mass, barycentre and momentum",e.cause=="tidal_disruption" and historical.bodies.size()==3 and absf(total/M-1.)<2e-9 and absf(px/total-.001)<1e-12 and absf(py/total-20.)<1e-10 and int(e.removed_uid) not in e.fragment_uids and absf(float(e.horizon_au)/rs-1.)<2e-9 and "潮汐解体" in S.CollisionTimeline.describe(historical,1),[e.cause,historical.bodies.size(),total-M,px/M-.001,py/M-20.,e.horizon_au-rs,S.CollisionTimeline.describe(historical,1)])
	var v0:float=historical.bodies[1].v[0]-historical.bodies[2].v[0];historical.step(1e-8)
	ck("already saved parcels continue under true differential gravity, without new fragment events",absf(historical.bodies[1].v[0]-historical.bodies[2].v[0]-v0)>1e-3 and historical.events.size()==1)
	var snap:Dictionary=historical.snapshot();snap.events[0].source_uid=snap.events[0].fragment_uids[0]
	ck("save rejects impossible source/parcel overlap",not Store.validate(snap).is_empty())
	snap=historical.snapshot();snap.events[0].tidal_radius_au*=2.
	ck("save rejects inconsistent old tidal metadata",not Store.validate(snap).is_empty())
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
	ck("inbound path crosses Roche radius with ordinary gravity but no event",s.events.is_empty() and S.distance64(s.bodies[0].p,s.bodies[1].p)<rt and s.bodies[0].m==10.)
	# Continue a radial trajectory until actual black-ball contact.
	s=scene(.001,0.)
	var captured:=0
	for step_i in 1000:
		if s.bodies.size()==1 or s.paused: break
		var nearest:=INF
		for j in range(1,s.bodies.size()): nearest=minf(nearest,S.distance64(s.bodies[0].p,s.bodies[j].p))
		s.step(minf(2e-8,0.12*sqrt(pow(nearest,3.)/(s.g_constant*10.))))
	for event in s.events:
		if event.type=="capture" and event.parent_event_ids.is_empty() and event.time>0.:captured+=1
	ck("whole planet crosses black ball once, with original mass",s.events.size()==1 and captured==1 and s.bodies.size()==1 and absf(s.bodies[0].m-10.-M)<1e-14 and Store.validate(s.snapshot()).is_empty(),{"captures":captured,"years":s.time,"issue":s.step_issue})
	s=scene(.01,20.)
	for step_i in 100:
		if not s.events.is_empty() or s.paused: break
		s.step(1e-6)
	ck("slow non-escaping launch creates no fragments before ball contact",not s.paused and (s.events.is_empty() or (s.events.size()==1 and s.events[0].type=="capture")))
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
	ck("full 64-body system crosses legacy Roche zone normally without allocating debris",not s.paused and s.time>0. and s.events.is_empty() and s.bodies.size()==64)
	print("BLACK_HOLE_TIDES_FAILURES=",failures)
	quit(1 if failures else 0)
