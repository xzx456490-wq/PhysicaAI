extends Control
## 沉浸式原生桌面：整个界面只有底部聊天框，三维视口铺满窗口。
const Simulation = preload("res://scripts/simulation.gd")
const Lab = preload("res://scripts/lab.gd")
const Router = preload("res://scripts/tool_router.gd")
const Storage = preload("res://scripts/storage.gd")
const AIClient = preload("res://scripts/ai_client.gd")
const Chart = preload("res://scripts/chart.gd")
const PlacementPreview = preload("res://scripts/placement_preview.gd")
const PlacementVisual = preload("res://scripts/placement_visual.gd")
const SandboxTransaction = preload("res://scripts/sandbox_transaction.gd")
const SandboxComparisonVisual = preload("res://scripts/sandbox_comparison_visual.gd")
const Timeline = preload("res://scripts/solar_collision_timeline.gd")
var sandbox_draft: Dictionary = {}
var sandbox_view: Dictionary = {}
var replay_source = null
var replay_presentation: Dictionary = {}
var placement_draft: Dictionary = {}
var placement_stamp: Array = []
var placement_view: Dictionary = {}
var last_placement_undo: Dictionary = {}
var last_placement_args: Dictionary = {}
const TITLES = {"orbit": "行星轨道", "three_body": "八字三体", "rigid": "刚体碰撞", "lorenz": "洛伦兹吸引子", "double_pendulum": "双摆"}
# Solar integrator: years; Godot physics delta: playback-scaled seconds.
const SOLAR_DAYS_PER_SECOND := 3.0
const SOLAR_YEARS_PER_SECOND := SOLAR_DAYS_PER_SECOND / 365.25
const SOLAR_KINDS := {"恒星": "star", "行星": "planet", "卫星": "moon", "黑洞": "black_hole"}
const SOLAR_KIND_LABELS := {"star": "恒星", "planet": "行星", "moon": "卫星", "black_hole": "黑洞"}
const EARTH_MOON_PHRASES := ["地月同屏", "看地月同屏", "看一下地月同屏", "地球和月球同屏", "同时看地球和月球", "同时显示地球和月球", "一起看地球和月球"]
var sim = Simulation.new()
# The shipping product is solar-only. Existing tests can still exercise the archived engine.
var solar_only := true
var lab
var router
var ai
var viewport3d: SubViewport
var viewport_box: SubViewportContainer
var chat_panel: PanelContainer
var transcript: RichTextLabel
var actions: RichTextLabel
var connection_hint: Label
var settings_button: Button
var settings_form: VBoxContainer
var settings_endpoint: LineEdit
var settings_model: LineEdit
var settings_key: LineEdit
var settings_note: Label
var settings_save: Button
var settings_cancel: Button
var settings_was_expanded := false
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
const UNDO_LABELS := {"apply_sandbox_proposal": "批量修改方案", "create_experiment": "创建或重置实验", "load_experiment": "载入实验", "start_impact_demo": "撞击演示", "start_black_hole_demo":"黑洞演示", "spawn_object": "添加物体", "remove_object": "移除天体", "modify_property": "修改物体", "configure_system": "修改系统参数", "set_gravity": "修改重力", "set_paused": "切换暂停", "set_time_scale": "调整倍率"}
var undo_stack: Array[Dictionary] = []
var editing_drag := false
var drag_recorded := false
var saved_endpoint: String = ""
var saved_model: String = ""
var solar_size_phrase := RegEx.new()
var last_solar_event_id: int = 0
var last_solar_step_issue: String = ""
var impact_demo_previous_scale := -1.0

func _ready() -> void:
	if OS.is_debug_build() and "--desktop-smoke" in OS.get_cmdline_user_args(): solar_only = false
	solar_size_phrase.compile("^把\\s*(.{1,48}?)\\s*(?:的)?(体积|半径)\\s*(?:缩小到|缩小为|缩到|缩至|调整为|改成|改为|设为|变为)\\s*([0-9.+eE/％%－−-]+)\\s*(倍|公里|千米|km)?[。！!]?$")
	router = Router.new(self)
	sim.capture_collision_frames = solar_only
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
	if awaiting_key: return "输入密钥后回车 · 仅保存在内存 · Esc 取消"
	return "试试：在地球旁边试放一颗月球大小的天体…" if solar_only else "向 Physica 描述你的实验…   /帮助"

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
	lab.solar_navigation = solar_only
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
	settings_button = Button.new()
	settings_button.name = "ApiSettingsButton"
	settings_button.accessibility_name = "API 设置"
	settings_button.tooltip_text = "API 设置"
	settings_button.custom_minimum_size = Vector2(32, 32)
	settings_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	settings_button.focus_mode = Control.FOCUS_ALL
	settings_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	for state in ["normal", "hover", "pressed", "focus"]:
		var shell := StyleBoxFlat.new()
		shell.bg_color = Color("1a283c") if state == "normal" else Color("293e58")
		shell.border_color = Color("506078") if state == "normal" else Color("9bbdeb")
		shell.set_border_width_all(1)
		shell.set_corner_radius_all(16)
		shell.draw_center = state != "focus"
		settings_button.add_theme_stylebox_override(state, shell)
	var icon_img := Image.new()
	icon_img.load_svg_from_string('<svg xmlns="http://www.w3.org/2000/svg" width="18" height="18" viewBox="0 0 24 24"><g fill="none" stroke="#d3e4ff" stroke-width="1.5" stroke-linejoin="round"><path d="m10.2 3-.5 2.2-1.6.9-2.2-.6-1.8 3.1 1.6 1.6v1.9l-1.6 1.6 1.8 3.1 2.2-.6 1.6.9.5 2.2h3.6l.5-2.2 1.6-.9 2.2.6 1.8-3.1-1.6-1.6v-1.9l1.6-1.6-1.8-3.1-2.2.6-1.6-.9-.5-2.2z"/><circle cx="12" cy="11.2" r="3.15"/></g></svg>')
	settings_button.icon = ImageTexture.create_from_image(icon_img)
	settings_button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	settings_button.pressed.connect(toggle_api_settings)
	input_row.add_child(settings_button)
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
	connection_hint.gui_input.connect(_on_lunar_hint_input)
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

func api_field(host: Container, caption: String, hint: String, confidential := false) -> LineEdit:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	host.add_child(row)
	var label := Label.new()
	label.text = caption
	label.custom_minimum_size.x = 64
	label.add_theme_color_override("font_color", Color("a9bed8"))
	row.add_child(label)
	var field := LineEdit.new()
	field.accessibility_name = caption
	field.placeholder_text = hint
	field.secret = confidential
	field.max_length = 4096 if confidential else 1024
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	field.custom_minimum_size.y = 32
	for state in ["normal", "focus"]:
		var style := StyleBoxFlat.new()
		style.bg_color = Color("141f30")
		style.border_color = Color("324359") if state == "normal" else Color("83a9d4")
		style.set_corner_radius_all(7)
		style.set_border_width_all(1)
		style.content_margin_left = 9
		style.content_margin_right = 8
		field.add_theme_stylebox_override(state, style)
	row.add_child(field)
	return field

func toggle_api_settings() -> void:
	if settings_form != null:
		close_api_settings()
		return
	if ai.busy or awaiting_key: return
	settings_was_expanded = transcript.visible
	transcript.hide()
	var host := chat_panel.get_child(0) as VBoxContainer
	settings_form = VBoxContainer.new()
	settings_form.name = "ApiSettingsWithinChat"
	settings_form.add_theme_constant_override("separation", 8)
	host.add_child(settings_form)
	host.move_child(settings_form, 0)
	var heading := Label.new()
	heading.text = "模型连接"
	heading.add_theme_font_size_override("font_size", 17)
	settings_form.add_child(heading)
	settings_endpoint = api_field(settings_form, "接口地址", "https://api.deepseek.com/chat/completions")
	settings_model = api_field(settings_form, "模型名", "deepseek-flash")
	settings_key = api_field(settings_form, "API Key", "仅本次使用，不写入磁盘", true)
	settings_endpoint.text = ai.endpoint
	settings_model.text = ai.model
	settings_key.placeholder_text = "已有会话密钥；不更换可留空" if not ai.api_key.is_empty() else "云端服务填写密钥；本机可留空"
	settings_note = Label.new()
	settings_note.text = "地址与模型保存在本机；更换地址不会沿用旧密钥。"
	settings_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	settings_note.add_theme_font_size_override("font_size", 12)
	settings_note.add_theme_color_override("font_color", Color("a3b5cc"))
	settings_form.add_child(settings_note)
	var buttons := HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_END
	buttons.add_theme_constant_override("separation", 8)
	settings_form.add_child(buttons)
	settings_cancel = Button.new()
	settings_cancel.text = "取消"
	settings_cancel.pressed.connect(close_api_settings)
	buttons.add_child(settings_cancel)
	settings_save = Button.new()
	settings_save.text = "保存设置"
	settings_save.pressed.connect(apply_api_settings)
	buttons.add_child(settings_save)
	settings_endpoint.text_submitted.connect(func(_ignored): settings_model.grab_focus())
	settings_model.text_submitted.connect(func(_ignored): settings_key.grab_focus())
	settings_key.text_submitted.connect(func(_ignored): apply_api_settings())
	prompt_box.editable = false
	prompt_box.focus_mode = Control.FOCUS_NONE
	settings_endpoint.grab_focus()

