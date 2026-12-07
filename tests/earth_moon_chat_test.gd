extends SceneTree

var failures := 0
var app

func _initialize() -> void: call_deferred("run")

func check(label: String, ok: bool) -> void:
	if not ok: failures += 1
	print(("PASS " if ok else "FAIL ") + label)

func type_chat(text: String) -> void:
	app.prompt_box.grab_focus()
	app.prompt_box.edit() # The user enters text editing by clicking the composer.
	app.prompt_box.text = text
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.keycode = KEY_ENTER
		event.physical_keycode = KEY_ENTER
		event.pressed = pressed
		root.push_input(event, true)

func run() -> void:
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	app.set_physics_process(false)
	await process_frame
	var before: Dictionary = app.sim.snapshot()
	type_chat("/地月")
	check("Enter in bottom composer opens actual Earth–Moon pair camera", app.prompt_box.text.is_empty() and app.lab.earth_moon_composed and app.lab.focus_id == -1)
	check("pair mode changes neither numerical state nor undo stack", app.sim.snapshot() == before and app.undo_stack.is_empty())
	check("chat confirms actual camera change with no model call", "已切换到地月同屏" in app.transcript.get_parsed_text() and not app.ai.busy and app.ai.rounds == 0)
	await process_frame
	check("bottom status explains the camera mode without extra UI", app.connection_hint.text.begins_with("地月同屏") and app.chat_panel.is_ancestor_of(app.connection_hint))
	type_chat("/聚焦 月球")
	check("individual Moon focus stays available and exits pair mode", not app.lab.earth_moon_composed and app.lab.focus_id >= 0 and app.sim.bodies[app.lab.focus_id].name == "月球")
	type_chat("不要地月同屏")
	check("unrecognized or negated text does not change the current camera", not app.lab.earth_moon_composed)
	type_chat("同时看地球和月球。")
	check("exact Chinese alias with punctuation works offline", app.lab.earth_moon_composed and app.ai.rounds == 0)
	type_chat("/解锁")
	check("unlock leaves Earth–Moon tracking", not app.lab.earth_moon_composed)
	type_chat("/地月 其它")
	check("invalid extra argument is explained and not executed", not app.lab.earth_moon_composed and "无需参数" in app.transcript.get_parsed_text())
	type_chat("/移除 月球")
	var without_moon: Dictionary = app.sim.snapshot()
	type_chat("/地月")
	check("missing Moon is reported without fictitious camera success", not app.lab.earth_moon_composed and app.sim.snapshot() == without_moon and "没有可同屏观察的地球和月球" in app.transcript.get_parsed_text())
	type_chat("/撤销")
	type_chat("/地月")
	check("restoring the deleted Moon makes pair mode available again", app.lab.earth_moon_composed)
	# Shrink the masses and speeds consistently in this isolated fixture to make a
	# real but small binding energy that the old 3-decimal mantissa rounded to zero.
	for b in app.sim.bodies:
		b.m *= 0.1
		for axis in 3: b.v[axis] *= sqrt(0.1)
	app.sim.time = 90.0
	app.sim.sample()
	app.sim.time = 90.1
	app.sim.sample()
	app.sim.time = 90.15
	app.transcript.clear()
	type_chat("/数据")
	var reading: String = app.transcript.get_parsed_text()
	check("offline measurement labels actual simulated years and interval", "累计仿真时间 90.15 年" in reading and "最近 2 条：仿真累计第 90.0 至 90.1 年" in reading)
	var energy: float = app.sim.energy()
	check("small nonzero computed energy is not rounded to zero; each value has units", energy < 0.0 and absf(energy) < 0.0005 and "机械能 %s M☉·AU²/年²" % String.num_scientific(energy) in reading and "最大速度" in reading and "AU/年" in reading and "太阳–地球 间距" in reading and " AU\n" in reading)
	if "--capture-earth-moon-chat" in OS.get_cmdline_user_args() and DisplayServer.get_name() != "headless":
		app.transcript.clear()
		type_chat("/地月")
		type_chat("/跳过")
		for i in 4: await RenderingServer.frame_post_draw
		var pic: Image = root.get_texture().get_image()
		check("native screenshot captured after real Enter-driven pair command", pic != null and pic.save_png(app.data_directory.path_join("earth-moon-chat.png")) == OK)
	quit(1 if failures else 0)
