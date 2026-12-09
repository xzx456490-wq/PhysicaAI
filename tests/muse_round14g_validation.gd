extends SceneTree
# Runs against a real main.tscn, with no model credentials or network calls.
# -- --muse-baseline (246cbee comparison), --muse-images=/absolute/dir
# and optionally --muse-legacy=/absolute/snapshot/from-the-old-version.json
const S = preload("res://scripts/simulation.gd")
const MAPS := {"水星":"mercury.jpg","金星":"venus_atmosphere.jpg","地球":"earth_day.jpg","火星":"mars.jpg","木星":"jupiter.jpg","土星":"saturn.jpg","天王星":"uranus.jpg","海王星":"neptune.jpg"}
var app
var failures: Array = []
var checks := 0
var old := false
var images := ""
var legacy := ""
var metrics: Array = []
func _initialize(): run.call_deferred()
func ck(ok:bool,msg:String,value=null):
	checks+=1
	print(("PASS " if ok else "FAIL ")+msg+" "+str(value))
	if not ok: failures.append(msg)
func idx(name_:String)->int:
	for i in app.sim.bodies.size():
		if app.sim.bodies[i].name==name_: return i
	return -1
func snap(tag:String, samples:=3):
	if images.is_empty(): return
	await RenderingServer.frame_post_draw
	var start:=Time.get_ticks_usec()
	for i in samples: await RenderingServer.frame_post_draw
	var elapsed:=Time.get_ticks_usec()-start
	var image: Image=root.get_texture().get_image()
	ck(not image.is_empty() and image.save_png(images.path_join(tag+".png"))==OK, "framebuffer "+tag,image.get_size())
	metrics.append({"view":tag,"post_draw_signals":samples,"elapsed_us":elapsed,"drawn_fps":1e6*samples/maxf(1,elapsed)})
func reset_default():
	app.create_experiment("orbit")
	app.submit_chat("/暂停")
	app.lab.skip_flight()
	app.lab.set_process(false)
func light_pose(label:String):
	var i:=idx(label)
	app.submit_chat("/聚焦 "+label)
	app.lab.skip_flight()
	var center:Vector3=app.lab.bodies_visual[i].global_position
	var sun:Vector3=app.lab.bodies_visual[idx("太阳")].global_position
	# Visit the actual surface on its day side in its real position. Never move the planet.
	var view:Vector3=(sun-center).normalized().rotated(Vector3.UP,0.3)
	app.lab.azimuth=atan2(view.x,view.z)
	app.lab.elevation=asin(clampf(view.y,-1.,1.))
	app.lab.distance=app.lab.visual_radius(i)*(7.5 if label=="土星" else 4.5)
	app.lab.update_camera()
	app.lab.celestial.update(1.0)
	app.transcript.hide()
func surfaces():
	var seen:Dictionary={}
	for label in MAPS:
		var i:=idx(label)
		if i<0: ck(false,"missing catalog planet "+label); continue
		var mesh:MeshInstance3D=app.lab.bodies_visual[i]
		var mat:ShaderMaterial=mesh.material_override
		var earth:bool=label=="地球"
		var tex=mat.get_shader_parameter("day_map")
		var path_:String=tex.resource_path if tex is Texture2D else ""
		var expected:bool=(not old or label in ["地球","火星","木星","土星"])
		ck(path_.get_file()==str(MAPS[label]) if expected else path_.is_empty(),"actual "+label+" day map",path_)
		if expected and tex is Texture2D:
			ck(not seen.has(path_) and maxi(tex.get_width(),tex.get_height())<=4096,"unique and <=4K "+label,Vector2i(tex.get_width(),tex.get_height()))
			seen[path_]=true
		for param in ["night_map","normal_map","specular_map","cloud_map"]:
			var binding=mat.get_shader_parameter(param)
			ck((binding is Texture2D and "earth_" in binding.resource_path) if earth else binding==null,"Earth-only "+param+" on "+label)
		var cloud_layer:=false
		for child in mesh.get_children():
			if child is MeshInstance3D and child.material_override is ShaderMaterial and child.material_override.shader.resource_path.ends_with("/clouds.gdshader"): cloud_layer=true
		ck(cloud_layer==earth,"Earth-only cloud shell "+label)
		if not images.is_empty():
			light_pose(label)
			await snap(str(MAPS[label]).get_basename(),2)
	var moon=app.lab.bodies_visual[idx("月球")].material_override
	ck(moon.get_shader_parameter("albedo_map")!=null and moon.get_shader_parameter("height_map")!=null,"lunar pair intact")
