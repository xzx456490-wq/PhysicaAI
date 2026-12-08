extends SceneTree
## Window (physical) -> root stretch -> actual Control.gui_input -> lab -> router.
## Do NOT emit signals directly: that bypasses GUI picking and content scaling.
const S = preload("res://scripts/simulation.gd")
var app
var misses := 0
var received := 0
var last_gui_pos := Vector2(-1,-1)
var shots := ""

func check(ok:bool,title:String,data=null)->void:
	print(("PASS " if ok else "FAIL ")+title+" "+str(data))
	if not ok: misses+=1

func physical(local:Vector2)->Vector2:
	return root.get_final_transform() * (app.viewport_box.get_global_transform_with_canvas() * local)

func send(e:InputEventMouse,local:Vector2)->void:
	var p:=physical(local)
	e.position=p
	e.global_position=p
	root.push_input(e,false)

func button(local:Vector2,pressed:bool,alt:=true)->void:
	var e:=InputEventMouseButton.new()
	e.button_index=MOUSE_BUTTON_LEFT
	e.button_mask=MOUSE_BUTTON_MASK_LEFT if pressed else 0
	e.pressed=pressed
	e.alt_pressed=alt
	send(e,local)

func motion(local:Vector2,previous:Vector2,down:=true,alt:=true)->void:
	var e:=InputEventMouseMotion.new()
	e.relative=physical(local)-physical(previous)
	e.screen_relative=e.relative
	e.button_mask=MOUSE_BUTTON_MASK_LEFT if down else 0
	e.alt_pressed=alt
	send(e,local)

func slot(name_:String)->int:
	for i in app.sim.bodies.size():
		if app.sim.bodies[i].name==name_:return i
	return -1

func px(id:int)->Vector2:
	return app.lab.camera.unproject_position(app.lab.bodies_visual[id].position)

func disc_px(id:int)->float:
	var eye:Camera3D=app.lab.camera
	var c:Vector3=app.lab.bodies_visual[id].position
	return eye.unproject_position(c).distance_to(eye.unproject_position(c+eye.global_basis.x*app.lab.visual_radius(id)))

func solid_or_tracer(id:int)->bool:
	var pos:Vector3=app.lab.bodies_visual[id].position
	var eye:Camera3D=app.lab.camera
	if eye.is_position_behind(pos) or not eye.get_viewport().get_visible_rect().has_point(px(id)):return false
	if disc_px(id)>=1.0:return true
	var assist = app.lab.get("placement_cue")
	if is_instance_valid(assist) and assist.visible and assist.uid==int(app.sim.bodies[id].uid):
		return assist.at.distance_to(px(id))<0.02
	var marks:Node3D=app.lab._point_sprites.get(int(app.sim.bodies[id].uid))
	return is_instance_valid(marks) and marks.is_visible_in_tree() and marks.global_position.distance_to(pos)<1e-5

func summary(id:int)->Dictionary:
	var eye:Camera3D=app.lab.camera
	var pos:Vector3=app.lab.bodies_visual[id].position
	return {"pos_au":app.sim.bodies[id].p.duplicate(),"body":pos,"disc_px":disc_px(id),"vis_world_radius":app.lab.visual_radius(id),"solid_radius_au":app.sim.bodies[id].physical_radius,"eye":eye.position,"screen":px(id),"locks":app.lab.capture_scale_policy(),"undo":app.undo_stack.size(),"focus":app.lab.focus_id,"selected":app.lab.selected_id,"window":root.size,"sub":app.viewport3d.size,"gui":last_gui_pos}

func snapshot_png(name_:String)->void:
	if shots.is_empty(): return
	await process_frame
	await RenderingServer.frame_post_draw
	var image:=root.get_texture().get_image()
	DirAccess.make_dir_recursive_absolute(shots)
	check(not image.is_empty() and image.save_png(shots.path_join(name_+".png"))==OK,"captured "+name_)

func reset_scene(paused:bool)->void:
	app.create_experiment("orbit")
	app.sim.paused=paused
	app.lab.overview()
	app.lab.skip_flight()
	app.lab.update_visuals()
	app.undo_stack.clear()

