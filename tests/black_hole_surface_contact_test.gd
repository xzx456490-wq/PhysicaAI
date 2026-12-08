extends SceneTree
const Sim = preload("res://scripts/simulation.gd")
const Store = preload("res://scripts/storage.gd")
const R := 695700.0 / 149597870.7
var failures:=0
func _initialize(): go.call_deferred()
func ck(label:String,ok:bool,val=null):
	if not ok: failures+=1
	print(("PASS " if ok else "FAIL ")+label+" "+str(val))
func scene(m:float,p:Array,v:Array,kind:="star"):
	var s:=Sim.new(); s.reset()
	var star:=Sim.body("试验太阳",1.0,[0.,0.,0.],[0.,0.,0.],0.24)
	star.merge({"kind":kind,"uid":s.allocate_uid(),"physical_radius":R})
	var h:=Sim.body("试验黑洞",m,p,v,0.8)
	h.merge({"kind":"black_hole","uid":s.allocate_uid(),"physical_radius":Sim.schwarzschild_radius_au(m)})
	s.bodies=[star,h];s.rebaseline();return s
func count(s,t:String)->int:
	var n:=0
	for e in s.events:
		if e.type==t: n+=1
	return n
func go():
	var m:=0.001;var speed:=9000.
	# Start/end outside photosphere; the physical graze is inside the requested step.
	var s=scene(m,[-1.6*R,0.8*R,0.],[speed,0.,0.])
	s.capture_collision_frames=true; s.step(3.2*R/speed)
	ck("swept graze yields one envelope event",count(s,"surface_transit")==1 and s.bodies.size()==2 and not s.paused,s.step_issue)
	if count(s,"surface_transit")==1:
		var e:Dictionary=s.events[0]
		ck("true threshold, 3D normal and disk-independent surface anchor", e.cause=="stellar_envelope_contact" and absf(e.separation_au-(R+Sim.schwarzschild_radius_au(m)))<1e-10 and e.removed_uid==-1 and e.target_uid==s.bodies[0].uid and absf(Sim.distance64(e.position,e.contact_position)-R)<1e-12 and Sim.CollisionTimeline.frame(s,e.event_id,"after").ok and "未吞入" in Sim.CollisionTimeline.describe(s,e.event_id),e)
	ck("mass and momentum unchanged, no artificial capture",s.bodies.size()==2 and s.bodies[0].m==1. and s.bodies[1].m==m and absf(s.bodies[0].v[0]+m*s.bodies[1].v[0]-speed*m)<1e-9 and count(s,"capture")==0)
	var miss=scene(m,[-1.6*R,0.,1.04*R],[speed,0.,0.]);miss.step(3.2*R/speed)
	ck("positive 3D clearance: projected crossing is inert",miss.events.is_empty() and miss.bodies.size()==2 and not miss.paused)
	s=scene(m,[R*0.9,0.,0.],[40.,0.,0.]);s.capture_collision_frames=true
	for i in 6: s.step(1e-10)
	ck("initially inside on resume does not spam each step",count(s,"surface_transit")==1 and s.bodies.size()==2)
	var state:Dictionary=s.snapshot();var dir:=ProjectSettings.globalize_path("user://")
	DirAccess.make_dir_recursive_absolute(dir)
	var path:=dir.path_join("surface-regression-%d.json"%Time.get_ticks_usec())
	var write_ok:=Store.write_json(path,state)==OK;var parsed:=Store.read_experiment(path)
	if FileAccess.file_exists(path): DirAccess.remove_absolute(path)
	ck("disk JSON round-trip during real transit",write_ok and parsed.ok,parsed.get("error"))
	if parsed.ok:
		var loaded:=Sim.new();loaded.restore(parsed.data);loaded.step(1e-10)
		ck("restore keeps one-shot latch",count(loaded,"surface_transit")==1)
	if not s.events.is_empty():
		var invalid:Dictionary=state.duplicate(true);invalid.events[0].separation_au*=1000.
		ck("reject forged off-surface transit",not Store.validate(invalid).is_empty())
	s.bodies[1].p=[1.5*R,0.,0.];s.step(1e-10)
	s.bodies[1].p=[0.9*R,0.,0.];s.step(1e-10)
	ck("exit/reentry re-arms cue",count(s,"surface_transit")==2)
	for k in ["planet","moon","custom"]:
		var p=scene(m,[R*0.8,0.,0.],[0.,0.,0.],k);p.step(1e-10)
		ck("physical "+k+" surface is not gas or whole-body capture",count(p,"surface_transit")==1 and p.events[0].cause=="material_surface_contact" and p.events[0].target_kind==k and p.bodies.size()==2 and Store.validate(p.snapshot()).is_empty())
	var transit=scene(m,[R*0.9,0.,0.],[0.,0.,0.])
	transit.step(1e-10)
	transit.bodies[1].p=[2.*R,0.,0.];transit.rebaseline()
	transit.bodies[1].p=[0.95*R,0.,0.];transit.rebaseline()
	ck("paused edit away/back emits no preview",count(transit,"surface_transit")==1)
	transit.step(1e-10)
	ck("first real advance after editing back produces exactly one new entry",count(transit,"surface_transit")==2)
	var deep=scene(10.,[0.5*Sim.schwarzschild_radius_au(10.),0.,0.],[1.,0.,0.])
	deep.step(1e-12)
	ck("already inside true horizon: capture, not an envelope transit",count(deep,"capture")==1 and count(deep,"surface_transit")==0 and deep.bodies.size()==1)
	var near=scene(m,[-1.6*R,0.8*R,0.],[speed,0.,0.])
	for b in near.bodies: b.p[2]+=30.0
	near.step(3.2*R/speed)
	ck("same physical graze at 30 AU is unchanged",count(near,"surface_transit")==1 and near.events[0].get("cause")=="stellar_envelope_contact" and absf(near.events[0].separation_au-(R+Sim.schwarzschild_radius_au(m)))<1e-10)
	var off=scene(m,[R*0.8,0.,0.],[0.,0.,0.]);off.collision_mode="ignore";off.step(1e-10)
	ck("contacts off gives no cue",off.events.is_empty() and off.bodies.size()==2)
	# Follow actual accelerated radial motion; don't assign a captured mass fraction.
	var big=scene(10.,[3.*R,0.,0.],[-400.,0.,0.])
	var big_uid:int=big.bodies[1].uid
	for i in 250:
		if big.paused or big.bodies.size()==1: break
		big.step(3.0/365.25/60.)
	ck("massive hole disrupts Sun at Rt before the photosphere or horizon",not big.events.is_empty() and big.events[0].get("cause")=="tidal_disruption" and count(big,"surface_transit")==0 and absf(big.events[0].separation_au-R*pow(10.,1./3.))<1e-9)
	var ledger:=[]
	for e in big.events: ledger.append([e.type,e.time,e.mass_after])
	ck("genuine subsequent radial captures, conserved mass/momentum and hole UID",big.bodies.size()==1 and count(big,"capture")==2 and not big.paused and big.bodies[0].uid==big_uid and absf(big.bodies[0].m-11.)<1e-10 and absf(big.bodies[0].v[0]*11.+4000.)<1e-6 and Store.validate(big.snapshot()).is_empty(),{"events":ledger,"issue":big.step_issue,"time":big.time})
	print("BLACK_HOLE_SURFACE_FAILURES=",failures);quit(1 if failures else 0)
