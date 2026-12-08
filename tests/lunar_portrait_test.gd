extends SceneTree
## Godot 4.5.2: --headless --path . --script tests/lunar_portrait_test.gd
## Optional native capture: PHYSICA_LUNAR_SHOTS=/existing/absolute/dir (no --headless).
var app
var e: int
var m: int
var failures := 0
var out := OS.get_environment("PHYSICA_LUNAR_SHOTS")

func _initialize() -> void: call_deferred("run")

func check(label: String, ok: bool, detail = null) -> void:
	print(("PASS " if ok else "FAIL ") + label + " " + JSON.stringify(detail))
	if not ok: failures += 1

func end_flight(cmd: String) -> void:
	app.submit_chat(cmd)
	app.lab.skip_flight()
	app.lab.update_camera()
	app.refresh_chat_actions()

func hints() -> String:
	return app.lab.lunar_view_hint() if app.lab.has_method("lunar_view_hint") else ""

func measure() -> Dictionary:
	var c: Camera3D = app.lab.camera
	var vp: Rect2 = app.lab.get_viewport().get_visible_rect()
	var ce: Vector3 = app.lab.bodies_visual[e].position
	var cm: Vector3 = app.lab.bodies_visual[m].position
	var ep := c.unproject_position(ce)
	var mp := c.unproject_position(cm)
	var re := ep.distance_to(c.unproject_position(ce + c.basis.x*app.lab.visual_radius(e)))
	var rm := mp.distance_to(c.unproject_position(cm + c.basis.x*app.lab.visual_radius(m)))
	var inside := not c.is_position_behind(cm) and vp.grow(-rm-4).has_point(mp)
	return {"earth_px":re*2,"moon_px":rm*2,"moon_in":inside,"gap_px":ep.distance_to(mp)-re-rm,
		"earth_center":str(ep),"moon_center":str(mp),"hint":hints(),"bar":str(app.connection_hint.text)}

func shot(name: String) -> void:
	if out.is_empty(): return
	app.transcript.hide()
	app.prompt_box.release_focus()
	await RenderingServer.frame_post_draw
	var t := Time.get_ticks_usec()
	for i in 4: await RenderingServer.frame_post_draw
	var dt := (Time.get_ticks_usec()-t)/1e6
	var im := root.get_texture().get_image()
	check("native "+name, im != null and not im.is_empty() and im.save_png(out.path_join(name+".png"))==OK, 
		{"frames":4,"s":dt,"fps":4.0/dt,"gpu":RenderingServer.get_video_adapter_name(),"viewport":str(root.size),"projection":measure()})

func click_hint() -> void:
	var down := InputEventMouseButton.new()
	down.button_index = MOUSE_BUTTON_LEFT
	down.pressed = true
	app.connection_hint.gui_input.emit(down)

func run() -> void:
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	app.run_tool("set_paused",{"paused":true},false)
	for i in app.sim.bodies.size():
		if app.sim.bodies[i].name=="地球": e=i
		if app.sim.bodies[i].name=="月球": m=i
	var frozen: Dictionary = app.sim.snapshot()
	end_flight("/聚焦 地球")
	var first := measure()
	check("ordinary Earth focus composes a readable unobstructed Moon",first.moon_in and first.gap_px>5.0 and first.moon_px>8.0,first)
	check("camera still follows Earth, not an invented midpoint",app.lab.focus_id==e and app.lab.target.is_equal_approx(app.lab.bodies_visual[e].position))
	check("bottom composer gives actual side and /地月",hints().begins_with("月球在地球") and str(app.connection_hint.text).contains("/地月"),first)
	await shot("earth-focus")
	var c:Camera3D=app.lab.camera
	var ce:Vector3=app.lab.bodies_visual[e].position
	var cm:Vector3=app.lab.bodies_visual[m].position
	var axis:=ce.direction_to(cm)
	# A user can orbit to put Earth between eye and Moon: no x-ray mesh
	# or autosteering. Aim on the same ray through the true geometric centres.
	app.lab.azimuth=atan2(-axis.x,-axis.z)
	app.lab.elevation=asin(-axis.y)
	app.lab.update_camera()
	app.refresh_chat_actions()
	check("true occultation identified in the current line of sight",hints()=="月球被地球遮挡",measure())
	await shot("occultation")
	# Side-on near approach, tighter than the portrait: Moon is out of frame.
	end_flight("/地月")
	var side:Vector3=app.lab._earth_moon_side(Vector2i(e,m))
	end_flight("/聚焦 地球")
	app.lab.azimuth=atan2(side.x,side.z)
	app.lab.elevation=0.0
	app.lab.solar_zoom(0.32)
	app.lab.update_camera()
	app.refresh_chat_actions()
	check("offscreen Moon has a directional hint without moving either body",hints().begins_with("月球在画外"),measure())
	await shot("offscreen")
	# Free camera stopped at map scale with a *large* apparent Earth; shell
	# overlap must not produce a fake Moon, nor leave the user without a way out.
	end_flight("/聚焦 地球")
	app.lab.release_view()
	app.lab.azimuth = app.lab.sun_heading(e) + 1.32
	app.lab.elevation = 0.18
	app.lab.target = app.lab.bodies_visual[e].position
	app.lab.solar_zoom(0.8 / app.lab.shown_distance)
	app.refresh_chat_actions()
	var wide := measure()
	check("large Earth in free view explains unresolved lunar scale",app.lab.focus_id<0 and wide.earth_px>150.0 and not app.lab.bodies_visual[m].visible and hints()=="地月在此尺度未分开" and str(app.connection_hint.text).contains("/地月"),wide)
	await shot("free-earth")
	app.transcript.hide()
	click_hint()
	check("a click inside the collapsed composer voluntarily frames both",app.lab.earth_moon_composed)
	end_flight("/聚焦 地球")
	app.transcript.show()
	app.actions.meta_clicked.emit("/地月")
	check("the expanded chat link also frames the pair",app.lab.earth_moon_composed)
	end_flight("/聚焦 地球")
	for block in ["draft","placement","replay","model","key"]:
		match block:
			"draft": app.sandbox_draft = {"fixture":true}
			"placement": app.placement_draft = {"fixture":true}
			"replay": app.replay_source = app.sim
			"model": app.ai.busy = true
			"key": app.awaiting_key = true
		app.refresh_chat_actions()
		click_hint()
		check("inactive composer does not redirect camera: " + block,not app.lab.earth_moon_composed and app.connection_hint.mouse_filter == Control.MOUSE_FILTER_IGNORE)
		app.sandbox_draft.clear()
		app.placement_draft.clear()
		app.replay_source = null
		app.ai.busy = false
		app.awaiting_key = false
	end_flight("/总览")
	check("normal solar panorama has no distracting lunar direction",hints()=="")
	end_flight("/地月")
	var pair:=measure()
	check("opt-in Earth–Moon view remains separated and in frame",pair.moon_in and pair.gap_px>5.0 and hints()=="",pair)
	check("view operations have not changed the solver state",app.sim.snapshot()==frozen)
	quit(1 if failures else 0)
