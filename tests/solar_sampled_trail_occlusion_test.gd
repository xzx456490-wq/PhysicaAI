extends SceneTree
## Native Forward+ occlusion regression. A free camera measures the SAME screen
## strip in every case. The orbit trail comes from the real integrator + sampler;
## no pixels, line vertices, account saves, or camera poses copied from a user.
const S=preload("res://scripts/simulation.gd")
const AU_KM := 149597870.7
const SUN_AU := 695700./AU_KM
var app
var lab
var out:=OS.get_environment("PHYSICA_SAMPLED_TRAIL_SHOTS")
var bad:=0
var common_center:=Vector2.INF
func _initialize(): run.call_deferred()
func check(v:bool,label:String,payload=null):
	if not v: bad+=1
	print(("PASS " if v else "FAIL ")+label," ",payload)
func snap(key:String)->Image:
	var first:=Engine.get_frames_drawn()
	for i in 3: await RenderingServer.frame_post_draw
	var im:Image=app.viewport3d.get_texture().get_image()
	check(Engine.get_frames_drawn()-first>=2 and not im.is_empty(),"real frame "+key,Engine.get_frames_drawn()-first)
	if not out.is_empty():check(im.save_png(out.path_join(key+".png"))==OK,"saved "+key)
	return im
# Use exact paired pixels on both sides of the Sun, not colour heuristics:
# different GPUs need not assign the same RGB values to a cyan trail.
func diff(a:Image,b:Image,c:Vector2,r:float,strip:bool=true)->Dictionary:
	var hit:=0;var mid:=0;var sky:=0;var max_mid:=0.;var max_sky:=0.
	var h:=4. if strip else r*1.8
	for y in range(maxi(0,floori(c.y-h)),mini(a.get_height(),ceili(c.y+h)+1)):
		for x in range(maxi(0,floori(c.x-r*1.8)),mini(a.get_width(),ceili(c.x+r*1.8)+1)):
			var p:=Vector2(x+.5,y+.5)
			var q:=absf(p.x-c.x)/r if strip else p.distance_to(c)/r
			if q>.55 and (q<1.16 or q>1.65):continue
			var d:=a.get_pixel(x,y)-b.get_pixel(x,y)
			var v:=maxf(absf(d.r),maxf(absf(d.g),absf(d.b)))
			if q<=.55:max_mid=maxf(max_mid,v)
			else:max_sky=maxf(max_sky,v)
			if v<=.025:continue
			hit+=1
			if q<=.55:mid+=1
			else:sky+=1
	return {"changed":hit,"disk":mid,"sky":sky,"max_disk":max_mid,"max_sky":max_sky}
