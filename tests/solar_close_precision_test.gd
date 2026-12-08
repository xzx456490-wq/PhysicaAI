extends "res://tests/solar_alt_drag_input_test.gd"
## The same physical shot at 1 and 30 AU. Input enters the native Window;
## the tested surfaces are actual meshes, not selection/placement markers.
## Optional PHYSICA_CLOSE_PRECISION_SHOTS saves frozen Forward+ frames and
## checks changes in their interior (excluding the text/overlay/cursor).
const AU_KM := 149597870.7
const LENS_KM := 12000.0
const TICK_KM := 5.0
const TICKS := 120
var verified := 0
var out := OS.get_environment("PHYSICA_CLOSE_PRECISION_SHOTS")

func expect(yes: bool, label: String, detail = null) -> void:
	verified += 1
	check(yes,label,detail)

func write_position(id: int, value: Array) -> bool:
	return app.run_tool("modify_property",{"uid":app.sim.bodies[id].uid,"property":"position","value":value},false).get("ok",false)

func spawn_at(label: String, p: Array, km: float) -> int:
	var r: Dictionary=app.run_tool("spawn_object",{"kind":"moon","name":label,"mass":3e-8,
		"radius_km":km,"position":p,"velocity":[0,0,0]},false)
	return r.get("id",-1)

func xyz(p: Array, d: Vector3, km: float) -> Array:
	# Do not convert the absolute heliocentric input to a float32 Vector3.
	return [float(p[0])+float(d.x)*km/AU_KM,float(p[1])+float(d.y)*km/AU_KM,float(p[2])+float(d.z)*km/AU_KM]

func cmd_(s: String) -> void:
	app.submit_chat(s)
	app.transcript.hide()
	app.prompt_box.release_focus()

func zoom_(p: Vector2, factor: float) -> void:
	var e:=InputEventMagnifyGesture.new()
	e.position=physical(p)
	e.factor=factor
	root.push_input(e,false)

func pan_(p: Vector2, delta: Vector2, shift: bool) -> void:
	var e:=InputEventPanGesture.new()
	e.position=physical(p)
	e.shift_pressed=shift
	e.delta=delta
	root.push_input(e,false)

func ray_plane(c: Camera3D, u: Vector2, depth: float) -> Vector3:
	var n:=c.project_local_ray_normal(u)
	return n*depth/-n.z

func mesh_center(id:int) -> Vector3:
	return app.lab.bodies_visual[id].global_position

func freeze_frame() -> Image:
	for n in 2: await RenderingServer.frame_post_draw
	return root.get_texture().get_image()

func patch_diff(a: Image, b: Image) -> int:
	# An interior patch is abundant even on these very close physical shots.
	# Exclude the cursor, reticle, chat, limb halo and sky entirely.
	var count:=0
	for y in range(a.get_height()*9/20,a.get_height()*12/20,2):
		for x in range(a.get_width()*5/20,a.get_width()*8/20,2):
			var u:=a.get_pixel(x,y)-b.get_pixel(x,y)
			if maxf(absf(u.r),maxf(absf(u.g),absf(u.b)))>=2.0/255.0:
				count+=1
	return count

