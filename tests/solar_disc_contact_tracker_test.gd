extends SceneTree
## Pure reproducible rule boundary and physical/legacy save controls; renderer
## app tests separately use the actual camera, frame clock, editing and pixels.
const Tracker=preload("res://scripts/solar_disc_contact_tracker.gd")
const S=preload("res://scripts/simulation.gd")
const Store=preload("res://scripts/storage.gd")
var bad:=0
func ck(yes:bool,label:String,info=null):
	print(("PASS " if yes else "FAIL ")+label," ",info)
	if not yes:bad+=1
func disc(id:int,x:float,k:="planet",parent:=-1,r:=10.)->Dictionary:
	return {"uid":id,"center":Vector2(x,5.),"radius":r,"kind":k,"visible":true,"parent_uid":parent}
func pair(q:Array,a:int,b:int)->bool:
	return q==[{"a":mini(a,b),"b":maxi(a,b)}]
func edge_tests():
	var t:=Tracker.new();var a:=disc(11,0.);var b:=disc(12,40.)
	var c:=disc(13,100.)
	ck(t.observe([c,b,a]).is_empty(),"seed only, no fake event")
	b.center.x=20.
	ck(pair(t.observe([a,c,b]),11,12),"exact tangent, stable UID under reorder, no edit or AU check")
	ck(t.observe([a,b,c]).is_empty(),"stationary overlap is a state, not an event")
	b.visible=false;t.observe([a,b,c]);b.visible=true
	ck(t.observe([b,c,a]).is_empty(),"blink or behind viewport cannot duplicate a consumed edge")
	b.visible=false;b.center.x=55.;t.observe([a,b,c],[],false,[b.uid])
	b.visible=true;b.center.x=19.
	ck(pair(t.observe([a,b,c],[],false,[b.uid]),a.uid,b.uid),"truly separated hidden discs can visibly re-enter and contact, not a silent offscreen event")
	b.center.x=21.;t.observe([a,b,c]);b.center.x=19.
	ck(pair(t.observe([a,b,c]),11,12),"untouch then re-enter fires once")
	var new_b:=disc(90,100.)
	ck(pair(t.observe([new_b,c,b,a]),13,90),"new object enters already touching")
	b.center.x=40.;new_b.center.x=160.;t.observe([a,b,c,new_b])
	a.center.x=100.;b.center.x=100.
	ck(t.observe([b,c,a,new_b])==[{"a":11,"b":12},{"a":11,"b":13},{"a":12,"b":13}],"simultaneous touches in UID order for safe topology revalidation")
	t.reset();b.center=a.center;t.observe([a,b])
	ck(t.observe([a,b]).is_empty(),"restoring pre-existing overlaps never detonates")
	b.center.x+=22.;t.observe([a,b]);b.radius=20.
	ck(pair(t.observe([a,b],[b.uid]),a.uid,b.uid),"changing radius can be the first contact")
	var big:=disc(900000000001,60.)
	t.reset();t.observe([a,big]);big.center=a.center
	ck(pair(t.observe([a,big]),a.uid,big.uid),"valid 64-bit stable ID does not alias a 32-bit index")
	t.reset();var hole:=disc(30,99.,"black_hole");t.observe([a,hole]);hole.center=a.center
	ck(t.observe([hole,a],[a.uid]).is_empty(),"projected accretion gas/black sphere never pretends distance is zero")
	var nan_body:=disc(16,30.);t.reset();t.observe([a,nan_body]);nan_body.center=Vector2(NAN,INF);nan_body.radius=INF
	ck(t.observe([nan_body,a]).is_empty(),"non-finite geometry produces no event")
func screen_edges():
	var t:=Tracker.new();var a:=disc(1,-9.202,"planet",-1,9.686);var b:=disc(2,-9.202,"planet",-1,9.686)
	a.viewport_rect=Rect2(0.,0.,1440.,900.);b.viewport_rect=a.viewport_rect
	a.center.y=441.28;b.center.y=480.;t.observe([a,b]);b.center.y=458.72
	ck(t.observe([a,b]).is_empty(),"two visible edge arcs with an entirely offscreen lens never touch onscreen")
	a.center.x=-1.;b.center.x=-1.
	ck(pair(t.observe([a,b]),1,2),"real two-disc intersection crossing viewport edge becomes visible")
	var q:=Tracker.new();a.center=Vector2(-10.,20.);b.center=Vector2(-10.,50.);a.radius=11.;b.radius=11.;q.observe([a,b])
	b.center=Vector2(-10.,20.)
	ck(pair(q.observe([a,b]),1,2),"contained discs with offscreen centres and an onscreen shared sliver count")
