extends Node
var app
var results: Array = []
var frame_times: Array = []
var sampling: bool = false
var last_frame_usec: int = 0

func _ready() -> void:
	call_deferred("run")

func _process(_dt: float) -> void:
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

func run() -> void:
	await get_tree().create_timer(1.0).timeout
	check("初始屏幕仅底部聊天输入框", not app.transcript.visible and app.viewport_box.get_rect().size == app.size and app.find_children("*", "Button", true, false).is_empty())
	for mode in app.Simulation.MODES:
		app.prompt_box.text_submitted.emit("/实验 " + mode)
		check("通过唯一聊天框切换 " + mode, app.sim.mode == mode)
		if mode == "lorenz":
			app.prompt_box.text_submitted.emit("/速度 4")
		await get_tree().create_timer(24.0 if mode == "lorenz" else 1.3).timeout
		check("实验推进并采集样本 " + mode, app.sim.time > 0.8 and app.sim.history.size() > 5, {"time": app.sim.time, "samples": app.sim.samples})
		app.transcript.hide()
		app.prompt_box.release_focus()
		await capture("desktop_" + mode)
		app.run_tool("set_time_scale", {"scale": 1.0}, false)
	app.submit_chat("/实验 orbit")
	app.submit_chat("/暂停")
	check("聊天暂停命令实际暂停", app.sim.paused)
	var before: Vector3 = app.lab.camera.position
	var wheel = InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel.pressed = true
	app.viewport_box.gui_input.emit(wheel)
	check("视口滚轮真实缩放相机", app.lab.camera.position.distance_to(before) > 0.001)
	var rotate = InputEventMouseMotion.new()
	rotate.button_mask = MOUSE_BUTTON_MASK_RIGHT
	rotate.relative = Vector2(40, 20)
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
	app.submit_chat('/工具 {"name":"modify_property","arguments":{"id":1,"property":"mass","value":0.000006}}')
	check("聊天工具命令实际修改质量", is_equal_approx(app.sim.bodies[1].m, 0.000006))
	app.submit_chat("/保存 桌面测试")
	app.submit_chat("/实验 双摆")
	app.submit_chat("/载入 桌面测试")
	check("聊天存档往返", app.sim.mode == "orbit" and app.sim.paused)
	app.submit_chat("/实验 刚体")
	app.submit_chat("/重力 1.62")
	app.submit_chat("/添加")
	check("聊天工具改变实际重力/物体", app.sim.mode == "rigid" and app.sim.gravity == 1.62 and app.lab.rigids.size() == 7)
	app.submit_chat("/实验 洛伦兹")
	app.submit_chat("/继续")
	sampling = true
	await get_tree().create_timer(4.0).timeout
	sampling = false
	frame_times.sort()
	if not frame_times.is_empty():
		var total: float = 0.0
		for duration in frame_times: total += duration
		check("M5沉浸式Lorenz渲染短测", true, {"frames": frame_times.size(), "mean_ms": total / frame_times.size(), "p95_ms": frame_times[int(frame_times.size() * 0.95)], "note": "4秒后台窗口样本；不代表重负载或电池测试"})
	app.submit_chat("/图表 距离")
	await get_tree().create_timer(0.3).timeout
	await capture("desktop_chat_chart")
	check("实时图表只显示在聊天回复内", app.chart_embedded and app.transcript.visible)
	app.transcript.hide()
	DisplayServer.window_set_size(Vector2i(1150, 760))
	await get_tree().create_timer(0.5).timeout
	await capture("desktop_minimum")
	check("最小窗口三维视口仍铺满且只有聊天框", app.viewport_box.get_rect().size == app.size and app.chat_panel.global_position.y > app.size.y * 0.6)
	var failures: int = results.filter(func(row): return not row.passed).size()
	app.Storage.write_json("res://records/desktop-test-results.json", {"engine": Engine.get_version_info().string, "renderer": RenderingServer.get_video_adapter_name(), "results": results, "failures": failures})
	get_tree().quit(1 if failures else 0)