func close_api_settings() -> void:
	if settings_form == null: return
	settings_key.clear()
	settings_form.get_parent().remove_child(settings_form)
	settings_form.queue_free()
	settings_form = null
	settings_key = null
	settings_endpoint = null
	settings_model = null
	settings_note = null
	settings_save = null
	settings_cancel = null
	prompt_box.editable = true
	prompt_box.focus_mode = Control.FOCUS_ALL
	transcript.visible = settings_was_expanded
	settings_button.grab_focus()

func apply_api_settings() -> void:
	if settings_form == null or ai.busy or awaiting_key: return
	var url := settings_endpoint.text.strip_edges()
	var model_id := settings_model.text.strip_edges()
	if not AIClient.valid_endpoint(url):
		settings_note.text = "请输入完整 HTTPS 接口路径；HTTP 仅限本机，不要在地址里放密钥。"
		settings_endpoint.grab_focus()
		return
	if model_id.is_empty() or model_id.contains(" ") or model_id.contains("\t"):
		settings_note.text = "请输入服务商的模型 ID，不要留空或包含空格。"
		settings_model.grab_focus()
		return
	var candidate := settings_key.text.strip_edges()
	if (not candidate.is_empty() and (url.contains(candidate) or model_id.contains(candidate))) or (not ai.api_key.is_empty() and (url.contains(ai.api_key) or model_id.contains(ai.api_key))):
		settings_note.text = "密钥只能填在 API Key 栏。"
		return
	# Only public settings go into ConfigFile; apply live changes only if disk write succeeded.
	if persist_api_endpoint(url, model_id) != OK:
		settings_note.text = "设置未保存：请检查应用数据目录是否可写。"
		return
	if not candidate.is_empty() or url != ai.endpoint: ai.api_key = candidate
	ai.endpoint = url
	ai.model = model_id
	close_api_settings()
	log_message("设置", "API 设置已保存，尚未发送网络请求。")

func resize_chat() -> void:
	chat_panel.custom_minimum_size.x = minf(size.x - 48.0, maxf(480.0, size.x * 0.66))
	if transcript != null:
		transcript.custom_minimum_size.y = minf(250, maxf(58.0, size.y * 0.45 - 114.0))

func create_experiment(which: String) -> void:
	if solar_only and which != "orbit": return
	retire_live_chart()
	if impact_demo_previous_scale > 0.0:
		sim.time_scale = impact_demo_previous_scale
		Engine.time_scale = impact_demo_previous_scale
		impact_demo_previous_scale = -1.0
	sim.reset(which)
	lab.setup()
	lab.capture_rigids()
	sim.initial_energy = sim.energy()
	sim.rebaseline()
	lab.freeze_rigids(sim.paused)
	selected_id = -1
	reset_solar_notices()
	sample_clock = 0.0
	chart.queue_redraw()

func drag_checkpoint_already_taken() -> bool:
	return editing_drag and drag_recorded

func refresh_celestial_after_edit() -> void:
	# Lab migrates camera, selected body and sampled trails by UID, not list index.
	lab.update_visuals()
	selected_id = lab.selected_id
	if chart_embedded: chart.queue_redraw()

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
		"softening": sim.softening, "collision_frames": sim.collision_frames.duplicate(), "sample_clock": sample_clock, "paths": packed_paths, "tick": lab.tick,
		"view": lab.capture_view(), "selected": selected_id, "chart": chart.metric, "embedded": chart_embedded,
		"impact_demo_previous_scale": impact_demo_previous_scale}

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
	if replay_source != null or not sandbox_draft.is_empty(): return Router.fail("先返回现场或取消当前方案，再撤销。")
	if ai.busy or awaiting_key: return Router.fail("请先结束模型请求或密钥输入，再撤销实验操作。")
	if undo_stack.is_empty(): return Router.fail("本次运行没有可撤销的实验操作。")
	var entry: Dictionary = undo_stack.back()
	retire_live_chart()
	sim.restore(entry.model)
	sim.collision_frames.assign(entry.get("collision_frames", []))
	sim.softening = entry.softening
	impact_demo_previous_scale = entry.get("impact_demo_previous_scale", -1.0)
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
		colors.append(lab.trail_color(index))
	lab.tick = entry.tick
	if not lab.paths.is_empty(): lab.trail_node.mesh = lab.ribbon_mesh(lab.paths, colors)
	lab.update_visuals()
	lab.restore_view(entry.view)
	selected_id = entry.selected
	lab.selected_id = selected_id
	reset_solar_notices()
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
	var labels = {"create_experiment": "创建实验", "set_paused": "仿真状态", "set_time_scale": "时间倍率", "set_gravity": "重力设置", "spawn_object": "添加物体", "remove_object": "移除天体", "list_objects": "天体清单", "modify_property": "修改物体", "get_scene_state": "读取现场", "get_experiment_data": "读取测量", "show_chart": "实时图表", "focus_object": "镜头聚焦", "set_quality": "切换画质", "generate_report": "导出报告", "compare_experiments": "对照积分", "propose_placement": "试放草案", "propose_sandbox_edit":"轨道对比方案", "focus_pair":"双天体镜头", "get_collision_timeline":"实算碰撞", "preview_orbits": "沙盒预演", "configure_system": "参数设置"}
	last_status = ("已执行 · " if result.get("ok", false) else "已拒绝 · ") + str(labels.get(n, n))
	if result.get("ok", false) and n == "propose_sandbox_edit": last_status = "待确认 · 轨道对比方案"
	if result.get("ok", false) and n == "show_chart":
		return # 图像和真实采样说明已由该工具直接写入流内。
	log_message(last_status, summarize(result, n))

func summarize(result: Dictionary, tool: String = "") -> String:
	if not result.get("ok", false):
		return str(result.get("error", "操作失败"))
	if tool == "propose_sandbox_edit": return str(result.get("message", ""))
	if tool == "focus_pair": return str(result.get("message", ""))
	if tool == "get_collision_timeline": return str(result.get("message", ""))
	if tool == "propose_placement": return "待确认 · 碰撞预演｜%s（标准月球质量与半径）\n%s\n虚线为相对%s的轨迹；目标按物理大小显示，接触以实算为准。现场暂时定格。说「就这样」放入，或说「让它擦过」「取消方案」。" % [result.candidate,result.summary,result.target]
	if result.has("data"):
		var d: Dictionary = result.data
		var rows: Array = d.last_samples
		if d.mode == "orbit": return summarize_orbit_measurements(d)
		var sample_range: String = "尚无采样" if rows.is_empty() else "最近 %d 条：t=%.3f 至 %.3f" % [rows.size(), rows[0].time, rows[-1].time]
		var distance := "%s %s" % [distance_label(d.mode), Chart.short_number(d.distance)]
		return "%s  ·  t=%.3f\n%s\n能量 %s  ·  最大速度 %s  ·  %s\n共采集 %d 条；%s。" % [TITLES.get(d.mode, d.mode), d.time, d.units, "不适用" if d.energy == null else Chart.short_number(d.energy), Chart.short_number(d.max_speed), distance, d.total_samples, sample_range]
	if result.has("paused"): return "仿真已暂停。" if result.paused else "仿真已继续。"
	if result.has("scale"): return "当前倍率 %s×。" % result.scale
	if result.has("gravity"): return "当前重力 %s m/s²。" % result.gravity
	if result.has("focused_object"): return "镜头目标：%s。" % result.name
	if tool == "list_objects": return summarize_solar_list(result.get("objects", []))
	if tool == "preview_orbits": return summarize_solar_preview(result)
	if tool == "modify_property" and result.get("property", "") in ["volume_factor", "volume_km3", "radius_km", "physical_radius"] and result.has("before") and result.has("after"):
		return summarize_solar_resize(result)
	if tool == "spawn_object" or tool == "remove_object":
		var body: Dictionary = result.get("object", result.get("removed", {}))
		if not body.is_empty():
			if tool == "spawn_object" and body.kind == "black_hole":
				return "已添加 %s。亮盘不等于捕获范围，中心穿过真实阈值才计入。/黑洞状态 %s 可查看；/黑洞演示 可对比直落与绕行。" % [solar_object_line(body),body.name]
			return "%s%s\n可用 /撤销 恢复到操作前。" % ["已添加 " if tool == "spawn_object" else "已移除 ", solar_object_line(body)]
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

static func solar_scalar(value: float) -> String:
	if value == 0.0 or absf(value) >= 0.001 and absf(value) < 1.0e8:
		return String.num(value, 6)
	return String.num_scientific(value)

