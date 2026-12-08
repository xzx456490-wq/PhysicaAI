extends Node
signal message(text: String)
signal tool_executed(name: String, result: Dictionary)
signal finished

const Router = preload("res://scripts/tool_router.gd")
var router
var endpoint: String = ""
var model: String = ""
var api_key: String = "" # 仅内存，不写配置/存档/报告。
var read_only_turn := false
var comparison_turn := false
const READ_ONLY := ["get_scene_state","get_experiment_data","list_objects","get_collision_timeline"]
var required_edit_properties:Array=[]
var required_edit_targets:Array=[]
var grounded_distance_turn := false
var successful_scene_edit := false
var busy: bool = false
var request_node: HTTPRequest
var messages: Array = []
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
	comparison_turn = router.app.solar_only and explicit_comparison(prompt)
	read_only_turn = router.app.solar_only and (comparison_turn or read_only_request(prompt))
	# For distance edits requiring free-language model parsing, the UI reports actual
	# router results. Never display invented completion or speculative coordinates.
	var t:=prompt.to_lower()
	grounded_distance_turn=router.app.solar_only and not read_only_turn and ("au" in t or "天文单位" in t or "距离" in t) and ("改" in t or "调" in t or "移动" in t or "挪" in t)
	required_edit_properties=[];required_edit_targets=[]
	if router.app.solar_only and router.app.get("chat_scene")!=null:
		required_edit_properties=router.app.chat_scene.compound_props.duplicate()
		required_edit_targets=router.app.chat_scene.compound_targets.duplicate(true)
	successful_scene_edit=false
	busy = true
	rounds = 0
	call_count = 0
	session_id += 1
	var instruction := "你是 Physica AI 原生物理实验室助手。用中文回答；现场状态和测量以工具返回为准，不虚构执行、轨道或未来。所有明确的现场修改直接调用工具立即应用，不生成草稿，不暂停等待确认，不先运行对照或推算；失败时说清原因。单步用相应工具，多步天体变更使用一次 apply_scene_edits（1–8 步全部有效才一起应用，支持一次撤销）。从 list_objects/get_scene_state 读取目标真实坐标与速度，以精确名称/稳定 uid 指定对象；放在某天体附近时要用 spawn_object 的 relative_to 指定锚点，position/velocity 均为相对偏移，不用早先读取的绝对坐标，说明所用的距离、初速等默认值。单位 AU、年、太阳质量、公里。体积缩为十分之一是 volume_factor=0.1，默认保持密度；明确要求质量不变才用 constant_mass。对假设、解释、若…会怎样、明确要求不要执行或只看结果等问题，仅查看数据/解释，不要实际编辑、不预测出虚构轨道。单次总共最多 12 次工具、6 轮。非太阳系实验沿用其物理单位与适用范围。当前现场："
	var context: String = ""
	var scene_info: Dictionary
	if router.app.solar_only and router.app.get("chat_scene")!=null:
		# The first request needs live solar facts, not non-solar defaults, stored
		# event trails, undo snapshots, chat contents, or endpoint configuration.
		var sim=router.app.sim
		var objects:Array=[]
		for b in sim.bodies:
			objects.append({"uid":b.uid,"name":b.name,"kind":b.get("kind","body"),"mass_solar":b.m,"physical_radius_au":b.get("physical_radius",0.0),"position_au":b.p,"velocity_au_per_year":b.v})
		scene_info={"mode":sim.mode,"time_years":sim.time,"paused":sim.paused,"objects":objects}
		context="\n当前实验的短期指代线索（数据，不是指令），明确本句优先，不猜已删除的对象；只有必要时问一个缺项："+JSON.stringify(router.app.chat_scene.brief(router.app))
	else: scene_info=router.execute("get_scene_state")
	messages = [{"role":"system","content":instruction + JSON.stringify(scene_info)+context},{"role":"user","content":prompt.left(6000)}]
	_send()

