extends SceneTree
## Native app, real camera changes, real UID lifetimes and production event effects.
## PHYSICA_DISC_WAVE_SHOTS=/absolute/path enables actual Forward+ screenshots.
const S=preload("res://scripts/simulation.gd")
var app
var lab
var errors:=0
var shots:=OS.get_environment("PHYSICA_DISC_WAVE_SHOTS")
var start_draw:=0
func ck(ok:bool,label:String,observed=null):
	if not ok:errors+=1
	print(("PASS " if ok else "FAIL ")+label+" "+str(observed))
func _initialize():run.call_deferred()
func snap(label:String)->Image:
	for i in 2:await RenderingServer.frame_post_draw
	var im:Image=app.viewport3d.get_texture().get_image()
	ck(not im.is_empty(),"native pixels "+label)
	if shots!="":ck(im.save_png(shots.path_join(label+".png"))==OK,"saved "+label)
	return im
func count_diff(a:Image,b:Image)->int:
	var changed:=0
	for y in range(0,a.get_height(),2):
		for x in range(0,a.get_width(),2):
			var d:=a.get_pixel(x,y)-b.get_pixel(x,y)
			if maxf(absf(d.r),maxf(absf(d.g),absf(d.b)))>.075:changed+=1
	return changed
func subject(label:String,kind:String,m:float,rad:float,p:Array,uid:int)->Dictionary:
	var body:Dictionary=S.body(label,m,p,[0.,0.,0.],.14)
	body.merge({"kind":kind,"uid":uid,"physical_radius":rad},true)
	return body
func setup_scene(bodies:Array):
	app.sim.bodies.assign(bodies);app.sim.events.clear();app.sim.paused=true
	for item:Dictionary in bodies: app.sim._next_uid=maxi(app.sim._next_uid,int(item.uid)+1)
	app.sim.rebaseline();lab.setup();lab.set_process(false);lab.skip_flight()
	lab.focus_id=-1;lab.earth_moon_composed=false;lab.overview_composed=false
	lab.pair_mode="";lab.target=Vector3.ZERO;lab.distance=10.;lab.azimuth=PI*.5;lab.elevation=0.
	lab.update_visuals();lab.update_camera();lab.celestial.update(1.0)
	app._seed_disc_contacts()
func waves()->Array:
	return get_nodes_in_group(&"confirmed_contact_waves").filter(func(n):return is_instance_valid(n) and not n.is_queued_for_deletion())
# Independent tangent-angle oracle for two positive-depth physical spheres.
# Camera projections under test do not supply any value to this oracle.
func angular_gap(p:Vector3,q:Vector3,ra:float,rb:float)->float:
	var eye:Vector3=lab.camera.global_position
	return (p-eye).angle_to(q-eye)-asin(ra/p.distance_to(eye))-asin(rb/q.distance_to(eye))
