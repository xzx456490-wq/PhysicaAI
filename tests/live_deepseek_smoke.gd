extends SceneTree
# One live prompt, with sanitized assertions only; no model text, key, or request payload in logs.
var app
var observed: Dictionary = {}
var model_messages: Array[String] = []
var http_codes: Array[int] = []
var transport_codes: Array[int] = []
var failures := 0

func _initialize() -> void:
	call_deferred("run")

func check(tag: String, ok: bool, metrics: Dictionary = {}) -> void:
	if not ok:
		failures += 1
	print(("PASS " if ok else "FAIL ") + tag + " " + JSON.stringify(metrics))

func run() -> void:
	var key := OS.get_environment("PHYSICA_SMOKE_API_KEY")
	OS.unset_environment("PHYSICA_SMOKE_API_KEY")
	if key.strip_edges().is_empty():
		check("secret_available", false)
		quit(78)
		return
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	app.run_tool("create_experiment", {"mode": "rigid"}, false)
	var settle := Time.get_ticks_msec() + 5000
	while app.sim.samples < 5 and Time.get_ticks_msec() < settle:
		await process_frame
	app.run_tool("set_paused", {"paused": true}, false)
	app.lab.capture_rigids()
	var baseline: String = JSON.stringify(app.sim.snapshot(), "", true, true)
	var baseline_sample_count: int = app.sim.statistics().get("retained_samples", -1)
	check("measured_samples_before_live_call", baseline_sample_count >= 5, {"samples": baseline_sample_count})
	if failures > 0:
		quit(1)
		return
	app.submit_chat("/连接 https://api.deepseek.com/chat/completions deepseek-flash")
	app.submit_chat("/密钥")
	app.submit_chat(key)
	var configured: bool = app.ai.api_key == key and not app.transcript.get_parsed_text().contains(key)
	check("secret_hidden_in_chat", configured)
	key = ""
	if not configured:
		quit(1)
		return
	app.ai.message.connect(func(msg: String): model_messages.append(msg))
	app.ai.tool_executed.connect(func(name: String, outcome: Dictionary): observed[name] = outcome.duplicate(true))
	app.ai.request_node.request_completed.connect(func(result: int, code: int, _headers: PackedStringArray, _body: PackedByteArray):
		http_codes.append(code)
		transport_codes.append(result)
	)
	app.ai.timeout_seconds = 55.0
	app.submit_chat("这是一次真实系统验收，只允许两项工具操作。先调用 get_experiment_data 读取已经采集的样本数，再调用 set_gravity 把重力设为 1.62。读取一定在设置重力之前，因为修改会重置样本。两项成功后停止调用工具，只输出 PHYSICA_E2E_OK samples=实际工具数据的 retained_samples 整数 gravity=1.62。不要暂停、恢复、切换场景或保存文件。")
	var deadline := Time.get_ticks_msec() + 92000
	while app.ai.busy and Time.get_ticks_msec() < deadline:
		await process_frame
	if app.ai.busy:
		app.ai.cancel()
	var http_ok: bool = http_codes.size() >= 2 and http_codes.all(func(code): return code == 200)
	check("real_deepseek_https", http_ok, {"http": http_codes, "transport": transport_codes, "rounds": app.ai.rounds})
	var measured: Dictionary = observed.get("get_experiment_data", {})
	var n: int = measured.get("data", {}).get("retained_samples", -1)
	check("model_requested_actual_data", measured.get("ok", false) and n == baseline_sample_count and n > 0, {"samples": n})
	var modification: Dictionary = observed.get("set_gravity", {})
	check("validated_tool_changed_scene", modification.get("ok", false) and is_equal_approx(app.sim.gravity, 1.62), {"gravity": app.sim.gravity})
	var final: String = "" if model_messages.is_empty() else model_messages[-1]
	var confirm := RegEx.new()
	confirm.compile("PHYSICA_E2E_OK\\s+samples\\s*=\\s*" + str(n) + "\\b\\s+gravity\\s*=\\s*1\\.62\\b")
	check("model_returned_actual_sample_count", n > 0 and confirm.search(final) != null)
	app.submit_chat("/撤销")
	app.lab.capture_rigids()
	check("undo_restored_exact_paused_snapshot", JSON.stringify(app.sim.snapshot(), "", true, true) == baseline, {"gravity": app.sim.gravity})
	app.submit_chat("/清除密钥")
	check("secret_cleared_from_app", app.ai.api_key.is_empty())
	model_messages.clear()
	quit(1 if failures else 0)
