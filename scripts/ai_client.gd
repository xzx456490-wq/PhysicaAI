extends Node
signal message(text: String)
signal tool_executed(name: String, result: Dictionary)
signal finished

const Router = preload("res://scripts/tool_router.gd")
var router
var endpoint: String = ""
var model: String = ""
var api_key: String = "" # 仅内存，不写配置/存档/报告。
var placement_guard := false
var busy: bool = false
var request_node: HTTPRequest
var messages: Array = []
# Count response batches, not individual calls: the model gets one chance to
# correct a rejected solar preview without spending the generic six rounds.
var failed_preview_rounds: int = 0
var last_preview_error: String = ""
var rounds: int = 0
var call_count: int = 0
var session_id: int = 0
var timeout_seconds: float = 45.0
var request_started_ms: int = 0

func _ready() -> void:
	request_node = HTTPRequest.new()
	# HTTPRequest的内置Timer会随Engine.time_scale变化；网络等待用真实时钟。
	request_node.timeout = 0.0
	request_node.max_redirects = 0
	request_node.body_size_limit = 1024 * 1024
	add_child(request_node)
	request_node.request_completed.connect(_completed)

func _process(_delta: float) -> void:
	if busy and request_started_ms > 0 and Time.get_ticks_msec() - request_started_ms >= timeout_seconds * 1000.0:
		request_node.cancel_request()
		_end("API 请求超时，请检查服务；超时按真实时间计，不随仿真速度改变。")

static func valid_endpoint(url: String) -> bool:
	var re = RegEx.new()
	re.compile("^https://[A-Za-z0-9.-]+(:[0-9]{1,5})?(/[^\\s?#@]*)?$|^http://(localhost|127\\.0\\.0\\.1|\\[::1\\])(:[0-9]{1,5})?(/[^\\s?#@]*)?$")
	return re.search(url) != null

func send_prompt(prompt: String) -> void:
	if busy:
		return
	if not valid_endpoint(endpoint) or model.strip_edges().is_empty():
		message.emit("请先配置完整 chat/completions 地址和模型。仅本机 HTTP 或 HTTPS 可用。")
		finished.emit()
		return
	placement_guard = router.app.solar_only and router.app.has_method("placement_intent") and router.app.placement_intent(prompt)
	busy = true
	rounds = 0
	call_count = 0
	failed_preview_rounds = 0
	last_preview_error = ""
	session_id += 1
	messages = [{"role": "system", "content": "你是 Physica AI 原生物理实验室助手。用中文回答。所有操作必须实际调用提供的工具；不得声称未执行的操作已完成，不得虚构测量。解释必须以get_experiment_data返回为依据。天体AU/年/太阳质量，three_body约化单位；刚体和双摆SI；Lorenz无量纲且没有机械能。物体编号从0开始，删除后会变，太阳系优先用list_objects获取稳定uid或按确切名称定位。对任意天体编辑的预演或编辑前后对比，用 propose_sandbox_edit，把全部编辑组合成一个 edits 数组；它只算副本，不能替用户确认。工具可调整属性、添加删除天体和引力参数，且返回真实 before/after 积分摘要。例：把太阳缩成原体积的十分之一，先别执行，让我看看一年后地球会怎样 → propose_sandbox_edit 参数 {\"edits\":[{\"tool\":\"modify_property\",\"arguments\":{\"name\":\"太阳\",\"property\":\"volume_factor\",\"value\":0.1}}],\"target_name\":\"地球\",\"reference_name\":\"太阳\",\"duration_days\":365.25}。只有标准月球尺寸的单独绕行、撞向、擦过三种试放适合 propose_placement；用户明确给了其他属性或多个编辑就用通用提案。不要调用任何现场修改工具来准备预演。只有用户明确要求直接新增、无需预演时才调用spawn_object。新增天体要实际走受控工具，不是假装选择预设；恒星和黑洞同样参与积分。体积缩小10倍指modify_property的volume_factor=0.1，不是半径乘0.1。尺寸变化默认维持密度并改变质量；只有用户明确要求质量不变才传mass_policy=constant_mass。问后续轨道或碰撞时用preview_orbits。从当前时刻向前的duration_days单位为天，范围0.001–365.25；场景t的单位是年，不能直接当时长，1年=365.25天。若用户要求超过1年，说明无法一次预演；不得未经同意选取更短时长替代，亦不得用已过去的t作为预测时间。若预演参数被拒，可纠正明确的单位或参数错误一次，不要重复无效请求。成功后标明calculated_days与complete，区分测量和预演。用工具返回的before/after和实测解释，区分质量/体积/显示尺寸；明确有限时段的模拟不能证明长期绝对稳定，黑洞仅牛顿引力与近似捕获，不含完整相对论。工具错误需纠正参数或解释，不能忽略。不要声称支持材料破坏、相对论、任意物理或未提供的工具。单次用户请求总共最多12次工具、6轮。当前场景：" + JSON.stringify(scene_context())}, {"role": "user", "content": prompt.left(6000)}]
	_send()

func scene_context() -> Dictionary:
	if not placement_guard: return router.execute("get_scene_state")
	# On forecasts, names and UIDs are enough to route the request. The model
	# can ask list_objects for real masses/radii when operands need them.
	var snapshot = router.app.sim
	var compact: Array = []
	for b in snapshot.bodies:
		compact.append({"uid":b.uid,"name":b.name,"kind":b.get("kind","planet")})
	return {"mode":snapshot.mode,"time_year":snapshot.time,"bodies":compact}

