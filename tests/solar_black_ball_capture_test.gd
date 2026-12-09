extends SceneTree
## Black-ball capture rule (2026-12-09, user decision): a body is swallowed
## when it touches the black ball drawn on screen, not when its centre
## crosses Rs. Covers the three cases the rule must settle:
## - touching the ball captures at once (event capture, body removed);
## - orbiting just outside the ball does not capture;
## - a tidal parcel (physical_radius 0) is captured when its centre reaches
##   the ball, and never passes through it.
## Also documents the known unreasonable consequence instead of excepting it:
## a tiny hole swallows a whole star on contact.
## Run headless:
## godot --headless --path . --script tests/solar_black_ball_capture_test.gd
const Sim = preload("res://scripts/simulation.gd")
const R := 695700.0 / 149597870.7
var failures:=0
func _initialize(): go.call_deferred()
func ck(label:String,ok:bool,val=null):
	if not ok: failures+=1
	print(("PASS " if ok else "FAIL ")+label+" "+str(val))
func hole(m:float,p:Array,v:Array,draw:float)->Dictionary:
	var h:=Sim.body("试验黑洞",m,p,v,draw)
	h.merge({"kind":"black_hole","uid":-1,"physical_radius":Sim.schwarzschild_radius_au(m)})
	return h
func body_at(label:String,m:float,p:Array,v:Array,draw:float,phys:float,kind:String)->Dictionary:
	var b:=Sim.body(label,m,p,v,draw)
	b.merge({"kind":kind,"uid":-1,"physical_radius":phys})
	return b
func scene(bodies:Array)->Sim:
	var s:=Sim.new(); s.reset()
	for b in bodies: b.uid=s.allocate_uid()
	s.bodies=bodies;s.rebaseline();return s
func count(s,t:String)->int:
	var n:=0
	for e in s.events:
		if e.type==t: n+=1
	return n
func go():
	# 1. Touching the ball captures at once.
	var draw:=0.14
	var ball:=Sim.black_ball_radius_au(hole(10.,[0.,0.,0.],[0.,0.,0.],draw))
	ck("black ball radius matches the drawn ball",absf(ball-0.056)<1e-12,ball)
	var sun:=body_at("试验太阳",1.,[0.,0.,0.],[0.,0.,0.],0.24,R,"star")
	var h:=hole(10.,[ball+R-1e-6,0.,0.],[0.,0.,0.],draw)
	var s:=scene([sun,h])
	s.step(1e-10)
	ck("centre inside ball plus physical radius captures at once",count(s,"capture")==1 and s.bodies.size()==1 and s.bodies[0].kind=="black_hole" and absf(s.bodies[0].m-11.)<1e-12,s.step_issue)
	# 2. Just outside the ball, in a circular orbit, no capture.
	# Relative circular speed uses the total mass (11 Msun); the margin
	# (0.03 AU) is far larger than the eccentricity from any residual error.
	var r_orbit:=ball+R+0.03
	var v_circ:=sqrt(4.*PI*PI*11./r_orbit)
	var s2:=scene([body_at("试验太阳",1.,[0.,0.,0.],[0.,0.,0.],0.24,R,"star"),
		hole(10.,[r_orbit,0.,0.],[0.,v_circ,0.],draw)])
	for i in 200:
		s2.step(0.0002)
		if not s2.events.is_empty(): break
	ck("circular orbit just outside the ball does not capture",s2.events.is_empty() and s2.bodies.size()==2 and not s2.paused,{"time":s2.time,"issue":s2.step_issue})
	# 3. Even when the illustrative black ball is smaller than the estimated
	# tide radius, a newly infalling star survives intact until real ball contact.
	var tiny_ball:=Sim.black_ball_radius_au(hole(10.,[0.,0.,0.],[0.,0.,0.],0.0001))
	ck("tiny draw gives a tiny ball below Rt",absf(tiny_ball-0.00004)<1e-12 and tiny_ball< R*pow(10.,1./3.),tiny_ball)
	var big:=scene([body_at("试验太阳",1.,[3.*R,0.,0.],[-400.,0.,0.],0.24,R,"star"),
		hole(10.,[0.,0.,0.],[0.,0.,0.],0.0001)])
	var reached_tidal_zone:=false
	for i in 10000:
		if big.paused or big.bodies.size()==1: break
		big.step(0.0000001)
		if big.bodies.size()==2:
			var d:=Sim.distance64(big.bodies[0].p,big.bodies[1].p)
			if d<R*pow(10.,1./3.) and d>R+tiny_ball and big.events.is_empty():
				reached_tidal_zone=true
	ck("crossing the reference tidal radius leaves the actual star intact",reached_tidal_zone)
	ck("the first ball contact swallows the original whole star once; no parcels",big.bodies.size()==1 and count(big,"capture")==1 and count(big,"fragment")==0 and is_equal_approx(float(big.bodies[0].m),11.) and not big.paused,{"events":big.events.size(),"issue":big.step_issue})
	# An existing zero-radius material parcel (e.g. a legacy save) is still
	# ordinary matter. It does not gain a different trigger or duplicate mass.
	var parcel:=scene([body_at("历史物质团",.01,[tiny_ball*2.,0.,0.],[-500.,0.,0.],.00001,0.,"asteroid"),hole(10.,[0.,0.,0.],[0.,0.,0.],.0001)])
	for i in 3000:
		if parcel.paused or parcel.bodies.size()==1:break
		parcel.step(1e-9)
	ck("existing point parcel is swallowed at the ball without creating new debris",count(parcel,"capture")==1 and count(parcel,"fragment")==0 and parcel.bodies.size()==1 and absf(float(parcel.bodies[0].m)-10.01)<1e-10,parcel.step_issue)
	# 4. The known unreasonable consequence, documented not excepted: a
	# 0.001 Msun hole with the default draw swallows the whole Sun on contact.
	var small:=scene([body_at("试验太阳",1.,[0.,0.,0.],[0.,0.,0.],0.24,R,"star"),
		hole(0.001,[Sim.black_ball_radius_au(hole(0.001,[0.,0.,0.],[0.,0.,0.],0.14))+R-1e-6,0.,0.],[0.,0.,0.],0.14)])
	small.step(1e-10)
	ck("tiny hole touching the Sun swallows it whole (rule as decided)",count(small,"capture")==1 and small.bodies.size()==1 and absf(small.bodies[0].m-1.001)<1e-12,small.step_issue)
	print("BLACK_BALL_CAPTURE_FAILURES=",failures);quit(1 if failures else 0)