func fixture(variant:int,overlap:bool):
	var visual:float=SUN_AU*lab.WORLD_PER_AU*lab.OVERVIEW_STAR_MAG
	var z:float=visual*[-1.45,.55,1.45][variant]
	var sun:=S.body("太阳",1.,[0.,0.,0.],[0.,0.,0.],.30)
	sun.merge({"kind":"star","physical_radius":SUN_AU,"uid":app.sim.allocate_uid()})
	var tracer:=S.body("轨迹采样体",1.e-13,[-.72,0.,z/lab.WORLD_PER_AU],[1000.,0.,0.],.004)
	tracer.merge({"kind":"asteroid","physical_radius":1.e-7,"uid":app.sim.allocate_uid()})
	app.sim.time=0.;app.sim.events.clear();app.sim.bodies=[sun,tracer]
	if overlap:
		var hole:=S.body("盘后黑洞",.001,[.045,.06,-.055],[0.,0.,0.],.14)
		hole.merge({"kind":"black_hole","physical_radius":S.schwarzschild_radius_au(.001),"uid":app.sim.allocate_uid()})
		app.sim.bodies.append(hole)
	app.sim.rebaseline();lab.setup();lab.update_visuals()
	lab.skip_flight();lab.focus_id=-1;lab.overview_composed=false;lab.earth_moon_composed=false
	lab.orbital_closeup=false;lab.solar_closeup=false;lab.flight_start_us=-1
	lab.target=Vector3.ZERO;lab.azimuth=0.;lab.elevation=0.;lab.distance=10.
	lab.update_camera();lab.celestial.update(4.)
	# Sample 121 distinct steps rather than injecting a screen-space polyline.
	lab.record_trails()
	for i in 120:
		app.sim.step(.000012)
		lab.update_visuals();lab.record_trails()
	lab._refresh_trail_mesh();lab.update_camera();lab.celestial.update(4.)
	var state:Dictionary=app.sim.snapshot()
	var sn:MeshInstance3D=lab.bodies_visual[0];var cam:Camera3D=lab.camera
	var rad:float=lab.visual_radius(0)
	var sc:=cam.unproject_position(sn.global_position)
	var rp:=sc.distance_to(cam.unproject_position(sn.global_position+cam.global_basis.x*rad))
	var scene:String=("overlap" if overlap else "no-hole")+"-"+["back","front-inside-draw","front-outside-draw"][variant]
	var samples:PackedFloat64Array=lab._solar_paths[1]
	var min_z:=INF;var max_z:=-INF;var lo:=INF;var hi:=-INF;var ys:=0.;var count:=0
	for j in range(0,samples.size(),3):
		var v:Vector3=lab.orbit_world([samples[j],samples[j+1],samples[j+2]])
		var px:=cam.unproject_position(v);lo=minf(lo,px.x);hi=maxf(hi,px.x)
		if absf(px.x-sc.x)>.55*rp:continue
		var dz:float=cam.global_basis.z.dot(v-sn.global_position)
		min_z=minf(min_z,dz);max_z=maxf(max_z,dz);ys=maxf(ys,absf(px.y-sc.y));count+=1
	check(samples.size()==363 and app.sim.time>.0014 and app.sim.events.is_empty() and absf(rad-visual)<.0001,"solver produced real separated samples "+scene,[samples.size()/3,app.sim.time,rad])
	check((common_center==Vector2.INF or common_center.distance_to(sc)<1.) and count>=15 and ys<2. and lo<sc.x-1.65*rp and hi>sc.x+1.65*rp,"same screen strip and both sky portions actually traversed "+scene,[sc,rp,ys,lo,hi,count])
	if common_center==Vector2.INF:common_center=sc
	check((max_z< -rad if variant==0 else (min_z>SUN_AU*lab.WORLD_PER_AU and max_z<.62*rad if variant==1 else min_z>rad)),"sampled geometric depth (not projected overlap) "+scene,[min_z,max_z])
	var f:=float(sn.get_meta("optical_depth_factor",1.))
	check((f<.25 if overlap else is_equal_approx(f,1.)) and lab.focus_id<0 and not lab.black_hole_psf_rect.visible,"free view, controlled depth compression "+scene,f)
	var gas:MeshInstance3D=null
	if overlap:gas=lab.bodies_visual[2].get_node("AccretionEmission")
	var prior:Image
	for disk in ([false,true] if overlap else [false]):
		if gas!=null:gas.visible=disk
		var key:String=scene+("-gas" if disk else "-bare")
		lab.trail_node.hide();var off:=await snap(key+"-off")
		lab.trail_node.show();var on:=await snap(key+"-on")
		var d:=diff(off,on,sc,rp);print("SAMPLED_TRAIL ",key," ",JSON.stringify(d))
		check(d.sky>25,"outer path remains visible "+key,d)
		if variant==0:check(d.disk<8,"true rear path hidden across Sun "+key,d)
		elif variant==2:check(d.disk>30,"genuine front path retained "+key,d)
		else:
			# This front track belongs to another body. Both geometric cases are
			# intentional: full-size Sun occludes it, compressed depth does not.
			check(d.disk>30 if overlap else d.disk<8,"neutral control for independent path inside illustrative shell "+key,d)
		if disk:
			var g:=diff(prior,off,sc,rp,false)
			print("GAS_ONLY ",key," ",JSON.stringify(g))
			check(g.disk<25 and g.sky>40,"rear disk toggles independently outside photosphere "+key,g)
		prior=off
	check(app.sim.snapshot()==state,"pixel captures did not advance physics "+scene)