func alter_drag(id:int, label:String) -> void:
	var lab=app.lab
	var c:Camera3D=lab.camera
	var p:=px(id)
	var depth:float=-c.to_local(mesh_center(id)).z
	var from: Array=app.sim.bodies[id].p.duplicate()
	var initial: Array=app.sim.bodies.duplicate(true)
	app.undo_stack.clear()
	var undo: int=app.undo_stack.size()
	button(p,true,false);button(p,false,false)
	expect(lab.selected_id==id and app.sim.bodies==initial,label+" ordinary click picks the actual visible sphere without editing")
	var prev:=p
	var first:=-1
	var flat:=0
	var worst_km:=0.0
	var worst_px:=0.0
	var last_position:Array=from
	var non_target:bool=true
	button(p,true)
	for k in range(1,61):
		var now:=p+Vector2(k,0)
		motion(now,prev)
		var ref:Vector3=c.global_basis*(ray_plane(c,now,depth)-ray_plane(c,p,depth))
		var wanted:=xyz(from,ref,AU_KM/lab.WORLD_PER_AU)
		var current:Array=app.sim.bodies[id].p.duplicate()
		if first<0 and S.distance64(current,from)*AU_KM>0.1:first=k
		if k>=6:
			if S.distance64(current,last_position)*AU_KM<0.1:flat+=1
			worst_km=maxf(worst_km,S.distance64(wanted,current)*AU_KM)
			worst_px=maxf(worst_px,px(id).distance_to(now))
		prev=now; last_position=current
	button(prev,false)
	for j in app.sim.bodies.size():
		if j!=id and app.sim.bodies[j]!=initial[j]:non_target=false
	expect(first in [5,6] and flat==0 and worst_km<0.3 and worst_px<0.15,label+" real Alt drag accurately follows local ray after drag slop",
		{"first_px":first,"unchanged":flat,"max_km":worst_km,"max_px":worst_px})
	expect(non_target and app.undo_stack.size()==undo+1,label+" one undo, no other body edited")
	cmd_("/撤销")
	expect(app.sim.bodies==initial,label+" undo restores all double physics exactly")

