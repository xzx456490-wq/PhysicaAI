extends SceneTree
## Native regression for a *focused* black hole and the real lens-scatter pass.
## The Sun and hole use the ordinary scene meshes and camera. The trail is a
## controlled three-point ribbon using the shipping material, not a simulated orbit.
## Run at 1440x900 using --rendering-method forward_plus; optional captures:
## PHYSICA_SUN_HOLE_OCCLUSION_SHOTS=/absolute/directory
const S=preload("res://scripts/simulation.gd")
var app
var lab
var out:=OS.get_environment("PHYSICA_SUN_HOLE_OCCLUSION_SHOTS")
var bad:=0
func _initialize(): run.call_deferred()
func ck(v:bool,n:String):
	if not v:bad+=1
	print(("PASS " if v else "FAIL ")+n)
func cmd(s:String):app.submit_chat(s);app.prompt_box.release_focus();app.transcript.hide()
func snap(name_:String):
	var n:=Engine.get_frames_drawn()
	for i in 3: await RenderingServer.frame_post_draw
	var im:Image=app.viewport3d.get_texture().get_image()
	ck(Engine.get_frames_drawn()-n>=2 and im!=null and not im.is_empty(),"completed native image "+name_)
	if not out.is_empty(): ck(im.save_png(out.path_join(name_+".png"))==OK,"saved "+name_)
	print("SHOT ",name_," n=",Engine.get_frames_drawn()-n);return im
func dif(a:Image,b:Image,origin:Vector2,r:float):
	var c:=0;var k:=0;var maxd:=0.;var total:=0.
	for y in range(maxi(0,int(origin.y-r)),mini(a.get_height(),int(origin.y+r))):
		for x in range(maxi(0,int(origin.x-r)),mini(a.get_width(),int(origin.x+r))):
			if Vector2(x,y).distance_squared_to(origin)>r*r:continue
			var v:=b.get_pixel(x,y)-a.get_pixel(x,y)
			var d:=maxf(absf(v.r),maxf(absf(v.g),absf(v.b)));c+=1
			if d>0.012:k+=1
			maxd=maxf(maxd,d);total+=d
	return {"changed":k,"pixels":c,"mean":total/maxi(1,c),"max":maxd}
func run():
	if DisplayServer.get_name()=="headless" or RenderingServer.get_current_rendering_method()!="forward_plus":
		push_error("Native Godot Forward+ required for the lens/depth pixel comparisons.");quit(2);return
	if not out.is_empty() and (not out.is_absolute_path() or DirAccess.make_dir_recursive_absolute(out)!=OK):
		push_error("Screenshot directory must be absolute and writable.");quit(2);return
	app=load("res://main.tscn").instantiate();root.add_child(app);app.set_physics_process(false);await process_frame
	lab=app.lab;lab.set_process(false);cmd("/暂停")
	var s=S.body("太阳",1.,[0.,0.,0.],[0.,0.,0.],0.65);s.merge({"uid":app.sim.allocate_uid(),"kind":"star","physical_radius":695700./149597870.7})
	var h=S.body("验收黑洞",0.001,[0,0,0],[0.,0.,0.],0.05);h.merge({"uid":app.sim.allocate_uid(),"kind":"black_hole","physical_radius":S.schwarzschild_radius_au(.001)})
	app.sim.bodies=[s,h];app.sim.rebaseline();lab.setup();lab.update_visuals()
	cmd("/聚焦 验收黑洞");cmd("/跳过");lab.azimuth=0.;lab.elevation=0.23;lab.distance=4.;lab.update_camera();lab.celestial.update(1.)
	var c:Camera3D=lab.camera;var z=c.global_basis.z;var ux=c.global_basis.x
	var hn:MeshInstance3D=lab.bodies_visual[1];var star:MeshInstance3D=lab.bodies_visual[0]
	var sr:float=lab.visual_radius(0);var hr:float=lab.visual_radius(1);var hpos:Vector3=hn.position
	for sgn in [1.,-1.]:
		var group:String="rear" if sgn>0 else "front"
		var pos=hpos+sgn*(sr+hr*8.)*z
		app.sim.bodies[0].p=lab.orbit_model(pos);lab.update_visuals();lab.update_camera();lab.celestial.update(1.)
		var center:=c.unproject_position(star.global_position)
		var rad:=center.distance_to(c.unproject_position(star.global_position+ux*sr))
		print("POSE ",group," ",center, " rad ",rad," sr ",sr," hr ",hr," psf ",lab.black_hole_psf_rect.visible)
		hn.hide();lab._update_black_hole_psf();var off=await snap(group+"_none")
		hn.show();lab.set_black_hole_psf_enabled(false);var bare=await snap(group+"_disk")
		lab.set_black_hole_psf_enabled(true);var on=await snap(group+"_psf")
		var a=dif(off,bare,center,rad*.7);var b=dif(off,on,center,rad*.7);var g=dif(bare,on,center,rad*.7)
		print("PIX ",group," ",JSON.stringify({"disk":a,"psf":g,"full":b}))
		if group=="rear":ck(a.mean<.001 and b.mean<.001 and maxf(a.changed,b.changed)<30,"fully hidden hole cannot repaint Sun")
		else:ck(b.changed>60,"front accretion still visible")
		hn.hide();lab._update_black_hole_psf()
		for sign_ in [-1.,1.]:
			var t:String="trail_rear" if sign_<0 else "trail_front"
			var mid:Vector3=pos+sign_*(sr*1.3)*z
			lab.trail_node.mesh=lab.ribbon_mesh([[mid-ux*sr*1.7,mid,mid+ux*sr*1.7]],[Color(0.,1.,1.,1.)])
			lab.trail_material.set_shader_parameter("view_opacity",1.0);lab.trail_node.show();var tr=await snap(group+"_"+t)
			var diff=dif(off,tr,center,rad*.72);print("RIB ",group," ",t," ",diff)
			ck(diff.changed<30 if sign_<0 else diff.changed>35,"physical depth "+group+" "+t)
			lab.trail_node.hide()
		hn.show()
	print("NATIVE_FAILS=",bad," GPU=",RenderingServer.get_video_adapter_name());quit(int(bad>0))