func setprop(label:String,prop:String,x:Array):
	var r:Dictionary=app.run_tool("modify_property",{"name":label,"property":prop,"value":x},false)
	ck(r.get("ok",false),"live validated "+label+" "+prop,r.get("error",""))
func velocity_sum(bodies:Array)->Array:
	var result:=[0.0,0.0,0.0,0.0]
	for b in bodies:
		result[3]+=b.m
		for j in 3: result[j]+=b.m*b.v[j]
	return result
func contact():
	reset_default()
	var e:int=idx("地球")
	var m:int=idx("水星")
	var M:Dictionary=app.sim.bodies[m]
	var rs:float=M.physical_radius+app.sim.bodies[e].physical_radius
	var pos:Array=M.p.duplicate()
	var target:Vector3=S.vector(M.p)*app.lab.WORLD_PER_AU
	app.lab.release_view()
	app.lab.skip_flight()
	app.lab.target=target
	app.lab.azimuth=0.0
	app.lab.elevation=0.0
	app.lab.distance=0.02
	app.lab.update_camera()
	var depth:Vector3=app.lab.camera.global_basis.z
	for k in 3: pos[k]+=depth[k]*(59000.0/149597870.7+rs)
	if not old:
		var prior=app.sim.snapshot();var budget=velocity_sum(app.sim.bodies)
		setprop("地球","position",pos)
		var ev:Dictionary={} if app.sim.events.is_empty() else app.sim.events.back()
		var end=velocity_sum(app.sim.bodies)
		ck(ev.get("cause")=="display_disc_contact" and ev.get("type")=="merge" and absf((S.distance64(pos,M.p)-rs)*149597870.7-59000.0)<.1,"59k km of vacuum does not override the visible-disc first touch",ev.get("cause"))
		ck(app.sim.bodies.size()==prior.bodies.size()-1 and not ev.has("fragment_uids"),"one survivor; no new debris")
		ck(absf(end[3]-budget[3])<2e-14 and absf(end[0]-budget[0])+absf(end[1]-budget[1])+absf(end[2]-budget[2])<5e-12,"mass and momentum conserved")
		ck(not app.lab.find_children("ConfirmedMergeWave_*","",true,false).is_empty(),"native scene graph produced a confirmed merge exposure")
		await snap("ordinary-display-contact")
		app.submit_chat("/撤销")
		ck(app.sim.snapshot()==prior,"exact pre-edit snapshot after undo")
		return
	setprop("地球","position",pos)
	var px:float=app.lab.camera.unproject_position(app.lab.bodies_visual[e].global_position).distance_to(app.lab.camera.unproject_position(app.lab.bodies_visual[m].global_position))
	app.submit_chat("/继续")
	app._physics_process(1e-7)
	var gap:float=(S.distance64(app.sim.bodies[e].p,app.sim.bodies[m].p)-rs)*149597870.7
	ck(absf(gap-59000.0)<100.0 and px<1.0 and app.sim.events.is_empty(),"59k km along same projected pixel, no contact",[gap,px])
	app.submit_chat("/暂停")
	var pos2:Array=M.p.duplicate()
	pos2[0]-=4.*rs
	setprop("地球","position",pos2)
	var v:Array=M.v.duplicate();v[0]+=500.0
	var previous:Dictionary=app.sim.snapshot()
	setprop("地球","velocity",v)
	var budget:Array=velocity_sum(app.sim.bodies)
	var count:int=app.sim.bodies.size()
	app.submit_chat("/继续")
	app._physics_process(10.0*rs/500.0/app.SOLAR_YEARS_PER_SECOND)
	if app.sim.events.is_empty(): ck(false,"swept collision produces solver event"); return
	var ev:Dictionary=app.sim.events.front()
	ck(ev.type==("fragment" if old else "merge") and ev.impact_speed>450. and ev.time>0.0,"swept high energy Earth/Mercury with external endpoints",[ev.type,ev.impact_speed])
	var end:Array=velocity_sum(app.sim.bodies)
	var err:float=maxf(absf(end[0]-budget[0]),maxf(absf(end[1]-budget[1]),absf(end[2]-budget[2])))
	ck(absf(end[3]-budget[3])<2e-14 and err<2e-12,"mass and linear momentum conservation",[end[3]-budget[3],err])
	if not old:
		ck(app.sim.bodies.size()==count-1 and not ev.has("fragment_uids") and not ev.has("fragment_details"),"one survivor, no collision fragments")
		ck(app.lab.find_children("ContactFlash_*","",true,false).size()==1 and app.lab.find_children("BodyPowder","",true,false).is_empty() and app.lab.find_children("DustCloud","",true,false).is_empty(),"simple contact flash with no dust")
	app.transcript.hide()
	await snap("swept-ordinary-contact")
	# Resume is a state change on some project versions. Unwind only actual user commands.
	for attempt in 4:
		if idx("水星")>=0 and app.sim.events.is_empty() and app.sim.bodies[idx("地球")].v==previous.bodies[e].v: break
		app.submit_chat("/撤销")
	ck(idx("水星")>=0 and app.sim.events.is_empty() and app.sim.bodies[idx("地球")].v==previous.bodies[e].v,"undo restores prior live pair and pre-edit velocity")