func shot_at(au: float, tracked: bool) -> void:
	var lab=app.lab
	reset_scene(true);app.transcript.hide();app.prompt_box.release_focus()
	# The subject has the same 12,000 km camera depth in both shots.
	# The second watches a static, physically disjoint anchor, from an oblique yaw/pitch,
	# and a separately edited nearby body. No per-frame camera chasing.
	var base: Array=[au,0.023,0.031]
	var yaw:=0.41 if tracked else 0.0
	var pitch:=0.27 if tracked else 0.0
	var axes:=Basis.looking_at(-Vector3(sin(yaw)*cos(pitch),sin(pitch),cos(yaw)*cos(pitch)),Vector3.UP)
	var anchor:=-1
	var subject_base:=base.duplicate()
	if tracked:
		anchor=spawn_at("精度参照",xyz(xyz(base,axes.z,-14500.0),axes.x,2000.0),6371.0)
	var id:=spawn_at("精度天体",subject_base,6371.0)
	var label:="%dAU %s"%[int(au),"follow-oblique" if tracked else "free"]
	if id<0 or (tracked and anchor<0):expect(false,label+" fixture spawn succeeded");return
	# Start at a real catalogue selection then arrive, not by assigning an
	# astronomically-large world position directly to a camera.
	cmd_("/聚焦 "+("精度参照" if tracked else "精度天体"));cmd_("/跳过")
	if not tracked:pan_(Vector2(360,240),Vector2.ZERO,true)
	lab.azimuth=yaw;lab.elevation=pitch;lab.distance=(LENS_KM+(14500.0 if tracked else 0.0))/AU_KM*lab.WORLD_PER_AU;lab.update_camera()
	var c:Camera3D=lab.camera
	var initial:=px(id)
	var depth_km:float=-c.to_local(mesh_center(id)).z*AU_KM/lab.WORLD_PER_AU
	var scale:float=c.get_viewport().get_visible_rect().size.y/(2.0*tan(deg_to_rad(c.fov*0.5))*LENS_KM)
	var first_solver:Array=app.sim.bodies.duplicate(true)
	var previous:=initial; var flat:=0;var peak:=0.0;var worst_px:=0.0;var correct:=true
	var prev_image:Image; var changing:Array=[]; var fixed:=0
	var raster:=not out.is_empty() and not tracked and au==30.0
	var lens:float=lab.shown_distance
	var expected_focus:int=anchor if tracked else -1
	expect(lab.focus_id==expected_focus and absf(depth_km-LENS_KM)<150 and lab.bodies_visual[id].is_visible_in_tree() and disc_px(id)>200,
		label+" actual resolved 6371 km mesh at matched distance and requested follow mode",[lab.focus_id,depth_km,disc_px(id)])
	for k in range(1,TICKS+1):
		var want:=xyz(subject_base,axes.x,k*TICK_KM)
		correct=write_position(id,want) and correct
		if tracked:lab.update_camera()
		var now:=px(id);var dx:=now.x-previous.x
		flat+=int(absf(dx)<0.01)
		peak=maxf(peak,absf(dx));worst_px=maxf(worst_px,(now-initial-Vector2(scale*k*TICK_KM,0)).length())
		correct=correct and app.sim.bodies[id].p==want and lab.focus_id==expected_focus
		previous=now
		if raster and k in [27,28,29,30]:
			# The deliberate pause of Lab._process isolates camera/texture
			# motion. Refresh the same sunlight at the same optical time
			# in BOTH builds rather than comparing a stale default uniform.
			lab.celestial.update(0.0)
			var im:=await freeze_frame()
			if prev_image!=null:changing.append(patch_diff(im,prev_image))
			im.save_png(out.path_join("30au-step-%d.png"%k))
			prev_image=im
			if k==27:fixed=patch_diff(im,await freeze_frame())
	for i in app.sim.bodies.size():
		if i!=id:correct=correct and first_solver[i]==app.sim.bodies[i]
	expect(correct and is_equal_approx(lens,lab.shown_distance),label+" 120 edits commit exact scalar positions, no other physical changes or zoom")
	expect(flat==0 and peak<scale*TICK_KM+0.23 and worst_px<0.25,label+" 5 km increments never freeze or jump; projection within quarter pixel",
		{"flat":flat,"largest_px":peak,"max_error_px":worst_px,"predict_px":scale*TICK_KM})
	if raster:
		expect(changing.size()==3 and changing.all(func(n):return n>=maxi(3,fixed+3)),
			label+" every small move changes the actual textured surface, stationary capture as control",[fixed,changing])
	# Reciprocal native dolly; pan gesture cannot detach focus unless explicit.
	var old:=px(id);var old_depth:float=lab.distance
	zoom_(Vector2(420,240),1.12)
	var zoomed:float=lab.distance
	zoom_(Vector2(420,240),1.0/1.12)
	expect(zoomed<old_depth and lab.focus_id==expected_focus and absf(lab.distance-old_depth)<1e-8 and old.distance_to(px(id))<0.3,
		label+" reciprocal native pinch returns to same projected center and mode",[old,px(id)])
	if not tracked:alter_drag(id,label)
	else:
		var s: Array=app.sim.bodies.duplicate(true)
		pan_(Vector2(420,240),Vector2(0.3,-0.2),false)
		var locked:bool=lab.focus_id==anchor
		pan_(Vector2(420,240),Vector2(0.3,-0.2),true)
		expect(locked and lab.focus_id==-1 and app.sim.bodies==s,label+" natural pan retains follow; deliberate shift-pan detaches without changing physics")

func model_at(point:Vector3) -> Array:
	var l=app.lab
	if l.has_method("orbit_model"):return l.orbit_model(point)
	return [float(point.x)/l.WORLD_PER_AU,float(point.y)/l.WORLD_PER_AU,float(point.z)/l.WORLD_PER_AU]

func home_() -> void:
	var e:=InputEventKey.new();e.keycode=KEY_H;e.pressed=true
	root.push_input(e,true);cmd_("/跳过")

