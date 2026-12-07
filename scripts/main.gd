extends Control
## 沉浸式原生桌面：整个界面只有底部聊天框，三维视口铺满窗口。
const Simulation = preload("res://scripts/simulation.gd")
const Lab = preload("res://scripts/lab.gd")
const Router = preload("res://scripts/tool_router.gd")
const Storage = preload("res://scripts/storage.gd")
const AIClient = preload("res://scripts/ai_client.gd")
const Chart = preload("res://scripts/chart.gd")
const TITLES = {"orbit": "行星轨道", "three_body": "八字三体", "rigid": "刚体碰撞", "lorenz": "洛伦兹吸引子", "double_pendulum": "双摆"}
var sim = Simulation.new()
var lab
var router
var ai
var viewport3d: SubViewport
var viewport_box: SubViewportContainer
var chat_panel: PanelContainer
var transcript: RichTextLabel
var actions: RichTextLabel
var connection_hint: Label
var previous_action_state: String = ""
var live_chart_paragraph: int = -1
var reveal_tween: Tween
var prompt_box: LineEdit
var chart_viewport: SubViewport
var chart
var data_directory: String = "user://"
var selected_id: int = -1
var sample_clock: float = 0.0
var ready_done: bool = false
var awaiting_key: bool = false
var chat_pinned: bool = false
var last_message_ms: int = 0
var last_status: String = ""
var chart_embedded: bool = false
# Private to this running experiment session: never serialised or sent to the model.
const UNDO_LIMIT := 8
const UNDO_LABELS := {"create_experiment": "创建或重置实验", "load_experiment": "载入实验", "spawn_object": "添加物体", "modify_property": "修改物体", "configure_system": "修改系统参数", "set_gravity": "修改重力", "set_paused": "切换暂停", "set_time_scale": "调整倍率"}
var undo_stack: Array[Dictionary] = []
var editing_drag := false
var drag_recorded := false
var saved_endpoint: String = ""
var saved_model: String = ""

func _ready() -> void:
	router = Router.new(self)
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--data-dir="):
			data_directory = arg.trim_prefix("--data-dir=")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(data_directory.path_join("experiments")))
	ai = AIClient.new()
	ai.router = router
	add_child(ai)
	build_ui()
	ai.message.connect(func(text): log_message("Physica", text))
	ai.tool_executed.connect(show_result)
	ai.finished.connect(func(): prompt_box.placeholder_text = default_placeholder())
	load_settings()
	create_experiment("orbit")
	ready_done = true
	if "--desktop-smoke" in OS.get_cmdline_user_args():
		var test = load("res://tests/desktop_smoke.gd").new()
		test.app = self
		add_child(test)
	if "--visual-test" in OS.get_cmdline_user_args():
		var test = load("res://tests/visual_test.gd").new()
		test.app = self
		add_child(test)
	if "--export-smoke" in OS.get_cmdline_user_args():
		var test = load("res://tests/export_smoke.gd").new()
		test.app = self
		add_child(test)

func default_placeholder() -> String:
	return "向 Physica 描述你的实验…   /帮助" if not awaiting_key else "输入密钥后回车 · 仅保存在内存 · Esc 取消"