func _send() -> void:
	rounds += 1
	if rounds > 6:
		_end(preview_failure_message() if not last_preview_error.is_empty() else "已达到6轮调用限制；已完成的操作保留，可继续提问。")
		return
	var headers = PackedStringArray(["Content-Type: application/json"])
	if not api_key.is_empty():
		headers.append("Authorization: Bearer " + api_key)
	var defs: Array = Router.definitions(router.app.solar_only)
	if placement_guard:
		defs = defs.filter(func(entry): return entry.function.name in ["propose_sandbox_edit","propose_placement","preview_orbits","list_objects","get_scene_state","get_experiment_data"])
	var payload = {"model": model, "messages": messages, "tools": defs, "tool_choice": "auto", "stream": false, "temperature": 0.2}
	request_started_ms = Time.get_ticks_msec()
	var err: int = request_node.request(endpoint, headers, HTTPClient.METHOD_POST, JSON.stringify(payload))
	if err != OK:
		_end("请求未能启动，错误码 %d。" % err)

func _completed(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if not busy:
		return
	if result != HTTPRequest.RESULT_SUCCESS or code < 200 or code >= 300:
		_end("API 请求失败（网络结果 %d / HTTP %d）。检查地址、模型、密钥或服务是否支持 tools。" % [result, code])
		return
	var parsed = Router.parse_json(body.get_string_from_utf8())
	if not parsed is Dictionary or not parsed.get("choices") is Array or parsed.choices.is_empty() or not parsed.choices[0] is Dictionary or not parsed.choices[0].get("message") is Dictionary:
		_end("API 返回结构无效：缺少 choices[0].message。")
		return
	var answer: Dictionary = parsed.choices[0].message
	var content = answer.get("content", "")
	if content is String and not content.is_empty():
		var sandbox = router.app.get("sandbox_draft")
		if sandbox is Dictionary and not sandbox.is_empty():
			message.emit("修改方案仍未应用。请以底栏实算结果为准；只有你的明确确认才会修改场景。")
		elif router.app.solar_only and router.app.get("placement_draft") != null and not router.app.placement_draft.is_empty():
			message.emit("模型方案仍是草案。以底栏实算结果为准；只有你的明确确认才会放置天体。")
		else:
			message.emit(scrub(content.left(12000)))
	var calls = answer.get("tool_calls", [])
	if calls == null:
		calls = [] # Some compatible APIs explicitly return null on a text-only turn.
	if not calls is Array:
		_end("API tool_calls 应为数组。")
		return
	if calls.is_empty():
		_end("" if content is String and not content.is_empty() else "服务返回了空消息。")
		return
	if calls.size() + call_count > 12:
		_end("工具调用超过12次，本批操作未执行。")
		return
	# 先验证整批协议，避免畸形消息造成部分调用后失联。
	var ids: Array = []
	for call in calls:
		if not call is Dictionary or not call.get("id") is String or call.id in ids or not call.get("function") is Dictionary or not call.function.get("name") is String or not call.function.get("arguments") is String:
			_end("API 工具调用协议无效，本批操作未执行。")
			return
		ids.append(call.id)
	var assistant_turn := {"role": "assistant", "content": content if content is String else null, "tool_calls": calls}
	# With tool calls, some providers (including DeepSeek thinking mode)
	# require opaque reasoning_content to be echoed exactly on later requests.
	# Keep it only in this bounded request chain; never display or persist it.
	var continuation = answer.get("reasoning_content")
	if continuation is String:
		assistant_turn["reasoning_content"] = continuation
	messages.append(assistant_turn)
	var preview_rejected := false
	var preview_succeeded := false
	for call in calls:
		var args = Router.parse_json(call.function.arguments)
		var is_mutator: bool = call.function.name in ["spawn_object","remove_object","modify_property","set_paused","set_time_scale","set_gravity","configure_system","create_experiment","generate_report"]
		var outcome: Dictionary
		if placement_guard and is_mutator:
			outcome = Router.fail("用户要求预演，不能执行现场写操作或写报告。请使用 propose_sandbox_edit（常规修改对比）或 propose_placement（标准月球试放）；最终确认只能来自用户。")
		else:
			outcome = router.execute(call.function.name, args)
		call_count += 1
		if call.function.name in ["preview_orbits","propose_sandbox_edit","propose_placement"]:
			if outcome.get("ok", false):
				preview_succeeded = true
			else:
				preview_rejected = true
				last_preview_error = str(outcome.get("error", "请求参数无效。"))
		tool_executed.emit(call.function.name, outcome)
		messages.append({"role": "tool", "tool_call_id": call.id, "content": JSON.stringify(outcome)})
	if preview_rejected:
		failed_preview_rounds += 1
		if failed_preview_rounds >= 2:
			_end(preview_failure_message())
			return
	elif preview_succeeded:
		failed_preview_rounds = 0
		last_preview_error = ""
	_send()

func preview_failure_message() -> String:
	return "已停止重复预演。%s 成功的预演结果和此前已执行的操作保留。" % last_preview_error

func scrub(value: String) -> String:
	return value.replace(api_key, "[已隐藏]") if not api_key.is_empty() else value

func cancel() -> void:
	request_node.cancel_request()
	_end("已取消等待；已执行的物理操作保留。")

func _end(reason: String) -> void:
	busy = false
	messages.clear()
	if not reason.is_empty():
		message.emit(reason)
	finished.emit()
