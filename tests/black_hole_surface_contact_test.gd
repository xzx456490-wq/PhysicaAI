extends SceneTree
## Black-ball capture rule (2026-12-09, user decision): a body is swallowed
## when it touches the black ball drawn on screen (draw radius, capped at
## 0.40 world units), not when its centre crosses Rs. This file was rewritten
## for that rule; the old surface_transit expectations are gone:
## - a swept crossing of the ball is a capture, not an envelope event;
## - "inside the envelope but outside the ball" no longer exists: the envelope
##   sphere (R + Rs) always lies inside the capture sphere (R + ball), so no
##   live surface_transit can be recorded any more. The transit machinery stays
##   only for old saves (restore/validate below still exercise it);
## - the tidal-disruption case keeps a small draw radius (0.0001) so the ball
##   (4e-5 AU) stays smaller than Rt and disruption still happens first.
## Run headless:
## godot --headless --path . --script tests/black_hole_surface_contact_test.gd
const Sim = preload("res://scripts/simulation.gd")
const Store = preload("res://scripts/storage.gd")
const R := 695700.0 / 149597870.7
const BALL := 0.08 # black-ball radius in AU for the default scene draw 0.8
var failures:=0
func _initialize(): go.call_deferred()
func ck(label:String,ok:bool,val=null):
	if not ok: failures+=1
	print(("PASS " if ok else "FAIL ")+label+" "+str(val))
func scene(m:float,p:Array,v:Array,kind:="star",draw:=0.8):
	var s:=Sim.new(); s.reset()
	var star:=Sim.body("试验太阳",1.0,[0.,0.,0.],[0.,0.,0.],0.24)
	star.merge({"kind":kind,"uid":s.allocate_uid(),"physical_radius":R})
	var h:=Sim.body("试验黑洞",m,p,v,draw)
	h.merge({"kind":"black_hole","uid":s.allocate_uid(),"physical_radius":Sim.schwarzschild_radius_au(m)})
	s.bodies=[star,h];s.rebaseline();return s
func count(s,t:String)->int:
	var n:=0
	for e in s.events:
		if e.type==t: n+=1
	return n
func before_distance(s,event_id:int)->float:
	var f:=Sim.CollisionTimeline.frame(s,event_id,"before")
	if not f.ok: return -1.0
	var st:Dictionary=f.state
	var a:Dictionary=st.bodies[0]; var b:Dictionary=st.bodies[1]
	return Sim.distance64(a.p,b.p)