func build_ui() -> void:
	var font = SystemFont.new()
	font.font_names = PackedStringArray(["PingFang SC", "Microsoft YaHei", "Noto Sans CJK SC", "Arial"])
	var t = Theme.new()
	t.default_font = font
	t.default_font_size = 15
	t.set_color("font_color", "LineEdit", Color("e5e7eb"))
	t.set_color("font_placeholder_color", "LineEdit", Color("a6b2c7"))
	t.set_color("font_color", "RichTextLabel", Color("e5e7eb"))
	var transparent = StyleBoxEmpty.new()
	t.set_stylebox("normal", "LineEdit", transparent)
	t.set_stylebox("focus", "LineEdit", transparent)
	t.set_stylebox("normal", "RichTextLabel", transparent)
	theme = t
	viewport_box = SubViewportContainer.new()
	viewport_box.stretch = true
	viewport_box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	viewport_box.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(viewport_box)
	viewport3d = SubViewport.new()
	viewport3d.size = Vector2i(1440, 900)
	viewport3d.own_world_3d = true
	viewport3d.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	viewport3d.msaa_3d = Viewport.MSAA_2X
	viewport_box.add_child(viewport3d)
	lab = Lab.new()
	lab.sim = sim
	viewport3d.add_child(lab)
	viewport_box.gui_input.connect(func(event):
		if event is InputEventMouseButton and event.pressed:
			prompt_box.release_focus()
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			drag_recorded = false
		lab.handle_input(event))
	lab.selected.connect(func(id): selected_id = id)
	lab.moved.connect(func(id, p):
		if ai.busy or awaiting_key: return
		editing_drag = true
		run_tool("modify_property", {"id": id, "property": "position", "value": p}, false)
		editing_drag = false)
	# 唯一屏幕控件：底部聊天框。消息与图表均作为此框内的回复。
	var anchor = MarginContainer.new()
	anchor.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	anchor.add_theme_constant_override("margin_left", 24)
	anchor.add_theme_constant_override("margin_right", 24)
	anchor.add_theme_constant_override("margin_bottom", 28)
	anchor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(anchor)
	var center = CenterContainer.new()
	center.size_flags_vertical = Control.SIZE_SHRINK_END
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	anchor.add_child(center)
	chat_panel = PanelContainer.new()
	var box = StyleBoxFlat.new()
	box.bg_color = Color(0.055, 0.080, 0.125, 0.84)
	box.border_color = Color(0.54, 0.67, 0.86, 0.42)
	box.set_border_width_all(1)
	box.set_corner_radius_all(20)
	box.content_margin_left = 22
	box.content_margin_right = 22
	box.content_margin_top = 10
	box.content_margin_bottom = 10
	box.shadow_color = Color(0, 0, 0, 0.28)
	box.shadow_size = 18
	chat_panel.add_theme_stylebox_override("panel", box)
	center.add_child(chat_panel)
	var column = VBoxContainer.new()
	column.add_theme_constant_override("separation", 8)
	chat_panel.add_child(column)
	transcript = RichTextLabel.new()
	transcript.bbcode_enabled = false
	transcript.scroll_following = true
	transcript.selection_enabled = true
	transcript.add_theme_constant_override("line_separation", 3)
	transcript.custom_minimum_size.y = 168
	transcript.visible = false
	column.add_child(transcript)
	# 操作链接的 metadata 由本地代码创建；模型/用户文字从不解析为标记。
	actions = RichTextLabel.new()
	actions.fit_content = true
	actions.scroll_active = false
	actions.add_theme_font_size_override("normal_font_size", 13)
	actions.meta_clicked.connect(_on_chat_action)
	actions.hide()
	column.add_child(actions)
	transcript.visibility_changed.connect(func():
		actions.visible = transcript.visible
		if reveal_tween != null: reveal_tween.kill()
		if transcript.visible:
			transcript.modulate.a = 0.2
			reveal_tween = create_tween().set_ignore_time_scale(true)
			reveal_tween.tween_property(transcript, "modulate:a", 1.0, 0.22).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
		if chart_viewport != null:
			chart_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS if transcript.visible and chart_embedded else SubViewport.UPDATE_DISABLED)
	var input_row = HBoxContainer.new()
	input_row.add_theme_constant_override("separation", 16)
	column.add_child(input_row)
	prompt_box = LineEdit.new()
	prompt_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	prompt_box.placeholder_text = default_placeholder()
	prompt_box.custom_minimum_size.y = 38
	prompt_box.max_length = 6000
	prompt_box.text_submitted.connect(submit_chat)
	prompt_box.focus_entered.connect(func():
		if transcript.get_total_character_count() > 0:
			transcript.show())
	input_row.add_child(prompt_box)
	connection_hint = Label.new()
	connection_hint.add_theme_color_override("font_color", Color("a8b8ce"))
	connection_hint.add_theme_font_size_override("font_size", 12)
	connection_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	input_row.add_child(connection_hint)
	resized.connect(resize_chat)
	resize_chat()
	# 实时图表仅作为聊天回复内的图像，不创建额外屏幕面板。
	chart_viewport = SubViewport.new()
	chart_viewport.size = Vector2i(720, 150)
	chart_viewport.disable_3d = true
	chart_viewport.transparent_bg = true
	chart_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(chart_viewport)
	chart = Chart.new()
	chart.sim = sim
	chart.theme = theme
	chart.size = Vector2(720, 150)
	chart_viewport.add_child(chart)

