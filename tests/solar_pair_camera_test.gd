extends SceneTree
## Actual 3-D camera/picking; run against a separate --data-dir so no personal saves load.
var app
var failures := 0

func _initialize() -> void: call_deferred("run")

func ck(name: String, ok: bool) -> void:
	if not ok: failures += 1
	print(("PASS " if ok else "FAIL ")+name)

func body(label: String) -> int:
	for i in app.sim.bodies.size():
		if app.sim.bodies[i].name == label: return i
	return -1

func uid(label: String) -> int: return int(app.sim.bodies[body(label)].uid)

func pose(label: String) -> Vector3: return app.lab.bodies_visual[body(label)].position

func fits(label: String) -> bool:
	var lab = app.lab
	var cam: Camera3D = lab.camera
	var bounds := cam.get_viewport().get_visible_rect()
	var p := pose(label)
	var r: float = lab._framing_radius(body(label))
	for side in [cam.basis.x,-cam.basis.x,cam.basis.y,-cam.basis.y,cam.basis.z,-cam.basis.z]:
		var surface: Vector3 = p+r*side
		var depth := -cam.to_local(surface).z
		if depth <= cam.near or depth >= cam.far or not bounds.has_point(cam.unproject_position(surface)): return false
	return true

func capture_native(tag: String) -> void:
	if DisplayServer.get_name() == "headless" or "--capture-pair" not in OS.get_cmdline_user_args(): return
	for _frame in 4: await RenderingServer.frame_post_draw
	var img: Image = root.get_texture().get_image()
	ck("native snapshot "+tag, img.save_png(app.data_directory.path_join(tag+".png"))==OK)

func run() -> void:
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	app.run_tool("set_paused",{"paused":true},false)
	var lab = app.lab
	var model: Dictionary = app.sim.snapshot()
	var a := uid("木星")
	var b := uid("土星")
	ck("frame arbitrary Jupiter/Saturn pair",lab.focus_pair_uids(a,b))
	lab.skip_flight()
	ck("actual fitted hulls in frustum", fits("木星") and fits("土星"))
	ck("invalid, duplicate and missing UIDs leave selected pair untouched", not lab.focus_pair_uids(a,b,"other") and not lab.focus_pair_uids(a,a) and not lab.focus_pair_uids(a,145233) and lab.pair_uids==Vector2i(a,b))
	lab.pick(lab.camera.unproject_position(pose("木星")))
	ck("closer pair member selectable",lab.selected_id==body("木星"))
	lab.pick(lab.camera.unproject_position(pose("土星")))
	ck("further pair member selectable",lab.selected_id==body("土星"))
	await capture_native("pair-frame")
	var before_zoom: float = lab.distance
	lab.solar_zoom(1.3)
	var before_angle: float = lab.azimuth
	lab.solar_rotate(Vector2(20,0))
	ck("rotate and zoom retain pair", lab.pair_mode=="frame" and lab.distance>before_zoom and absf(before_angle-lab.azimuth)>0.01)
	var saved_view: Dictionary=lab.capture_view()
	lab.overview()
	lab.restore_view(saved_view)
	ck("undo bookmark restores both stable identifiers",lab.pair_uids==Vector2i(a,b) and lab.pair_mode=="frame")
	ck("pair camera does not mutate model",app.sim.snapshot()==model)
	var updated: Dictionary=app.run_tool("modify_property",{"name":"土星","property":"radius_km","value":90000.0,"mass_policy":"constant_mass"},false)
	lab.update_camera()
	ck("resized member still framed",updated.ok and fits("木星") and fits("土星"))
	app.sim.step(0.0005)
	lab.update_visuals();lab.update_camera()
	ck("framing follows updated integrated positions",lab.target.distance_to((pose("木星")+pose("土星"))*0.5)<1e-4)
	var removed: Dictionary=app.run_tool("remove_object", {"name":"火星"},false)
	lab.update_camera()
	ck("removing earlier unrelated index retains subjects by UID",removed.ok and lab.pair_uids==Vector2i(a,b) and fits("木星") and fits("土星"))
	ck("follow Jupiter and aim at Saturn",lab.focus_pair_uids(a,b,"aim"))
	lab.skip_flight()
	var c: Camera3D=lab.camera
	ck("aim tracks second from near first",(-c.basis.z).dot(c.position.direction_to(pose("土星")))>0.999 and c.position.distance_to(pose("木星"))<c.position.distance_to(pose("土星")))
	await capture_native("pair-aim")
	var aim_eye: Vector3 = lab.camera.global_position
	lab.solar_rotate(Vector2(18,7))
	ck("manual orbit changes the aim camera without losing the pair",lab.pair_mode=="aim" and lab.camera.global_position.distance_to(aim_eye)>1e-5)
	lab.solar_pan(Vector2(18,7))
	ck("explicit pan takes over aim",lab.pair_mode.is_empty())
	lab.focus_pair_uids(a,b,"frame");lab.skip_flight()
	app.run_tool("remove_object",{"name":"土星"},false)
	lab.update_camera()
	ck("removed subject releases without substituting different body",lab.pair_mode=="")
	var remaining: Dictionary=app.sim.snapshot()
	var nonpair: Dictionary=lab.capture_view()
	lab.focus_pair_uids(uid("地球"),uid("海王星"));lab.skip_flight()
	ck("subpixel locator at true Earth position in wide pair",lab.pair_marks[0].visible and lab.pair_marks[0].position.is_equal_approx(pose("地球")))
	lab.restore_view(nonpair)
	ck("restoring ordinary view hides old pair glyphs",lab.pair_mode.is_empty() and not lab.pair_marks[0].visible and not lab.pair_marks[1].visible)
	lab.focus_pair_uids(uid("地球"),uid("海王星"));lab.skip_flight()
	var earth := pose("地球")
	var sun := pose("太阳")
	c.position=sun-(earth-sun).normalized()*50.0
	c.look_at(earth,Vector3.UP)
	lab._update_earth_locator()
	ck("pair locator does not see through foreground Sun",not lab.pair_marks[0].visible)
	ck("legacy Earth Moon camera still independent",lab.earth_moon_view() and lab.earth_moon_composed and lab.pair_mode=="")
	var path: String=app.data_directory.path_join("experiments/test-pair-camera.json")
	ck("save current model",app.save_experiment(path).ok)
	lab.focus_pair_uids(uid("地球"),uid("月球"),"frame")
	ck("loading snapshot is safe and restores default overview",app.load_experiment(path).ok and lab.pair_mode=="" and lab.overview_composed)
	ck("model unchanged by view switches",body("海王星")>=0 and app.sim.bodies.size()==remaining.bodies.size())
	quit(1 if failures else 0)