func pose(id:int,close:bool)->void:
	if close: app.lab.focus_body(id)
	else: app.lab.overview()
	app.lab.skip_flight()
	app.lab.update_visuals()

func test_gesture(close:bool)->void:
	reset_scene(true)
	var id:=slot("木星")
	pose(id,close)
	var key:="focused" if close else "overview"
	var eye:Camera3D=app.lab.camera
	var c:Vector2=px(id)
	var press:=c+Vector2(minf(disc_px(id)*0.4,18.0),0)
	var snap:=summary(id)
	var start_pos:Array=app.sim.bodies[id].p.duplicate()
	var all_start:Array=app.sim.bodies.duplicate(true)
	var initial_camera:=eye.global_transform
	var count:=received
	await snapshot_png(key+"-before")
	print("GESTURE ",key," start ",snap," press=",press," physical=",physical(press))
	button(press,true)
	check(received>count and last_gui_pos.distance_to(press)<0.15,key+" native window GUI receives local click after DPI transform",[last_gui_pos,press])
	check(app.lab.selected_id==id,key+" Alt press selects the intended planet",app.lab.selected_id)
	button(press,false)
	check(app.sim.bodies==all_start and app.undo_stack.is_empty(),key+" click without motion never changes a body")
	button(press,true)
	motion(press,press)
	motion(press+Vector2(1,0),press)
	button(press+Vector2(1,0),false)
	print("GESTURE ",key," jitter ",summary(id))
	check(app.sim.bodies==all_start and app.undo_stack.is_empty() and is_equal_approx(snap.vis_world_radius,app.lab.visual_radius(id)) and eye.global_transform.is_equal_approx(initial_camera),key+" zero-motion + 1px jitter preserve ALL positions, draw sizes, view and undo")
	await snapshot_png(key+"-after-jitter")
	# Reset to identical initial pose so a failed jitter case cannot taint displacement.
	reset_scene(true)
	pose(id,close)
	c=px(id)
	press=c+Vector2(minf(disc_px(id)*0.4,18.0),0)
	var world:Vector3=app.lab.bodies_visual[id].position
	var sig:Vector3=eye.global_basis.z
	var plane:=Plane(sig,sig.dot(world))
	var end:=press+Vector2(34,13)
	var grab=plane.intersects_ray(eye.project_ray_origin(press),eye.project_ray_normal(press))
	var drop=plane.intersects_ray(eye.project_ray_origin(end),eye.project_ray_normal(end))
	if not (grab is Vector3 and drop is Vector3):
		check(false,key+" valid frozen camera plane")
		return
	var expected:Vector3=drop-grab
	var view_before:=eye.global_transform
	button(press,true)
	var mid:=press+Vector2(14,7)
	motion(mid,press)
	await process_frame
	motion(end,mid)
	await process_frame
	motion(end,end)
	button(end,false)
	var actual:Vector3=app.lab.bodies_visual[id].position-world
	print("GESTURE ",key," drag ",summary(id)," expected=",expected," actual=",actual)
	var tolerance:=maxf(expected.length()*0.025,2e-5)
	check(actual.distance_to(expected)<tolerance and absf(actual.dot(sig))<tolerance,key+" real drag keeps grab offset, screen-plane depth, repeated last motion is idempotent",[actual,expected])
	check(solid_or_tracer(id) and app.sim.bodies[id].physical_radius==snap.solid_radius_au,key+" moved body still has a visible silhouette or real-position tracer, physics radius unchanged",disc_px(id))
	check(app.undo_stack.size()==1,key+" several drag samples create one undo",app.undo_stack.size())
	await snapshot_png(key+"-after-drag")
	app.local_command("/撤销")
	check(app.sim.bodies[id].p==start_pos and app.undo_stack.is_empty() and eye.global_transform.is_equal_approx(view_before),key+" chat undo restores body and view once",summary(id))

