extends SceneTree
## Engine events go through the real root window, including DPI/viewport mapping.
## Native draw evidence: PHYSICA_STABLE_VIEW_SHOTS=/existing/output .
const Sim = preload("res://scripts/simulation.gd")
var app
var lab
var failed := 0
var checks := 0
var out := OS.get_environment("PHYSICA_STABLE_VIEW_SHOTS")

func _initialize() -> void: run.call_deferred()

func ck(label: String, ok: bool, value = null) -> void:
	checks += 1
	if not ok: failed += 1
	print(("PASS " if ok else "FAIL ")+label+("  "+str(value) if value!=null else ""))

func cmd(text: String) -> void:
	app.submit_chat(text)
	app.transcript.hide()
	app.prompt_box.release_focus()

func slot(label: String) -> int:
	for i in app.sim.bodies.size():
		if app.sim.bodies[i].name==label: return i
	return -1

func center(i: int) -> Vector3:
	return lab.bodies_visual[i].global_position

func at(i: int) -> Vector2:
	return lab.camera.unproject_position(center(i))

func px(i: int) -> float:
	var camera: Camera3D = lab.camera
	return at(i).distance_to(camera.unproject_position(center(i)+camera.global_basis.x*lab.visual_radius(i)))

func physical(p: Vector2) -> Vector2:
	return root.get_final_transform()*(app.viewport_box.get_global_transform_with_canvas()*p)

func push(e: InputEventMouse, p: Vector2) -> void:
	e.position=physical(p)
	e.global_position=e.position
	root.push_input(e,false)

func alt(p: Vector2, down: bool) -> void:
	var e := InputEventMouseButton.new()
	e.button_index=MOUSE_BUTTON_LEFT
	e.button_mask=MOUSE_BUTTON_MASK_LEFT if down else 0
	e.pressed=down
	e.alt_pressed=true
	push(e,p)

func drag(a: Vector2,b: Vector2) -> void:
	var e := InputEventMouseMotion.new()
	e.button_mask=MOUSE_BUTTON_MASK_LEFT
	e.alt_pressed=true
	e.relative=physical(b)-physical(a)
	e.screen_relative=e.relative
	push(e,b)

func zoom_out(p: Vector2) -> void:
	var e := InputEventMouseButton.new()
	e.button_index=MOUSE_BUTTON_WHEEL_DOWN
	e.pressed=true
	e.factor=2.0
	push(e,p)

func frame(subject: int, peer: int, depth_fraction: float, exact_plane := false) -> void:
	cmd("/总览"); cmd("/跳过")
	var line := center(peer).direction_to(center(subject))
	var side := line.cross(Vector3.UP).normalized()
	var up := line.cross(side).normalized()
	var across := (side*0.45+up*0.90).normalized()
	var ray := (across+line*depth_fraction).normalized()
	lab.target=center(peer)
	lab.distance=19.0
	lab.azimuth=atan2(ray.x,ray.z)
	lab.elevation=asin(ray.y)
	lab.update_camera()
	if exact_plane:
		# Remove the presentation-only H pitch so this constructed camera
		# plane has the real solved depth needed by the contact/59,000 km pair.
		lab.camera.look_at_from_position(center(peer)+ray*19.0,center(peer),Vector3.UP)

func physical_radius(i: int) -> float:
	return float(app.sim.bodies[i].physical_radius)*lab.WORLD_PER_AU

func live_meshes() -> Dictionary:
	var all := {}
	for i in app.sim.bodies.size():
		var mesh: MeshInstance3D = lab.bodies_visual[i]
		if mesh.mesh is SphereMesh:
			all[int(app.sim.bodies[i].uid)] = mesh.mesh.radius*mesh.global_basis.x.length()
	return all

func same_meshes(ref: Dictionary) -> bool:
	var current := live_meshes()
	return ref.keys().all(func(uid):
		return current.has(uid) and absf(float(ref[uid])/maxf(current[uid],1e-12)-1.0)<1e-5)

func cue_for(cue, i: int) -> bool:
	return cue!=null and cue.visible and cue.uid==app.sim.bodies[i].uid and cue.at.distance_to(at(i))<0.03