func resize_chat() -> void:
	chat_panel.custom_minimum_size.x = minf(size.x - 48.0, maxf(480.0, size.x * 0.66))
	if transcript != null:
		transcript.custom_minimum_size.y = minf(250, maxf(58.0, size.y * 0.45 - 114.0))

func create_experiment(which: String) -> void:
	retire_live_chart()
	sim.reset(which)
	lab.setup()
	lab.capture_rigids()
	sim.initial_energy = sim.energy()
	sim.rebaseline()
	lab.freeze_rigids(sim.paused)
	selected_id = -1
	sample_clock = 0.0
	chart.queue_redraw()

func drag_checkpoint_already_taken() -> bool:
	return editing_drag and drag_recorded

func capture_undo(action: String) -> Dictionary:
	# Whitelist model + presentation state, NOT request payloads, transcript, config or credentials.
	lab.capture_rigids()
	var packed_paths: Array = []
	for path in lab.paths:
		packed_paths.append(PackedVector3Array(path))
	var native_bodies: Array = []
	for body in lab.rigids:
		native_bodies.append({"transform": body.transform, "sleeping": body.sleeping})
	return {"action": action, "model": sim.snapshot(), "native_bodies": native_bodies,
		"softening": sim.softening, "sample_clock": sample_clock, "paths": packed_paths, "tick": lab.tick,
		"view": lab.capture_view(), "selected": selected_id, "chart": chart.metric, "embedded": chart_embedded}

func commit_undo(entry: Dictionary) -> void:
	# A reset/load can be an actual no-op on an untouched, already matching experiment.
	if entry.action in ["create_experiment", "load_experiment"]:
		lab.capture_rigids()
		if entry.model == sim.snapshot() and entry.sample_clock == sample_clock and entry.embedded == chart_embedded and entry.selected == selected_id:
			var had_trails: bool = entry.paths.any(func(line): return not line.is_empty())
			var had_sleepers: bool = entry.native_bodies.any(func(body): return body.sleeping)
			if not had_trails and not had_sleepers: return
	undo_stack.append(entry)
	if undo_stack.size() > UNDO_LIMIT: undo_stack.pop_front()
	if editing_drag: drag_recorded = true

func undo_last() -> Dictionary:
	if ai.busy or awaiting_key: return Router.fail("请先结束模型请求或密钥输入，再撤销实验操作。")
	if undo_stack.is_empty(): return Router.fail("本次运行没有可撤销的实验操作。")
	var entry: Dictionary = undo_stack.back()
	retire_live_chart()
	sim.restore(entry.model)
	sim.softening = entry.softening
	Engine.time_scale = sim.time_scale
	lab.setup()
	if sim.mode == "rigid":
		lab.restore_rigids(entry.model.rigid_state)
		for i in lab.rigids.size():
			var body: RigidBody3D = lab.rigids[i]
			# Preserve the original native basis; avoid an unnecessary Euler decomposition
			# when restore_rigids() has already reconstructed it exactly.
			if body.transform != entry.native_bodies[i].transform:
				body.transform = entry.native_bodies[i].transform
			body.sleeping = entry.native_bodies[i].sleeping
		lab.freeze_rigids(sim.paused)
	lab.paths.clear()
	var colors: Array = []
	for line in entry.paths:
		var index: int = lab.paths.size()
		lab.paths.append(Array(line))
		colors.append(Lab.COLORS[(index + (1 if sim.mode in ["lorenz", "double_pendulum"] else 0)) % Lab.COLORS.size()])
	lab.tick = entry.tick
	if not lab.paths.is_empty(): lab.trail_node.mesh = lab.ribbon_mesh(lab.paths, colors)
	lab.update_visuals()
	lab.restore_view(entry.view)
	selected_id = entry.selected
	lab.selected_id = selected_id
	lab.dragging = false
	drag_recorded = false
	sample_clock = entry.sample_clock
	chart.metric = entry.chart
	if entry.embedded: show_live_chart("energy" if entry.chart == "signal" else entry.chart)
	chart.queue_redraw()
	undo_stack.pop_back()
	return {"ok": true, "undone": entry.action, "remaining": undo_stack.size(), "time": sim.time}