func rendered_marker_delta(cue: Node2D, current: Vector2, prefix: String) -> int:
	if shots.is_empty(): return 0
	app.lab.set_process(false)
	for _n in 2: await RenderingServer.frame_post_draw
	var present: Image = app.viewport3d.get_texture().get_image()
	cue.hide()
	for _n in 2: await RenderingServer.frame_post_draw
	var absent: Image = app.viewport3d.get_texture().get_image()
	cue.show()
	app.lab.set_process(true)
	var difference := 0
	var xy := Vector2i(current.round())
	for y in range(maxi(0,xy.y-15),mini(present.get_height(),xy.y+16)):
		for x in range(maxi(0,xy.x-15),mini(present.get_width(),xy.x+16)):
			var a := present.get_pixel(x,y)
			var b := absent.get_pixel(x,y)
			if maxf(absf(a.r-b.r),maxf(absf(a.g-b.g),absf(a.b-b.b)))>=0.18: difference+=1
	check(present.save_png(shots.path_join(prefix+"-marker.png"))==OK
		and absent.save_png(shots.path_join(prefix+"-same-camera-no-marker.png"))==OK,prefix+" native cue on/off screenshots saved")
	return difference

func test_occulted_placement() -> void:
	reset_scene(true)
	var j := slot("木星")
	var sun := slot("太阳")
	var star: Vector3 = app.lab.bodies_visual[sun].position
	var world: Vector3 = app.lab.bodies_visual[j].position
	var back := (star-world).normalized()
	var side := back.cross(Vector3.UP).normalized()
	var bearing := (back+side*0.23+Vector3.UP*0.09).normalized()
	app.lab.target = star
	app.lab.azimuth = atan2(bearing.x,bearing.z)
	app.lab.elevation = asin(bearing.y)
	app.lab.distance = 15.0
	app.lab.update_camera()
	var camera: Camera3D = app.lab.camera
	var before_pose := camera.global_transform
	var initial := px(j)
	var beside := px(sun)+Vector2(disc_px(sun)+36.0,24.0)
	var hidden_at := px(sun)
	var solver_count: int = app.sim.bodies.size()
	check(initial.distance_to(hidden_at)>20.0,"fixture can pick Jupiter away from foreground Sun")
	button(initial,true)
	motion(beside,initial)
	var cue = app.lab.get("placement_cue")
	var identity: int = app.sim.bodies[j].uid
	check(is_instance_valid(cue) and cue.visible and cue.uid==identity and not cue.occluded and cue.at.distance_to(px(j))<0.05,
		"real drag gives a visible high-contrast cue at actual body center before release")
	if is_instance_valid(cue) and cue.visible and not shots.is_empty():
		var delta := await rendered_marker_delta(cue,px(j),"far-actual-alt-drag")
		check(delta>=62,"cue has at least 62 high-contrast native pixels over normal background",delta)
	motion(hidden_at,beside)
	button(hidden_at,false)
	var gap := S.distance64(app.sim.bodies[j].p,app.sim.bodies[sun].p) - float(app.sim.bodies[j].physical_radius)-float(app.sim.bodies[sun].physical_radius)
	check(gap>0.1 and app.sim.events.is_empty() and app.sim.bodies.size()==solver_count and camera.global_transform.is_equal_approx(before_pose),
		"Sun overlap is only a projection: all objects and exact input-plane camera retained, no hit",gap)
	check(is_instance_valid(cue) and cue.visible and cue.uid==identity and cue.occluded and cue.at.distance_to(px(j))<0.05,
		"released subpixel body behind Sun retains an explicit occulted position cue")
	if is_instance_valid(cue) and cue.visible and not shots.is_empty():
		var delta := await rendered_marker_delta(cue,px(j),"behind-solar-disc")
		check(delta>=42,"occluded cue stays legible on bright solar background in actual pixels",delta)
	var final_center := px(j)
	button(final_center,true,false)
	button(final_center,false,false)
	check(app.lab.selected_id==sun,"ordinary click still selects the foreground photosphere",app.lab.selected_id)
	button(final_center,true)
	button(final_center,false)
	check(app.lab.selected_id==j and app.undo_stack.size()==1,"Alt alone can reacquire the occluded reticle without changing history")
	app.local_command("/撤销")
	check(app.lab.bodies_visual[j].position.is_equal_approx(world) and (not is_instance_valid(cue) or not cue.visible),
		"undo restores actual position and clears the placement cue")

