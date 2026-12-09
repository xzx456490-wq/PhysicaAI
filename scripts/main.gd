extends Control
## 沉浸式原生桌面：整个界面只有底部聊天框，三维视口铺满窗口。
const Simulation = preload("res://scripts/simulation.gd")
const Lab = preload("res://scripts/lab.gd")
const Router = preload("res://scripts/tool_router.gd")
const Storage = preload("res://scripts/storage.gd")
const AIClient = preload("res://scripts/ai_client.gd")
const Chart = preload("res://scripts/chart.gd")
const Timeline = preload("res://scripts/solar_collision_timeline.gd")
const RelativeMotion = preload("res://scripts/solar_relative_motion.gd")
var replay_source = null
var replay_presentation: Dictionary = {}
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
var encounter_hint: Label
var encounter_focus_uid := -1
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
var disc_tracker = preload("res://scripts/solar_disc_contact_tracker.gd").new()
var disc_scene_serial := -1
var settling_discs := false
var disc_previous:Dictionary={}
var disc_projection:Array=[]
var awaiting_key: bool = false
var chat_pinned: bool = false
var last_message_ms: int = 0
var last_status: String = ""
var chart_embedded: bool = false
# Private to this running experiment session: never serialised or sent to the model.
const UNDO_LIMIT := 8
const UNDO_LABELS := {"display_disc_contact":"画面圆盘接触合并","apply_scene_edits": "批量修改", "create_experiment": "创建或重置实验", "load_experiment": "载入实验", "start_impact_demo": "撞击演示", "start_black_hole_demo":"黑洞演示", "spawn_object": "添加物体", "remove_object": "移除天体", "modify_property": "修改物体", "configure_system": "修改系统参数", "set_gravity": "修改重力", "set_paused": "切换暂停", "set_time_scale": "调整倍率"}
var undo_stack: Array[Dictionary] = []
var editing_drag := false
var drag_recorded := false
var saved_endpoint: String = ""
var saved_model: String = ""
var chat_scene = preload("res://scripts/chat_scene_context.gd").new()
var solar_size_phrase := RegEx.new()
var last_solar_event_id: int = 0
var last_solar_step_issue: String = ""
var impact_demo_previous_scale := -1.0

func _ready() -> void:
	process_priority=10 # sample the final live camera after Lab camera navigation
	if OS.is_debug_build() and "--desktop-smoke" in OS.get_cmdline_user_args(): solar_only = false
	solar_size_phrase.compile("^把\\s*(.{1,48}?)\\s*(?:的)?(体积|半径)\\s*(?:缩小到|缩小为|缩到|缩至|调整为|改成|改为|设为|变为)\\s*([0-9.+eE/％%－−-]+)\\s*(倍|公里|千米|km)?[。！!]?$")
	router = Router.new(self)
	sim.capture_collision_frames = solar_only
	sim.display_contact_mode = solar_only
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
	return "试试：在地球旁边放一个黑洞…" if solar_only else "向 Physica 描述你的实验…   /帮助"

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
	viewport_box.gui_input.connect(_on_viewport_input)
	viewport_box.resized.connect(lab.cancel_solar_edit)
	get_window().focus_exited.connect(lab.cancel_solar_edit)
	lab.selected.connect(func(id):
		selected_id = id
		if solar_only and id>=0 and id<sim.bodies.size(): chat_scene.changed_view(sim.bodies[id].uid))
	lab.moved.connect(func(id, p):
		if ai.busy or awaiting_key: return
		if replay_source != null: return
		editing_drag = true
		var changed: Dictionary = run_tool("modify_property", {"id": id, "property": "position", "value": p}, false)
		editing_drag = false
		if solar_only and changed.ok and changed.before != changed.after:
			lab.mark_manual_placement(int(changed.uid)))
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
	# A single live measurement inside the existing chat; no scene markers or log spam.
	encounter_hint = Label.new()
	encounter_hint.name = "EncounterReadout"
	encounter_hint.add_theme_color_override("font_color", Color("abdedd"))
	encounter_hint.add_theme_font_size_override("font_size", 13)
	encounter_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	encounter_hint.gui_input.connect(_on_encounter_hint_input)
	encounter_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	encounter_hint.hide()
	column.add_child(encounter_hint)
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