func run_tool(n: String, args: Dictionary, announce: bool = true) -> Dictionary:
	if ai.busy and n in UNDO_LABELS:
		return Router.fail("请先取消当前模型请求，再操作实验。")
	var result: Dictionary = router.execute(n, args)
	if announce:
		show_result(n, result)
	return result

func show_result(n: String, result: Dictionary) -> void:
	var labels = {"create_experiment": "创建实验", "set_paused": "仿真状态", "set_time_scale": "时间倍率", "set_gravity": "重力设置", "spawn_object": "添加物体", "modify_property": "修改物体", "get_scene_state": "读取现场", "get_experiment_data": "读取测量", "show_chart": "实时图表", "focus_object": "镜头聚焦", "set_quality": "切换画质", "generate_report": "导出报告", "compare_experiments": "对照积分", "configure_system": "参数设置"}
	last_status = ("已执行 · " if result.get("ok", false) else "已拒绝 · ") + str(labels.get(n, n))
	if result.get("ok", false) and n == "show_chart":
		return # 图像和真实采样说明已由该工具直接写入流内。
	log_message(last_status, summarize(result))

func summarize(result: Dictionary) -> String:
	if not result.get("ok", false):
		return str(result.get("error", "操作失败"))
	if result.has("data"):
		var d: Dictionary = result.data
		var rows: Array = d.last_samples
		var sample_range: String = "尚无采样" if rows.is_empty() else "最近 %d 条：t=%.3f 至 %.3f" % [rows.size(), rows[0].time, rows[-1].time]
		return "%s  ·  t=%.3f\n%s\n能量 %s  ·  最大速度 %s  ·  %s %s\n共采集 %d 条；%s。" % [TITLES.get(d.mode, d.mode), d.time, d.units, "不适用" if d.energy == null else Chart.short_number(d.energy), Chart.short_number(d.max_speed), distance_label(d.mode), Chart.short_number(d.distance), d.total_samples, sample_range]
	if result.has("paused"): return "仿真已暂停。" if result.paused else "仿真已继续。"
	if result.has("scale"): return "当前倍率 %s×。" % result.scale
	if result.has("gravity"): return "当前重力 %s m/s²。" % result.gravity
	if result.has("focused_object"): return "镜头目标：%s。" % result.name
	if result.has("mode") and result.has("objects"):
		return "当前实验：%s。" % TITLES.get(result.mode, result.mode)
	if result.has("id") and result.has("property"):
		return "编号 %d · %s = %s（当前实验单位）。" % [result.id, result.property, str(result.value)]
	if result.has("state"):
		var state: Dictionary = result.state
		return "%s  ·  t=%.3f  ·  %s  ·  %s×\n%s" % [TITLES.get(state.mode, state.mode), state.time, "暂停" if state.paused else "运行", state.time_scale, sim.units()]
	if result.has("final_position_difference"):
		return "从 t=%.3f 起对照积分 %s %s，共 %d 步。\n初始分离 %s，末态 %s，峰值 %s %s（经过 %s %s）。本次对照未改动现场。" % [result.start_time, result.duration, result.time_unit, result.integration_steps, Chart.short_number(result.initial_position_difference), Chart.short_number(result.final_position_difference), Chart.short_number(result.peak_position_difference), result.distance_unit, result.peak_elapsed, result.time_unit]
	return JSON.stringify(result, "  ").left(5000)

func submit_chat(raw: String) -> void:
	var text: String = raw.strip_edges()
	prompt_box.text = ""
	if text.is_empty():
		return
	if awaiting_key:
		ai.api_key = text
		awaiting_key = false
		prompt_box.secret = false
		prompt_box.placeholder_text = default_placeholder()
		log_message("Physica", "密钥已存入本次运行内存，不写入配置、聊天记录、存档或报告。")
		return
	log_message("你", "/密钥" if text.begins_with("/密钥") else text)
	if text.begins_with("/"):
		local_command(text)
	elif ai.busy:
		log_message("Physica", "模型仍在处理，可输入 /取消；已执行的工具操作会保留。")
	elif ai.endpoint.is_empty() or ai.model.is_empty():
		log_message("Physica", "当前离线，尚未连接大模型。输入 /帮助 查看离线命令；例如 /实验 双摆。连接方式：/连接 完整接口地址 模型ID，然后 /密钥。")
	else:
		prompt_box.placeholder_text = "模型正在思考 / 调用实际实验工具…   /取消"
		ai.send_prompt(text)