func compact(offset:float,ray:float,kind:String)->Dictionary:
	var s=S.new()
	s.reset()
	# Small draw radius (0.0001): the black ball (4e-5 AU) stays smaller than
	# Rt (0.0064 AU) so the tidal case can disrupt first. With the default
	# draw (0.1 -> ball 0.04 AU) the miss and tidal cases would both be
	# captured by the ball under the 2026-12-09 rule.
	var h=S.body("测试洞",10.,[0.,0.,0.],[0.,0.,0.],0.0001)
	h.merge({"uid":s.allocate_uid(),"kind":"black_hole","physical_radius":S.schwarzschild_radius_au(h.m)})
	var p=S.body("过境体",1.66012e-7,[.001,0.,0.] if ray>0 else [-.001,offset,0.],[0.,20.,0.] if ray>0 else [9000.,0.,0.])
	p.merge({"uid":s.allocate_uid(),"kind":kind,"physical_radius":ray})
	s.bodies=[h,p];s.rebaseline()
	s.step(1e-10 if ray>0 else 3e-7)
	return {"bodies":s.bodies.size(),"events":s.events,"paused":s.paused}
func black_hole():
	reset_default()
	var rs:=S.schwarzschild_radius_au(10.)
	# 1e-4 AU is just outside the 4e-5 AU black ball. The old 60*Rs offset
	# (1.8e-5 AU) is inside the ball under the new rule.
	var miss:=compact(1e-4,0.,"body")
	var hit:=compact(0.,0.,"body")
	var tidal:=compact(0.,2439.7/149597870.7,"planet")
	ck(miss.bodies==2 and miss.events.is_empty() and not miss.paused,"off-axis just outside the black ball escapes intact")
	ck(hit.bodies==1 and hit.events.size()==1 and hit.events[0].type=="capture","touching the black ball still captures")
	ck((tidal.bodies>2 and tidal.events[0].get("cause","")=="tidal_disruption") if old else (tidal.bodies==2 and tidal.events.is_empty()),"historical tidal criterion" if old else "outside black ball, no new tidal fragments")
	app.submit_chat("/黑洞演示")
	app.lab.skip_flight()
	app.transcript.hide()
	ck(get_nodes_in_group("live_capture_marks").is_empty(),"no capture flare for merely starting the demo")
	await snap("bh-before-capture")
	for i in 1440:
		app._physics_process(1.0/120.0)
		if not get_nodes_in_group("live_capture_marks").is_empty(): break
	var cues:=get_nodes_in_group("live_capture_marks")
	if cues.size()!=1: ck(false,"real solver demo produces one optical cue"); return
	ck(app.sim.events.size()==1 and app.sim.events[0].type=="capture" and idx("绕行行星")>=0 and idx("直落质点")==-1,"optics does not consume the flyby orbit")
	cues[0].set_process(false);cues[0].set_phase(.32)
	app.submit_chat("/聚焦 演示黑洞")
	app.lab.skip_flight()
	app.transcript.hide()
	await snap("bh-live-capture")
