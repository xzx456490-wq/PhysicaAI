extends SceneTree
## Run with --path . --script tests/solar_focus_zoom_scale_test.gd.
## Native evidence: set PHYSICA_FOLLOW_SCALE_SHOTS to an existing directory.
## Events enter the root Window; this does not test macOS device recognition.
const Sim = preload("res://scripts/simulation.gd")
const FAR_DISTANCE := 18.0
var app
var lab
var slots := {}
var checks := 0
var failures := 0
var pointer := Vector2(345.0,232.0)
var out := OS.get_environment("PHYSICA_FOLLOW_SCALE_SHOTS")
var rows := {}

func _initialize() -> void: call_deferred("run")

func check(label: String, ok: bool, data = null) -> void:
	checks += 1
	if not ok: failures += 1
	print(("PASS " if ok else "FAIL ")+label+("  "+str(data) if data != null else ""))

func cmd(text: String) -> void:
	app.submit_chat(text)
	app.transcript.hide()
	app.prompt_box.release_focus()

func pinch(factor: float) -> void:
	var e := InputEventMagnifyGesture.new()
	e.position = pointer
	e.factor = factor
	root.push_input(e,true)

func pan_packet() -> void:
	var e := InputEventPanGesture.new()
	e.position = pointer
	e.delta = Vector2(0.5,-0.28)
	root.push_input(e,true)

func wheel(up: bool) -> void:
	for pressed in [true,false]:
		var e := InputEventMouseButton.new()
		e.position = pointer
		e.global_position = pointer
		e.button_index = MOUSE_BUTTON_WHEEL_UP if up else MOUSE_BUTTON_WHEEL_DOWN
		e.pressed = pressed
		e.factor = 4.0
		root.push_input(e,true)

func home() -> void:
	var e := InputEventKey.new()
	e.keycode = KEY_H
	e.pressed = true
	root.push_input(e,true)
	cmd("/跳过")

func node_for(label: String) -> MeshInstance3D:
	return lab.bodies_visual[slots[label]]

func radius(label: String) -> float:
	return lab.visual_radius(slots[label])

func px_radius(name: String) -> float:
	var n := node_for(name)
	var camera: Camera3D = lab.camera
	var axis := camera.global_basis.x*radius(name)
	return camera.unproject_position(n.global_position-axis).distance_to(
		camera.unproject_position(n.global_position+axis))*0.5

func radii() -> Dictionary:
	var values := {}
	for label: String in slots:
		if label != "月球": values[label] = radius(label)
	return values

func exact_style(map: Dictionary) -> bool:
	return map.keys().all(func(name): return is_equal_approx(radius(name),float(map[name])))

func follows(label: String) -> bool:
	return lab.focus_id == slots[label] and lab.target.is_equal_approx(node_for(label).position) and not lab.overview_composed

func observe(label: String) -> void:
	var camera: Camera3D = lab.camera
	var map := radii()
	var projected := {}
	for body in ["地球","水星","太阳","木星","月球"]:
		var at := camera.unproject_position(node_for(body).global_position)
		projected[body] = {"x":at.x,"y":at.y,"radius_px":px_radius(body),"visible":node_for(body).visible}
	rows[label] = {"radii":map,"projected":projected,"distance":lab.distance,"focus_id":lab.focus_id,
		"eye":str(camera.global_position),"orientation":str(camera.global_basis),"viewport":str(app.viewport3d.size),
		"earth_to_mercury":map["地球"]/map["水星"],"earth_to_sun":map["地球"]/map["太阳"]}

func shot(id: String) -> void:
	observe(id)
	if out.is_empty(): return
	await RenderingServer.frame_post_draw
	var start := Time.get_ticks_usec()
	var frame_index := Engine.get_frames_drawn()
	for _n in 3: await RenderingServer.frame_post_draw
	var seconds := float(Time.get_ticks_usec()-start)*1e-6
	var draws := Engine.get_frames_drawn()-frame_index
	var image := root.get_texture().get_image()
	check("native frame "+id,draws>=2 and image!=null and not image.is_empty() and image.save_png(out.path_join(id+".png"))==OK,
		{"size":str(root.size),"draws":draws,"fps":draws/maxf(0.001,seconds),"gpu":RenderingServer.get_video_adapter_name()})

