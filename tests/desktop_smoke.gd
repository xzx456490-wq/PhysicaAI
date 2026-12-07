extends Node
var app
var results: Array = []
var frame_times: Array = []
var sampling: bool = false
var last_frame_usec: int = 0

func _ready() -> void:
	RenderingServer.frame_post_draw.connect(_record_rendered_frame)
	call_deferred("run")

func _record_rendered_frame() -> void:
	if sampling:
		var now: int = Time.get_ticks_usec()
		if last_frame_usec > 0: frame_times.append((now - last_frame_usec) / 1000.0)
		last_frame_usec = now

func check(title: String, ok: bool, data = null) -> void:
	results.append({"test": title, "passed": ok, "measured": data})
	print(("PASS " if ok else "FAIL ") + title + " " + JSON.stringify(data))

func capture(name: String) -> void:
	await RenderingServer.frame_post_draw
	var image = get_viewport().get_texture().get_image()
	var err: int = image.save_png("res://records/" + name + ".png")
	check("原生窗口截图 " + name, err == OK and image.get_width() > 1000, {"width": image.get_width(), "height": image.get_height()})

func controls_confined_to_chat() -> bool:
	# Compose and inline buttons belong to this panel. Offscreen chart nodes
	# in their own SubViewport are not window controls.
	for kind in ["BaseButton", "LineEdit", "TextEdit", "RichTextLabel", "Panel", "PanelContainer"]:
		for node in app.find_children("*", kind, true, false):
			if node.get_viewport() == app.get_viewport() and node.is_visible_in_tree() and node != app.chat_panel and not app.chat_panel.is_ancestor_of(node):
				return false
	return app.chat_panel.is_visible_in_tree() and app.chat_panel.is_ancestor_of(app.prompt_box) and app.chat_panel.is_ancestor_of(app.transcript)