func summarize_orbit_measurements(d: Dictionary) -> String:
	var rows: Array = d.last_samples
	var sample_range := "尚无采样" if rows.is_empty() else "最近 %d 条：仿真累计第 %s 至 %s 年" % [rows.size(), solar_scalar(rows[0].time), solar_scalar(rows[-1].time)]
	var energy := "不适用" if d.energy == null else "%s M☉·AU²/年²" % solar_scalar(d.energy)
	var distance := "天体间距：不适用（少于两个天体）" if sim.bodies.size() < 2 else "%s %s AU" % [distance_label(d.mode), solar_scalar(d.distance)]
	return "太阳系 · 累计仿真时间 %s 年\n机械能 %s · 最大速度 %s AU/年\n%s\n本轮共采集 %d 条；%s。" % [solar_scalar(d.time), energy, solar_scalar(d.max_speed), distance, d.total_samples, sample_range]

func solar_object_line(body: Dictionary) -> String:
	return "#%d  %s · %s · %s 太阳质量 · 半径 %s km" % [body.id, body.name, SOLAR_KIND_LABELS.get(body.kind, body.kind), solar_scalar(body.mass_solar), solar_scalar(body.radius_km)]

func summarize_solar_list(objects: Array) -> String:
	if objects.is_empty(): return "当前没有天体。输入 /添加 放入测试天体。"
	var lines := PackedStringArray(["%d 个天体（当前编号、类型、质量、物理半径）。" % objects.size()])
	for body in objects: lines.append(solar_object_line(body))
	lines.append("可输入 /地月 同屏、/聚焦 月球 或 /体积 太阳 1/10。天体增删或合并后，编号可能调整。")
	return "\n".join(lines)

func summarize_solar_resize(result: Dictionary) -> String:
	var before: Dictionary = result.before
	var after: Dictionary = result.after
	var ratio: float = after.radius_km / before.radius_km
	var status := "保持质量，密度随尺寸变化。" if result.get("mass_policy") == "constant_mass" else "保持密度，质量和引力按新尺寸更新。"
	return "%s · 体积 ×%s，半径 ×%s\n物理半径 %s → %s km\n质量 %s → %s 太阳质量\n%s%s" % [after.name, solar_scalar(ratio * ratio * ratio), solar_scalar(ratio), solar_scalar(before.radius_km), solar_scalar(after.radius_km), solar_scalar(before.mass_solar), solar_scalar(after.mass_solar), status, "当前已暂停，/继续 后按新数值计算。" if sim.paused else "仿真继续运行。"]

func summarize_solar_preview(result: Dictionary) -> String:
	var distances := ""
	if result.get("initial_distance_au") != null:
		distances = "\n距离：%s → %s AU。" % [solar_scalar(result.initial_distance_au), solar_scalar(result.final_distance_au) if result.get("final_distance_au") != null else "不适用，天体或参照已消失"]
	var stop: String = "\n停止原因：%s" % result.stop_reason if not result.get("stop_reason", "").is_empty() else ""
	var label: String = "%s 相对 %s" % [result.name, result.reference_name] if result.has("reference_name") else str(result.name)
	return "%s：实际计算 %s / %s 天（%s）。%s\n检测到 %d 个碰撞事件。%s\n这是当前模型的有限时长推演，现场未改变，不是长期天文预报。" % [label, solar_scalar(result.calculated_days), solar_scalar(result.requested_days), "完成" if result.complete else "提前停止", distances, result.events.size(), stop]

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
	if solar_only and handle_workbench_control(text): return
	if solar_only and replay_source != null and not text.begins_with("/"):
		log_message("回看", "当前是只读回看。输入 /返回现场 退出。")
		return
	if solar_only and handle_placement_control(text): return
	if solar_only and text.begins_with("/试放") and not ai.busy:
		try_local_placement(text)
	elif text.begins_with("/"):
		local_command(text)
	elif ai.busy:
		log_message("Physica", "模型仍在处理，可输入 /取消；已执行的工具操作会保留。")
	elif solar_only and (ai.endpoint.is_empty() or ai.model.is_empty()) and try_exact_solar_comparison(text):
		pass # A single documented local comparison, not arbitrary language parsing.
	elif solar_only and not sandbox_draft.is_empty() and (ai.endpoint.is_empty() or ai.model.is_empty()):
		log_message("试放对比", "仍有待确认方案。输入 /确认方案、/取消方案，或用 /预演修改 提供新的修改清单。")
	elif solar_only and (try_earth_moon_phrase(text) or (not placement_intent(text) and try_solar_size_phrase(text))):
		pass # A narrowly recognized local command. Do not send it or charge for it.
	elif solar_only and (ai.endpoint.is_empty() or ai.model.is_empty()) and try_local_placement(text):
		pass
	elif ai.endpoint.is_empty() or ai.model.is_empty():
		log_message("Physica", "当前是本地模式。可直接输入 /天体、/地月 或 /体积 太阳 1/10。更多见 /帮助；其他自然语言可在左下角齿轮配置模型后使用。" if solar_only else "当前离线，尚未连接大模型。输入 /帮助 查看离线命令。")
	else:
		prompt_box.placeholder_text = "模型正在思考 / 调用实际实验工具…   /取消"
		ai.send_prompt(text)