# Compare identical oblique tracks with different owners. The Sun's own recorded
# centreline ends at its centre. The independently moving probe stops outside the
# actual photosphere (to avoid turning an occlusion test into a collision).
func owner_case(own:bool):
	var start:=.50 if own else .56
	var sun:=S.body("太阳",1.,[start,0.,.75*start] if own else [0.,0.,0.],[-1000.,0.,-750.] if own else [0.,0.,0.],.3)
	sun.merge({"kind":"star","physical_radius":SUN_AU,"uid":app.sim.allocate_uid()})
	var tracer:=S.body("对照采样体",1.e-13,[-2.,1.,1.] if own else [start,0.,.75*start],[0.,0.,0.] if own else [-1000.,0.,-750.],.004)
	tracer.merge({"kind":"asteroid","physical_radius":1.e-7,"uid":app.sim.allocate_uid()})
	var h:=S.body("遮挡对照黑洞",.001,[.045+sun.p[0],.06,-.055+sun.p[2]],sun.v,.14)
	h.merge({"kind":"black_hole","physical_radius":S.schwarzschild_radius_au(.001),"uid":app.sim.allocate_uid()})
	app.sim.bodies=[sun,tracer,h];app.sim.time=0.;app.sim.events.clear();app.sim.rebaseline();lab.setup();lab.update_visuals()
	lab.skip_flight();lab.focus_id=-1;lab.overview_composed=false;lab.earth_moon_composed=false
	lab.orbital_closeup=false;lab.solar_closeup=false;lab.flight_start_us=-1;lab.target=Vector3.ZERO;lab.azimuth=0.;lab.elevation=0.;lab.distance=10.
	lab.update_camera();lab.record_trails()
	for i in 125:
		app.sim.step(.000004);lab.update_visuals();lab.record_trails()
	lab._refresh_trail_mesh();lab.update_camera();lab.celestial.update(4.)
	var scene:="self" if own else "independent"
	var sn:MeshInstance3D=lab.bodies_visual[0];var cam:Camera3D=lab.camera
	var s:=cam.unproject_position(sn.global_position)
	var rad:float=lab.visual_radius(0)
	var r:=s.distance_to(cam.unproject_position(sn.global_position+cam.global_basis.x*rad))
	var samples:PackedFloat64Array=lab._solar_paths[0 if own else 1]
	var same_rays:=0;var zmin:=INF;var zmax:=-INF;var dy:=0.
	for j in range(0,samples.size(),3):
		var p:Vector3=lab.orbit_world([samples[j],samples[j+1],samples[j+2]])
		var px:=cam.unproject_position(p)
		var q:float=(px.x-s.x)/r
		if q<.32 or q>.55:continue
		same_rays+=1;dy=maxf(dy,absf(px.y-s.y))
		var z:float=cam.global_basis.z.dot(p-sn.global_position)
		zmin=minf(zmin,z);zmax=maxf(zmax,z)
	check(samples.size()==378 and app.sim.events.is_empty() and s.distance_to(common_center)<1. and same_rays>=8 and dy<1. and zmin>.15*rad and zmax<.55*rad,"matching projected geometry and measured front depth of "+scene,[same_rays,dy,zmin,zmax,s])
	for reorder in [false,true]:
		var case_name:=scene+("-reordered" if reorder else "")
		if reorder:
			app.sim.bodies=[tracer,h,sun];lab.update_visuals();lab._refresh_trail_mesh();lab.update_camera();lab.celestial.update(4.)
			check(lab._solar_paths[2 if own else 0]==samples,"reordering bodies keeps every original history sample "+case_name)
		lab.trail_node.hide();var off:=await snap("owner-"+case_name+"-off");lab.trail_node.show();var on:=await snap("owner-"+case_name+"-on")
		var count:=0;var peak:=0.;var sky:=0
		for y in range(floori(s.y-3.),ceili(s.y+3.)+1):
			for x in range(floori(s.x+.32*r),ceili(s.x+1.50*r)+1):
				var q:float=(x+.5-s.x)/r
				if not (q<=.55 or q>=1.16):continue
				var c:=on.get_pixel(x,y)-off.get_pixel(x,y)
				var v:=maxf(absf(c.r),maxf(absf(c.g),absf(c.b)))
				if q<=.55:peak=maxf(peak,v)
				if v>.025:
					if q<=.55:count+=1
					else:sky+=1
		print("OWNER_TRAIL ",case_name," crop=",count," sky=",sky," peak=",peak)
		check(sky>=10,"sampled "+case_name+" path really draws outside Sun",sky)
		if own:check(count<=3,"Sun's own path terminates behind its visible photosphere "+case_name,count)
		else:check(count>12,"independent true front history survives in the same part of the enlarged Sun "+case_name,count)
func run():
	if DisplayServer.get_name()=="headless" or RenderingServer.get_current_rendering_method()!="forward_plus":
		push_error("Native Forward+ renderer needed");quit(2);return
	if not out.is_empty() and (not out.is_absolute_path() or DirAccess.make_dir_recursive_absolute(out)!=OK):
		push_error("Use an absolute writable screenshot directory");quit(2);return
	app=load("res://main.tscn").instantiate();root.add_child(app);app.set_physics_process(false);await process_frame
	lab=app.lab;lab.set_process(false);app.submit_chat("/暂停");app.prompt_box.release_focus();app.transcript.hide()
	for overlap in [false,true]:
		for variant in 3: await fixture(variant,overlap)
	for own in [true,false]:await owner_case(own)
	print("SAMPLED_TRAIL_FAILURES=",bad," GPU=",RenderingServer.get_video_adapter_name());quit(1 if bad else 0)