func local_command(text: String) -> void:
	var parts: PackedStringArray = text.split(" ", false)
	var command: String = parts[0]
	if ai.busy and not command in ["/取消", "/帮助", "/数据"]:
		log_message("Physica", "请先 /取消 当前模型请求，再执行其他本地操作。")
		return
	match command:
		"/帮助":
			log_message("Physica", "离线本地命令（明确执行工具，不冒充模型）：\n/实验 轨道|三体|刚体|洛伦兹|双摆\n/暂停  /继续  /重置  /撤销  /速度 0.1–4  /重力 1.62\n/参数 rho 28  /添加  /数据  /图表 能量|速度|距离\n/画质 节能|高|超高  /聚焦 地球|土星|太阳  /近轨 [地球|黄昏|太阳]  /日缘  /总览  /跳过\n/对照 5 0.00001  /保存 名称  /载入 名称  /存档  /报告\n/连接 完整chat/completions地址 模型ID  /密钥  /清除密钥  /取消\n/工具 {\"name\":\"modify_property\",\"arguments\":{\"id\":0,\"property\":\"mass\",\"value\":2}}\n\n撤销：恢复最近 8 次实验改动前的现场（含载入）；不改磁盘文件，查询和镜头不占步数。\n右键旋转、中键平移、滚轮缩放；空格暂停、R重置、F11全屏；暂停后可点选并拖动物体。Enter聚焦聊天，Tab展开/收起，Esc退出输入或跳过镜头。所有控件只在底部此聊天框内。")
		"/实验":
			var names = {"轨道": "orbit", "三体": "three_body", "刚体": "rigid", "洛伦兹": "lorenz", "双摆": "double_pendulum"}
			if parts.size() == 2:
				run_tool("create_experiment", {"mode": names.get(parts[1], parts[1])})
			else:
				log_message("Physica", "用法：/实验 轨道|三体|刚体|洛伦兹|双摆")
		"/撤销":
			var result: Dictionary = undo_last()
			log_message("撤销", "已撤销%s，回到 t=%s 的现场。" % [UNDO_LABELS.get(result.undone, "实验操作"), Chart.short_number(result.time)] if result.ok else result.error)
		"/暂停", "/继续": run_tool("set_paused", {"paused": command == "/暂停"})
		"/重置": run_tool("create_experiment", {"mode": sim.mode})
		"/速度", "/重力":
			if parts.size() != 2 or not parts[1].is_valid_float():
				log_message("Physica", "需要一个有限数值参数。")
			else:
				run_tool("set_time_scale" if command == "/速度" else "set_gravity", {"scale" if command == "/速度" else "value": parts[1].to_float()})
		"/参数":
			if parts.size() == 3 and parts[2].is_valid_float():
				run_tool("configure_system", {"property": parts[1], "value": parts[2].to_float()})
			else:
				log_message("Physica", "用法：/参数 sigma|rho|beta|g_constant 数值")
		"/添加": add_test_body()
		"/数据": show_result("get_experiment_data", router.execute("get_experiment_data"))
		"/图表":
			var metric: String = parts[1] if parts.size() > 1 else "能量"
			run_tool("show_chart", {"metric": {"能量": "energy", "速度": "speed", "距离": "distance"}.get(metric, metric)})
		"/画质":
			if parts.size() == 2:
				run_tool("set_quality", {"level": {"节能": "eco", "高": "high", "超高": "ultra"}.get(parts[1], parts[1])})
			else:
				log_message("Physica", "用法：/画质 节能|高|超高")
		"/聚焦":
			if parts.size() == 2 and parts[1] == "太阳边缘":
				show_solar_limb()
			elif parts.size() == 2:
				var id: int = parts[1].to_int() if parts[1].is_valid_int() else -1
				for i in sim.bodies.size():
					if sim.bodies[i].name == parts[1]: id = i
				run_tool("focus_object", {"id": id})
			else: log_message("Physica", "用法：/聚焦 地球|太阳|火星|木星|土星 或物体编号")
		"/近轨":
			var dusk: bool = parts.size() == 2 and parts[1] == "黄昏"
			if parts.size() == 2 and parts[1] == "太阳":
				show_solar_limb()
			elif parts.size() > 2 or (parts.size() == 2 and not parts[1] in ["地球", "黄昏"]):
				log_message("镜头", "用法：/近轨 地球、/近轨 黄昏 或 /近轨 太阳。")
			elif lab.near_earth(true, dusk):
				log_message("镜头", "正在转向地球黄昏近轨视角。" if dusk else "正在转向地球近轨视角。")
			else:
				log_message("镜头", "当前实验没有可近轨观察的地球。")
		"/日缘": show_solar_limb()
		"/跳过":
			log_message("镜头", "已到达目标机位。" if lab.skip_flight() else "当前没有进行中的镜头过渡。")
		"/总览":
			lab.overview()
			log_message("镜头", "已切换至总览目标。")
		"/对照":
			if parts.size() == 3 and parts[1].is_valid_float() and parts[2].is_valid_float():
				show_result("compare_experiments", router.execute("compare_experiments", {"duration": parts[1].to_float(), "perturbation": parts[2].to_float()}))
			else:
				log_message("Physica", "用法：/对照 时长(0.01–10) 扰动(1e-8–0.01)")
		"/保存", "/载入":
			var name_part: String = parts[1] if parts.size() > 1 else "experiment"
			if not valid_save_name(name_part):
				log_message("Physica", "名称仅支持汉字、字母、数字、下划线和短横线，最长48字。")
				return
			var path: String = data_directory.path_join("experiments").path_join(name_part + ".json")
			var result: Dictionary = save_experiment(path) if command == "/保存" else load_experiment(path)
			log_message("Physica", ("已保存 " if command == "/保存" else "已载入 ") + path if result.ok else "操作失败：" + str(result.get("error", result.get("error_code", ""))))
		"/存档":
			var files = DirAccess.get_files_at(data_directory.path_join("experiments"))
			log_message("Physica", "当前存档：\n" + "\n".join(files) if not files.is_empty() else "尚无存档。使用 /保存 名称。")
		"/报告": show_result("generate_report", router.execute("generate_report"))
		"/许可": log_message("Physica", FileAccess.get_file_as_string("res://assets/CREDITS.txt") + "\n" + Engine.get_license_text())
		"/连接":
			if parts.size() == 3 and AIClient.valid_endpoint(parts[1]):
				# 切换目标地址时清除旧密钥，避免将其发送到新的主机。
				if ai.endpoint != parts[1]:
					ai.api_key = ""
				ai.endpoint = parts[1]
				ai.model = parts[2]
				save_settings()
				log_message("Physica", "连接设置已应用（尚未发起请求）。本地模型可不填密钥；云服务输入 /密钥。")
			else:
				log_message("Physica", "用法：/连接 https://服务/v1/chat/completions 模型ID；本机服务可用 http://127.0.0.1:端口/路径。不在URL内放密钥。")
		"/密钥":
			awaiting_key = true
			prompt_box.secret = true
			prompt_box.placeholder_text = default_placeholder()
			prompt_box.grab_focus()
			log_message("Physica", "在下方输入框输入密钥后回车，不会回显或保存。Esc取消。")
		"/清除密钥":
			ai.api_key = ""
			log_message("Physica", "内存密钥已清除。")
		"/取消":
			if ai.busy: ai.cancel()
			else: log_message("Physica", "当前没有等待中的模型请求。")
		"/工具":
			var parsed = Router.parse_json(text.trim_prefix("/工具").strip_edges())
			if parsed is Dictionary and parsed.get("name") is String and parsed.has("arguments"):
				show_result(parsed.name, router.execute(parsed.name, parsed.arguments))
			else:
				log_message("Physica", "需要含 name 和 arguments 的JSON对象。")
		_: log_message("Physica", "未知本地命令。输入 /帮助；已连接模型时，普通自然语言会发送给模型。")