func local_command(text: String) -> void:
	var parts: PackedStringArray = text.replace("\t", " ").replace("　", " ").split(" ", false)
	if parts.is_empty(): return
	var command: String = parts[0]
	if replay_source != null and not command in ["/返回现场", "/回看", "/碰撞时间线", "/碰撞详情", "/帮助", "/总览", "/聚焦", "/同框", "/瞄准", "/近轨", "/地月", "/跳过", "/解锁"]:
		log_message("回看", "历史是只读的；输入 /返回现场 再修改或保存。")
		return
	if not sandbox_draft.is_empty() and not command in ["/取消", "/预演修改", "/帮助", "/数据", "/天体", "/总览", "/跳过", "/同框", "/瞄准", "/聚焦", "/碰撞时间线", "/碰撞详情"]:
		log_message("试放对比", "先 /确认方案 或 /取消方案，再修改现场。")
		return
	if not placement_draft.is_empty() and not command in ["/取消","/帮助","/数据","/天体","/图表","/聚焦","/试放","/总览","/地月","/近轨"]:
		log_message("试放","当前有待确认草案。先说「取消方案」或「就这样」，再改变现场。")
		return
	if ai.busy and not command in ["/取消", "/帮助", "/数据", "/天体"]:
		log_message("Physica", "请先 /取消 当前模型请求，再执行其他本地操作。")
		return
	match command:
		"/预演修改":
			var args = Router.parse_json(text.trim_prefix(command).strip_edges())
			if args is Dictionary: run_tool("propose_sandbox_edit", args)
			else: log_message("试放对比", "用法：/预演修改 {\"edits\":[{\"tool\":\"modify_property\",\"arguments\":{\"name\":\"太阳\",\"property\":\"volume_factor\",\"value\":0.1}}],\"target_name\":\"地球\",\"reference_name\":\"太阳\",\"duration_days\":365.25}")
		"/同框", "/瞄准":
			var labels := text.trim_prefix(command).strip_edges().split("|", false) if "|" in text else parts.slice(1)
			if labels.size() != 2:
				log_message("镜头", "用法：%s 地球 月球；名称带空格时用 | 分隔两个名字。" % command)
				return
			run_tool("focus_pair", {"first": labels[0].strip_edges(), "second": labels[1].strip_edges(), "mode": "frame" if command == "/同框" else "aim"})
		"/碰撞时间线", "/碰撞详情":
			if command == "/碰撞详情" and (parts.size() != 2 or not parts[1].trim_prefix("#").is_valid_int() or parts[1].trim_prefix("#").to_int() < 1):
				log_message("碰撞时间线", "用法：/碰撞详情 事件编号")
				return
			run_tool("get_collision_timeline", {"event_id": parts[1].trim_prefix("#").to_int()} if command == "/碰撞详情" else {})
		"/回看":
			if parts.size() != 3 or not parts[1].trim_prefix("#").is_valid_int() or not parts[2] in ["前","后"] or ai.busy or awaiting_key or not placement_draft.is_empty() or not sandbox_draft.is_empty():
				log_message("回看", "先取消正在进行的草案或请求。用法：/回看 事件编号 前（或 后）。")
				return
			open_collision_replay(parts[1].trim_prefix("#").to_int(), "before" if parts[2] == "前" else "after")
		"/返回现场":
			close_collision_replay()
		"/帮助":
			if solar_only:
				log_message("太阳系操作", "离线可用（配置模型后也可自然语言操作）。\n试放：在地球旁边试放一颗月球大小的天体，先算会不会撞；让它擦过／撞向／绕行。\n通用修改：配置模型后可说「先把太阳体积缩到 1/10，再比较地球接下来一年轨道」；也可 /预演修改 使用 JSON。/确认方案 才提交，/取消方案 放弃。\n/同框 地球 月球  ·  /瞄准 木星 地球。\n/碰撞时间线  ·  /碰撞详情 1  ·  /回看 1 前 或 后  ·  /返回现场。\n/地月 同屏看地球和月球  ·  /聚焦 月球 单独近看\n/天体 显示清单  ·  /移除 天体名\n/体积 太阳 1/10  ·  /半径 地球 6000（公里）\n默认保持密度，质量和引力同步变化；显式追加“保质量”可只改大小。\n/添加 添加测试天体  ·  /添加 卫星 试验卫星\n完整添加：/添加 行星 试验行星 3e-6 2 0 0 0 0 4.4\n按类别、名称、质量（太阳质量）、位置 XYZ（AU）、速度 XYZ（AU/年）；可追加半径（公里）。类别：恒星、行星、卫星、黑洞。\n/黑洞状态 [名称]：查看视界、最近天体和捕获记录。/黑洞演示：对比直落与绕行。\n/撞击演示：查看三天体碰撞演示及确认说明。\n/预演 地球 90 太阳：复制当前场景计算，不改现场。\n单击选中，双击或 F 聚焦。拖动旋转，Shift＋拖动、中键或双指滚动平移，滚轮或捏合缩放。H 或 /总览 回总览，Esc 先收聊天再退出跟随，暂停后 Alt＋拖动编辑位置。\n/暂停  /继续  /重置  /撤销  /速度 0.1–4（正常太阳系 1×：每现实秒推进 3 个模拟日）  /近轨 黄昏  /日缘  /解锁\n/图表 能量|速度|距离  /数据  /画质 节能|高|超高  /对照 5 0.00001\n/保存 名称  /载入 名称  /存档  /报告  /连接 完整地址 模型ID  /密钥  /清除密钥  /取消")
				return
			log_message("Physica", "离线本地命令（明确执行工具，不冒充模型）：\n/实验 轨道|三体|刚体|洛伦兹|双摆\n/暂停  /继续  /重置  /撤销  /速度 0.1–4  /重力 1.62\n/参数 rho 28  /添加  /数据  /图表 能量|速度|距离\n/画质 节能|高|超高  /聚焦 地球|土星|太阳  /近轨 [地球|黄昏|太阳]  /日缘  /总览  /跳过\n/对照 5 0.00001  /保存 名称  /载入 名称  /存档  /报告\n/连接 完整chat/completions地址 模型ID  /密钥  /清除密钥  /取消\n/工具 {\"name\":\"modify_property\",\"arguments\":{\"id\":0,\"property\":\"mass\",\"value\":2}}\n\n撤销：恢复最近 8 次实验改动前的现场（含载入）；不改磁盘文件，查询和镜头不占步数。\n右键旋转、中键平移、滚轮缩放；空格暂停、R重置、F11全屏；暂停后可点选并拖动物体。Enter聚焦聊天，Tab展开/收起，Esc退出输入或跳过镜头。所有控件只在底部此聊天框内。")
		"/实验":
			if solar_only:
				if parts.size() == 2 and parts[1] in ["太阳系", "sun", "轨道", "orbit"]:
					run_tool("create_experiment", {"mode": "orbit"})
				else:
					log_message("Physica", "此版只提供太阳系。使用 /实验 太阳系 重开，或 /总览 只重设视角。")
				return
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
		"/添加":
			if parts.size() == 1:
				add_test_body()
			elif solar_only:
				spawn_named_body(parts)
			else:
				log_message("Physica", "用法：/添加")
		"/天体":
			if solar_only: run_tool("list_objects", {})
		"/体积", "/半径":
			if solar_only: resize_named_body(parts)
		"/移除":
			if not solar_only: return
			if parts.size() > 1:
				run_tool("remove_object", solar_target(" ".join(parts.slice(1))))
			else:
				log_message("Physica", "用法：/移除 天体名或编号；可用 /撤销 恢复。")
		"/预演":
			if not solar_only: return
			if parts.size() != 4 or not parts[2].is_valid_float() or not is_finite(parts[2].to_float()):
				log_message("Physica", "用法：/预演 天体名 天数 参照天体名，例如 /预演 地球 90 太阳。")
			else:
				run_tool("preview_orbits", {"name": parts[1], "duration_days": parts[2].to_float(), "reference_name": parts[3]})
		"/黑洞状态":
			if solar_only: show_black_hole_status(" ".join(parts.slice(1)))
		"/黑洞演示":
			if not solar_only: return
			if parts.size() == 2 and parts[1] == "确认":
				start_impact_demo(true)
			else:
				log_message("黑洞演示", "一个未解析内部结构的质点从静止直落，一颗普通行星带切向速度绕行。输入 /黑洞演示 确认 才替换现场；/撤销 可恢复。不改磁盘存档。")
		"/撞击演示":
			if not solar_only: return
			if parts.size() == 2 and parts[1] == "确认":
				start_impact_demo()
			else:
				log_message("撞击演示", "这是三颗假想天体的接触实验：先看一次数值碎裂，再观察碎片是否撞上第三个天体。输入 /撞击演示 确认 才会替换当前现场；可立即用 /撤销 恢复原场景、相机和采样。不改磁盘存档。")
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
			if parts.size() == 2 and parts[1] == "太阳边缘" and (not solar_only or not solar_has_name(parts[1])):
				show_solar_limb()
			elif solar_only and parts.size() > 1:
				run_tool("focus_object", solar_target(" ".join(parts.slice(1))))
			elif parts.size() == 2:
				var id: int = parts[1].to_int() if parts[1].is_valid_int() else -1
				for i in sim.bodies.size():
					if sim.bodies[i].name == parts[1]: id = i
				run_tool("focus_object", {"id": id})
			else: log_message("Physica", "用法：/聚焦 天体名或编号，例如 /聚焦 月球。")
		"/地月":
			if solar_only and parts.size() == 1:
				show_earth_moon_view()
			else:
				log_message("镜头", "太阳系中输入 /地月（无需参数）可同屏观察地球和月球。")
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
			log_message("镜头", "已切换至总览。行星盘面按展示需要放大；位置与轨迹仍来自计算和采样。" if sim.mode == "orbit" else "已切换至总览目标。")
		"/解锁":
			lab.release_view()
			log_message("镜头", "已解除天体跟随。")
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

func start_impact_demo(black_hole := false) -> void:
	var title := "黑洞演示" if black_hole else "撞击演示"
	var model: Dictionary = sim.black_hole_demo_state() if black_hole else sim.impact_demo_state()
	var validation := Storage.validate(model)
	if not validation.is_empty():
		log_message(title, "演示初态未通过验证，未改现场。" + validation)
		return
	var before := capture_undo("start_black_hole_demo" if black_hole else "start_impact_demo")
	var prior_scale: float = impact_demo_previous_scale if impact_demo_previous_scale > 0.0 else sim.time_scale
	retire_live_chart()
	sim.restore(model)
	# Only the historical impact fixture uses its separate clock. The black-hole
	# comparison uses normal solar playback; undo restores the previous clock.
	impact_demo_previous_scale = -1.0 if black_hole else prior_scale
	if black_hole: sim.time_scale = prior_scale
	Engine.time_scale = sim.time_scale
	lab.setup()
	lab.freeze_rigids(sim.paused)
	selected_id = -1
	sample_clock = 0.0
	reset_solar_notices()
	chart.queue_redraw()
	var low := Simulation.vector(sim.bodies[0].p)
	var high := low
	for body in sim.bodies:
		var position := Simulation.vector(body.p)
		low = low.min(position)
		high = high.max(position)
	# Reserve room to the right for the known starting drift of the three-body demo.
	var center := (low + high) * 0.5
	center.x = lerpf(low.x, high.x, 0.67)
	var width := maxf(0.005, low.distance_to(high) * 1.8)
	if not lab.impact_demo_view([center.x, center.y, center.z], width, 0.25): lab.overview()
	commit_undo(before)
	if black_hole:
		log_message(title,"10 太阳质量的黑洞。直落质点从 1 AU 处静止释放（仅测试中心跨越视界，不是完整地球），绕行行星从 1.5 AU 处获得切向速度；此后完全由积分决定。/黑洞状态 查询真实中心距与视界，/撤销 返回原现场。普通有限半径天体还会发生近似潮汐解体，碎流不等于已吞入。")
		return
	log_message("撞击演示", "已开始三颗假想天体的演示（%s× 慢动作），不是现实天体或实际天文预测。爆闪、喷流和余光是画面表现；只有数值积分中的碎片撞上下一目标，才会产生继发事件。Esc 收起聊天可完整看画面，/撤销 返回演示前的现场。" % solar_scalar(sim.time_scale))