func pixel_delta(on: Image, off: Image, p: Vector2, span: int) -> int:
	var origin := Vector2i(p.round())
	var n := 0
	for y in range(maxi(0,origin.y-span),mini(on.get_height(),origin.y+span+1)):
		for x in range(maxi(0,origin.x-span),mini(on.get_width(),origin.x+span+1)):
			var a := on.get_pixel(x,y)
			var b := off.get_pixel(x,y)
			if maxf(absf(a.r-b.r),maxf(absf(a.g-b.g),absf(a.b-b.b)))>0.18: n+=1
	return n

func screenshot(label: String) -> void:
	if out.is_empty(): return
	var start := Engine.get_frames_drawn()
	var tick := Time.get_ticks_usec()
	for _n in 3: await RenderingServer.frame_post_draw
	var draws := Engine.get_frames_drawn()-start
	var image := root.get_texture().get_image()
	ck(label+" actual native framebuffer",draws>=2 and image.save_png(out.path_join(label+".png"))==OK,
		{"drawn":draws,"fps":float(draws)*1e6/maxi(1,Time.get_ticks_usec()-tick)})

func focused_sequence(subject: String, same_projection: bool) -> void:
	app.create_experiment("orbit")
	cmd("/暂停")
	lab.set_process(false)
	lab.celestial.update(1.0)
	var i:=slot(subject)
	var sun:=slot("太阳")
	frame(i,sun,-0.138 if same_projection else 0.0)
	var camera_before: Transform3D = lab.camera.global_transform
	var frozen: Dictionary = app.sim.snapshot()
	var meshes := live_meshes()
	var old_undo: int = app.undo_stack.size()
	var body_count: int = app.sim.bodies.size()
	var original_sun := px(sun)
	var original_subject := px(i)
	var first := at(i)
	await screenshot(subject+"-before")
	alt(first,true)
	drag(first,first+Vector2(1,0))
	var cue = lab.placement_cue
	ck(subject+" 1px jitter does not change any geometry or physics",not cue.visible and app.undo_stack.size()==old_undo and app.sim.snapshot()==frozen and same_meshes(meshes))
	var goal := at(sun)
	if not same_projection:
		goal=lab.camera.unproject_position(center(sun)+lab.camera.global_basis.x*0.75+lab.camera.global_basis.y*0.18)
	var previous := first+Vector2(1,0)
	var all_stable := true
	var peak_error := 0.0
	for n in range(1,19):
		var next := first.lerp(goal,float(n)/18.0)
		drag(previous,next)
		all_stable = all_stable and same_meshes(meshes) and lab.camera.global_transform.is_equal_approx(camera_before)
		peak_error = maxf(peak_error,maxf(absf(px(i)-original_subject),absf(px(sun)-original_sun)))
		previous=next
	ck(subject+" both rendered discs remain the same, frame by frame at fixed optical depth",
		all_stable and peak_error < 0.015 and app.sim.bodies.size()==body_count and app.sim.events.is_empty(),
		{"sun_before_px":original_sun,"sun_after_px":px(sun),"max_screen_error_px":peak_error,"timeline_count":app.sim.events.size()})
	ck(subject+" actively moved body retains the true-position cue",cue_for(cue,i))
	if same_projection:
		ck(subject+" same-pixel conjunction names occlusion without inventing a hit",
			at(i).distance_to(at(sun))<0.1 and cue.occluded
			and Sim.distance64(app.sim.bodies[i].p,app.sim.bodies[sun].p)>0.07)
	await screenshot(subject+"-during-drag")

	if not same_projection:
		var away: Vector2 = lab.camera.unproject_position(center(sun)+lab.camera.global_basis.x*3.7)
		drag(goal,away)
		goal=away
		ck("after physically moving Earth away all world radii still match the fixed view",
			same_meshes(meshes) and cue_for(cue,i) and app.sim.events.is_empty())
	alt(goal,false)
	ck(subject+" release preserves all world radii and one undo",
		same_meshes(meshes) and lab._alt_drag_uid<0 and app.undo_stack.size()==mini(old_undo+1,app.UNDO_LIMIT))
	if same_projection: ck(subject+" an occluded body still has its own released true-position cue",cue_for(cue,i) and cue.occluded)
	for _n in 4: zoom_out(Vector2(420,300))
	ck(subject+" deliberate zoom changes apparent pixels, not the physical radii",
		lab.distance>27.0 and px(sun)<original_sun and is_equal_approx(physical_radius(i),float(frozen.bodies[i].physical_radius)*lab.WORLD_PER_AU))
	await screenshot(subject+"-after-release-and-user-zoom")
	cmd("/撤销")
	ck(subject+" undo clears placement cue and restores exact snapshot",app.sim.snapshot()==frozen and not cue.visible and app.undo_stack.size()==old_undo)