func travel() -> void:
	var l=app.lab
	reset_scene(true);app.transcript.hide();app.prompt_box.release_focus()
	var a:=spawn_at("内圈参照",[1.0,0.023,0.031],6371.0)
	var b:=spawn_at("外圈参照",[30.0,0.023,0.031],6371.0)
	if a<0 or b<0:expect(false,"crossing fixtures spawned");return
	var stable:Array=app.sim.bodies.duplicate(true)
	home_()
	var viewport:Vector2=l.camera.get_viewport().get_visible_rect().size
	var old: Array=[]
	for i in app.sim.bodies.size():old.append(px(i))
	for part in [["外圈参照",b],["内圈参照",a],["外圈参照",b]]:
		cmd_("/聚焦 "+str(part[0]));cmd_("/跳过")
		l.azimuth=0.50;l.elevation=0.21;l.distance=LENS_KM/AU_KM*l.WORLD_PER_AU;l.update_camera()
		var p:=px(part[1]);var depth:float=-l.camera.to_local(mesh_center(part[1])).z/l.WORLD_PER_AU*AU_KM
		expect(l.focus_id==part[1] and p.distance_to(viewport*0.5)<0.08 and absf(depth-LENS_KM)<1.0 and app.sim.bodies==stable,
			str(part[0])+" close fly-to centers physical target after crossing 29 AU",[p,depth])
	# From outer system, detach and pan through several floating-origin
	# boundaries at the same 0.12-world-unit lens. Root gesture magnitude
	# is deliberately large enough to traverse a region; physics stays frozen.
	l.distance=0.12;l.update_camera()
	var c:Camera3D=l.camera
	var u0:=px(b);var prev:=u0
	var pivot0:=model_at(l.shown_pivot)
	var peak:=0.0;var max_km:=0.0
	var expected_delta:float=0.12*0.0015*14.0*5.0/l.WORLD_PER_AU*AU_KM
	for j in range(1,13):
		pan_(Vector2(530,270),Vector2(5,0),true)
		var now:=px(b);var ray:Vector3=c.global_basis.x
		var ideal:=xyz(pivot0,ray,j*expected_delta)
		max_km=maxf(max_km,S.distance64(model_at(l.shown_pivot),ideal)*AU_KM)
		var expected_px:float=viewport.y/(2*tan(deg_to_rad(c.fov/2.0)))*0.0015*14.0*5.0
		peak=maxf(peak,absf((now.x-prev.x)+expected_px))
		prev=now
	expect(peak<0.06 and max_km<2.0 and l.focus_id==-1 and app.sim.bodies==stable,
		"free pan across local-coordinate boundaries has no camera or projection jump",[peak,max_km])
	for j in 12:pan_(Vector2(530,270),Vector2(-5,0),false)
	expect(px(b).distance_to(u0)<0.06 and app.sim.bodies==stable,"reciprocal free-pan returns after recenter; no physics drift",[u0,px(b)])
	home_()
	var drift:=0.0
	for i in app.sim.bodies.size():drift=maxf(drift,old[i].distance_to(px(i)))
	expect(drift<0.1 and l.overview_composed and app.sim.bodies==stable,"full-system overview returns to the same 12 meshes",[drift])
	# A sandbox may contain no star. Its fallback survey pivot is the
	# original AU zero, irrespective of which local region the user visited.
	var removed:Dictionary=app.run_tool("remove_object",{"name":"太阳"},false)
	cmd_("/聚焦 外圈参照");cmd_("/跳过")
	l.distance=LENS_KM/AU_KM*l.WORLD_PER_AU;l.update_camera()
	home_()
	var fallback:=model_at(l.shown_pivot)
	expect(removed.get("ok",false) and S.distance64(fallback,[0.0,0.0,0.0])<1e-4,"starless overview is independent of last local origin",fallback)

func run() -> void:
	app=load("res://main.tscn").instantiate()
	root.add_child(app);app.set_physics_process(false)
	await process_frame
	app.lab.set_process(false);app.set_process(false)
	if not out.is_empty():
		if DisplayServer.get_name()=="headless":expect(false,"native renderer required for requested screenshots");quit(2);return
		DirAccess.make_dir_recursive_absolute(out)
	for origin:float in [1.0,30.0]:
		for followed:bool in [false,true]:await shot_at(origin,followed)
	travel()
	print("SOLAR CLOSE PRECISION ",verified-misses,"/",verified,"; ",RenderingServer.get_video_adapter_name())
	quit(1 if misses else 0)