func move_pinch_to(goal: float) -> void:
	for _n in 120:
		var distance: float = lab.distance
		if is_equal_approx(goal,distance): return
		pan_packet(); pinch(clampf(distance/goal,0.72,1.40)); pan_packet()

func walk_out(label: String, use_wheel: bool, far_goal := FAR_DISTANCE) -> Dictionary:
	var tracking := true
	var worst_growth := 0.0
	var moon_clear := true
	for _n in 110:
		if lab.distance >= far_goal-1e-5: break
		var previous := px_radius(label)
		if use_wheel:
			wheel(false)
		else:
			var remaining: float = lab.distance/far_goal
			pan_packet(); pinch(maxf(0.72,remaining)); pan_packet()
		tracking = tracking and follows(label)
		worst_growth = maxf(worst_growth,px_radius(label)-previous)
		if node_for("月球").visible:
			var gap := node_for("地球").position.distance_to(node_for("月球").position)-radius("地球")*1.032-radius("月球")
			moon_clear = moon_clear and gap > 0.0
	return {"tracking":tracking, "moon_clear":moon_clear, "max_growth_px":worst_growth}

func run() -> void:
	if not out.is_empty() and (DisplayServer.get_name()=="headless" or RenderingServer.get_current_rendering_method()!="forward_plus" or not DirAccess.dir_exists_absolute(out)):
		printerr("Screenshots require a native Forward+ window and an existing directory.")
		quit(2); return
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	app.set_physics_process(false)
	cmd("/暂停")
	await process_frame
	lab = app.lab
	for i in app.sim.bodies.size(): slots[app.sim.bodies[i].name] = i
	var frozen: Dictionary = app.sim.snapshot()
	var undo_count: int = app.undo_stack.size()
	home()
	var map := radii()
	var earth_ratio: float = app.sim.bodies[slots["地球"]].physical_radius/app.sim.bodies[slots["水星"]].physical_radius
	check("actual H overview is unlocked and matches the physical Earth/Mercury ordering",
		lab.overview_composed and lab.focus_id<0 and is_equal_approx(radius("地球")/radius("水星"),earth_ratio))
	check("full system map does not draw a false lunar marker",not node_for("月球").visible
		and not lab.bodies_visual[slots["月球"]].has_node("MoonBadge"))
	await shot("h-system-overview")

	for mouse in [false,true]:
		var mode := "wheel" if mouse else "pinch"
		cmd("/聚焦 地球"); cmd("/跳过")
		var start: float = lab.distance
		var local_r := radius("地球")
		check(mode+" Earth arrival retains real Earth/Moon relative scale and both bodies",
			follows("地球") and node_for("月球").visible and radius("地球")/radius("月球")>3.60
			and radius("地球")/radius("月球")<3.72)
		if mouse:
			for _n in 2: wheel(true)
		else:
			for _n in 3: pan_packet(); pinch(1.23); pan_packet()
		check(mode+" close-in with real viewport events enlarges Earth without detaching",
			follows("地球") and lab.distance<start*0.8 and is_equal_approx(local_r,radius("地球")))
		if not mouse: await shot("earth-detail")
		var walked := walk_out("地球",mouse)
		check(mode+" return journey holds the actual Earth pivot throughout",walked.tracking and lab.distance>=FAR_DISTANCE-1e-5,lab.distance)
		check(mode+" return keeps visible Earth/Moon shells disjoint and does not swell Earth on screen",
			walked.moon_clear and walked.max_growth_px<0.20,walked)
		check(mode+" far follow matches H map Earth, Sun, Mercury and all other bodies",
			follows("地球") and exact_style(map) and px_radius("地球")>6.0 and not node_for("月球").visible,
			{"rE":radius("地球"),"rSun":radius("太阳"),"rMercury":radius("水星"),"E/Mercury":radius("地球")/radius("水星"),"Earth screen radius":px_radius("地球")})
		check(mode+" far follows no newly latched 1x near-encounter entries",lab.capture_scale_policy().is_empty())
		await shot("earth-far-"+mode)
		move_pinch_to(start)
		check(mode+" returning back in correctly resolves the same Moon and local radius",
			follows("地球") and node_for("月球").visible and is_equal_approx(local_r,radius("地球")),lab.distance)
		home()
		check(mode+" explicit H still releases follow and restores true overview",lab.overview_composed and lab.focus_id<0 and exact_style(map))

	cmd("/聚焦 木星"); cmd("/跳过")
	var jupiter_start: float = lab.distance
	for _n in 3: pinch(1.25)
	check("control: Jupiter's portrait still works",follows("木星") and lab.distance<jupiter_start*0.8
		and is_equal_approx(radius("木星"),lab.close_radius(slots["木星"])))
	var control := walk_out("木星",false,45.0)
	check("control: Jupiter wide dolly keeps its own target and the common map display",
		control.tracking and exact_style(map) and lab.distance>=45.0-1e-5,control)
	await shot("jupiter-far-pinch")

	cmd("/地月"); cmd("/跳过")
	check("explicit Earth/Moon portrait stays independent of single-body dolly",lab.earth_moon_composed
		and node_for("月球").visible and is_equal_approx(radius("地球")/radius("月球"),
			app.sim.bodies[slots["地球"]].physical_radius/app.sim.bodies[slots["月球"]].physical_radius))
	cmd("/聚焦 月球"); cmd("/跳过")
	check("approaching actual lunar terrain still works",follows("月球") and node_for("月球").visible
		and px_radius("月球")>60.0 and float(node_for("月球").get_meta("mesh_radius",0.0))>0.0)
	await shot("moon-real-surface")
	var centers_unchanged := true
	for name: String in slots:
		centers_unchanged = centers_unchanged and node_for(name).position.is_equal_approx(Sim.vector(app.sim.bodies[slots[name]].p)*lab.WORLD_PER_AU)
	check("view-only actions preserve positions, solver snapshot and undo",centers_unchanged and
		app.sim.snapshot()==frozen and app.undo_stack.size()==undo_count)

	var earth_pos: Array = app.sim.bodies[slots["地球"]].p.duplicate()
	var mercury_pos: Array = app.sim.bodies[slots["水星"]].p.duplicate()
	var target := [mercury_pos[0]+0.00040,mercury_pos[1],mercury_pos[2]]
	cmd("/工具 "+JSON.stringify({"name":"modify_property","arguments":{"id":slots["地球"],"property":"position","value":target}}))
	cmd("/聚焦 地球"); cmd("/跳过")
	walk_out("地球",false)
	var physical_r: float = app.sim.bodies[slots["地球"]].physical_radius*lab.WORLD_PER_AU
	check("a genuine near encounter keeps both planets in metric mode; wide follow cannot override or create a fake contact",
		radius("地球")>0.0 and is_equal_approx(radius("地球"),physical_r)
		and is_equal_approx(radius("水星"),app.sim.bodies[slots["水星"]].physical_radius*lab.WORLD_PER_AU)
		and Sim.distance64(app.sim.bodies[slots["地球"]].p,earth_pos)>1e-3 and app.sim.events.is_empty(),
		{"locked":lab.capture_scale_policy(),"radius":radius("地球"),"true_radius":physical_r})
	cmd("/撤销")
	home()
	check("undo genuinely restores edited block and normal wide radius",app.sim.snapshot()==frozen and exact_style(map))

	if not out.is_empty():
		var file := FileAccess.open(out.path_join("focus-projection.json"),FileAccess.WRITE)
		if file: file.store_string(JSON.stringify(rows,"\t"))
	print("FOCUS_ZOOM_SCALE_CHECKS=%d FAILURES=%d driver=%s" % [checks,failures,DisplayServer.get_name()])
	quit(1 if failures else 0)