func go():
	var m:=0.001;var speed:=9000.
	var C:=BALL+R
	# Start/end outside the black ball; the swept crossing is inside the step.
	var s=scene(m,[-1.6*C,0.8*C,0.],[speed,0.,0.])
	s.capture_collision_frames=true; s.step(3.2*C/speed)
	ck("swept crossing of the black ball yields one capture",count(s,"capture")==1 and s.bodies.size()==1 and not s.paused,s.step_issue)
	if count(s,"capture")==1:
		var e:Dictionary=s.events[0]
		ck("capture at the black-ball surface, not Rs", e.removed=="试验太阳" and e.survivor=="试验黑洞" and absf(e.mass_after-1.001)<1e-12 and absf(before_distance(s,e.event_id)-C)<1e-9 and Sim.CollisionTimeline.frame(s,e.event_id,"after").ok and "捕获" in Sim.CollisionTimeline.describe(s),e)
	ck("capture conserves mass and momentum, no transit recorded",s.bodies.size()==1 and absf(s.bodies[0].m-1.001)<1e-12 and absf(s.bodies[0].v[0]*1.001-speed*m)<1e-9 and count(s,"surface_transit")==0)
	var miss=scene(m,[-1.6*C,0.,1.04*C],[speed,0.,0.]);miss.step(3.2*C/speed)
	ck("positive 3D clearance outside the ball: projected crossing is inert",miss.events.is_empty() and miss.bodies.size()==2 and not miss.paused)
	s=scene(m,[R*0.9,0.,0.],[40.,0.,0.]);s.capture_collision_frames=true
	for i in 6: s.step(1e-10)
	ck("initially inside the ball captures once, then stays quiet",count(s,"capture")==1 and s.bodies.size()==1)
	var state:Dictionary=s.snapshot();var dir:=ProjectSettings.globalize_path("user://")
	DirAccess.make_dir_recursive_absolute(dir)
	var path:=dir.path_join("surface-regression-%d.json"%Time.get_ticks_usec())
	var write_ok:=Store.write_json(path,state)==OK;var parsed:=Store.read_experiment(path)
	if FileAccess.file_exists(path): DirAccess.remove_absolute(path)
	ck("disk JSON round-trip during real capture",write_ok and parsed.ok,parsed.get("error"))
	if parsed.ok:
		var loaded:=Sim.new();loaded.restore(parsed.data);loaded.step(1e-10)
		ck("restore keeps one capture, no duplicate",count(loaded,"capture")==1)
	if not s.events.is_empty():
		var invalid:Dictionary=state.duplicate(true);invalid.events[0].contact_position=[1e10,0.,0.]
		ck("reject forged off-ball capture",not Store.validate(invalid).is_empty())
	# A paused edit never previews an event; the first real advance settles it.
	var transit=scene(m,[0.09,0.,0.],[0.,0.,0.])
	transit.step(1e-10)
	transit.bodies[1].p=[2.*R,0.,0.];transit.rebaseline()
	transit.bodies[1].p=[0.95*R,0.,0.];transit.rebaseline()
	ck("paused edit into the ball emits no preview",count(transit,"capture")==0 and transit.bodies.size()==2)
	transit.step(1e-10)
	ck("first real advance after editing in produces exactly one capture",count(transit,"capture")==1 and transit.bodies.size()==1)
	for k in ["planet","moon","custom"]:
		var p=scene(m,[R*0.8,0.,0.],[0.,0.,0.],k);p.step(1e-10)
		ck("physical "+k+" touching the ball is captured whole",count(p,"capture")==1 and p.bodies.size()==1 and Store.validate(p.snapshot()).is_empty())
	var deep=scene(10.,[0.5*Sim.schwarzschild_radius_au(10.),0.,0.],[1.,0.,0.])
	deep.step(1e-12)
	ck("already inside the black ball: capture, not an envelope transit",count(deep,"capture")==1 and count(deep,"surface_transit")==0 and deep.bodies.size()==1)
	var near=scene(m,[-1.6*C,0.8*C,0.],[speed,0.,0.])
	for b in near.bodies: b.p[2]+=30.0
	near.step(3.2*C/speed)
	ck("same crossing of the ball at 30 AU is unchanged",count(near,"capture")==1 and near.bodies.size()==1)
	var off=scene(m,[R*0.8,0.,0.],[0.,0.,0.]);off.collision_mode="ignore";off.step(1e-10)
	ck("contacts off gives no capture",off.events.is_empty() and off.bodies.size()==2)
	# Follow actual accelerated radial motion; don't assign a captured mass fraction.
	# Small draw radius (0.0001): the ball (4e-5 AU) stays smaller than Rt, so
	# the Sun is still disrupted before it reaches the ball.
	var big=scene(10.,[3.*R,0.,0.],[-400.,0.,0.],"star",0.0001)
	var big_uid:int=big.bodies[1].uid
	for i in 250:
		if big.paused or big.bodies.size()==1: break
		big.step(3.0/365.25/60.)
	ck("massive hole disrupts Sun at Rt before the black ball",not big.events.is_empty() and big.events[0].get("cause")=="tidal_disruption" and count(big,"surface_transit")==0 and absf(big.events[0].separation_au-R*pow(10.,1./3.))<1e-9)
	var ledger:=[]
	for e in big.events: ledger.append([e.type,e.time,e.mass_after])
	ck("genuine subsequent ball captures, conserved mass/momentum and hole UID",big.bodies.size()==1 and count(big,"capture")==2 and not big.paused and big.bodies[0].uid==big_uid and absf(big.bodies[0].m-11.)<1e-10 and absf(big.bodies[0].v[0]*11.+4000.)<1e-6 and Store.validate(big.snapshot()).is_empty(),{"events":ledger,"issue":big.step_issue,"time":big.time})
	print("BLACK_HOLE_SURFACE_FAILURES=",failures);quit(1 if failures else 0)