func _on_viewport_input(event: InputEvent) -> void:
	var e := event
	if event is InputEventMouseButton and event.pressed:
		prompt_box.release_focus()
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		drag_recorded = false
	if event is InputEventMouseButton or event is InputEventMouseMotion:
		# gui_input is local to the stretched container. Camera projection
		# consumes SubViewport coordinates (which can have another resolution).
		var scale := Vector2(viewport3d.size) / viewport_box.size.max(Vector2.ONE)
		if not scale.is_equal_approx(Vector2.ONE):
			e = event.duplicate()
			e.position *= scale
			if e is InputEventMouseMotion: e.relative *= scale
	lab.handle_input(e,not ai.busy and not awaiting_key and replay_source == null)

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
	chat_scene.clear()
	sim.reset(which)
	lab.setup()
	lab.capture_rigids()
	sim.initial_energy = sim.energy()
	sim.rebaseline()
	lab.freeze_rigids(sim.paused)
	_seed_disc_contacts()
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

# Called only after committed edits (the router owns their existing undo
# transaction), after integration, or after navigation updates the real camera.
# Never apply the screen rule to a staging model or a history/replay frame.
func settle_display_contact_edits(edited_uids: Array, created_uids: Array = []) -> Array:
	return _sample_disc_contacts(edited_uids,created_uids,true)

func _seed_disc_contacts(saved:Dictionary={}) -> void:
	disc_tracker.reset()
	if not saved.is_empty(): disc_tracker.restore(saved)
	if is_instance_valid(lab) and sim.mode=="orbit" and solar_only:
		disc_tracker.observe(lab.contact_discs(),[],true)
		disc_scene_serial=lab.contact_scene_serial
		disc_previous=lab.contact_model_state()
		disc_projection=lab.contact_view_signature()

func _sample_disc_contacts(edited: Array=[], created: Array=[], committed_edit:=false) -> Array:
	var out: Array = []
	if not solar_only or sim.mode!="orbit" or replay_source!=null or settling_discs or not is_instance_valid(lab): return out
	if disc_scene_serial!=lab.contact_scene_serial:
		_seed_disc_contacts()
	if sim.collision_mode!="merge": return out
	settling_discs=true
	if committed_edit:
		var activated:=edited.duplicate()
		for uid in created:
			if not activated.has(uid): activated.append(uid)
		var captured:Array=sim.settle_black_ball_edits(activated)
		out.append_array(captured)
		if not captured.is_empty(): refresh_celestial_after_edit()
	var current:Dictionary=lab.contact_model_state()
	if current==disc_previous and edited.is_empty() and created.is_empty():
		settling_discs=false
		return out
	# Rebase the OLD geometry at the CURRENT camera before consuming this
	# model update. Navigation/layout-only transitions can never destroy a
	# body; motion in the very same camera update is not lost either.
	var projection:Array=lab.contact_view_signature()
	var changed:Dictionary={}
	for uid in current:
		if not disc_previous.has(uid) or current[uid]!=disc_previous[uid]: changed[uid]=true
	for uid in edited: changed[uid]=true
	for uid in created: changed[uid]=true
	if projection!=disc_projection:
		disc_tracker.observe(lab.contact_discs(disc_previous,true),[],true)
	disc_projection=projection
	disc_previous=current
	var discs:Array=lab.contact_discs()
	var by_uid:Dictionary={}
	for d:Dictionary in discs: by_uid[int(d.uid)]=d
	var hits:Array=disc_tracker.observe(discs,edited,false,changed)
	var checkpoint:Dictionary={}
	# Each pending edge was a real first touch in this sample. If one of its
	# endpoints just merged, map it to its surviving UID and verify the new
	# geometry; never mass-merge all currently overlapping unrelated pairs.
	var remap:Dictionary={}
	var touched:Dictionary={}
	var shape_dirty:=false
	for original in hits:
		var uid_a:=int(original.a)
		var uid_b:=int(original.b)
		while remap.has(uid_a): uid_a=int(remap[uid_a])
		while remap.has(uid_b): uid_b=int(remap[uid_b])
		if uid_a==uid_b: continue
		var hit:Dictionary=original
		if touched.has(uid_a) or touched.has(uid_b):
			if shape_dirty:
				refresh_celestial_after_edit()
				by_uid.clear()
				for d:Dictionary in lab.contact_discs(): by_uid[int(d.uid)]=d
				shape_dirty=false
			if not by_uid.has(uid_a) or not by_uid.has(uid_b): continue
			hit=disc_tracker.probe_pending(by_uid[uid_a],by_uid[uid_b])
			if hit.is_empty(): continue
		if not by_uid.has(uid_a) or not by_uid.has(uid_b): continue
		if not committed_edit and checkpoint.is_empty(): checkpoint=capture_undo("display_disc_contact")
		var ev:Dictionary=sim.settle_display_pair(uid_a,uid_b)
		if ev.is_empty(): continue
		out.append(ev)
		remap[int(ev.removed_uid)]=int(ev.survivor_uid)
		touched[int(ev.survivor_uid)]=true
		shape_dirty=true
		var left:Dictionary=by_uid[uid_a]
		var right:Dictionary=by_uid[uid_b]
		var pin:Vector2=left.center.lerp(right.center,float(left.radius)/maxf(1e-12,float(left.radius)+float(right.radius)))
		lab.live_display_pins[int(ev.event_id)]={"pin":hit.get("pin",pin)}
	if not out.is_empty():
		# Change the scene now, even while paused. The FX consumer reads each
		# fresh event once. Never replay the saved history to create an FX.
		refresh_celestial_after_edit()
		publish_solar_notices()
		if not checkpoint.is_empty(): commit_undo(checkpoint)
	settling_discs=false
	return out