func show_solar_limb() -> void:
	log_message("镜头", "太阳临边视角。输入 /总览 可拉远。" if lab.solar_limb() else "当前实验没有可观察的太阳。")

static func valid_save_name(text: String) -> bool:
	var regex = RegEx.new()
	regex.compile("^[A-Za-z0-9_\\-\\x{4e00}-\\x{9fff}]{1,48}$")
	return regex.search(text) != null

func add_test_body() -> void:
	var args: Dictionary
	if sim.mode == "rigid":
		args = {"position": [0.0, 6.0 + lab.rigids.size() * 0.25, 1.0], "velocity": [0.5, 0.0, 0.0], "mass": 1.0, "radius": 0.3}
	else:
		var r: float = 2.0 + sim.bodies.size() * 0.12
		args = {"position": [r, 0.0, 0.0], "velocity": [0.0, 0.0, sqrt(sim.g_constant / r)], "mass": 1e-6, "radius": 0.05}
	run_tool("spawn_object", args)

func distance_label(mode: String) -> String:
	return {"orbit": "日地距离", "three_body": "天体 0–1 距离", "lorenz": "双轨迹分离", "double_pendulum": "两摆端分离", "rigid": "刚体 0–1 距离"}.get(mode, "距离")

func retire_live_chart() -> void:
	# 按段移走旧图像；文字回复保留。旧的时间/单位说明不能挂上新实验曲线。
	if live_chart_paragraph >= 0 and transcript != null:
		transcript.remove_paragraph(live_chart_paragraph)
	live_chart_paragraph = -1
	chart_embedded = false
	if chart_viewport != null: chart_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED

