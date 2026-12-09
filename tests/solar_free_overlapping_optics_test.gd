extends SceneTree
## Native synthetic regression: no save, prerecorded frames, or measured user coordinates.
## In this map, real objects are well separated but the illustrative Sun encloses the
## hole's display centre. Screen-space overlap alone cannot decide front/back.
const S = preload("res://scripts/simulation.gd")
const SUN_KM := 695700.0
const AU_KM := 149597870.7
var app
var lab
var failures := 0
var out := OS.get_environment("PHYSICA_FREE_TRANSIT_SHOTS")
func _initialize() -> void: run.call_deferred()
func ck(yes:bool,label:String,data=null):
	if not yes: failures+=1
	print(("PASS " if yes else "FAIL ")+label+" "+str(data))
func snap(label:String) -> Image:
	var n:=Engine.get_frames_drawn()
	for i in 3: await RenderingServer.frame_post_draw
	var image:Image=app.viewport3d.get_texture().get_image()
	ck(Engine.get_frames_drawn()-n>=2 and not image.is_empty(),"completed optical draw "+label)
	if not out.is_empty(): ck(image.save_png(out.path_join(label+".png"))==OK,"saved "+label)
	return image
func disk_radius_px(cam:Camera3D,center:Vector3,r:float,h:float) -> float:
	var z:float=-cam.to_local(center).z
	return h*.5*r/(tan(deg_to_rad(cam.fov*.5))*sqrt(z*z-r*r))
func scalar(c:Color) -> float: return c.r*.2126+c.g*.7152+c.b*.0722
# The inner Sun is well away from the antialiased limb/bloom. A real shadow
# darkens it while a gas sheet brightens/desaturates it. Check these separately:
# "some pixels changed" would let a white streak with no opaque core pass.
func measure(off:Image,on:Image,sc:Vector2,sr:float,hc:Vector2,hr:float)->Dictionary:
	var inside:=0;var strong:=0;var center_n:=0;var dark:=0;var band_n:=0;var bright:=0;var max_d:=0.
	for y in range(maxi(0,floori(sc.y-sr)),mini(on.get_height(),ceili(sc.y+sr))):
		for x in range(maxi(0,floori(sc.x-sr)),mini(on.get_width(),ceili(sc.x+sr))):
			var pixel:=Vector2(x+.5,y+.5)
			if pixel.distance_to(sc)>.80*sr:continue
			var before:=off.get_pixel(x,y);var after:=on.get_pixel(x,y)
			var dv:=after-before
			var d:=maxf(absf(dv.r),maxf(absf(dv.g),absf(dv.b)))
			inside+=1;max_d=maxf(max_d,d)
			if d>0.085:strong+=1
			var q:=pixel.distance_to(hc)/hr
			if q<.76:
				center_n+=1
				if scalar(after)<scalar(before)-.12:dark+=1
			elif q<2.70 and q>1.04:
				band_n+=1
				if maxf(dv.b,maxf(dv.g,dv.r))>.075:bright+=1
	return {"pixels":inside,"strong":strong,"max":max_d,"center":center_n,"dark":dark,"annulus":band_n,"bright":bright}