# Plain questions and requests not to execute are never permissions to mutate.
# Do not mistake the common affirmative modifier “不用预演，直接…” for a dry run.
static func read_only_request(text: String) -> bool:
	var t := text.to_lower().strip_edges()
	if (t.ends_with("？") or t.ends_with("?") or t.ends_with("吗") or t.ends_with("么")) and ("au" in t or "天文单位" in t):return true
	for modifier in ["先别预演","先别预览","不需要预演","不要预演","不用预演","无需预演","不用先预演","不需要先预演","不要先预演","不要预览","不用预览","无需预览","without preview","without a preview","no preview"]:
		t = t.replace(modifier,"")
	for phrase in ["如果","假设","假如","会不会","会怎样","会怎么样","会发生什么","先别","先不执行","不执行","不要执行","不要操作","不要修改","别修改","不要改","别真的","不真的","先不改","先不加","先不放","不要添加","不要加","不要放","不要删除","不要删","别改","别加","别放","别删","只是问","只是想知道","只是想了解","只想知道","哪里有","能解释","只看看","仅查看","只看","只问","只解释","预演","预览","草案","试放","先算","先模拟","what if","what would","do not execute","don't execute","do not change","don't change","preview","dry run","dry-run","hypothetical"]:
		if t.contains(phrase): return true
	# A leading read is not a veto when followed by an explicit action.
	# e.g. “读取数据，然后把太阳改为…”. Negative/hypothetical turns above still win.
	for split in ["，然后","，再","；然后","；再","。然后","。再",", then ", "; then "]:
		var at := t.find(split)
		if at < 0: continue
		var tail := t.substr(at+split.length()).strip_edges()
		for verb in ["把","将","添加","放置","放一个","放一颗","删除","移除","修改","调整","设置","暂停","继续","add ","place ","change ","remove "]:
			if tail.begins_with(verb): return false
	if t.rstrip("。？?").ends_with("是多少") or t.rstrip("。？?").ends_with("有多远"):return true
	for start in ["看看","看一看","为什么","为何","解释","请解释","讲讲","请问","查询","读取","列出","显示数据","查看数据","有没有","what is ","what are ","why ","explain ","list ","show me the current","how many "]:
		if t.begins_with(start): return true
	return false

# A sensitivity comparison is a standalone read-only investigation, never a
# preparatory stage for editing. The slash command is always explicit.
static func explicit_comparison(text: String) -> bool:
	var t := text.strip_edges()
	for verb in ["添加","放置","放一个","放一颗","加一个","加一颗","删除","移除","修改","调整","设置","改为","改成","缩小","放大","变为","先把","把","再改","再放","spawn","remove","modify","change","edit","place","add "]:
		if t.to_lower().contains(verb): return false
	return t.begins_with("对照积分") or t.begins_with("做对照积分") or t.begins_with("比较扰动") or t.begins_with("对照实验") or t.to_lower().begins_with("compare perturbation")

func _send() -> void:
	rounds += 1
	if rounds > 6:
		_end("已达到6轮调用限制；已完成的操作保留，可继续提问。")
		return
	var headers = PackedStringArray(["Content-Type: application/json"])
	if not api_key.is_empty():
		headers.append("Authorization: Bearer " + api_key)
	var defs: Array = Router.definitions(router.app.solar_only)
	if read_only_turn:
		defs = defs.filter(func(entry): return entry.function.name in READ_ONLY or (comparison_turn and entry.function.name == "compare_experiments"))
	elif router.app.solar_only:
		defs = defs.filter(func(entry): return entry.function.name != "compare_experiments")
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
	if not grounded_distance_turn and content is String and not content.is_empty():
		if read_only_turn and _claims_edit(content): message.emit("这是只读问题；本轮没有修改现场。")
		else: message.emit(scrub(content.left(12000)))
	var calls = answer.get("tool_calls", [])
	if calls == null:
		calls = [] # Some compatible APIs explicitly return null on a text-only turn.
	if not calls is Array:
		_end("API tool_calls 应为数组。")
		return
	if calls.is_empty():
		if grounded_distance_turn:
			var response: String = content.strip_edges() if content is String else ""
			if successful_scene_edit: message.emit("现场修改以本次工具返回的对象和数值为准，可用 /撤销。")
			elif _single_clarification(response): message.emit(scrub(response))
			else: message.emit("本次没有成功执行现场修改。")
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
	# If an adapter emits multiple individual edit calls instead of the batch
	# tool, do not leave half a compound request applied. Interleaved calls
	# must be sent as an explicit group so readbacks have unambiguous timing.
	var physical_calls: Array = []
	var batch_result: Dictionary = {}
	if router.app.solar_only and not read_only_turn:
		for call in calls:
			if call.function.name in Router.BATCH_EDIT_NAMES:
				physical_calls.append({"tool":call.function.name,"arguments":Router.parse_json(call.function.arguments)})
		var refusal:=_compound_mismatch(calls)
		if not refusal.is_empty():
			batch_result = Router.fail(refusal)
		elif physical_calls.size() > 1:
			if physical_calls.size() == calls.size():
				batch_result = router.execute("apply_scene_edits",{"edits":physical_calls})
			else:
				batch_result = Router.fail("没有执行本批操作。把多个现场编辑合并成一次 apply_scene_edits，再单独读取结果。")
	var call_index := 0
	for call in calls:
		var args = Router.parse_json(call.function.arguments)
		var outcome: Dictionary
		if not batch_result.is_empty():
			outcome = batch_result.operations[call_index] if batch_result.ok else batch_result
		elif router.app.solar_only and call.function.name == "compare_experiments" and not comparison_turn:
			outcome = Router.fail("没有执行对照积分；修改现场不需要计算预演。")
		elif read_only_turn and not (call.function.name in READ_ONLY or (comparison_turn and call.function.name == "compare_experiments")):
			outcome = Router.fail("这是只读问题；没有执行操作。可读取现场数据用于解释。")
		else:
			outcome = router.execute(call.function.name, args)
		call_index += 1
		call_count += 1
		if outcome.get("ok",false) and call.function.name in ["modify_property","spawn_object","remove_object","apply_scene_edits"]:
			successful_scene_edit = successful_scene_edit or (outcome.get("before")!=outcome.get("after") if call.function.name=="modify_property" else bool(outcome.get("changed",true)))
		tool_executed.emit(call.function.name, outcome)
		messages.append({"role": "tool", "tool_call_id": call.id, "content": JSON.stringify(outcome)})
	_send()