func off_axis_and_batch()->void:
	var a:=subject("侧向甲","planet",3e-5,.00019,[0.,0.,-.64],31)
	var b:=subject("侧向乙","planet",4e-5,.00016,[0.,0.,.64],32)
	setup_scene([a,b])
	var rect:Rect2=lab.camera.get_viewport().get_visible_rect()
	var near_edge:=Vector2(rect.size.x*.13,rect.size.y*.405)
	var p:Vector3=lab.camera.project_position(near_edge,13.)
	var ra:float=lab.visual_radius(0);var rb:float=lab.visual_radius(1)
	var saved_out:=Vector3.ZERO;var saved_in:=Vector3.ZERO
	var approx_sum:=0.
	for i in range(1,800):
		var px:=float(i)*.5
		var q:Vector3=lab.camera.project_position(near_edge+Vector2.RIGHT*px,9.6)
		var gap:=angular_gap(p,q,ra,rb)
		var approx:float=near_edge.distance_to(lab.camera.unproject_position(p+lab.camera.global_basis.x*ra))+lab.camera.unproject_position(q).distance_to(lab.camera.unproject_position(q+lab.camera.global_basis.x*rb))
		if gap<-.0009 and px>approx+2.0:saved_in=q;approx_sum=approx
		if gap>.0012 and saved_in!=Vector3.ZERO:saved_out=q;break
	ck(saved_in!=Vector3.ZERO and saved_out!=Vector3.ZERO,"find near-edge positive and negative by independent 3-D geometry",approx_sum)
	if saved_in!=Vector3.ZERO and saved_out!=Vector3.ZERO:
		app.sim.bodies[0].p=lab.orbit_model(p)
		app.sim.bodies[1].p=lab.orbit_model(saved_out+lab.camera.global_basis.x*.7)
		lab.update_visuals();app._seed_disc_contacts();app.undo_stack.clear()
		var negative:Dictionary=app.run_tool("modify_property",{"uid":32,"property":"position","value":lab.orbit_model(saved_out)},false)
		ck(negative.ok and app.sim.events.is_empty() and app.sim.bodies.size()==2,"off-axis narrow visible gap is not inflated into a hit",angular_gap(p,saved_out,ra,rb))
		await snap("08-offaxis-gap")
		var positive:Dictionary=app.run_tool("modify_property",{"uid":32,"property":"position","value":lab.orbit_model(saved_in)},false)
		ck(positive.ok and app.sim.bodies.size()==1 and app.sim.events.size()==1 and waves().size()==1,"genuine off-axis limb overlap triggers exactly once",angular_gap(p,saved_in,ra,rb))
		await snap("09-offaxis-contact")
	a=subject("三重甲","planet",2e-5,.00017,[.10,0.,-.53],41)
	b=subject("三重乙","planet",3e-5,.00017,[0.,0.,0.],42)
	var c:=subject("三重丙","planet",4e-5,.00017,[-.10,0.,.53],43)
	setup_scene([a,b,c]);app.undo_stack.clear()
	var initial:Dictionary=app.sim.snapshot()
	var edits:=[]
	var center:Vector2=lab.camera.unproject_position(lab.bodies_visual[1].global_position)
	for spec in [[41,7.],[43,13.]]:
		edits.append({"tool":"modify_property","arguments":{"uid":spec[0],"property":"position","value":lab.orbit_model(lab.camera.project_position(center,spec[1]))}})
	var result:Dictionary=app.run_tool("apply_scene_edits",{"edits":edits},false)
	ck(result.ok and app.sim.events.size()==2 and app.sim.bodies.size()==1 and app.undo_stack.size()==1 and is_equal_approx(float(app.sim.bodies[0].m),9e-5),"three bodies on one sightline reconcile two actual edges in one transaction")
	await snap("10-three-body-contact")
	ck(app.sim.events.size()==2,"stationary remnant generates no duplicate")
	var restored:Dictionary=app.undo_last()
	var after:Dictionary=app.sim.snapshot()
	var changed=initial.keys().filter(func(k):return after.get(k)!=initial[k])
	ck(restored.ok and after==initial and waves().is_empty(),"one undo restores all three starting UIDs, positions and masses, clearing both effects",[restored.ok,changed,waves().size()])

func seven_simultaneous()->void:
	var all:=[]
	# Seven independent pairs. Each pair has different true depth; centers
	# for the other six occupy distinct viewport regions.
	for i in 14:
		all.append(subject("成对%d"%i,"planet",2e-6,.000027,[0.,0.,float(i)*.23],120+i))
	setup_scene(all)
	var edits:=[]
	var w:float=lab.camera.get_viewport().get_visible_rect().size.x
	var h:float=lab.camera.get_viewport().get_visible_rect().size.y
	for i in 7:
		var col:=i%4;var row:=floori(float(i)/4.)
		var where:=Vector2(w*(.15+.225*col),h*(.34+.32*row))
		var aa:Vector3=lab.camera.project_position(where,10.)
		var bb:Vector3=lab.camera.project_position(where+Vector2(0.,85.),12.)
		app.sim.bodies[2*i].p=lab.orbit_model(aa)
		app.sim.bodies[2*i+1].p=lab.orbit_model(bb)
		edits.append({"tool":"modify_property","arguments":{"uid":121+i*2,"property":"position","value":lab.orbit_model(lab.camera.project_position(where,12.))}})
	lab.update_visuals();app._seed_disc_contacts()
	var verdict:Dictionary=app.run_tool("apply_scene_edits",{"edits":edits},false)
	var picture:=await snap("11-seven-pairs-first-exposure")
	var marks=waves()
	var event_ids={};var drawn_ids={}
	for e in app.sim.events:event_ids[int(e.event_id)]=true
	for mark in marks:
		if mark.visible and mark.size.x>0: drawn_ids[int(mark.event_id)]=true
	ck(verdict.ok and app.sim.events.size()==7 and app.sim.bodies.size()==7 and marks.size()==7 and event_ids==drawn_ids and not picture.is_empty(),"seven simultaneous independent first touches keep all seven visible effects after a real viewport draw",[app.sim.events.size(),marks.size(),drawn_ids.keys()])