func projection_only_negative() -> void:
	app.create_experiment("orbit")
	cmd("/暂停")
	lab.set_process(false)
	lab.celestial.update(1.0)
	var i:=slot("地球")
	var sun:=slot("太阳")
	frame(i,sun,-1.05)
	var orig: float = lab.visual_radius(sun)
	var a := at(i)
	var b := at(sun)
	alt(a,true); drag(a,b); alt(b,false)
	var cue = lab.placement_cue
	ck("far-depth projected overlap does NOT invent an affected Sun nor a physical hit",
		at(i).distance_to(at(sun))<0.1 and Sim.distance64(app.sim.bodies[i].p,app.sim.bodies[sun].p)>0.5
		and is_equal_approx(lab.visual_radius(sun),orig) and app.sim.events.is_empty() and cue.visible and cue.occluded,
		{"gap_AU":Sim.distance64(app.sim.bodies[i].p,app.sim.bodies[sun].p),"sun_radius":lab.visual_radius(sun)})

func vector(v: Vector3) -> Array: return [v.x,v.y,v.z]

func user_body(label: String) -> int:
	var sun := slot("太阳")
	var sp: Array = app.sim.bodies[sun].p
	var start := [sp[0],sp[1]+1.18,sp[2]-0.27]
	cmd("/工具 "+JSON.stringify({"name":"spawn_object","arguments":{"kind":"planet","name":label,
		"position":start,"velocity":app.sim.bodies[sun].v,"mass":1.3e-6,"radius_km":4000.0}}))
	return slot(label)

func true_flash_shot(fx, sun: int) -> void:
	if out.is_empty() or fx==null: return
	var cam: Camera3D = lab.camera
	var normal: Vector3 = fx.normal
	var r: float = lab.visual_radius(sun)
	var anchor := center(sun)
	cam.look_at_from_position(anchor+normal*r*5.2,anchor,Vector3.UP)
	fx.set_process(false)
	fx.present_at(fx.born+640000)
	for _n in 3: await RenderingServer.frame_post_draw
	var on: Image = app.viewport3d.get_texture().get_image()
	fx.annotation.hide()
	fx.present_at(fx.born+640000)
	for _n in 3: await RenderingServer.frame_post_draw
	var light_only: Image = app.viewport3d.get_texture().get_image()
	fx.hide()
	for _n in 3: await RenderingServer.frame_post_draw
	var off: Image = app.viewport3d.get_texture().get_image()
	var changed := 0
	for y in range(0,off.get_height(),3):
		for x in range(0,off.get_width(),3):
			var a := light_only.get_pixel(x,y)
			var b := off.get_pixel(x,y)
			if maxf(absf(a.r-b.r),maxf(absf(a.g-b.g),absf(a.b-b.b)))>0.10: changed += 1
	ck("actual custom-body merge flashes in native rendering without relying on its caption",
		changed>100 and on.save_png(out.path_join("custom-hit-true-surface-flash.png"))==OK
		and off.save_png(out.path_join("custom-hit-same-camera-no-flash.png"))==OK,changed)