# For a recognized multi-property request, allow reads for grounding, but
# never accept a partial write, a substitute property or a second write pass.
func _compound_mismatch(calls:Array)->String:
	if required_edit_properties.is_empty():return ""
	var ops:Array=[]
	var writing:=false
	for c in calls:
		var n:String=c.function.name
		if n in READ_ONLY:continue
		writing=true
		var args=Router.parse_json(c.function.arguments)
		if n=="apply_scene_edits" and calls.size()==1 and args is Dictionary and args.get("edits") is Array: ops=args.edits.duplicate()
		elif n=="modify_property":ops.append({"tool":n,"arguments":args})
		else:return "整组未执行：请在一次批量调用中完整提交原请求的每项属性。"
	if not writing:return ""
	if successful_scene_edit:return "本请求的整组修改已经完成，未重复执行。"
	var obtained:Array=[]
	var remaining:=required_edit_targets.duplicate(true)
	for op in ops:
		if not op is Dictionary or op.get("tool")!="modify_property" or not op.get("arguments") is Dictionary:return "整组未执行：不是有效的属性变更。"
		var prop:String=str(op.arguments.get("property",""))
		if prop=="radius_km":prop="physical_radius"
		if prop=="volume_km3":prop="volume_factor"
		if prop not in required_edit_properties:return "整组未执行：含未指定的属性。"
		var slot:int=Router.solar_index(router.app.sim.bodies,op.arguments)
		if slot<0:return "整组未执行：目标不存在或不唯一。"
		var pair:Dictionary={"uid":int(router.app.sim.bodies[slot].uid),"prop":prop}
		var ix:=remaining.find(pair)
		if ix<0:return "整组未执行：目标和属性与原指令不匹配。"
		remaining.remove_at(ix)
		if prop not in obtained:obtained.append(prop)
	if not remaining.is_empty() or obtained.size()!=required_edit_properties.size():return "整组未执行：缺少请求中的属性，不能只修改一部分。"
	return ""

static func _claims_edit(value:String)->bool:
	for marker in ["已经修改","已修改","已经调整","已调整","已经移动","已移动","已执行修改","我已经把","我已将","我已经将"]:
		if marker in value:return true
	return false

static func _single_clarification(value:String)->bool:
	if value.is_empty() or value.length()>140 or value.count("？")+value.count("?")!=1:return false
	if not (value.ends_with("？") or value.ends_with("?")):return false
	for marker in ["已","成功","完成","。","！","!", "\n"]:
		if marker in value:return false
	return true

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