func test_running_and_pick()->void:
	reset_scene(false)
	var id:=slot("木星")
	var c:=px(id)
	var original:Array=app.sim.bodies.duplicate(true)
	button(c,true)
	motion(c+Vector2(19,-8),c)
	button(c+Vector2(19,-8),false)
	check(app.sim.bodies==original and app.undo_stack.is_empty(),"running Alt drag cannot teleport a body or add undo")
	pose(id,false)
	c=px(id)
	button(c,true,false)
	button(c,false,false)
	check(app.lab.selected_id==id,"normal click still selects the body",app.lab.selected_id)
	var az:float=app.lab.azimuth
	button(c,true,false)
	motion(c+Vector2(22,-8),c,true,false)
	button(c+Vector2(22,-8),false,false)
	check(not is_equal_approx(az,app.lab.azimuth) and app.sim.bodies==original,"normal drag still orbits, without model mutation")

func test_lost_left_button()->void:
	reset_scene(true)
	var id:=slot("木星")
	var start:=px(id)
	var bodies:Array=app.sim.bodies.duplicate(true)
	button(start,true)
	# Some platforms report a motion with no left button after focus loss.
	motion(start+Vector2(22,0),start,false)
	button(start+Vector2(22,0),false)
	motion(start+Vector2(50,0),start+Vector2(22,0),false,false)
	check(app.sim.bodies==bodies and app.undo_stack.is_empty(),"missing left mask or hover after release does not edit a paused body")

func test_marker()->void:
	reset_scene(true)
	var res:Dictionary=app.run_tool("spawn_object",{"kind":"black_hole","name":"定位试验","mass":10.0,"radius":0.0001,"relative_to":"太阳","position":[0.40,0.0,0.0],"velocity":[0.0,0.0,0.0]},false)
	if not res.ok:
		check(false,"create true near-encounter marker")
		return
	var id:=slot("定位试验")
	var uid:=int(app.sim.bodies[id].uid)
	# Frame this freely without moving the hole, using only the live camera.
	app.lab.release_view()
	app.lab.target=app.lab.bodies_visual[id].position
	app.lab.distance=1.0
	app.lab.azimuth=0.0
	app.lab.elevation=0.3
	app.lab.update_camera()
	var center:=px(id)
	var phys_before:Array=app.sim.bodies[id].p.duplicate()
	var mark=app.lab._point_sprites.get(uid)
	check(is_instance_valid(mark) and mark.visible and disc_px(id)<1.0,"test fixture: projected black-hole horizon subpixel with visible locator",summary(id))
	app.undo_stack.clear()
	button(center,true)
	motion(center+Vector2(18,-7),center)
	button(center+Vector2(18,-7),false)
	check(app.lab.selected_id==id and phys_before!=app.sim.bodies[id].p and app.undo_stack.size()==1,"a real-position black-hole marker can start a drag")
	app.local_command("/撤销")
	check(phys_before==app.sim.bodies[id].p,"black-hole drag undo restores exact position")

func run()->void:
	shots=OS.get_environment("PHYSICA_ALT_SHOTS")
	if not shots.is_empty() and (DisplayServer.get_name()=="headless" or RenderingServer.get_current_rendering_method()!="forward_plus"):
		push_error("Native Forward+ required for drag screenshots.")
		quit(2); return
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	app.set_physics_process(false)
	await process_frame
	if app.lab == null:
		push_error("Physica app failed to initialize before Alt test.")
		quit(2)
		return
	app.viewport_box.gui_input.connect(func(e):
		if e is InputEventMouse:
			last_gui_pos=e.position
			received+=1)
	print("INPUT_SURFACE physical=",root.size," logical=",root.get_visible_rect().size," sub=",app.viewport3d.size," screen=",app.viewport_box.get_screen_transform()," root_origin=",root.position)
	await test_gesture(false)
	await test_gesture(true)
	await test_occulted_placement()
	test_running_and_pick()
	test_lost_left_button()
	test_marker()
	print("SOLAR_ALT_DRAG_INPUT_FAILURES=",misses)
	app.queue_free()
	await process_frame
	quit(1 if misses else 0)

func _initialize()->void:run.call_deferred()