func run():
	if DisplayServer.get_name()=="headless" or RenderingServer.get_current_rendering_method()!="forward_plus":
		push_error("Native Godot Forward+ required");quit(2);return
	if not out.is_empty() and (not out.is_absolute_path() or DirAccess.make_dir_recursive_absolute(out)!=OK):
		push_error("Output must be an absolute writable directory");quit(2);return
	app=load("res://main.tscn").instantiate();root.add_child(app);app.set_physics_process(false);await process_frame
	lab=app.lab;lab.set_process(false);app.submit_chat("/暂停");app.prompt_box.release_focus();app.transcript.hide()
	var sun:=S.body("太阳",1.0,[0.,0.,0.],[0.,0.,0.],.24)
	sun.merge({"uid":app.sim.allocate_uid(),"kind":"star","physical_radius":SUN_KM/AU_KM})
	# Deliberate 0.2 AU synthetic separation, small independent lateral component.
	var axis:=Vector3(0.,sin(.24),cos(.24))
	var hp:Vector3=axis*.197+Vector3(.032,0.,0.)
	var hole:=S.body("遮挡对照黑洞",.001,[hp.x,hp.y,hp.z],[0.,0.,0.],.14)
	hole.merge({"uid":app.sim.allocate_uid(),"kind":"black_hole","physical_radius":S.schwarzschild_radius_au(hole.m)})
	app.sim.bodies=[sun,hole];app.sim.collision_mode="ignore" # Controlled optics comparison, not an interactive merger test.
	app.sim.rebaseline();lab.setup();lab.update_visuals()
	lab.skip_flight();lab.focus_id=-1;lab.overview_composed=false;lab.earth_moon_composed=false;lab.orbital_closeup=false;lab.solar_closeup=false;lab.flight_start_us=-1;lab.target=Vector3.ZERO
	var state:Dictionary=app.sim.snapshot()
	var sn:Node3D=lab.bodies_visual[0];var hn:Node3D=lab.bodies_visual[1];var c:Camera3D=lab.camera
	var clearance:=S.distance64(sun.p,hole.p)-float(sun.physical_radius)-float(hole.physical_radius)
	ck(clearance>.18 and state.events.is_empty(),"real 3D surface gap exceeds 0.18 AU; not a collision",clearance)
	var H:float=app.viewport3d.size.y
	for fraction in [.19,.31]:
		for mode in [-1,1,-2,2]:
			if absi(mode)==2 and fraction!=.31: continue
			var sign_:=signf(float(mode))
			var oblique:=absi(mode)==2
			var front:bool=sign_>0.
			var label:="%s-%d"%["hole-front" if front else "sun-front",roundi(float(fraction)*100.)]
			if oblique: label+="-oblique"
			var ray:Vector3=(axis*.35-Vector3.RIGHT*sqrt(1.-.35*.35))*sign_ if oblique else axis*sign_
			lab.azimuth=atan2(ray.x,ray.z);lab.elevation=asin(ray.y)
			var wanted:float=SUN_KM/AU_KM*lab.WORLD_PER_AU*lab.OVERVIEW_STAR_MAG
			lab.distance=wanted*sqrt(1.+1./pow(float(fraction)*tan(deg_to_rad(c.fov*.5)),2.))
			lab.update_camera();lab.celestial.update(4.)
			var sr:float=lab.visual_radius(0);var hr:float=lab.visual_radius(1)
			var sc:=c.unproject_position(sn.global_position);var hc:=c.unproject_position(hn.global_position)
			var r_s:=disk_radius_px(c,sn.global_position,sr,H);var r_h:=disk_radius_px(c,hn.global_position,hr,H)
			var d:float=sn.global_position.distance_to(hn.global_position)
			var dept:float=c.to_local(hn.global_position).z-c.to_local(sn.global_position).z
			ck(lab.focus_id==-1 and lab.pair_mode.is_empty() and not lab.black_hole_psf_rect.visible,"free camera; no focused PSF "+label)
			var frontmost_dot:=INF
			for corner in [Vector2.ZERO,Vector2.RIGHT,Vector2.LEFT,Vector2.UP,Vector2.DOWN]:
				frontmost_dot=minf(frontmost_dot,(-c.project_ray_normal(hc+corner*r_h*.8)).dot(hn.global_position-sn.global_position)*sign_)
			ck(absf(2.*r_s/H-float(fraction))<.012 and hc.distance_to(sc)<(.90 if oblique else .35)*r_s and frontmost_dot>(sun.physical_radius+hole.physical_radius)*lab.WORLD_PER_AU and float(sign_)*dept>0. and d<sr and d>hr,"independent projected diameters/ordered centres; synthetic intersecting DRAW radii "+label,[sr,hr,d,2.*r_s/H,dept,frontmost_dot])
			hn.hide();var off:=await snap(label+"-solar-control")
			hn.show();var on:=await snap(label+"-composite")
			var stats:=measure(off,on,sc,r_s,hc,r_h)
			print("FREE_OCCLUSION ",label," ",JSON.stringify(stats))
			if front:
				ck(stats.center>30 and stats.dark>.18*stats.center,"foreground black silhouette darkens photosphere "+label,stats)
				ck(stats.annulus>40 and stats.bright>maxf(10.,.007*stats.annulus),"visible foreground gas distinct from black core "+label,stats)
			else:
				ck(stats.pixels>1000 and stats.strong<.0015*stats.pixels,"foreground Sun has no white stripe or black hole painted over its interior "+label,stats)
	ck(app.sim.snapshot()==state,"camera flip/dolly never mutates physical bodies, clock, or collision state")
	# One unrelated **real scene body** occludes both depth passes. We compare
	# actual rendered pixels with/without the hole, then move the body sideways.
	lab.azimuth=0.;lab.elevation=.24;lab.update_camera();lab.celestial.update(4.)
	var eye_dir:Vector3=hn.global_position.direction_to(c.global_position)
	var witness_center:Vector3=hn.global_position+3.*eye_dir
	var planet:=S.body("前景测试行星",2e-5,lab.orbit_model(witness_center),[0.,0.,0.],.60)
	planet.merge({"uid":app.sim.allocate_uid(),"kind":"planet","physical_radius":.00026})
	app.sim.bodies.append(planet);lab.update_visuals();lab.update_camera();lab.celestial.update(4.)
	var pn:Node3D=lab.bodies_visual[2]
	var sc:=c.unproject_position(sn.global_position);var hc:=c.unproject_position(hn.global_position)
	var pc:=c.unproject_position(pn.global_position)
	var rs:=disk_radius_px(c,sn.global_position,lab.visual_radius(0),H)
	var rh:=disk_radius_px(c,hn.global_position,lab.visual_radius(1),H)
	var rp:=disk_radius_px(c,pn.global_position,lab.visual_radius(2),H)
	ck(c.to_local(pn.global_position).z>c.to_local(hn.global_position).z+2.5 and pc.distance_to(hc)+rh*2.2<rp and lab.visual_radius(0)>sn.global_position.distance_to(hn.global_position),"physically foreground planet covers core + luminous gas while enlarged Sun encloses hole centre",[rp,rh,pc.distance_to(hc)])
	hn.hide();var covered_control:=await snap("planet-blocks-control")
	hn.show();var covered_on:=await snap("planet-blocks-composite")
	var n:=0;var changed:=0;var maximum:=0.
	for y in range(floori(hc.y-2.2*rh),ceili(hc.y+2.2*rh)):
		for x in range(floori(hc.x-2.2*rh),ceili(hc.x+2.2*rh)):
			if Vector2(x+.5,y+.5).distance_to(hc)>rh*2.2:continue
			var delta:=covered_control.get_pixel(x,y)-covered_on.get_pixel(x,y)
			var diff:=maxf(absf(delta.r),maxf(absf(delta.g),absf(delta.b)))
			n+=1;maximum=maxf(maximum,diff)
			if diff>.085:changed+=1
	ck(n>1000 and changed<.0015*n,"opaque third planet hides both hole passes, not just the core",[n,changed,maximum])
	planet.p=lab.orbit_model(witness_center+c.global_basis.x*4.)
	lab.update_visuals();lab.update_camera();lab.celestial.update(4.)
	ck(c.unproject_position(pn.global_position).distance_to(hc)>rp+rh*3.,"moved real foreground body clears optical aperture")
	hn.hide();var uncovered_control:=await snap("planet-aside-control")
	hn.show();var uncovered_on:=await snap("planet-aside-composite")
	# Independent coverage proof across the WHOLE aperture: a hidden/point LOD
	# witness or an off-centre silhouette cannot count as a pass.
	var intercepted:=0
	for y in range(floori(hc.y-2.2*rh),ceili(hc.y+2.2*rh)):
		for x in range(floori(hc.x-2.2*rh),ceili(hc.x+2.2*rh)):
			if Vector2(x+.5,y+.5).distance_to(hc)>rh*2.2:continue
			if scalar(uncovered_control.get_pixel(x,y))-scalar(covered_control.get_pixel(x,y))>.15:intercepted+=1
	ck(intercepted>.97*n,"measured opaque planet covers the entire optical aperture even when the hole is disabled",[intercepted,n])
	var witness:=measure(uncovered_control,covered_control,sc,rs,hc,rh)
	var exposed:=measure(uncovered_control,uncovered_on,sc,rs,hc,rh)
	ck(witness.center>30 and witness.dark>.70*witness.center,"foreground body itself visibly intercepted the solar surface",witness)
	ck(exposed.center>30 and exposed.dark>.18*exposed.center and exposed.bright>maxf(10.,.007*exposed.annulus),"displacing opaque body visibly restores both core and emission",exposed)
	print("FREE_OCCLUSION_FAILURES=",failures)
	quit(1 if failures else 0)