# Read-only measurements, never predicted captures or decorative disc extents.
func show_black_hole_status(label: String) -> void:
	var holes: Array = []
	for b in sim.bodies:
		if b.kind == "black_hole" and (label.is_empty() or b.name == label): holes.append(b)
	if holes.size() != 1:
		var names := PackedStringArray()
		for b in holes: names.append(b.name)
		log_message("黑洞状态","当前没有符合名称的黑洞。/黑洞演示 可查看演示说明。" if holes.is_empty() else "请选择名称：/黑洞状态 天体名。可选："+"、".join(names))
		return
	var hole: Dictionary = holes[0]
	var rs := Simulation.schwarzschild_radius_au(hole.m)
	var lines := PackedStringArray(["%s：质量 %s M☉，视界半径 %s km。亮盘是示意，不是吞并边界。"%[hole.name,solar_scalar(hole.m),solar_scalar(rs*Router.AU_KM)]])
	var closest: Dictionary = {}
	var r := INF
	for b in sim.bodies:
		if b.uid == hole.uid: continue
		var d := Simulation.distance64(b.p,hole.p)
		if d < r:
			r = d
			closest = b
	if not closest.is_empty():
		var limit := rs + (Simulation.schwarzschild_radius_au(closest.m) if closest.kind == "black_hole" else 0.0)
		lines.append("距它最近的是%s：中心距 %s AU，约为捕获阈值的 %s 倍。"%[closest.name,solar_scalar(r),solar_scalar(r/limit)])
		var tide := Simulation.tidal_radius_au(hole,closest)
		if tide>rs: lines.append("该天体的估计潮汐解体半径 %s AU；进入可碎裂，不等于捕获。"%solar_scalar(tide))
	var captures := 0
	var disruptions := 0
	for e in sim.events:
		if e.get("cause")=="tidal_disruption" and int(e.get("source_uid",-1))==int(hole.uid): disruptions+=1
		if e.type == "capture" and e.survivor_uid == hole.uid: captures += 1
	lines.append("现存最近 %d 条事件中，这个黑洞有 %d 次捕获、%d 次潮汐解体。%s"%[sim.events.size(),captures,disruptions,"当前碰撞/捕获已关闭。" if sim.collision_mode!="merge" else ("当前已暂停。" if sim.paused else "在轨不等于必然坠入。")])
	log_message("黑洞状态","\n".join(lines))

func show_earth_moon_view() -> void:
	if lab.earth_moon_view():
		log_message("镜头", "已切换到地月同屏，跟随两者取景，不改变仿真。/聚焦 月球 可切换为单独观察。")
	else:
		log_message("镜头", "当前场景没有可同屏观察的地球和月球。")

func try_earth_moon_phrase(text: String) -> bool:
	# Only exact camera phrases are local; questions and compound requests still follow the normal path.
	var phrase := text.trim_suffix("。").trim_suffix("！").trim_suffix("!").strip_edges()
	if not phrase in EARTH_MOON_PHRASES: return false
	show_earth_moon_view()
	return true

func solar_has_name(label: String) -> bool:
	for body in sim.bodies:
		if str(body.name).nocasecmp_to(label) == 0: return true
	return false

func solar_target(name_or_index: String) -> Dictionary:
	if solar_has_name(name_or_index): return {"name": name_or_index}
	var index := name_or_index.trim_prefix("#")
	return {"id": index.to_int()} if index.is_valid_int() else {"name": name_or_index}

# Exact local size commands accept decimal, fraction and percentage forms.
static func solar_quantity(raw: String) -> float:
	var value := raw.replace("－", "-").replace("−", "-").replace("％", "%")
	var percent := value.ends_with("%")
	if percent: value = value.trim_suffix("%")
	var parts := value.split("/")
	if parts.size() > 2 or not parts[0].is_valid_float(): return NAN
	var number := parts[0].to_float()
	if parts.size() == 2:
		if not parts[1].is_valid_float(): return NAN
		var denominator := parts[1].to_float()
		if not is_finite(denominator) or denominator == 0.0: return NAN
		number /= denominator
	return number * 0.01 if percent else number

func try_solar_size_phrase(text: String) -> bool:
	var phrase := solar_size_phrase.search(text)
	if phrase == null: return false
	var volume := phrase.get_string(2) == "体积"
	var unit := phrase.get_string(4)
	if (volume and not unit in ["", "倍"]) or (not volume and not unit in ["公里", "千米", "km"]): return false
	var parts := PackedStringArray(["/体积" if volume else "/半径", phrase.get_string(1).strip_edges(), phrase.get_string(3)])
	resize_named_body(parts)
	return true

func resize_named_body(parts: PackedStringArray) -> void:
	var volume := parts[0] == "/体积"
	var keep_mass := parts.size() > 3 and parts[-1] == "保质量"
	var end := parts.size() - (1 if keep_mass else 0)
	var value := solar_quantity(parts[end - 1]) if end >= 3 else NAN
	if not is_finite(value) or value <= 0.0 or (not volume and (parts[end - 1].contains("%") or parts[end - 1].contains("％"))):
		log_message("Physica", "用法：/体积 天体名 正数倍（如 /体积 太阳 1/10）" if volume else "用法：/半径 天体名 公里数（如 /半径 地球 6000）")
		return
	var args := solar_target(" ".join(parts.slice(1, end - 1)))
	args["property"] = "volume_factor" if volume else "radius_km"
	args["value"] = value
	if keep_mass: args["mass_policy"] = "constant_mass"
	run_tool("modify_property", args)

func spawn_named_body(parts: PackedStringArray) -> void:
	if not parts.size() in [3, 10, 11]:
		log_message("Physica", "用法：/添加 类别 名称，或 /添加 类别 名称 质量 x y z vx vy vz [半径公里]。类别：恒星、行星、卫星、黑洞。质量用太阳质量，位置用 AU，速度用 AU/年，名称不含空格。仅输入 /添加 可放入测试天体。")
		return
	var args := {"kind": SOLAR_KINDS.get(parts[1], parts[1].to_lower()), "name": parts[2]}
	if parts.size() == 3:
		args.merge(default_solar_spawn())
		run_tool("spawn_object", args)
		return
	var values: Array[float] = []
	for i in range(3, parts.size()):
		if not parts[i].is_valid_float() or not is_finite(parts[i].to_float()):
			log_message("Physica", "质量、坐标、速度和半径需使用有限数值（支持 3e-6 这样的写法）。")
			return
		values.append(parts[i].to_float())
	args.merge({"mass": values[0], "position": [values[1], values[2], values[3]], "velocity": [values[4], values[5], values[6]]})
	if values.size() == 8: args["radius_km"] = values[7]
	run_tool("spawn_object", args)

func default_solar_spawn() -> Dictionary:
	var primary: Dictionary = sim.bodies[0]
	for body in sim.bodies:
		if body.m > primary.m: primary = body
	var distance: float = 2.0 + sim.bodies.size() * 0.12
	return {"position": [primary.p[0] + distance, primary.p[1], primary.p[2]],
		"velocity": [primary.v[0], primary.v[1], primary.v[2] + sqrt(sim.g_constant * primary.m / distance)]}

static func valid_save_name(text: String) -> bool:
	var regex = RegEx.new()
	regex.compile("^[A-Za-z0-9_\\-\\x{4e00}-\\x{9fff}]{1,48}$")
	return regex.search(text) != null

func add_test_body() -> void:
	var args: Dictionary
	if sim.mode == "rigid":
		args = {"position": [0.0, 6.0 + lab.rigids.size() * 0.25, 1.0], "velocity": [0.5, 0.0, 0.0], "mass": 1.0, "radius": 0.3}
	elif solar_only:
		args = default_solar_spawn()
		args.merge({"mass": 1e-6, "radius": 0.05})
	else:
		var r: float = 2.0 + sim.bodies.size() * 0.12
		args = {"position": [r, 0.0, 0.0], "velocity": [0.0, 0.0, sqrt(sim.g_constant / r)], "mass": 1e-6, "radius": 0.05}
	run_tool("spawn_object", args)

func distance_label(mode: String, current_names: bool = true) -> String:
	if mode == "orbit" and current_names and sim.bodies.size() > 1:
		return "%s–%s 间距" % [sim.bodies[0].name, sim.bodies[1].name]
	return {"orbit": "前两天体间距", "three_body": "天体 0–1 距离", "lorenz": "双轨迹分离", "double_pendulum": "两摆端分离", "rigid": "刚体 0–1 距离"}.get(mode, "距离")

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
	var label: String = {"energy": "Lorenz x(t)" if sim.mode == "lorenz" else "机械能", "speed": "最大速度", "distance": distance_label(sim.mode, false)}[metric]
	log_message("实时图表 · " + label, "%s  ·  %s\n随实际采样更新；切换实验或图表时收起旧曲线。" % [TITLES[sim.mode], sim.units()])
	chart_embedded = true
	chart_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	chart.queue_redraw()
	live_chart_paragraph = transcript.get_paragraph_count() - 1
	transcript.add_image(chart_viewport.get_texture(), int(clampf(maxf(chat_panel.size.x, chat_panel.custom_minimum_size.x) - 78.0, 1.0, 720.0)), 150)
	transcript.add_text("\n\n")