func satellites():
	var t:=Tracker.new();var p:=disc(400,5.);var m:=disc(401,5.,"moon",400);var other:=disc(402,80.)
	t.observe([p,m,other]);m.center.x=50.;t.observe([p,m,other]);m.center=p.center
	ck(t.observe([p,m,other]).is_empty(),"unedited parent-satellite stays exempt even through camera movement")
	ck(t.observe([p,m,other],[402]).is_empty(),"unrelated edit does not awaken resting moon")
	var seed:=t.snapshot()
	m.visible=false;m.satellite_visible=true
	ck(pair(t.observe([m,other,p],[m.uid]),400,401),"deliberate satellite edit immediately arms even if moon is a subpixel disc")
	ck(t.observe([p,m,other],[m.uid]).is_empty(),"continuous drag does not repeatedly explode")
	t.restore(seed);t.observe([p,m,other],[],true)
	ck(t.observe([p,m,other]).is_empty(),"undo dormant checkpoint restores immunity")
	var active:=t.snapshot();ck(not active.is_empty(),"checkpoint exists")
	t.observe([p,m,other],[400]);var awake:=t.snapshot()
	t.restore(awake);t.observe([p,m,other],[],true)
	m.center.x=30.;t.observe([p,m,other]);m.center=p.center
	ck(pair(t.observe([p,m,other]),400,401),"reseed/readonly replay preserves already-armed moon")
	t.reset();m.visible=true;t.observe([p,m,other]);other.center=m.center
	var h:=t.observe([p,m,other]);ck(h.has({"a":401,"b":402}) and not h.has({"a":400,"b":401}),"moon is never exempt with an unrelated body")
func spawned_satellite():
	var t:=Tracker.new();var planet:=disc(100,0.);var other:=disc(101,18.,"planet",-1,1.);var moon:=disc(102,12.,"moon",100,8.)
	t.observe([planet,other]);var h:=t.observe([planet,other,moon])
	ck(pair(h,101,102),"new declared satellite/contacting parent receives pair-only baseline, not impunity against third body")
	ck(pair(t.observe([moon,other,planet],[moon.uid]),100,102),"moving or resizing newly created moon activates overlap with its declared parent")
func separated_moon():
	var t:=Tracker.new();var a:=disc(3,0.);var b:=disc(4,60.,"moon",3)
	t.observe([a,b]);b.center.x=18.
	ck(pair(t.observe([a,b]),3,4),"initially separate moon is not granted permanent immunity")
	t.rearm_pair(3,4);ck(pair(t.observe([a,b]),3,4),"re-evaluate a live pair after a simultaneous merger")
	b.center.x=50.;t.observe([a,b]);b.center.x=18.;t.observe([a,b],[],true)
	ck(t.observe([a,b]).is_empty(),"camera-only reseeding is inert")
func make(s,name_:String,kind:String,m:float,r:float,p:Array,v:Array,draw:=.1):
	var b:=S.body(name_,m,p,v,draw);b.merge({"kind":kind,"physical_radius":r,"uid":s.allocate_uid()});s.bodies.append(b);return b
func scene():
	var s:=S.new();s.reset("orbit");s.bodies=[];return s
func black_balls():
	var s=scene()
	var hole:Dictionary=make(s,"tiny black ball","black_hole",10.,S.schwarzschild_radius_au(10.),[0.,0.,0.],[0.,0.,0.],.0001)
	var a:Dictionary=make(s,"real star","star",1.,.001,[-.0002,.0016,0.],[1000.,0.,0.])
	var contact:=S._contact(hole,a);var tide:=S.tidal_radius_au(hole,a)
	ck(contact<.0016 and .0016<tide,"geometry: transit inside old tidal region, outside opaque ball",[contact,tide])
	s.step(.0000004)
	ck(s.events.is_empty() and s.bodies.size()==2,"integrated tangential passage makes no physical debris or fake capture")
	a.p=[-.0002,.0016,0.];s.apply_swept_edit(1,a.p,[.0002,.0016,0.])
	ck(s.events.is_empty() and s.bodies.size()==2,"manual crossing of the old tidal region also creates no debris")
	s.apply_swept_edit(1,a.p,[0.,0.,0.])
	ck(s.events.size()==1 and s.events[0].type=="capture" and s.bodies.size()==1 and absf(hole.m-11.)<1e-12,"actual black ball contact swallows one object with one event")
	var q=scene();var bh=make(q,"black","black_hole",.001,S.schwarzschild_radius_au(.001),[0.,0.,0.],[0.,0.,0.])
	var p=make(q,"new","planet",1e-6,.00004,[.039,0.,0.],[0.,0.,0.]);var now:float=q.time
	var events:Array=q.settle_black_ball_edits([p.uid])
	ck(events.size()==1 and events[0].type=="capture" and q.time==now and q.bodies.size()==1,"spawn already inside dark ball settles without advancing time")
	ck(q.settle_display_pair(bh.uid,p.uid).is_empty(),"stale UID and a projected black hole cannot double settle")