func belt():
	reset_default()
	var state:Dictionary=app.sim.snapshot()
	var original_cam:Vector3=app.lab.camera.global_position
	var belt_node=app.lab.get("main_belt")
	if old:
		ck(belt_node==null,"baseline has no main belt")
		return
	if belt_node==null: ck(false,"belt is attached to live lab"); return
	var radii:Array=[]
	var low:=INF;var high:=-INF;var up:=0;var down:=0;var moved:=0
	var count:int=belt_node.SAMPLE_COUNT
	var c:Vector3=app.lab.bodies_visual[idx("太阳")].global_position
	for i in count:
		var p:Vector3=belt_node.sample_world(i,0.)-c
		var elems:Dictionary=belt_node.sample_elements(i)
		if not elems.has("a"): ck(false,"orbital element a");return
		radii.append(float(elems.a));low=minf(low,p.length());high=maxf(high,p.length())
		if p.y>0.001: up+=1
		if p.y<-.001: down+=1
		if (belt_node.sample_world(i,.03)-(p+c)).length()>0.001: moved+=1
	radii.sort()
	ck(count>=96 and radii[0]>1.8 and radii[-1]<3.7 and radii[-1]-radii[0]>.65 and up>count*.20 and down>count*.20 and moved>count*.95,"distributed/inclined/propagated tracers (a in AU)",[count,radii[0],radii[-1],up,down,moved])
	ck(high-low>app.lab.WORLD_PER_AU*.5,"not a single thin circular line")
	var cameras:Array=[]
	for view in [["","oblique"],[" 俯视","top"],[" 近景","close"]]:
		app.submit_chat("/小行星带"+str(view[0]))
		app.lab.skip_flight()
		app.lab.update_camera()
		cameras.append(app.lab.camera.global_position)
		ck(app.lab.camera.global_position.distance_to(original_cam)>.01 and app.sim.snapshot()==state,"real chat camera-only "+view[1])
		app.transcript.hide()
		await snap("main-belt-"+str(view[1]),6)
		if not images.is_empty():
			# A/B uses the same clock/camera/simulation: isolate the belt, do not add fake tracers.
			var shown:Image=root.get_texture().get_image()
			belt_node.hide()
			await snap("control-no-belt-"+str(view[1]),3)
			var hidden:Image=root.get_texture().get_image()
			belt_node.show()
			await RenderingServer.frame_post_draw
			await RenderingServer.frame_post_draw
			var replay:Image=root.get_texture().get_image()
			var changed:=0
			var bins:Dictionary={}
			# Reject pixels animated even with belt ON at both times. Exclude the composer.
			for y in range(shown.get_height()*3/4):
				for x in shown.get_width():
					var a:=shown.get_pixel(x,y);var b:=hidden.get_pixel(x,y);var c1:=replay.get_pixel(x,y)
					var proof:float=maxf(minf(absf(a.r-b.r),absf(c1.r-b.r))-absf(a.r-c1.r),maxf(minf(absf(a.g-b.g),absf(c1.g-b.g))-absf(a.g-c1.g),minf(absf(a.b-b.b),absf(c1.b-b.b))-absf(a.b-c1.b)))
					if proof>0.028:
						changed+=1
						bins[Vector2i(x/24,y/24)]=true
			ck(changed>=60 and bins.size()>=3,"rendered belt actually changes distributed pixels in "+view[1],[changed,bins.size()])
	ck(cameras[0].distance_to(cameras[1])>.1 and cameras[1].distance_to(cameras[2])>.1,"distinct real viewpoints")
	ck(app.lab.target.distance_to(belt_node.sample_world(0,app.sim.time))<.01,"close view actually targets representative rock")
func backcompat():
	if legacy.is_empty() and FileAccess.file_exists("res://tests/fixtures/pre_merge_fragment_save.json"): legacy="res://tests/fixtures/pre_merge_fragment_save.json"
	if legacy.is_empty(): return
	reset_default()
	await process_frame
	var r:Dictionary=app.load_experiment(legacy)
	await process_frame
	if not r.get("ok",false): ck(false,"genuine historic legacy snapshot loads",r);return
	var n:int=app.sim.bodies.size()
	var before:Dictionary=app.sim.snapshot()
	ck(app.sim.events.size()>=1 and app.sim.events[0].type=="fragment" and app.lab.find_children("ContactFlash_*","",true,false).is_empty(),"old fragment history loaded without replay",[app.sim.events[0].type if not app.sim.events.is_empty() else "missing",app.lab.find_children("ContactFlash_*","",true,false).size()])
	app.submit_chat("/撤销")
	ck(app.sim.events.is_empty() and app.sim.bodies.size()!=n and before.events.size()>0,"legacy load can be undone")
func run():
	for a in OS.get_cmdline_user_args():
		if a=="--muse-baseline":old=true
		if a.begins_with("--muse-images="):images=a.trim_prefix("--muse-images=")
		if a.begins_with("--muse-legacy="):legacy=a.trim_prefix("--muse-legacy=")
	if not images.is_empty() and (DisplayServer.get_name()=="headless" or RenderingServer.get_current_rendering_method()!="forward_plus" or not images.is_absolute_path()):
		push_error("native Forward+ with absolute output path required");quit(2);return
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	app.set_physics_process(false)
	await process_frame
	reset_default()
	await surfaces()
	await contact()
	await black_hole()
	await belt()
	await backcompat()
	if not images.is_empty():
		var file:=FileAccess.open(images.path_join("draw-frames.json"),FileAccess.WRITE)
		if file: file.store_string(JSON.stringify(metrics,"\t"))
		else: ck(false,"write post-draw metrics")
	print("MUSE_ROUND14G checks=",checks," failures=",failures," native=",not images.is_empty())
	app.queue_free();await process_frame
	quit(1 if not failures.is_empty() else 0)