func _physics_process(dt: float) -> void:
	if not ready_done or sim.paused or replay_source != null or not placement_draft.is_empty() or not sandbox_draft.is_empty():
		return
	# Godot already applied Engine.time_scale. Keep preview solvers in physical
	# units and preserve the staged impact demo's separately calibrated playback.
	var model_dt := dt
	if solar_only and sim.mode == "orbit" and impact_demo_previous_scale <= 0.0:
		model_dt *= SOLAR_YEARS_PER_SECOND
	sim.step(model_dt)
	lab.capture_rigids()
	lab.update_visuals()
	if solar_only:
		selected_id = lab.selected_id  # Lab remaps the camera and selection by stable UID.
		publish_solar_notices()
		if sim.paused: return   # A guarded step cannot be recorded as a normal sample.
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

func reset_solar_notices() -> void:
	if not solar_only: return
	last_solar_event_id = 0 if sim.events.is_empty() else int(sim.events[-1].event_id)
	last_solar_step_issue = sim.step_issue

func solar_impact_line(event: Dictionary) -> String:
	if event.get("cause")=="tidal_disruption":
		return "#%d · %s 被 %s 潮汐撕裂，生成两个有质量的碎流团；没有把原体质量直接算作吞入。"%[int(event.event_id),event.removed,event.source_name]
	var note: String = {"capture": "%s 捕获 %s", "fragment": "%s 与 %s 碰撞并碎裂", "merge": "%s 与 %s 碰撞并合并"}.get(event.type, "%s 与 %s 发生接触")
	var parents := PackedStringArray()
	for id in event.get("parent_event_ids", []): parents.append("#%d" % int(id))
	var chain := " · 第 %d 级继发：来自 %s 的碎片" % [int(event.get("generation", 1)), "、".join(parents)] if not parents.is_empty() else ""
	var count: int = event.get("fragment_uids", []).size()
	var ejecta := " · 生成 %d 个带质量的残骸团" % count if count > 0 else ""
	if event.type == "capture" and event.get("measurement") is Dictionary:
		var t: Dictionary = event.measurement
		ejecta = " · 吞入 %s M☉，黑洞现为 %s M☉" % [solar_scalar(t.mass_b_before),String.num_scientific(float(event.mass_after)) if float(event.mass_after) < 1e-4 else String.num(float(event.mass_after),12)]
	return "#%d · %s%s%s\n仿真累计 %s 年" % [int(event.event_id), note % [event.survivor, event.removed], chain, ejecta, solar_scalar(event.time)]

func publish_solar_notices() -> void:
	var entries := PackedStringArray()
	for event in sim.events:
		var event_id: int = event.event_id
		if event_id <= last_solar_event_id: continue
		last_solar_event_id = event_id
		entries.append(solar_impact_line(event))
	if not entries.is_empty(): log_message("仿真事件", "\n".join(entries))
	var issue: String = sim.step_issue
	if not issue.is_empty() and issue != last_solar_step_issue:
		log_message("仿真已暂停", issue)
	last_solar_step_issue = issue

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
	if solar_only: state += "|draft=%s|compare=%s|replay=%s|pair=%s" % [not placement_draft.is_empty(), not sandbox_draft.is_empty(), replay_source != null, lab.pair_mode]
	if solar_only: state += "|%d|%s|%s|%d" % [lab.focus_id, lab.overview_composed, lab.earth_moon_composed, sim.topology_revision]
	var lunar_hint: String = lab.lunar_view_hint() if solar_only else ""
	state += "|moon=" + lunar_hint
	if state == previous_action_state: return
	previous_action_state = state
	var can_frame_moon: bool = not lunar_hint.is_empty() and not awaiting_key and not ai.busy and replay_source == null and placement_draft.is_empty() and sandbox_draft.is_empty()
	connection_hint.mouse_filter = Control.MOUSE_FILTER_STOP if can_frame_moon else Control.MOUSE_FILTER_IGNORE
	connection_hint.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if can_frame_moon else Control.CURSOR_ARROW
	connection_hint.tooltip_text = "点击同时观察地球与月球" if can_frame_moon else ""
	settings_button.disabled = ai.busy or awaiting_key
	connection_hint.text = "密钥输入" if awaiting_key else ("等待模型" if ai.busy else ("模型已配置" if not ai.endpoint.is_empty() and not ai.model.is_empty() else "本地模式"))
	if arrival and not awaiting_key and not ai.busy:
		connection_hint.text = "Esc 跳过入场"
	if solar_only and not awaiting_key and not ai.busy:
		var mode_hint := "地月同屏" if lab.earth_moon_composed else ("总览" if lab.overview_composed else "自由观察")
		if lab.focus_id >= 0 and lab.focus_id < sim.bodies.size(): mode_hint = "跟随 " + str(sim.bodies[lab.focus_id].name)
		connection_hint.text = mode_hint + " · H 总览"
		if not lunar_hint.is_empty(): connection_hint.text = lunar_hint + " · /地月"
	if not placement_draft.is_empty(): connection_hint.text = "待确认试放 · 现场定格"
	actions.clear()
	if replay_source != null:
		connection_hint.text = "历史回看 · 只读"
		add_chat_link("返回现场", "/返回现场")
		return
	if not sandbox_draft.is_empty():
		connection_hint.text = "待确认方案 · 现场定格"
		if not ai.busy and not awaiting_key:
			add_chat_link("确认方案", "/确认方案")
			add_chat_link("取消方案", "/取消方案")
			return
	if not placement_draft.is_empty() and not ai.busy and not awaiting_key:
		add_chat_link("确认放置", "/确认放置")
		add_chat_link("取消方案", "/取消方案")
		return
	if awaiting_key:
		actions.add_text("密钥仅用于本次运行。Esc 取消输入。")
		return
	if ai.busy:
		add_chat_link("取消等待", "/取消")
	else:
		add_chat_link("继续仿真" if sim.paused else "暂停仿真", "/继续" if sim.paused else "/暂停")
		if solar_only:
			add_chat_link("天体清单", "/天体")
			if not lunar_hint.is_empty(): add_chat_link("地月同框", "/地月")
			if not sim.events.is_empty(): add_chat_link("碰撞时间线", "/碰撞时间线")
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

func _on_lunar_hint_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		if solar_only and not awaiting_key and not ai.busy and replay_source == null and placement_draft.is_empty() and sandbox_draft.is_empty() and not lab.lunar_view_hint().is_empty():
			connection_hint.accept_event()
			local_command("/地月")

func _on_chat_action(command) -> void:
	if command in ["/确认放置","/取消方案"] and not ai.busy and not awaiting_key:
		submit_chat(command)
		return
	if awaiting_key or not command in ["/地月", "/碰撞时间线", "/继续", "/暂停", "/天体", "/图表 距离", "/数据", "/帮助", "/取消", "/撤销"]: return
	local_command(command)
	last_message_ms = Time.get_ticks_msec()

func _input(event: InputEvent) -> void:
	if not ready_done or not event is InputEventKey or not event.pressed or event.echo: return
	if settings_form != null:
		if event.keycode == KEY_ESCAPE:
			close_api_settings()
			get_viewport().set_input_as_handled()
		return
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
		elif solar_only:
			if not transcript.visible and not prompt_box.has_focus(): lab.release_view()
		else:
			lab.skip_flight()
		prompt_box.release_focus()
		transcript.hide()
		chat_pinned = false
		get_viewport().set_input_as_handled()

func _unhandled_key_input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo: return
	if prompt_box.has_focus() or settings_form != null:
		return
	match event.keycode:
		KEY_ENTER, KEY_KP_ENTER: prompt_box.grab_focus()
		KEY_SPACE: run_tool("set_paused", {"paused": not sim.paused}, false)
		KEY_R: run_tool("create_experiment", {"mode": sim.mode}, false)
		KEY_H:
			if solar_only: lab.overview()
		KEY_F:
			if solar_only and selected_id >= 0: lab.focus_body(selected_id)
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
	if settings_form == null: transcript.show()
	last_message_ms = Time.get_ticks_msec()

func persist_api_endpoint(endpoint: String, model_id: String) -> Error:
	var cfg := ConfigFile.new()
	cfg.set_value("api", "endpoint", endpoint)
	cfg.set_value("api", "model", model_id)
	return cfg.save(data_directory.path_join("settings.cfg"))

func save_settings() -> void:
	persist_api_endpoint(ai.endpoint, ai.model)

func load_settings() -> void:
	var cfg = ConfigFile.new()
	if cfg.load(data_directory.path_join("settings.cfg")) == OK:
		ai.endpoint = cfg.get_value("api", "endpoint", "")
		ai.model = cfg.get_value("api", "model", "")

func save_experiment(path: String) -> Dictionary:
	lab.capture_rigids()
	var data: Dictionary = sim.snapshot()
	if solar_only and impact_demo_previous_scale > 0.0:
		data["impact_demo_previous_scale"] = impact_demo_previous_scale
	var err = Storage.write_json(path, data)
	return {"ok": err == OK, "path": path, "error_code": err}