func show_live_chart(metric: String) -> void:
	retire_live_chart()
	chart.metric = {"energy": "signal", "speed": "speed", "distance": "distance"}.get(metric, "signal")
	var label: String = {"energy": "Lorenz x(t)" if sim.mode == "lorenz" else "机械能", "speed": "最大速度", "distance": distance_label(sim.mode)}[metric]
	log_message("实时图表 · " + label, "%s  ·  %s\n随实际采样更新；切换实验或图表时收起旧曲线。" % [TITLES[sim.mode], sim.units()])
	chart_embedded = true
	chart_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	chart.queue_redraw()
	live_chart_paragraph = transcript.get_paragraph_count() - 1
	transcript.add_image(chart_viewport.get_texture(), int(clampf(maxf(chat_panel.size.x, chat_panel.custom_minimum_size.x) - 78.0, 1.0, 720.0)), 150)
	transcript.add_text("\n\n")

func _physics_process(dt: float) -> void:
	if not ready_done or sim.paused:
		return
	sim.step(dt)
	lab.capture_rigids()
	lab.update_visuals()
	lab.record_trails()
	sample_clock += dt
	if sample_clock >= 0.1:
		sample_clock = fmod(sample_clock, 0.1)
		sim.sample()
		if chart_embedded: chart.queue_redraw()
	if not is_finite(sim.energy()) or sim.separation() > 1e7:
		sim.paused = true
		lab.freeze_rigids(true)
		log_message("Physica", "数值超出稳定范围，仿真已停止；请重置或调整参数。")

func _process(_dt: float) -> void:
	if not ready_done: return
	refresh_chat_actions()
	if not transcript.visible or chat_pinned or prompt_box.has_focus() or ai.busy or awaiting_key: return
	var bar: VScrollBar = transcript.get_v_scroll_bar()
	if chat_panel.get_global_rect().has_point(get_global_mouse_position()) or bar.value < bar.max_value - bar.page - 2.0:
		last_message_ms = Time.get_ticks_msec()
	elif Time.get_ticks_msec() - last_message_ms > 12000:
		transcript.hide()

func refresh_chat_actions() -> void:
	var arrival: bool = lab.startup_flight and lab.flight_start_us >= 0
	var state: String = "%s|%s|%s|%s|%s|%s" % [sim.paused, ai.busy, not ai.endpoint.is_empty() and not ai.model.is_empty(), awaiting_key, undo_stack.is_empty(), arrival]
	if state == previous_action_state: return
	previous_action_state = state
	connection_hint.text = "密钥输入" if awaiting_key else ("等待模型" if ai.busy else ("模型已配置" if not ai.endpoint.is_empty() and not ai.model.is_empty() else "本地模式"))
	if arrival and not awaiting_key and not ai.busy:
		connection_hint.text = "Esc 跳过入场"
	actions.clear()
	if awaiting_key:
		actions.add_text("密钥仅用于本次运行。Esc 取消输入。")
		return
	if ai.busy:
		add_chat_link("取消等待", "/取消")
	else:
		add_chat_link("继续仿真" if sim.paused else "暂停仿真", "/继续" if sim.paused else "/暂停")
		add_chat_link("距离曲线", "/图表 距离")
		if not undo_stack.is_empty(): add_chat_link("撤销一步", "/撤销")
	add_chat_link("查看数据", "/数据")
	add_chat_link("命令帮助", "/帮助")