func run():
	if DisplayServer.get_name()=="headless" or RenderingServer.get_current_rendering_method()!="forward_plus":quit(2);return
	if shots!="":DirAccess.make_dir_recursive_absolute(shots)
	app=load("res://main.tscn").instantiate();root.add_child(app)
	app.set_physics_process(false);await process_frame
	lab=app.lab;start_draw=Engine.get_frames_drawn()
	var a:=subject("照明星","planet",4e-5,.00015,[0.,0.,-.65],11)
	var b:=subject("远侧星","planet",3e-5,.00012,[0.,0.,.65],12)
	setup_scene([a,b]);app.undo_stack.clear()
	await snap("01-separated")
	ck(app.sim.events.is_empty() and app.sim.bodies.size()==2,"separated initial seed")
	var saved:=app.sim.snapshot() as Dictionary
	lab.azimuth=0.;lab.update_camera()
	await snap("01b-camera-alignment")
	ck(app.sim.events.is_empty() and app.sim.bodies.size()==2,"rotating into a projected overlap never merges paused bodies")
	lab.azimuth=PI*.5;lab.update_camera()
	# The new camera sees the original model still separated. An actual
	# position edit now brings the projected discs together at 1.3 AU depth.
	var aa:Vector3=lab.bodies_visual[0].global_position
	var parallel:Vector3=(aa-lab.camera.global_position).normalized()
	var placed:Array=lab.orbit_model(aa+parallel*(1.3*lab.WORLD_PER_AU))
	var move:Dictionary=app.run_tool("modify_property",{"uid":12,"property":"position","value":placed},false)
	ck(move.ok,"user edit accepted",move.get("error",""))
	await snap("02-confirmed-merge")
	ck(app.sim.events.size()==1 and app.sim.bodies.size()==1,"one consumed body, no fragments")
	var event:Dictionary=app.sim.events.back() if not app.sim.events.is_empty() else {}
	ck(event.get("cause")=="display_disc_contact" and event.get("type")=="merge" and app.sim.time==saved.time,"screen cause without simulation time advance",event.get("cause"))
	ck(waves().size()==1,"one emission for one event",waves().size())
	if not waves().is_empty():
		var wave=waves()[0];var start:=Time.get_ticks_msec()
		while Time.get_ticks_msec()-start < 2150:await RenderingServer.frame_post_draw
		ck(is_instance_valid(wave) and wave.visible and wave.life_seconds>0.82 and wave.progress<1.0,"exposure still live after old flash expires",[Time.get_ticks_msec()-start,wave.life_seconds])
		wave.set_process(false)
		var on:=await snap("03-two-seconds-on");wave.hide();var off:=await snap("04-same-frame-wave-hidden")
		var pixels:=count_diff(on,off)
		ck(pixels>32,"effect rather than log is directly visible at 2 seconds",pixels)
	var undo:Dictionary=app.undo_last()
	await snap("05-undo")
	ck(undo.ok and app.sim.bodies.size()==2 and app.sim.events.is_empty() and waves().is_empty(),"undo restores history and seeds the surviving overlap")
	var hole:=subject("黑球","black_hole",10.0,S.schwarzschild_radius_au(10.),[0.,0.,-.65],21)
	var target:=subject("试验行星","planet",3e-6,.00003,[0.,0.,.65],22)
	setup_scene([hole,target]);lab.azimuth=0.;lab.update_camera();await snap("06-optical-hole-only")
	ck(app.sim.events.is_empty() and app.sim.bodies.size()==2,"projected black core/bright disk alone does not capture a distant body")
	var altered:Dictionary=app.run_tool("modify_property",{"uid":22,"property":"position","value":[0.,0.,-.64999]},false)
	await snap("07-black-ball-capture")
	var e:Dictionary=app.sim.events.back() if not app.sim.events.is_empty() else {}
	ck(altered.ok and e.get("type")=="capture" and app.sim.bodies.size()==1 and waves().size()==1 and waves()[0].capture,"real black ball gets distinct inward event",e.get("type"))
	await off_axis_and_batch()
	await seven_simultaneous()
	print("DISC_GUI errors=",errors," completed_draws=",Engine.get_frames_drawn()-start_draw," gpu=",RenderingServer.get_video_adapter_name())
	quit(int(errors>0))