func load_experiment(path: String) -> Dictionary:
	if ai.busy:
		return Router.fail("模型请求期间请先取消，再载入存档")
	var result = Storage.read_experiment(path)
	if not result.ok: return result
	if solar_only and result.data.mode != "orbit":
		return Router.fail("此版仅载入太阳系存档；旧实验文件未删除，可用旧版本打开。")
	if result.data.has("impact_demo_previous_scale") and not Router.number(result.data.impact_demo_previous_scale, 0.1, 4.0):
		return Router.fail("撞击演示播放倍率无效")
	var before: Dictionary = capture_undo("load_experiment")
	create_experiment(result.data.mode)
	sim.restore(result.data)
	if solar_only: impact_demo_previous_scale = result.data.get("impact_demo_previous_scale", -1.0)
	reset_solar_notices()
	Engine.time_scale = sim.time_scale
	if sim.mode == "rigid": lab.restore_rigids(sim.rigid_state.duplicate(true))
	else: lab.rebuild_visuals()
	if solar_only: lab.overview()
	lab.freeze_rigids(sim.paused)
	sample_clock = 0.0
	chart.queue_redraw()
	commit_undo(before)
	return {"ok": true, "path": path}

func write_report() -> Dictionary:
	lab.capture_rigids()
	return Storage.report(sim, data_directory.path_join("reports"), router.audit)

# Planned additions are distinct from the live solar system. While reviewing a draft
# the integration clock (but not the camera, controls or networking) is held.
func placement_intent(text: String) -> bool:
	var t := "".join(text.to_lower().split(" ",false)).replace("\t","").replace("\n","").replace("　","")
	for marker in ["先别执行","先不执行","别执行","不要执行","暂不执行","不要操作","先别改","先不改","别真的","不要修改","别修改","先问","先试","只看看","看一看","dryrun","don'texecute","donotexecute","比较", "对比", "试验一下", "先把", "改了会怎样", "不真的改", "试放", "试着放", "预演", "预览", "草案", "先算", "先模拟", "会不会撞", "会撞上", "假如", "假设", "如果加", "先看看", "先看下", "先别加", "先不要加", "先不加", "先不放", "不要直接", "preview", "propos", "whatif"]:
		if t.contains(marker): return true
	if (t.contains("看看") or t.contains("会怎样") or t.contains("会如何") or t.contains("会怎么样")) and (t.contains("后") or t.contains("改") or t.contains("缩") or t.contains("增") or t.contains("删")): return true
	return t.contains("月球大小") or t.contains("月球那么大") or not placement_draft.is_empty() or not sandbox_draft.is_empty()

func propose_placement(args: Dictionary) -> Dictionary:
	if replay_source != null or not sandbox_draft.is_empty(): return Router.fail("先返回现场或取消通用方案，再试放标准卫星。")
	if not solar_only or sim.mode != "orbit": return Router.fail("仅太阳系支持试放。")
	if args.has("target_uid") and args.has("target_name"): return Router.fail("请选择 target_uid 或 target_name，不要同时指定。")
	var id := -1
	if args.has("target_uid"): id = Router.solar_index(sim.bodies, {"uid":args.target_uid})
	elif args.has("target_name"): id = Router.solar_index(sim.bodies, {"name":args.target_name})
	elif not placement_draft.is_empty(): id = Router.solar_index(sim.bodies, {"uid":placement_draft.target_uid})
	elif selected_id >= 0 and selected_id < sim.bodies.size(): id = selected_id
	if id < 0: return Router.fail("请点选一个目标天体，或明说「在地球旁边试放」。")
	var mode = args.get("mode","orbit")
	var label = args.get("name", placement_draft.get("name","试放卫星"))
	var days = args.get("duration_days",3.0)
	if not mode is String or not mode in ["impact","flyby","orbit"] or not Router.number(days,0.01,30) or not Router.usable_name(label): return Router.fail("试放支持绕行、擦过或撞向；时长 0.01–30 天，名称须唯一。")
	if not args.has("name") and placement_draft.is_empty():
		var suffix := 2
		while Router.lookup_name(sim.bodies,label) != -1:
			label = "试放卫星%d" % suffix
			suffix += 1
	var target: Dictionary = sim.bodies[id]
	var draft: Dictionary = PlacementPreview.build(sim, int(target.uid), mode, label, float(days))
	if not draft.get("ok", false): return draft
	if placement_draft.is_empty(): placement_view = lab.capture_view()
	placement_draft = draft
	placement_draft["name"] = label
	placement_draft["target_uid"] = int(target.uid)
	placement_draft["mode"] = mode
	placement_stamp = placement_signature()
	if not PlacementVisual.show_preview(lab, draft):
		discard_placement()
		return Router.fail("可绘制的真实轨迹采样不足，本次不产生可确认方案；请更换方向或时长。")
	previous_action_state = ""
	refresh_chat_actions()
	return {"ok":true, "pending_confirmation":true, "target":target.name, "candidate":label, "mode":mode, "target_hit":draft.target_hit, "elapsed_days":draft.elapsed_days, "requested_days":days, "complete":draft.complete, "summary":draft.summary, "stop_reason":draft.get("stop_reason",""), "sample_count":draft.path.size()}

func placement_signature() -> Array:
	# Avoid hash collisions or stale selection index; draft is bounded to 64 bodies.
	return [sim.mode,sim.time,sim.g_constant,sim.softening,sim.collision_mode,sim.topology_revision,sim.bodies.duplicate(true)]

func discard_placement() -> void:
	PlacementVisual.clear(lab)
	placement_draft = {}
	placement_stamp = []
	if not placement_view.is_empty():
		lab.restore_view(placement_view)
		placement_view = {}
	previous_action_state = ""

func commit_placement() -> Dictionary:
	if placement_draft.is_empty(): return Router.fail("没有待确认的试放方案。")
	if placement_stamp != placement_signature():
		discard_placement()
		return Router.fail("现场已改变，旧方案已取消；请重新预演。")
	var args: Dictionary = placement_draft.spawn_args.duplicate(true)
	var retry := {"target_uid":placement_draft.target_uid,"mode":placement_draft.mode,"duration_days":placement_draft.requested_days,"name":placement_draft.name}
	discard_placement()
	var result: Dictionary = run_tool("spawn_object", args, false)
	if result.get("ok",false) and not undo_stack.is_empty():
		last_placement_args = retry
		last_placement_undo = undo_stack.back()
	return result

func handle_placement_control(text: String) -> bool:
	var t := text.strip_edges().trim_suffix("。").trim_suffix("！").trim_suffix("!").strip_edges()
	var confirm := t in ["就这样","确认放置","按这个放","应用方案","/确认放置"]
	var cancel := t in ["取消方案","取消试放","不放了","算了","/取消方案"]
	var retry := t in ["回到放置前重试","回到撞前重试","重新试放","/重试放置"]
	if not (confirm or cancel or retry): return false
	if ai.busy:
		log_message("试放", "请先 /取消 模型等待，或等回复结束，再确认、重试或取消方案。")
		return true
	if retry:
		if not placement_draft.is_empty() or last_placement_undo.is_empty() or undo_stack.is_empty() or not is_same(last_placement_undo,undo_stack.back()):
			log_message("试放","只有最近一次编辑仍是这次放置时，才能回到放置前重试。")
		else:
			var undone: Dictionary = undo_last()
			if undone.ok: run_tool("propose_placement",last_placement_args.duplicate(true))
			else: log_message("试放",str(undone.error))
		return true
	if placement_draft.is_empty():
		log_message("试放","没有待确认的方案；现场未改变。")
	elif cancel:
		discard_placement()
		log_message("试放","已取消方案；没有添加天体，恢复预演前的运行或暂停状态。")
	else:
		var response := commit_placement()
		if response.get("ok",false):
			log_message("已确认放置","%s 已加入真实仿真。说「回到放置前重试」可以换个方向再比较。" % response.name)
		else: log_message("未放置",str(response.error))
	return true

func try_local_placement(text: String) -> bool:
	var t := text.strip_edges().replace(" ","")
	var retry := not placement_draft.is_empty()
	var has_size := t.contains("月球大小") or t.contains("月球那么大") or t.contains("月球一样大") or t.contains("卫星")
	var basic := t.begins_with("/试放") or t.contains("试放")
	if not basic and not (retry or (has_size and (t.contains("加") or t.contains("放")))): return false
	var mode := "orbit"
	if t.contains("擦过") or t.contains("掠过") or t.contains("绕开") or t.contains("避开") or t.contains("不撞"):
		mode = "flyby"
	elif t.contains("撞向") or t.contains("撞击") or t.contains("朝它撞") or t.contains("直接撞") or t.contains("对准") or t.contains("正面撞"):
		mode = "impact"
	elif retry and not basic and not t.contains("绕") and not has_size:
		return false
	var a := {"mode":mode}
	for body in sim.bodies:
		var label: String = body.name
		var target_text := t.replace("月球大小","").replace("月球那么大","").replace("月球一样大","")
		if target_text.contains(label):
			if a.has("target_name"):
				log_message("本地试放","请一次指定一个参考天体。")
				return true
			a["target_name"] = label
	if not t.begins_with("/试放") and (t.contains("千米") or t.contains("公里") or t.contains("倍") or t.contains("质量") or t.contains("半径") or t.contains("天后") or t.contains("太阳大小") or t.contains("木星大小")):
		log_message("本地试放","离线试放仅支持月球大小与质量的标准天体，不能猜测额外数值。没有改动或确认。")
		return true
	var out: Dictionary = router.execute("propose_placement",a)
	log_message("本地试放 · 未调用模型",summarize(out,"propose_placement"))
	return true