func custom_contact(hit: bool) -> void:
	app.create_experiment("orbit")
	cmd("/暂停")
	lab.set_process(false)
	lab.celestial.update(1.0)
	var name := "手动添加的来袭体" if hit else "手动添加的擦过体"
	var i := user_body(name)
	var sun := slot("太阳")
	if i<0:
		ck("add arbitrary real custom body from actual bottom chat",false)
		return
	var live: Array = app.sim.bodies
	var start_sep := Sim.distance64(live[i].p,live[sun].p)
	var touch: float = live[i].physical_radius+live[sun].physical_radius
	var miss_au := 59000.0/149597870.7
	var fraction := -(touch+miss_au)/sqrt(start_sep*start_sep-pow(touch+miss_au,2.0)) if not hit else 0.0
	frame(i,sun,fraction,true)
	var baseline_meshes := live_meshes()
	var start := at(i)
	var first: Vector2 = lab.camera.unproject_position(center(sun)+lab.camera.global_basis.x*0.74)
	alt(start,true); drag(start,first)
	var cue = lab.placement_cue
	var early_gap := Sim.distance64(live[i].p,live[sun].p)-touch
	ck(name+" both chart meshes stay intact long before the real surfaces touch",
		cue_for(cue,i) and same_meshes(baseline_meshes) and early_gap>0.08 and app.sim.events.is_empty(),
		{"gap_au":early_gap,"moved_uid":cue.uid})
	var end: Vector2 = at(sun) if not hit else lab.camera.unproject_position(center(sun)+lab.camera.global_basis.x*touch*lab.WORLD_PER_AU*0.70)
	drag(first,end); alt(end,false)
	var gap := Sim.distance64(live[i].p,live[sun].p)-touch
	ck(name+" physical contact state is accurately distinguished in the same camera while paused",
		same_meshes(baseline_meshes) and app.sim.events.is_empty()
		and ((gap<0.0) if hit else absf(gap*149597870.7-59000.0)<80.0),
		{"gap_km":gap*149597870.7})
	var count: int = app.sim.bodies.size()
	var joint_mass: float = live[i].m+live[sun].m
	if not hit:
		cmd("/工具 "+JSON.stringify({"name":"modify_property","arguments":{"name":name,
			"property":"velocity","value":vector(Sim.vector(live[sun].v)+lab.camera.global_basis.x*210.0)}}))
	app.local_command("/继续")
	for _n in (1 if hit else 36):
		app._physics_process(1e-7/app.SOLAR_YEARS_PER_SECOND)
		if not app.sim.events.is_empty(): break
	app.local_command("/暂停")
	if hit:
		var event: Dictionary = app.sim.events[0] if app.sim.events.size()==1 else {}
		var fx = lab.get_node_or_null("StellarContact_1")
		ck("true contact of newly added body is a real no-debris conservative stellar merge with local flash",
			event.get("type")=="merge" and event.get("removed")==name and not event.has("fragment_uids") and slot(name)<0
			and app.sim.bodies.size()==count-1 and absf(float(app.sim.bodies[slot("太阳")].m)-joint_mass)<1e-12
			and fx!=null and not cue.visible)
		await true_flash_shot(fx,slot("太阳"))
	else:
		var later: float = Sim.distance64(app.sim.bodies[i].p,app.sim.bodies[sun].p)-touch
		ck("real 59,000 km tangential flyby stays intact after integrating and the gap grows",
			app.sim.events.is_empty() and app.sim.bodies.size()==count and later>gap,
			{"start_km":gap*149597870.7,"end_km":later*149597870.7})
		cmd("/移除 "+name)
		ck("explicit delete of newly added dragged body leaves no ghost pin or counterpart label",
			slot(name)<0 and app.sim.bodies.size()==count-1 and not cue.visible and cue.uid<0
			and is_equal_approx(lab.visual_radius(sun),float(baseline_meshes[int(app.sim.bodies[sun].uid)])))

func run() -> void:
	if not out.is_empty() and (DisplayServer.get_name()=="headless" or RenderingServer.get_current_rendering_method()!="forward_plus" or not DirAccess.dir_exists_absolute(out)):
		printerr("Screenshots require native Forward+ plus an existing output directory."); quit(2); return
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	app.set_physics_process(false)
	cmd("/暂停")
	await process_frame
	lab=app.lab
	if lab==null: quit(2); return
	await focused_sequence("地球",false)
	await focused_sequence("金星",true)
	await projection_only_negative()
	await custom_contact(false)
	await custom_contact(true)
	print("STABLE_VIEW_GEOMETRY_CHECKS=%d FAILURES=%d" % [checks,failed])
	quit(1 if failed else 0)