func bookkeeping():
	var s=scene();var a=make(s,"A","planet",.002,.00002,[0.,0.,0.],[1.,0.,0.]);var b=make(s,"B","moon",.001,.00001,[0.,0.,5.],[-1.,0.,0.])
	s.rebaseline();s.capture_collision_frames=true
	var hit:Dictionary=s.settle_display_pair(a.uid,b.uid)
	ck(hit.get("cause")=="display_disc_contact" and hit.type=="merge" and s.bodies.size()==1 and not hit.has("fragment_uids"),"far-separated centres merge only via explicit display cause")
	ck(absf(float(a.m)-.003)<1e-12 and absf(float(a.p[2])-5./3.)<1e-12 and absf(float(a.v[0])-1./3.)<1e-12 and s.time==0.,"display rule preserves total mass, barycentre and momentum")
	var err:=Store.validate(s.snapshot());var restored:=S.new();restored.restore(s.snapshot())
	ck(err.is_empty() and restored.events[0].cause==hit.cause and S.CollisionTimeline.describe(restored,1).contains("不表示真实物理表面接触"),"display cause survives validated save/replay without claiming physical overlap",err)
	ck(s.settle_display_pair(a.uid,b.uid).is_empty() and s.events.size()==1,"already consumed pair cannot double settle")

func sphere(id:int,x:float,depth:float,r:float,focal:=800.)->Dictionary:
	var pp:=Vector2(720.,450.)
	var d:=disc(id,x,"planet",-1,r*focal/depth)
	d.center=Vector2(x,450.);d.camera_space=Vector3((x-pp.x)*depth/focal,0.,-depth);d.world_radius=r
	d.focal_px=Vector2(focal,focal);d.principal_px=pp;d.viewport_rect=Rect2(0.,0.,1440.,900.)
	return d
func sphere_edges():
	var a:=sphere(1,100.,12.,.414,1010.717);var b:=sphere(2,205.,10.,.414,1010.717)
	var t:=Tracker.new();var h:=t.observe([a,b]);b=sphere(2,182.083,10.,.414,1010.717)
	h=t.observe([a,b],[],false,[2])
	ck(a.center.distance_to(b.center)>a.radius+b.radius and h.size()==1 and h[0].has("pin"),"broadside sphere silhouettes touch even with separated approximate pixel circles",h)
	if not h.is_empty():
		var p:Vector2=h[0].pin
		var ray:=Vector3((p.x-720.)/1010.717,(450.-p.y)/1010.717,-1.).normalized()
		ck(ray.cross(a.camera_space).length()<=a.world_radius+1.e-5 and ray.cross(b.camera_space).length()<=b.world_radius+1.e-5,"reported contact pixel ray intersects both actual solid spheres",p)
	b=sphere(2,205.,10.,.414,1010.717)
	ck(t.probe_pending(a,b).is_empty() and t.observe([a,b],[],false,[2]).is_empty(),"genuine off-axis gap remains a miss, no indiscriminate radius inflation")
	var p:=sphere(1,-9.202,10.,.09);var q:=sphere(2,-9.202,10.,.09)
	p.center.y=443.5;p.camera_space.y=(450.-p.center.y)*10./800.
	q.center.y=456.5;q.camera_space.y=(450.-q.center.y)*10./800.
	var c:=Tracker._cone(p);var d:=Tracker._cone(q)
	ck(Tracker._theta(c.u,d.u)<c.alpha+d.alpha and t.probe_pending(p,q).is_empty(),"two actual sphere cones meet outside frame, but no common ray enters viewport")
	p.camera_space.x+=.09;q.camera_space.x+=.09
	ck(not t.probe_pending(p,q).is_empty(),"same silhouettes really intersect on the viewport edge")

func _initialize():
	edge_tests();screen_edges();sphere_edges();satellites();spawned_satellite();separated_moon();black_balls();bookkeeping()
	print("DISC_TRACKER_FAILURES=",bad);quit(1 if bad else 0)