# The model can propose but does not receive a commit or time-travel tool.
func propose_sandbox_edit(args: Dictionary) -> Dictionary:
	if replay_source != null or not placement_draft.is_empty():
		return Router.fail("先返回现场或取消标准试放，再创建修改对比。")
	var draft := SandboxTransaction.build(sim, args)
	if not draft.get("ok", false): return draft
	if sandbox_draft.is_empty(): sandbox_view = lab.capture_view()
	sandbox_draft = draft
	var message: Dictionary = draft.public.duplicate(true)
	var rendered := SandboxComparisonVisual.show_paths(lab, draft)
	message["rendered_paths"] = rendered
	message["message"] = str(draft.summary) + ("\n蓝色虚线：原场景；橙色实线：编辑后。只画实际采样。" if rendered else "\n有效轨迹不足，未绘制对比线。")
	message["message"] += "\n现场定格。输入 /确认方案 可应用当下的编辑，不快进；/取消方案 不改现场。"
	return message

func discard_sandbox_edit() -> void:
	SandboxComparisonVisual.clear(lab)
	sandbox_draft = {}
	if not sandbox_view.is_empty(): lab.restore_view(sandbox_view)
	sandbox_view = {}

func confirm_sandbox_edit() -> Dictionary:
	if sandbox_draft.is_empty(): return Router.fail("没有待确认的修改方案。")
	if ai.busy or awaiting_key or replay_source != null:
		return Router.fail("请先结束等待，或返回现场。")
	if not SandboxTransaction.is_current(sim, sandbox_draft):
		discard_sandbox_edit()
		return Router.fail("现场已改变，方案已失效；请重新预演。")
	var edited: Dictionary = sandbox_draft.edited_snapshot
	var changes: int = sandbox_draft.edits.size()
	var elapsed: float = sim.time
	var retained_events: Array = sim.collision_frames.duplicate()
	discard_sandbox_edit()
	var before := capture_undo("apply_sandbox_proposal")
	var chosen_uid := int(sim.bodies[selected_id].uid) if selected_id >= 0 and selected_id < sim.bodies.size() else -1
	# Keep the runtime timeline independent from the Storage snapshot.
	sim.restore(edited)
	sim.softening = before.softening
	sim.collision_frames = retained_events
	# Visual UID migration and teleport trail clearing are the same as direct edits.
	refresh_celestial_after_edit()
	selected_id = Router.solar_index(sim.bodies, {"uid": chosen_uid}) if chosen_uid >= 0 else -1
	lab.selected_id = selected_id
	sample_clock = 0.0
	chart.queue_redraw()
	reset_solar_notices()
	commit_undo(before)
	return {"ok": true, "edits_count": changes, "model_time": elapsed}

func handle_workbench_control(text: String) -> bool:
	var phrase := text.strip_edges().trim_suffix("。").trim_suffix("！").trim_suffix("!").strip_edges()
	var controls := ["/确认方案","确认方案","就这样","应用方案","/取消方案","取消方案","取消试放","算了"]
	if not phrase in controls or (sandbox_draft.is_empty() and not phrase in ["/确认方案","确认方案"]): return false
	if ai.busy or awaiting_key:
		log_message("试放对比","请先 /取消 模型等待，或等回复结束。")
		return true
	if sandbox_draft.is_empty():
		log_message("试放对比","没有待确认的修改方案。")
	elif phrase in ["/取消方案","取消方案","取消试放","算了"]:
		discard_sandbox_edit()
		log_message("试放对比","已取消。模拟状态和运行/暂停状态都保持原样。")
	else:
		var result := confirm_sandbox_edit()
		log_message("试放对比","已原子应用 %d 步编辑，仿真时刻未前进。可用 /撤销 一次撤回。" % result.edits_count if result.ok else result.error)
	return true

func try_exact_solar_comparison(text: String) -> bool:
	# Standalone documented example; don't pretend this is natural-language AI.
	var t := text.replace(" ", "").trim_suffix("。").trim_suffix("！")
	if not t in ["把太阳缩成原体积的十分之一，先别执行，让我看看一年后地球会怎样", "把太阳缩成原体积的十分之一，先别执行，让我看看一年后地球会怎样。", "先把太阳体积缩到1/10，再比较地球接下来一年轨道","先把太阳体积缩到1/10再比较地球接下来一年轨道","先把太阳体积缩到1/10，比较地球未来一年轨道"]: return false
	run_tool("propose_sandbox_edit", {"edits":[{"tool":"modify_property","arguments":{"name":"太阳","property":"volume_factor","value":0.1}}], "target_name":"地球", "reference_name":"太阳", "duration_days":365.25})
	return true

func focus_solar_pair(a: Dictionary) -> Dictionary:
	if sim.mode != "orbit" or not a.first is String or not a.second is String: return Router.fail("请输入两个当前存在的天体名称或列表编号。")
	var first := Router.solar_index(sim.bodies, solar_target(a.first))
	var second := Router.solar_index(sim.bodies, solar_target(a.second))
	var mode = a.get("mode","frame")
	if mini(first,second) < 0 or first == second or not mode in ["frame","aim"]:
		return Router.fail("请选择两个不同的现有天体，且模式是 frame 或 aim。")
	if not lab.focus_pair_uids(int(sim.bodies[first].uid), int(sim.bodies[second].uid), mode):
		return Router.fail("这两个天体暂时无法构成相机视角。")
	return {"ok":true, "message": ("%s 与 %s 同框。" if mode == "frame" else "跟随 %s，瞄准 %s。") % [sim.bodies[first].name,sim.bodies[second].name]}

func collision_timeline(a: Dictionary) -> Dictionary:
	var id = a.get("event_id",0)
	if not Router.number(id,0,9007199254740991.0) or floor(float(id)) != float(id): return Router.fail("事件编号应为非负整数。")
	return {"ok":true, "message":Timeline.describe(replay_source if replay_source != null else sim, int(id))}

func open_collision_replay(id: int, side: String) -> void:
	var live = replay_source if replay_source != null else sim
	var frame := Timeline.frame(live, id, side)
	if not frame.ok:
		log_message("回看", str(frame.error))
		return
	if replay_source == null:
		replay_presentation = capture_undo("inspect_history")
		replay_source = live
		retire_live_chart()
	# Inspect a detached exact event snapshot; never advance or rewrite it.
	sim = Simulation.new()
	sim.restore(frame.state)
	sim.softening = frame.softening
	sim.paused = true
	lab.sim = sim
	Engine.time_scale = 1.0
	lab.setup()
	lab.update_visuals()
	selected_id = -1
	for event in live.events:
		if int(event.event_id) != id: continue
		var center: Array = event.get("contact_position", event.get("position", []))
		if center.size() == 3:
			var radii: Array = frame.state.bodies
			var near_radius := 0.0
			for b in radii:
				if int(b.uid) in [int(event.get("survivor_uid",-1)),int(event.get("removed_uid",-1))]:
					near_radius = maxf(near_radius, float(b.get("physical_radius",0.0)))
			lab.impact_demo_view(center, maxf(0.003, near_radius * 30.0), 0.16)
			lab.skip_flight()
		break
	chart.queue_redraw()
	log_message("回看", "碰撞 #%d %s，t = %.8f 模拟天。这是实际快照，不是动画重演。/返回现场 继续原实验。" % [id, "接触前侧" if side=="before" else "接触后侧", sim.time * 365.25])

func close_collision_replay() -> void:
	if replay_source == null:
		log_message("回看","你已在现场。")
		return
	sim = replay_source
	replay_source = null
	Engine.time_scale = sim.time_scale
	lab.sim = sim
	lab.setup()
	lab.update_visuals()
	var saved := replay_presentation
	replay_presentation = {}
	lab.paths.clear()
	var colors: Array = []
	for line in saved.paths:
		colors.append(lab.trail_color(lab.paths.size()))
		lab.paths.append(Array(line))
	lab.tick = saved.tick
	lab.trail_node.mesh = lab.ribbon_mesh(lab.paths, colors)
	lab.restore_view(saved.view)
	selected_id = saved.selected
	lab.selected_id = selected_id
	chart.metric = saved.chart
	if saved.embedded: show_live_chart("energy" if saved.chart == "signal" else saved.chart)
	chart.queue_redraw()
	log_message("回看", "已返回原现场；没有改写仿真、记录或撤销栈。")