func capture_undo(action: String) -> Dictionary:
	# Whitelist model + presentation state, NOT request payloads, transcript, config or credentials.
	lab.capture_rigids()
	var packed_paths: Array = []
	for path in lab.paths:
		packed_paths.append(PackedVector3Array(path))
	var native_bodies: Array = []
	for body in lab.rigids:
		native_bodies.append({"transform": body.transform, "sleeping": body.sleeping})
	return {"action": action, "disc_edges":disc_tracker.snapshot(), "model": sim.snapshot(), "native_bodies": native_bodies,
		"softening": sim.softening, "collision_frames": sim.collision_frames.duplicate(), "sample_clock": sample_clock, "paths": packed_paths, "tick": lab.tick,
		"view": lab.capture_view(true), "selected": selected_id, "chart": chart.metric, "embedded": chart_embedded,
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
	if replay_source != null: return Router.fail("先返回现场，再撤销。")
	if ai.busy or awaiting_key: return Router.fail("请先结束模型请求或密钥输入，再撤销实验操作。")
	if undo_stack.is_empty(): return Router.fail("本次运行没有可撤销的实验操作。")
	var entry: Dictionary = undo_stack.back()
	retire_live_chart()
	chat_scene.clear()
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
	_seed_disc_contacts(entry.get("disc_edges",{}))
	selected_id = entry.selected
	lab.selected_id = selected_id
	reset_solar_notices()
	lab.dragging = false
	lab.cancel_solar_edit()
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
	var labels = {"create_experiment": "创建实验", "set_paused": "仿真状态", "set_time_scale": "时间倍率", "set_gravity": "重力设置", "spawn_object": "添加物体", "remove_object": "移除天体", "list_objects": "天体清单", "modify_property": "修改物体", "get_scene_state": "读取现场", "get_experiment_data": "读取测量", "show_chart": "实时图表", "focus_object": "镜头聚焦", "set_quality": "切换画质", "generate_report": "导出报告", "compare_experiments": "对照积分", "apply_scene_edits":"批量修改", "focus_pair":"双天体镜头", "get_collision_timeline":"实算碰撞", "configure_system": "参数设置"}
	last_status = ("已执行 · " if result.get("ok", false) else "已拒绝 · ") + str(labels.get(n, n))
	if result.get("ok", false) and n == "show_chart":
		return # 图像和真实采样说明已由该工具直接写入流内。
	log_message(last_status, summarize(result, n))

func summarize(result: Dictionary, tool: String = "") -> String:
	if not result.get("ok", false):
		return str(result.get("error", "操作失败"))
	if tool == "apply_scene_edits": return "已直接应用 %d 项修改。/撤销 可一次恢复。" % result.edits_count
	if tool == "focus_pair": return str(result.get("message", ""))
	if tool == "get_collision_timeline": return str(result.get("message", ""))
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
	if tool == "modify_property" and result.has("edit_collision") and not (result.edit_collision as Dictionary).is_empty():
		var c: Dictionary = result.edit_collision
		var what: String = {"merge": "已碰撞合并", "capture": "已碰到黑球，确认吞入", "fragment": "潮汐撕裂，未计为吞入", "surface_transit": "已接触天体表面"}.get(String(c.get("type", "")), "已碰撞")
		# Merge/capture/fragment name the absorbed body; a surface transit
		# absorbs nothing, so name the body that touched the surface.
		var who := String(c.get("removed", ""))
		if who.is_empty(): who = String(c.get("survivor", ""))
		if bool(c.get("display_contact", false)):
			return "移动贴上 %s：%s（事件 #%d），显示圆盘贴上即按碰撞结算。可用 /撤销 恢复。" % [who, what, int(c.get("event_id", 0))]
		return "移动穿过 %s：%s（事件 #%d），已在穿过点按物理结算。可用 /撤销 恢复。" % [who, what, int(c.get("event_id", 0))]
	if tool == "modify_property" and result.get("property", "") in ["volume_factor", "volume_km3", "radius_km", "physical_radius"] and result.has("before") and result.has("after"):
		return summarize_solar_resize(result)
	if tool == "spawn_object" or tool == "remove_object":
		var body: Dictionary = result.get("object", result.get("removed", {}))
		if not body.is_empty():
			if tool == "spawn_object" and body.kind == "black_hole":
				return "已添加 %s。碰到黑色球体即吞噬，亮盘是示意、不是吞并边界。/黑洞状态 %s 可查看；/黑洞演示 可对比直落与绕行。" % [solar_object_line(body),body.name]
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
	if solar_only and replay_source != null and not text.begins_with("/"):
		log_message("回看", "当前是只读回看。输入 /返回现场 退出。")
		return
	# Old chat links or pasted confirmations cannot repeat an earlier edit.
	if text.strip_edges().rstrip("。！! ") in ["确认","就这样","确认放置","确认方案","应用方案","取消方案","按这个放","重新试放","回到放置前重试"]:
		log_message("Physica", "没有待确认的操作；现场未改变。")
		return
	if solar_only and not ai.busy:
		chat_scene.tick()
		if text.begins_with("/"):
			chat_scene.pending={}
		elif chat_scene.try_followup(self,text):return
		else:chat_scene.observe(self,text)
	if text.begins_with("/"):
		local_command(text)
	elif ai.busy:
		log_message("Physica", "模型仍在处理，可输入 /取消；已执行的工具操作会保留。")
	elif solar_only and (try_earth_moon_phrase(text) or try_main_belt_phrase(text) or (not AIClient.read_only_request(text) and try_solar_size_phrase(text))):
		pass # Exact local syntax; other natural language goes through validated tools.
	elif solar_only and (ai.endpoint.is_empty() or ai.model.is_empty()) and not AIClient.read_only_request(text) and try_local_near_body(text):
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
	if replay_source != null and not command in ["/返回现场", "/回看", "/碰撞时间线", "/碰撞详情", "/帮助", "/总览", "/聚焦", "/同框", "/瞄准", "/近轨", "/地月", "/小行星带", "/跳过", "/解锁"]:
		log_message("回看", "历史是只读的；输入 /返回现场 再修改或保存。")
		return
	if ai.busy and not command in ["/取消", "/帮助", "/数据", "/天体"]:
		log_message("Physica", "请先 /取消 当前模型请求，再执行其他本地操作。")
		return
	match command:
		"/批量修改":
			var args = Router.parse_json(text.trim_prefix(command).strip_edges())
			if args is Dictionary: run_tool("apply_scene_edits", args)
			else: log_message("Physica", "用法：/批量修改 {\"edits\":[{\"tool\":\"modify_property\",\"arguments\":{\"name\":\"地球\",\"property\":\"mass\",\"value\":0.00001}}]}")
		"/速度矢量", "/第三体引力":
			if solar_only and sim.mode=="orbit": solar_motion_command(command,text,parts)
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
			if parts.size() != 3 or not parts[1].trim_prefix("#").is_valid_int() or not parts[2] in ["前","后"] or ai.busy or awaiting_key:
				log_message("回看", "请先结束正在进行的请求。用法：/回看 事件编号 前（或 后）。")
				return
			open_collision_replay(parts[1].trim_prefix("#").to_int(), "before" if parts[2] == "前" else "after")
		"/返回现场":
			close_collision_replay()
		"/帮助":
			if solar_only:
				log_message("太阳系操作", "离线可用（配置模型后也可自然语言操作）。\n明确的修改直接应用，/撤销 恢复上一步；多项操作可用 /批量修改。\n/同框 地球 月球  ·  /瞄准 木星 地球。\n/速度矢量 月球 地球（或先点选后只输参照天体；关闭：/速度矢量 关闭）。\n/第三体引力 月球 地球：瞬时差分引力，不预测。\n/碰撞时间线  ·  /碰撞详情 1  ·  /回看 1 前 或 后  ·  /返回现场。\n/地月 同屏看地球和月球  ·  /聚焦 月球 单独近看\n/小行星带 [斜视|俯视|近景]：程序化主带景观，不是 N 体名单。\n/天体 显示清单  ·  /移除 天体名\n/体积 太阳 1/10  ·  /半径 地球 6000（公里）\n默认保持密度，质量和引力同步变化；显式追加“保质量”可只改大小。\n/添加 添加测试天体  ·  /添加 卫星 试验卫星\n完整添加：/添加 行星 试验行星 3e-6 2 0 0 0 0 4.4\n按类别、名称、质量（太阳质量）、位置 XYZ（AU）、速度 XYZ（AU/年）；可追加半径（公里）。类别：恒星、行星、卫星、黑洞。\n/黑洞状态 [名称]：查看黑球、最近天体和捕获记录。/黑洞演示：对比直落与绕行。\n/撞击演示：直接切换到三天体合并碰撞现场，/撤销 返回。\n单击选中，双击或 F 聚焦。拖动旋转，Shift＋拖动、中键可主动解锁并平移；自由视角可双指平移。滚轮或捏合缩放，保持当前跟随。H 或 /总览 回总览，Esc 先收聊天再退出跟随，暂停后 Alt＋拖动编辑位置。\n/暂停  /继续  /重置  /撤销  /速度 0.1–4（正常太阳系 1×：每现实秒推进 3 个模拟日）  /近轨 黄昏  /日缘  /解锁\n/图表 能量|速度|距离  /数据  /画质 节能|高|超高  /对照 5 0.00001\n/保存 名称  /载入 名称  /存档  /报告  /连接 完整地址 模型ID  /密钥  /清除密钥  /取消")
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
		"/黑洞状态":
			if solar_only: show_black_hole_status(" ".join(parts.slice(1)))
		"/黑洞演示","/撞击演示":
			if not solar_only: return
			if parts.size() == 1 or (parts.size() == 2 and parts[1] == "确认"):
				start_impact_demo(command == "/黑洞演示")
			else: log_message("Physica","用法：%s，直接切换演示；/撤销 可恢复。" % command)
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
		"/小行星带":
			if solar_only: show_main_belt(parts[1] if parts.size() == 2 else ("斜视" if parts.size() == 1 else ""))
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

func try_main_belt_phrase(text: String) -> bool:
	var phrase := text.strip_edges().rstrip("。！! ")
	if phrase not in ["小行星带","看看小行星带","看小行星带","俯视小行星带","近看小行星带"]: return false
	show_main_belt("俯视" if phrase == "俯视小行星带" else ("近景" if phrase == "近看小行星带" else "斜视"))
	return true

func show_main_belt(mode: String) -> void:
	var modes := {"斜视":"oblique","俯视":"top","近景":"close"}
	if not modes.has(mode):
		log_message("主小行星带","用法：/小行星带 [斜视|俯视|近景]")
		return
	if not lab.focus_main_belt(modes[mode]):
		log_message("主小行星带","需要默认太阳质量与引力常数；此观察不会新建或恢复天体。")
		return
	log_message("主小行星带","%s。石块是按主带分布抽样的程序化景观，按近似轨道运动；不参与当前 N 体重力或碰撞，也不是实测星历。Esc 收起聊天可看全画面。" % mode)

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
	chat_scene.clear()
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
	_seed_disc_contacts()
	commit_undo(before)
	if black_hole:
		log_message(title,"10 太阳质量的黑洞。直落质点从 1 AU 处静止释放（仅测试落入黑球，不是完整地球），绕行行星从 1.5 AU 处获得切向速度；此后完全由积分决定。/黑洞状态 查询真实中心距与黑球，/撤销 返回原现场。亮盘不是吞噬边界；天体实际碰到中央黑球才被吞入，不产生碎片。")
		return
	log_message("撞击演示", "已开始三颗假想天体的演示（%s× 慢动作），不是现实天体或实际天文预测。确认接触后可见爆闪与扩散光波，两个天体合并成一个，不生成碎片。只有合并体继续实算撞上下一目标，才产生第二次合并。Esc 收起聊天可完整看画面，/撤销 返回演示前的现场。" % solar_scalar(sim.time_scale))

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
	var ball := Simulation.black_ball_radius_au(hole)
	var lines := PackedStringArray(["%s：质量 %s M☉，黑球半径 %s km（真实视界半径 %s km）。碰到黑球即吞噬，亮盘是示意、不是吞并边界。"%[hole.name,solar_scalar(hole.m),solar_scalar(ball*Router.AU_KM),solar_scalar(rs*Router.AU_KM)]])
	var closest: Dictionary = {}
	var r := INF
	for b in sim.bodies:
		if b.uid == hole.uid: continue
		var d := Simulation.distance64(b.p,hole.p)
		if d < r:
			r = d
			closest = b
	if not closest.is_empty():
		var limit := Simulation._contact(hole,closest)
		var gap_km := (r-limit)*Router.AU_KM
		lines.append("距它最近的是%s：中心距 %s AU，距黑球表面 %s km；碰到黑球即吞噬。"%[closest.name,solar_scalar(r),solar_scalar(gap_km)])
		var tide := Simulation.tidal_radius_au(hole,closest)
		if tide>ball: lines.append("该天体的估计潮汐解体半径 %s AU；仅供参考，不触发碎裂；实际碰到中央黑球才吞入。"%solar_scalar(tide))
	var captures := 0
	var disruptions := 0
	for e in sim.events:
		if e.get("cause")=="tidal_disruption" and int(e.get("source_uid",-1))==int(hole.uid): disruptions+=1
		if e.type == "capture" and e.survivor_uid == hole.uid: captures += 1
	lines.append("现存最近 %d 条事件中，这个黑洞有 %d 次捕获、%d 次潮汐解体。%s"%[sim.events.size(),captures,disruptions,"当前碰撞/捕获已关闭。" if sim.collision_mode!="merge" else ("当前已暂停。" if sim.paused else "在轨不等于必然坠入。")])
	log_message("黑洞状态","\n".join(lines))

func show_earth_moon_view() -> void:
	if lab.earth_moon_view():
		chat_scene.observe(self,"地球和月球的位置")
		log_message("镜头", "已切换到地月同屏，跟随两者取景，不改变仿真。/聚焦 月球 可切换为单独观察。")
	else:
		log_message("镜头", "当前场景没有可同屏观察的地球和月球。")

func try_earth_moon_phrase(text: String) -> bool:
	# Only exact camera phrases are local; questions and compound requests still follow the normal path.
	var phrase := text.trim_suffix("。").trim_suffix("！").trim_suffix("!").strip_edges()
	if not phrase in EARTH_MOON_PHRASES: return false
	show_earth_moon_view()
	return true

func solar_motion_command(command: String, text: String, parts: PackedStringArray) -> void:
	var args: PackedStringArray = text.trim_prefix(command).split("|",false) if "|" in text else parts.slice(1)
	for i in args.size(): args[i] = args[i].strip_edges()
	if command=="/速度矢量" and args.size()==1 and args[0]=="关闭":
		lab.orbit_vector.clear()
		refresh_encounter_hint()
		log_message("速度矢量","已关闭，实验未改变。")
		return
	var subject := -1
	var reference := -1
	if args.size()==2:
		subject = Router.solar_index(sim.bodies,solar_target(args[0]))
		reference = Router.solar_index(sim.bodies,solar_target(args[1]))
	elif command=="/速度矢量" and args.size()==1:
		subject = lab.selected_id
		reference = Router.solar_index(sim.bodies,solar_target(args[0]))
	else:
		log_message("运动测量","用法：%s 月球 地球。需要明确观测对象及参照天体；带空格的名称用 | 分隔。" % command)
		return
	if mini(subject,reference)<0 or maxi(subject,reference)>=sim.bodies.size() or subject==reference:
		log_message("运动测量","请选择两颗不同的现有天体。名称重复时用列表编号；只输参照天体需要先点选目标。")
		return
	if command=="/速度矢量":
		lab.orbit_vector.pair = PackedInt64Array([int(sim.bodies[subject].uid),int(sim.bodies[reference].uid)])
		lab.orbit_vector.refresh(lab)
		refresh_encounter_hint()
		log_message("速度矢量",lab.orbit_vector.summary+"。箭头显示屏幕方向，读数来自当前积分；箭长不代表飞行距离。")
	else:
		var measured: Dictionary = RelativeMotion.differential_third_body(sim,subject,reference)
		if not is_finite(measured.magnitude):
			log_message("第三体引力","当前状态不能可靠计算差分引力，实验未改变。")
			return
		log_message("第三体引力","%s 相对 %s：其他天体造成的瞬时差分引力加速度为 %s m/s²。已排除这两颗天体彼此的作用；没有预测轨道。"
			% [sim.bodies[subject].name,sim.bodies[reference].name,RelativeMotion.scalar(measured.magnitude,11)])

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
	if not ready_done or sim.paused or replay_source != null:
		return
	# Godot already applied Engine.time_scale. Keep preview solvers in physical
	# units and preserve the staged impact demo's separately calibrated playback.
	var model_dt := dt
	if solar_only and sim.mode == "orbit" and impact_demo_previous_scale <= 0.0:
		model_dt *= SOLAR_YEARS_PER_SECOND
	sim.step_live(model_dt)
	lab.capture_rigids()
	lab.update_visuals()
	_sample_disc_contacts()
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
	if event.get("cause")=="display_disc_contact":
		return "#%d · %s 与 %s 的画面圆盘首次相接，已合并；这不是实测物理表面相撞。"%[int(event.event_id),event.survivor,event.removed]
	if event.get("type")=="surface_transit":
		return "#%d · %s 接触 %s 的外层，未吞入，两者仍在继续运动。"%[int(event.event_id),event.source_name,event.survivor]
	if event.get("cause")=="tidal_disruption":
		return "#%d · %s 被 %s 潮汐撕裂，生成两个有质量的碎流团；没有把原体质量直接算作吞入。"%[int(event.event_id),event.removed,event.source_name]
	var note: String = {"capture": "%s 捕获 %s", "fragment": "%s 与 %s 碰撞并碎裂（旧记录）", "merge": "%s 与 %s 碰撞并合并"}.get(event.type, "%s 与 %s 发生接触")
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
	_sample_disc_contacts()
	refresh_encounter_hint()
	refresh_chat_actions()
	if not transcript.visible or chat_pinned or prompt_box.has_focus() or ai.busy or awaiting_key: return
	var bar: VScrollBar = transcript.get_v_scroll_bar()
	if chat_panel.get_global_rect().has_point(get_global_mouse_position()) or bar.value < bar.max_value - bar.page - 2.0:
		last_message_ms = Time.get_ticks_msec()
	elif Time.get_ticks_msec() - last_message_ms > 12000:
		transcript.hide()

func refresh_encounter_hint() -> void:
	encounter_focus_uid = -1
	if not solar_only or sim.mode != "orbit" or replay_source != null or awaiting_key or ai.busy or (is_instance_valid(settings_form) and settings_form.visible):
		encounter_hint.hide()
		return
	var ruler = lab.edit_encounter
	ruler.refresh()
	var motion_hint: String = lab.orbit_vector.summary
	if ruler.status.is_empty() and motion_hint.is_empty():
		encounter_hint.hide()
		return
	for slot: int in [ruler.slots.x,ruler.slots.y]:
		if slot >= 0 and slot < sim.bodies.size() and sim.bodies[slot].get("kind") == "black_hole" and lab.focus_id != slot:
			encounter_focus_uid = int(sim.bodies[slot].uid)
			break
	var can_focus := encounter_focus_uid >= 0
	encounter_hint.mouse_filter = Control.MOUSE_FILTER_STOP if can_focus else Control.MOUSE_FILTER_IGNORE
	encounter_hint.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if can_focus else Control.CURSOR_ARROW
	var line := "%s  ·  %s" % [ruler.caption,ruler.detail] if not ruler.status.is_empty() else ""
	if can_focus: line += "  ·  点击聚焦黑洞"
	if not motion_hint.is_empty(): line += ("\n" if not line.is_empty() else "") + motion_hint
	if line != encounter_hint.text: encounter_hint.text = line
	encounter_hint.show()

func _on_encounter_hint_input(event: InputEvent) -> void:
	if not event is InputEventMouseButton or event.button_index != MOUSE_BUTTON_LEFT or not event.pressed: return
	refresh_encounter_hint()
	if encounter_focus_uid < 0: return
	encounter_hint.accept_event()
	run_tool("focus_object",{"uid":encounter_focus_uid},false)

func refresh_chat_actions() -> void:
	var arrival: bool = lab.startup_flight and lab.flight_start_us >= 0
	var state: String = "%s|%s|%s|%s|%s|%s" % [sim.paused, ai.busy, not ai.endpoint.is_empty() and not ai.model.is_empty(), awaiting_key, undo_stack.is_empty(), arrival]
	if solar_only: state += "|replay=%s|pair=%s" % [replay_source != null, lab.pair_mode]
	if solar_only: state += "|%d|%s|%s|%d" % [lab.focus_id, lab.overview_composed, lab.earth_moon_composed, sim.topology_revision]
	var lunar_hint: String = lab.lunar_view_hint() if solar_only else ""
	state += "|moon=" + lunar_hint
	if state == previous_action_state: return
	previous_action_state = state
	var can_frame_moon: bool = not lunar_hint.is_empty() and not awaiting_key and not ai.busy and replay_source == null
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
	actions.clear()
	if replay_source != null:
		connection_hint.text = "历史回看 · 只读"
		add_chat_link("返回现场", "/返回现场")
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
		if solar_only and not awaiting_key and not ai.busy and replay_source == null and not lab.lunar_view_hint().is_empty():
			connection_hint.accept_event()
			local_command("/地月")

func _on_chat_action(command) -> void:
	if awaiting_key or not command in ["/返回现场","/地月", "/碰撞时间线", "/继续", "/暂停", "/天体", "/图表 距离", "/数据", "/帮助", "/取消", "/撤销"]: return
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
	if sim.mode == "orbit":
		var scale_uids: Array = lab.capture_scale_policy()
		if not scale_uids.is_empty(): data["encounter_scale_uids"] = scale_uids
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
	if sim.mode == "orbit" and result.data.has("encounter_scale_uids"):
		lab.restore_scale_policy(result.data.encounter_scale_uids)
	if solar_only: lab.overview()
	_seed_disc_contacts()
	lab.freeze_rigids(sim.paused)
	sample_clock = 0.0
	chart.queue_redraw()
	commit_undo(before)
	return {"ok": true, "path": path}

func write_report() -> Dictionary:
	lab.capture_rigids()
	return Storage.report(sim, data_directory.path_join("reports"), router.audit)

# Limited, exact offline language shortcut; it does not parse hypothetical or
# compound instructions. Connected clients use the same validated live tools.
func try_local_near_body(text: String) -> bool:
	var phrase := text.strip_edges().replace(" ","").trim_suffix("。").trim_suffix("！").trim_suffix("!")
	for b in sim.bodies:
		for location in ["旁边","旁","附近"]:
			var prefix: String = "在" + str(b.name) + location
			if not phrase.begins_with(prefix): continue
			var rest := phrase.trim_prefix(prefix)
			for kind_label in SOLAR_KINDS:
				var exact := false
				for verb in ["放","放置","添加","加"]:
					for numeral in ["","一个","一颗","个","颗"]:
						if rest == verb + numeral + str(kind_label): exact = true
				if not exact: continue
				var spacing := maxf(0.02, float(b.physical_radius) * 5.0)
				var args := {"kind": SOLAR_KINDS[kind_label], "relative_to":b.name,"position":[0.0,spacing,0.0],"velocity":[0.0,0.0,0.0]}
				var result := run_tool("spawn_object",args)
				if result.ok: log_message("本地放置","距%s %s AU，初速与它相同；质量使用%s默认值。/撤销 可恢复。" % [b.name,solar_scalar(spacing),kind_label])
				return true
	return false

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
	chat_scene.clear()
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
	_seed_disc_contacts(saved.get("disc_edges",{}))
	selected_id = saved.selected
	lab.selected_id = selected_id
	chart.metric = saved.chart
	if saved.embedded: show_live_chart("energy" if saved.chart == "signal" else saved.chart)
	chart.queue_redraw()
	log_message("回看", "已返回原现场；没有改写仿真、记录或撤销栈。")
