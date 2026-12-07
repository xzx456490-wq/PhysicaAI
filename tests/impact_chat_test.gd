extends SceneTree
const Storage = preload("res://scripts/storage.gd")

var app
var failures := 0

func _initialize() -> void: call_deferred("run")

func check(label: String, ok: bool) -> void:
	if not ok: failures += 1
	print(("PASS " if ok else "FAIL ") + label)

func press(key: Key) -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.keycode = key
		event.physical_keycode = key
		event.pressed = pressed
		root.push_input(event, true)

func chat(text: String) -> void:
	app.prompt_box.grab_focus()
	app.prompt_box.edit()
	app.prompt_box.text = text
	press(KEY_ENTER)

func history() -> String:
	return app.transcript.get_parsed_text()

func run() -> void:
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	app.set_physics_process(false) # Drive the same app+integrator path with exact 120 Hz-equivalent dt.
	await process_frame
	chat("/暂停")
	chat("/速度 0.75")
	chat("/聚焦 月球")
	chat("/跳过")
	app.sim.sample()
	chat("/图表 距离")
	var before: Dictionary = app.sim.snapshot()
	var before_depth: int = app.undo_stack.size()
	var before_focus: int = app.lab.focus_id
	var before_paths: Array = app.lab.paths.duplicate(true)
	chat("/撞击演示")
	check("typing plain command explains replacement and preserves live scene", app.sim.snapshot() == before and app.undo_stack.size() == before_depth and app.lab.focus_id == before_focus and "/撞击演示 确认" in history())
	chat("/撞击演示 未确认")
	check("incorrect confirmation does not touch the scene", app.sim.snapshot() == before and app.undo_stack.size() == before_depth and app.chart_embedded)
	chat("/撞击演示 确认")
	check("only explicit confirmation switches to a validated fresh three-body setup", app.sim.bodies.size() == 3 and app.sim.events.is_empty() and app.sim.time == 0.0 and Storage.validate(app.sim.snapshot()).is_empty())
	check("start is one undoable operation, documented slow motion, entirely local", app.undo_stack.size() == before_depth + 1 and app.sim.time_scale == 0.1 and is_equal_approx(Engine.time_scale, 0.1) and not app.sim.paused and not app.chart_embedded and "假想天体" in history() and app.ai.rounds == 0 and not app.ai.busy)
	for i in range(460):
		app._physics_process(0.1 / 120.0)
		if app.sim.events.size() >= 2 or app.sim.paused: break
	var events: Array = app.sim.events
	check("actual app tick yields a physical first breakup and a later second hit", events.size() >= 2 and events[0].type == "fragment" and events[0].fragment_uids.size() >= 2 and events[1].time > events[0].time + 0.1 and not app.sim.paused)
	check("second impact carries causal lineage and actually involves downstream body", events.size() >= 2 and events[1].get("parent_event_ids", []).has(events[0].event_id) and events[1].get("generation", 0) >= 1 and "下游行星" in [events[1].survivor, events[1].removed])
	check("chat shows event IDs, participants, source, and the simulation clock", "#1 ·" in history() and "#2 ·" in history() and "下游行星" in history() and "来自 #1" in history() and "仿真累计" in history())
	var shown := history().count("仿真事件")
	app.publish_solar_notices()
	app.publish_solar_notices()
	check("event history is not reprinted on later ticks", history().count("仿真事件") == shown)
	if "--capture-impact-chat" in OS.get_cmdline_user_args() and DisplayServer.get_name() != "headless":
		for i in 4: await RenderingServer.frame_post_draw
		var pic: Image = root.get_texture().get_image()
		check("native colliding scene and causal log captured", pic != null and pic.save_png(app.data_directory.path_join("impact-chat.png")) == OK)
	chat("/撤销")
	check("one undo restores exact physical state, earlier history, camera, and speed", app.sim.snapshot() == before and app.undo_stack.size() == before_depth and app.lab.focus_id == before_focus and app.lab.paths == before_paths and app.chart_embedded and is_equal_approx(Engine.time_scale, 0.75) and app.impact_demo_previous_scale < 0.0)
	chat("/撞击演示 确认")
	chat("/撞击演示 确认")
	chat("/实验 太阳系")
	check("restart then ordinary solar reset restores original playback speed", app.sim.bodies.size() == 10 and is_equal_approx(Engine.time_scale, 0.75) and app.sim.time_scale == 0.75 and app.impact_demo_previous_scale < 0.0)
	quit(1 if failures else 0)
