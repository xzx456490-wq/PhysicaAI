extends SceneTree

var failures := 0
var app

func _initialize() -> void: call_deferred("run")

func check(label: String, ok: bool) -> void:
	if not ok: failures += 1
	print(("PASS " if ok else "FAIL ") + label)

func chat(command: String) -> void:
	app.prompt_box.text_submitted.emit(command)

func body(label: String) -> Dictionary:
	for b in app.sim.bodies:
		if b.name == label: return b
	return {}

func transcript() -> String:
	return app.transcript.get_parsed_text()

func run() -> void:
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	app.set_physics_process(false) # Choose deterministic integrator steps below.
	app.ai.endpoint = ""
	app.ai.model = ""
	await process_frame
	check("shipping solar scene contains eight planets, Sun, and Moon", app.sim.bodies.size() == 10 and not body("月球").is_empty())
	if body("月球").is_empty() or body("太阳").is_empty(): quit(1); return
	app._on_chat_action("/天体")
	check("chat action shows named live inventory and physical units", "天体清单" in transcript() and "月球" in transcript() and "半径" in transcript() and "太阳质量" in transcript())
	check("read then edit stays actionable; negative and pure-read turns do not",not app.AIClient.read_only_request("读取地球的数据，然后把太阳的体积改为一半") and app.AIClient.read_only_request("读取数据，然后把太阳改小会怎样？先别执行") and app.AIClient.read_only_request("读取当前地球质量"))
	var before: Dictionary = app.sim.snapshot()
	var initial_depth: int = app.undo_stack.size()
	for legacy in ["/预演 地球 90 太阳", "/试放 撞向", "/预演修改 {\"edits\":[]}", "/确认方案", "/确认放置"]:
		chat(legacy)
	app.actions.meta_clicked.emit("/确认方案")
	app.refresh_chat_actions()
	var links: String = app.actions.get_parsed_text()
	check("removed preview commands and stale click cannot stage or apply changes", app.sim.snapshot() == before and app.undo_stack.size() == initial_depth and "实际计算" not in transcript() and "确认方案" not in links and "取消方案" not in links)
	app._physics_process(0.0001)
	check("no leftover preview freeze: live clock advances", app.sim.time > before.time and not app.sim.paused)
	var initial: Dictionary = body("太阳").duplicate(true)
	chat("把太阳的体积缩小到1/10")
	var first: Dictionary = body("太阳")
	check("Chinese command changes real radius cubically and mass by 0.1", is_equal_approx(pow(first.physical_radius / initial.physical_radius, 3.0), 0.1) and is_equal_approx(first.m, initial.m * 0.1))
	check("same reply reports confirmed radius, mass, density and still-running sim", "物理半径" in transcript() and "体积 ×0.1" in transcript() and "引力" in transcript() and "仿真继续运行" in transcript() and app.ai.rounds == 0 and not app.ai.busy)
	chat("/撤销")
	check("undo returns original physical parameters", initial == body("太阳"))
	chat("/暂停")
	var paused_before: Dictionary = app.sim.snapshot()
	var depth: int = app.undo_stack.size()
	var edits := [{"tool":"spawn_object","arguments":{"name":"批量测试","kind":"moon","position":[12.0,1.0,0.0],"velocity":[0.0,1.0,0.0]}},
		{"tool":"modify_property","arguments":{"name":"批量测试","property":"mass","value":2e-7}}]
	chat("/批量修改 " + JSON.stringify({"edits": edits}))
	check("a validated batch changes live state in order at the same epoch", is_equal_approx(body("批量测试").get("m", -1.0),2e-7) and app.sim.time == paused_before.time and app.undo_stack.size() == depth + 1 and app.sim.paused)
	var applied: Dictionary = app.sim.snapshot()
	chat("/确认方案")
	app.actions.meta_clicked.emit("/确认方案")
	check("legacy textual or clickable confirmation cannot repeat a live edit", applied == app.sim.snapshot() and app.undo_stack.size() == depth + 1)
	chat("/撤销")
	check("single undo restores every edit, including names and next uid", app.sim.snapshot() == paused_before and app.undo_stack.size() == depth)
	edits.append({"tool":"modify_property","arguments":{"name":"批量测试","property":"mass","value":-1.0}})
	chat("/批量修改 " + JSON.stringify({"edits": edits}))
	check("invalid last edit rejects entire slash batch with no undo entry", app.sim.snapshot() == paused_before and app.undo_stack.size() == depth)
	chat("如果把太阳的体积缩小到1/10，会怎样？先别执行。")
	check("native hypothetical phrasing cannot fall into the direct resize shortcut", app.sim.snapshot() == paused_before and app.undo_stack.size() == depth)
	chat("/体积 太阳 1/10")
	check("slash fraction uses exact same tool while respecting paused state", is_equal_approx(body("太阳").m, initial.m / 10.0) and app.sim.paused and "当前已暂停，/继续 后按新数值计算" in transcript())
	var before_fail: Dictionary = body("太阳").duplicate(true)
	chat("/体积 太阳 1/0")
	check("invalid fraction rejected before any mutation", before_fail == body("太阳"))
	chat("/半径 太阳 250000 保质量")
	check("explicit constant-mass edits the true radius only", is_equal_approx(body("太阳").physical_radius * 149597870.7, 250000.0) and body("太阳").m == before_fail.m)
	chat("/添加 行星 小测试 3e-6 5 0 1 0 0 2 1200")
	check("typed named spawn validates all parameters and mutates data", body("小测试").get("p") == [5.0, 0.0, 1.0] and body("小测试").get("v") == [0.0, 0.0, 2.0] and "已添加" in transcript())
	chat("/添加 卫星 小卫星")
	check("short named spawn picks the requested kind and default mass", body("小卫星").get("kind") == "moon")
	var count: int = app.sim.bodies.size()
	chat("/添加")
	check("bare /添加 remains backward compatible", app.sim.bodies.size() == count + 1)
	chat("/移除 小测试")
	check("remove reports success and actual body disappears", body("小测试").is_empty() and "已移除" in transcript())
	chat("/聚焦 月球")
	var moon_id: int = app.lab.focus_id
	check("Moon focus resolves by name rather than a hard-coded index", moon_id >= 0 and app.sim.bodies[moon_id].name == "月球")
	app.lab.selected_id = moon_id
	app.selected_id = moon_id
	chat("/移除 太阳")
	var remapped: int = app.lab.focus_id
	check("focus and selection survive index shift by stable UID", remapped == moon_id - 1 and remapped >= 0 and app.sim.bodies[remapped].name == "月球" and app.selected_id == remapped)
	chat("/数据")
	check("distance describes actual pair after Sun is removed", "地球–火星 间距" in transcript() and "日地距离" not in transcript())
	chat("/添加 卫星 碰撞甲 1e-10 3 0 0 0.07 0 0 100")
	chat("/聚焦 碰撞甲");app.lab.skip_flight()
	var ix:int=app.lab.focus_id
	var screen:Vector2=app.lab.camera.unproject_position(app.lab.bodies_visual[ix].global_position)
	var camera_depth:float=-app.lab.camera.to_local(app.lab.bodies_visual[ix].global_position).z
	var other:Array=app.lab.orbit_model(app.lab.camera.project_position(screen,camera_depth*1.25))
	var event_count:=transcript().count("仿真事件")
	chat("/添加 卫星 碰撞乙 1e-11 %.12f %.12f %.12f -0.07 0 0 100"%other)
	check("actual visible collision from lower chat publishes exactly one event notice",not app.sim.events.is_empty() and app.sim.events.back().get("cause")=="display_disc_contact" and transcript().count("仿真事件")==event_count+1 and "碰撞甲" in transcript())
	chat("/继续")
	app._physics_process(0.0001 / app.SOLAR_YEARS_PER_SECOND)
	check("subsequent frames do not spam latest collision", transcript().count("仿真事件") == event_count + 1)
	var warning_count := transcript().count("仿真已暂停")
	app._physics_process(-1.0)
	app._physics_process(0.0001 / app.SOLAR_YEARS_PER_SECOND)
	check("invalid step pauses integrator and displays the guard once", app.sim.paused and not app.sim.step_issue.is_empty() and transcript().count("仿真已暂停") == warning_count + 1)
	if "--sandbox-capture" in OS.get_cmdline_user_args() and DisplayServer.get_name() != "headless":
		chat("/实验 太阳系")
		chat("/总览")
		chat("/继续")
		app.lab.skip_flight()
		app.transcript.clear()
		chat("/体积 太阳 1/10")
		app.set_physics_process(true)
		for i in 4: await RenderingServer.frame_post_draw
		var pic: Image = root.get_texture().get_image()
		check("native receipt screenshot written", pic != null and pic.save_png(app.data_directory.path_join("solar-sandbox-chat.png")) == OK)
	quit(1 if failures else 0)
