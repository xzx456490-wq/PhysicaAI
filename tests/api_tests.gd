extends SceneTree
var app
var results: Array = []
func _initialize() -> void: call_deferred("run")
func check(title: String, ok: bool, data = null) -> void:
	results.append({"test": title, "passed": ok, "measured": data})
	print(("PASS " if ok else "FAIL ") + title + " " + JSON.stringify(data))
func query(path: String) -> void:
	app.ai.endpoint = "http://127.0.0.1:18765/" + path
	app.ai.model = "local-protocol-fixture"
	app.ai.send_prompt("本地协议测试；读取或操作真实场景。")
	var deadline: int = Time.get_ticks_msec() + 8000
	while app.ai.busy and Time.get_ticks_msec() < deadline: await process_frame
	check("HTTP请求结束 " + path, not app.ai.busy)
func run() -> void:
	app = load("res://main.tscn").instantiate()
	app.solar_only = false
	root.add_child(app)
	await process_frame
	app.run_tool("set_paused", {"paused": true}, false)
	await query("success")
	check("HTTP→工具→真实场景→工具结果→后续回复闭环", app.sim.mode == "rigid" and app.sim.gravity == 1.62 and app.lab.rigids.size() == 7 and app.lab.rigids[-1].mass == 2.0 and app.ai.rounds == 3 and app.ai.call_count == 4, {"mode": app.sim.mode, "gravity": app.sim.gravity, "bodies": app.lab.rigids.size(), "rounds": app.ai.rounds, "calls": app.ai.call_count})
	var before: String = JSON.stringify(app.sim.snapshot())
	for path in ["invalid_arguments", "malformed", "duplicate", "too_many", "bad_json", "http_error"]:
		await query(path)
		check("拒绝错误响应并保持场景 " + path, JSON.stringify(app.sim.snapshot()) == before)
	await query("loop")
	check("自动工具轮数有限且不修改场景", app.ai.call_count == 6 and not app.ai.busy and JSON.stringify(app.sim.snapshot()) == before, {"calls": app.ai.call_count, "rounds": app.ai.rounds})
	app.ai.endpoint = "http://127.0.0.1:18765/slow"
	app.ai.send_prompt("cancel test")
	await create_timer(0.05).timeout
	app.ai.cancel()
	await create_timer(1.0).timeout
	check("取消请求后迟到响应不执行工具", not app.ai.busy and JSON.stringify(app.sim.snapshot()) == before)
	app.ai.timeout_seconds = 0.1
	Engine.time_scale = 0.1
	var wall_start: int = Time.get_ticks_msec()
	await query("slow")
	check("网络超时不受0.1倍仿真速度影响", not app.ai.busy and Time.get_ticks_msec() - wall_start < 600, Time.get_ticks_msec() - wall_start)
	Engine.time_scale = 1.0
	app.ai.timeout_seconds = 45.0
	var generated: String = "ephemeral-test-" + str(Time.get_ticks_usec())
	app.submit_chat("/密钥")
	app.submit_chat(generated)
	app.save_settings()
	app.save_experiment("res://records/api-user/key_check.json")
	check("密钥只在内存且不写聊天/配置/存档", app.ai.api_key == generated and not app.transcript.get_parsed_text().contains(generated) and not FileAccess.get_file_as_string("res://records/api-user/settings.cfg").contains(generated) and not FileAccess.get_file_as_string("res://records/api-user/key_check.json").contains(generated))
	app.submit_chat("/连接 http://127.0.0.1:18765/new different-model")
	check("切换服务清除旧内存密钥", app.ai.api_key.is_empty())
	await query("comparison")
	check("真实对照经HTTP工具消息送回夹具", app.ai.call_count == 3 and app.ai.rounds == 2 and app.sim.mode == "lorenz" and app.sim.paused and app.transcript.get_parsed_text().contains("本地夹具确认收到真实对照时间序列。"))
	var reasoning_before: String = JSON.stringify(app.sim.snapshot())
	await query("reasoning")
	var chat: String = app.transcript.get_parsed_text()
	check("思考模式工具协议保留两次续传字段与真实工具结果", app.ai.rounds == 3 and app.ai.call_count == 2 and chat.contains("本地协议夹具确认两轮续传及真实工具结果。") and JSON.stringify(app.sim.snapshot()) == reasoning_before)
	check("续传字段不进聊天，结束后清除临时请求消息", not chat.contains("fixture-private-continuation-") and app.ai.messages.is_empty())
	app.run_tool("create_experiment", {"mode": "rigid"}, false)
	app.run_tool("set_paused", {"paused": true}, false)
	app.lab.capture_rigids()
	var ai_undo_before: String = JSON.stringify(app.sim.snapshot(), "", true, true)
	await query("undo-tool-change")
	check("API夹具通过白名单完成重力修改", is_equal_approx(app.sim.gravity, 2.34) and app.transcript.get_parsed_text().contains("本地夹具确认重力改动已执行。"))
	app.submit_chat("/撤销")
	app.lab.capture_rigids()
	check("用户可以在底栏撤销接口工具的有效改动", JSON.stringify(app.sim.snapshot(), "", true, true) == ai_undo_before)
	var failures: int = results.filter(func(x): return not x.passed).size()
	app.Storage.write_json("res://records/api-test-results.json", {"fixture": "本机真实HTTP协议夹具，不是实网大模型", "results": results, "failures": failures})
	app.queue_free()
	await process_frame
	quit(1 if failures else 0)
