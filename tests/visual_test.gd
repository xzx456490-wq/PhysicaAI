extends Node
var app
var results: Array = []
var frame_times: Array = []
var measure: bool = false
var previous: int = 0

func _ready() -> void:
	RenderingServer.frame_post_draw.connect(_on_render_frame)
	call_deferred("run")

func _on_render_frame() -> void:
	if measure:
		var now: int = Time.get_ticks_usec()
		if previous > 0: frame_times.append((now - previous) / 1000.0)
		previous = now

func screenshot(name: String) -> void:
	app.transcript.hide()
	app.prompt_box.release_focus()
	# 后台窗口可能被系统遮挡；主动绘制当前状态，避免等待不可达的可见帧。
	RenderingServer.force_draw(false)
	var image = get_viewport().get_texture().get_image()
	image.save_png("res://records/visual_" + name + ".png")
	print("CAPTURE " + name)

func run() -> void:
	app.run_tool("set_paused", {"paused": true}, false)
	await get_tree().create_timer(3.0).timeout
	var driver: String = RenderingServer.get_current_rendering_driver_name()
	results.append({"test": "Forward+ / 原生Metal", "passed": driver == "metal" and RenderingServer.get_current_rendering_method() == "forward_plus", "driver": driver, "method": RenderingServer.get_current_rendering_method(), "gpu": RenderingServer.get_video_adapter_name()})
	await screenshot("earth")
	app.lab.azimuth += 2.0
	app.lab.update_camera()
	await get_tree().create_timer(0.5).timeout
	await screenshot("earth_night")
	app.lab.focus_body(1)
	app.lab.distance = app.lab.focus_radius * 1.3
	app.lab.update_camera()
	await get_tree().create_timer(0.5).timeout
	await screenshot("earth_surface")
	for id in [0, 2, 3, 4]:
		app.lab.focus_body(id)
		await get_tree().create_timer(1.0).timeout
		await screenshot(["sun", "", "mars", "jupiter", "saturn"][id])
	app.lab.overview()
	app.run_tool("set_paused", {"paused": false}, false)
	app.run_tool("set_time_scale", {"scale": 4.0}, false)
	await get_tree().create_timer(8.0).timeout
	app.run_tool("set_time_scale", {"scale": 1.0}, false)
	await screenshot("overview")
	app.run_tool("set_paused", {"paused": true}, false)
	app.lab.focus_body(1)
	for level in ["eco", "high", "ultra"]:
		app.lab.set_quality(level)
		await get_tree().create_timer(2.0).timeout
		frame_times.clear()
		previous = 0
		measure = true
		await get_tree().create_timer(6.0).timeout
		measure = false
		frame_times.sort()
		if frame_times.is_empty():
			results.append({"test": "天体近景画质 " + level, "passed": false, "reason": "后台窗口无实际绘制帧，不能给出渲染帧率"})
			continue
		var total: float = 0.0
		for dt in frame_times: total += dt
		var row = {"test": "天体近景画质 " + level, "passed": not frame_times.is_empty(), "quality": level, "frames": frame_times.size(), "mean_ms": total / maxi(1, frame_times.size()), "mean_fps": 1000.0 / maxf(0.001, total / maxi(1, frame_times.size())), "p95_ms": frame_times[int(frame_times.size() * 0.95)], "viewport": str(app.viewport3d.size), "scale_3d": app.viewport3d.scaling_3d_scale, "msaa": app.viewport3d.msaa_3d, "atmosphere_samples": 24 if level == "ultra" else (12 if level == "high" else 6), "note": "6秒后台窗口，物理暂停；单独测量GPU视觉层，不代表整个仿真负载"}
		results.append(row)
		print(JSON.stringify(row))
		await screenshot(level)
	app.run_tool("set_paused", {"paused": false}, false)
	frame_times.clear()
	previous = 0
	measure = true
	await get_tree().create_timer(6.0).timeout
	measure = false
	frame_times.sort()
	if frame_times.is_empty():
		results.append({"test": "超高画质完整仿真", "passed": false, "reason": "没有实际绘制帧"})
		app.Storage.write_json("res://records/visual-test-results.json", {"results": results, "failures": 1})
		get_tree().quit(1)
		return
	var duration: float = 0.0
	for dt in frame_times: duration += dt
	var combined = {"test": "超高画质与五天体积分同时运行", "passed": app.sim.time > 5.0, "mean_fps": 1000.0 / maxf(0.001, duration / maxi(1, frame_times.size())), "p95_ms": frame_times[int(frame_times.size() * 0.95)], "frames": frame_times.size(), "mode": app.sim.mode, "body_count": app.sim.bodies.size(), "sim_time": app.sim.time, "render_size": str(app.viewport3d.size), "note": "6秒后台窗口短测，完整物理与轨迹开启，非重负载/长时稳定性测试"}
	results.append(combined)
	print(JSON.stringify(combined))
	app.Storage.write_json("res://records/visual-test-results.json", {"results": results, "failures": results.filter(func(x): return not x.passed).size()})
	get_tree().quit()