func add_chat_link(label: String, command: String) -> void:
	actions.push_color(Color("a8c8f8"))
	actions.push_meta(command)
	actions.add_text(label)
	actions.pop()
	actions.pop()
	actions.add_text("     ")

func _on_chat_action(command) -> void:
	if awaiting_key or not command in ["/继续", "/暂停", "/图表 距离", "/数据", "/帮助", "/取消", "/撤销"]: return
	local_command(command)
	last_message_ms = Time.get_ticks_msec()

func _input(event: InputEvent) -> void:
	if not ready_done or not event is InputEventKey or not event.pressed or event.echo: return
	if event.keycode != KEY_ESCAPE and event.keycode != KEY_TAB: return
	if event.keycode == KEY_TAB:
		chat_pinned = not transcript.visible
		transcript.visible = chat_pinned
		if not chat_pinned: prompt_box.release_focus()
		get_viewport().set_input_as_handled()
		return
	if event.keycode == KEY_ESCAPE:
		if awaiting_key:
			awaiting_key = false
			prompt_box.text = ""
			prompt_box.secret = false
			prompt_box.placeholder_text = default_placeholder()
		else:
			lab.skip_flight()
		prompt_box.release_focus()
		transcript.hide()
		chat_pinned = false
		get_viewport().set_input_as_handled()

func _unhandled_key_input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo: return
	if prompt_box.has_focus():
		return
	match event.keycode:
		KEY_ENTER, KEY_KP_ENTER: prompt_box.grab_focus()
		KEY_SPACE: run_tool("set_paused", {"paused": not sim.paused}, false)
		KEY_R: run_tool("create_experiment", {"mode": sim.mode}, false)
		KEY_F11:
			var current: int = DisplayServer.window_get_mode()
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED if current == DisplayServer.WINDOW_MODE_FULLSCREEN else DisplayServer.WINDOW_MODE_FULLSCREEN)

func log_message(who: String, text: String) -> void:
	if transcript.get_total_character_count() > 40000:
		retire_live_chart()
		transcript.clear()
	transcript.push_color(Color("e9b872") if who.begins_with("已拒绝") else (Color("b0bbca") if who == "你" else Color("a6c6f8")))
	transcript.add_text(ai.scrub(who))
	transcript.pop()
	transcript.add_text("   " + ai.scrub(text) + "\n\n")
	transcript.show()
	last_message_ms = Time.get_ticks_msec()

func save_settings() -> void:
	var cfg = ConfigFile.new()
	cfg.set_value("api", "endpoint", ai.endpoint)
	cfg.set_value("api", "model", ai.model)
	cfg.save(data_directory.path_join("settings.cfg"))

func load_settings() -> void:
	var cfg = ConfigFile.new()
	if cfg.load(data_directory.path_join("settings.cfg")) == OK:
		ai.endpoint = cfg.get_value("api", "endpoint", "")
		ai.model = cfg.get_value("api", "model", "")

func save_experiment(path: String) -> Dictionary:
	lab.capture_rigids()
	var err = Storage.write_json(path, sim.snapshot())
	return {"ok": err == OK, "path": path, "error_code": err}

func load_experiment(path: String) -> Dictionary:
	if ai.busy:
		return Router.fail("模型请求期间请先取消，再载入存档")
	var result = Storage.read_experiment(path)
	if not result.ok: return result
	var before: Dictionary = capture_undo("load_experiment")
	create_experiment(result.data.mode)
	sim.restore(result.data)
	Engine.time_scale = sim.time_scale
	if sim.mode == "rigid": lab.restore_rigids(sim.rigid_state.duplicate(true))
	else: lab.rebuild_visuals()
	lab.freeze_rigids(sim.paused)
	sample_clock = 0.0
	chart.queue_redraw()
	commit_undo(before)
	return {"ok": true, "path": path}

func write_report() -> Dictionary:
	lab.capture_rigids()
	return Storage.report(sim, data_directory.path_join("reports"), router.audit)