func run() -> void:
	check("启动以独立镜头推进到地球", app.lab.startup_flight and app.lab.orbital_closeup and app.lab.focus_id == 1)
	var skip_key := InputEventKey.new()
	skip_key.keycode = KEY_ESCAPE
	skip_key.pressed = true
	# Inject directly into the native root viewport's normal input dispatch:
	# on the first frame window-manager focus and Input's buffer are not ready.
	get_viewport().push_input(skip_key)
	check("开场可从键盘跳到地球且不展开任何面板", not app.lab.startup_flight and app.lab.flight_start_us < 0 and app.lab.orbital_closeup and app.lab.focus_id == 1 and not app.transcript.is_visible_in_tree(), {"arrival": app.lab.startup_flight, "flight_active": app.lab.flight_start_us >= 0, "near_earth": app.lab.orbital_closeup, "target": app.lab.focus_id, "chat_expanded": app.transcript.is_visible_in_tree()})
	await get_tree().create_timer(1.0).timeout
	check("初始屏幕仅底部聊天输入框", not app.transcript.is_visible_in_tree() and app.viewport_box.get_rect().size == app.size and controls_confined_to_chat() and app.chat_panel.get_global_rect().get_center().y > app.size.y * 0.75)
	check("默认进入地球近轨且相机在地表之外", app.lab.orbital_closeup and app.lab.focus_id == 1 and app.lab.camera.position.distance_to(app.lab.bodies_visual[1].position) > app.lab.focus_radius)
	for mode in app.Simulation.MODES:
		app.prompt_box.text_submitted.emit("/实验 " + mode)
		check("通过唯一聊天框切换 " + mode, app.sim.mode == mode)
		if mode == "three_body":
			check("切换展示已创建的真实新场景并淡入，无覆盖控件", app.lab.reveal_start_us >= 0 and app.lab.environment.tonemap_exposure < 1.0 and controls_confined_to_chat())
		if mode == "lorenz":
			app.prompt_box.text_submitted.emit("/速度 4")
		await get_tree().create_timer(24.0 if mode == "lorenz" else 1.3).timeout
		if mode == "three_body":
			check("淡入结束回到原曝光并已产生真实样本", app.lab.reveal_start_us < 0 and is_equal_approx(app.lab.environment.tonemap_exposure, 1.0) and app.sim.samples > 0)
		check("实验推进并采集样本 " + mode, app.sim.time > 0.8 and app.sim.history.size() > 5, {"time": app.sim.time, "samples": app.sim.samples})
		app.transcript.hide()
		app.prompt_box.release_focus()
		await capture("desktop_" + mode)
		app.run_tool("set_time_scale", {"scale": 1.0}, false)
	app.submit_chat("/实验 orbit")
	app.submit_chat("/暂停")
	check("聊天暂停实际生效并产生底部回执", app.sim.paused and app.last_status == "已执行 · 仿真状态" and "仿真已暂停" in app.transcript.get_parsed_text())
	var rotate = InputEventMouseMotion.new()
	rotate.button_mask = MOUSE_BUTTON_MASK_RIGHT
	rotate.relative = Vector2(40, 20)
	var visual_only_state: Dictionary = app.sim.snapshot()
	app.submit_chat("/聚焦 太阳")
	check("聊天聚焦进入可中断飞行", app.lab.flight_start_us >= 0 and app.lab.focus_id == 0 and visual_only_state == app.sim.snapshot())
	app.viewport_box.gui_input.emit(rotate)
	check("右拖中断飞行且不影响物理", app.lab.flight_start_us < 0 and visual_only_state == app.sim.snapshot())
	app.submit_chat("/近轨")
	check("近轨入口回到地球，镜头不改写仿真", app.lab.orbital_closeup and app.lab.focus_id == 1 and "地球近轨视角" in app.transcript.get_parsed_text() and visual_only_state == app.sim.snapshot())
	var day_heading: float = app.lab.azimuth
	app.submit_chat("/近轨 黄昏")
	check("黄昏使用不同观察角，不改变真实太阳或地球状态", app.lab.orbital_closeup and app.lab.focus_id == 1 and absf(app.lab.azimuth - day_heading) > 0.2 and "黄昏" in app.transcript.get_parsed_text() and visual_only_state == app.sim.snapshot())
	app.submit_chat("/日缘")
	check("日缘由聊天发起且只对真实太阳取景", app.lab.solar_closeup and app.lab.focus_id == 0 and app.lab.flight_start_us >= 0 and visual_only_state == app.sim.snapshot())
	app.submit_chat("/跳过")
	check("跳过运镜直接到达日缘且不改写仿真", app.lab.solar_closeup and app.lab.focus_id == 0 and app.lab.flight_start_us < 0 and app.lab.camera.position.distance_to(app.lab.bodies_visual[0].position) > app.lab.focus_radius and visual_only_state == app.sim.snapshot())
	app.submit_chat("/聚焦 地球")
	var deadline: int = Time.get_ticks_msec() + 12000
	while app.lab.flight_start_us >= 0 and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	check("暂停中仍完成飞行并回到完整球面", app.lab.flight_start_us < 0 and not app.lab.orbital_closeup and app.lab.focus_id == 1 and visual_only_state == app.sim.snapshot())
	var before: Vector3 = app.lab.camera.position
	var wheel = InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel.pressed = true
	app.viewport_box.gui_input.emit(wheel)
	check("视口滚轮真实缩放相机", app.lab.camera.position.distance_to(before) > 0.001)
	before = app.lab.camera.position
	app.viewport_box.gui_input.emit(rotate)
	check("视口右键真实旋转相机", app.lab.camera.position.distance_to(before) > 0.1)
	var item = app.lab.bodies_visual[1]
	var click = InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	click.position = app.lab.camera.unproject_position(item.position)
	app.viewport_box.gui_input.emit(click)
	check("三维点击实际选中天体", app.selected_id == 1, app.selected_id)
	var drag = InputEventMouseMotion.new()
	drag.button_mask = MOUSE_BUTTON_MASK_LEFT
	drag.position = click.position + Vector2(30, 0)
	drag.relative = Vector2(30, 0)
	var previous: Array = app.sim.bodies[1].p.duplicate()
	app.viewport_box.gui_input.emit(drag)
	check("暂停拖动实际修改位置", app.sim.bodies[1].p != previous)
	var before_mass: Dictionary = app.sim.snapshot()
	app.submit_chat('/工具 {"name":"modify_property","arguments":{"id":1,"property":"mass","value":0.000006}}')
	check("聊天工具命令实际修改质量", is_equal_approx(app.sim.bodies[1].m, 0.000006))
	var checked_state: Dictionary = app.sim.snapshot()
	var rejected: Dictionary = app.run_tool("modify_property", {"id": 1, "property": "mass", "value": -1.0})
	check("拒绝非法质量，状态无污染且底部聊天显示原因", not rejected.ok and rejected.has("error") and str(rejected.error) in app.transcript.get_parsed_text() and checked_state == app.sim.snapshot() and controls_confined_to_chat())
	app.actions.meta_clicked.emit("/数据")
	check("点击聊天内测量产生真实采样数", app.last_status == "已执行 · 读取测量" and app.transcript.is_visible_in_tree() and ("共采集 %d 条" % app.sim.samples) in app.transcript.get_parsed_text() and controls_confined_to_chat() and app.chat_panel.is_ancestor_of(app.actions))
	var unchanged: Dictionary = app.run_tool("modify_property", {"id": 1, "property": "mass", "value": 0.000006})
	check("相同值不重建基线或覆盖可撤销改动", unchanged.ok and app.sim.snapshot() == checked_state)
	var before_undo_depth: int = app.undo_stack.size()
	app.actions.meta_clicked.emit("/撤销")
	check("底部撤销精确恢复此前快照，失败与查询不占历史", before_undo_depth > 0 and app.undo_stack.size() == before_undo_depth - 1 and app.sim.snapshot() == before_mass and controls_confined_to_chat())
	var escape := InputEventKey.new()
	escape.keycode = KEY_ESCAPE
	escape.pressed = true
	Input.parse_input_event(escape)
	await get_tree().process_frame
	check("Esc收起回复和操作区，仍保留底部输入", not app.transcript.is_visible_in_tree() and not app.actions.is_visible_in_tree() and app.prompt_box.is_visible_in_tree() and controls_confined_to_chat())
	app.submit_chat("/保存 桌面测试")
	app.submit_chat("/实验 双摆")
	app.submit_chat("/载入 桌面测试")
	check("聊天存档往返", app.sim.mode == "orbit" and app.sim.paused)
	app.submit_chat("/实验 刚体")
	app.submit_chat("/重力 1.62")
	app.submit_chat("/暂停")
	var prior_rigid: Dictionary = app.sim.snapshot()
	app.submit_chat("/添加")
	check("聊天工具改变实际重力/物体", app.sim.mode == "rigid" and app.sim.gravity == 1.62 and app.lab.rigids.size() == 7)
	app.submit_chat("/撤销")
	check("撤销刚体添加后原场景和暂停状态恢复", app.lab.rigids.size() == 6 and app.sim.snapshot() == prior_rigid and is_equal_approx(Engine.time_scale, app.sim.time_scale))
	app.submit_chat("/实验 洛伦兹")
	app.submit_chat("/继续")
	sampling = true
	await get_tree().create_timer(4.0).timeout
	sampling = false
	frame_times.sort()
	if not frame_times.is_empty():
		var total: float = 0.0
		for duration in frame_times: total += duration
		var mean_ms: float = total / frame_times.size()
		check("Lorenz原生窗口实际绘制短测", true, {"frame_intervals": frame_times.size(), "mean_fps": 1000.0 / mean_ms, "mean_ms": mean_ms, "p95_ms": frame_times[mini(frame_times.size() - 1, ceili(frame_times.size() * 0.95) - 1)], "note": "frame_post_draw 的真实时间间隔；不代表重负载或电池测试"})
	else:
		check("Lorenz原生窗口实际绘制短测", false, "未采集到已绘制帧间隔")
	app.submit_chat("/图表 距离")
	await get_tree().create_timer(0.3).timeout
	await capture("desktop_chat_chart")
	check("实时图表只显示在聊天回复内", app.chart_embedded and app.live_chart_paragraph >= 0 and app.transcript.is_visible_in_tree() and controls_confined_to_chat())
	app.transcript.hide()
	DisplayServer.window_set_size(Vector2i(1150, 760))
	await get_tree().create_timer(0.5).timeout
	await capture("desktop_minimum")
	check("最小窗口三维视口仍铺满且只有聊天框", app.viewport_box.get_rect().size == app.size and app.chat_panel.global_position.y > app.size.y * 0.6 and controls_confined_to_chat())
	var failures: int = results.filter(func(row): return not row.passed).size()
	app.Storage.write_json("res://records/desktop-test-results.json", {"engine": Engine.get_version_info().string, "platform": OS.get_name(), "driver": RenderingServer.get_current_rendering_driver_name(), "method": RenderingServer.get_current_rendering_method(), "renderer": RenderingServer.get_video_adapter_name(), "results": results, "failures": failures})
	get_tree().quit(1 if failures else 0)
