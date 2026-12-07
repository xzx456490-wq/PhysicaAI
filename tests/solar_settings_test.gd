extends SceneTree

var failures := 0
var app

func _initialize() -> void: call_deferred("run")

func check(label: String, ok: bool) -> void:
	if not ok: failures += 1
	print(("PASS " if ok else "FAIL ") + label)

func click_button(b: Button) -> void:
	var pos := b.get_global_rect().get_center()
	for pressed in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = pressed
		e.position = pos
		e.global_position = pos
		root.push_input(e, true)

func run() -> void:
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	await process_frame
	check("gear is left of composer, contained in bottom bar", app.chat_panel.is_ancestor_of(app.settings_button) and app.settings_button.global_position.x < app.prompt_box.global_position.x)
	click_button(app.settings_button)
	await process_frame
	check("pointer opens inline form and focuses endpoint", app.settings_form != null and app.chat_panel.is_ancestor_of(app.settings_form) and app.settings_endpoint.has_focus())
	if app.settings_form == null: quit(1); return
	var fresh := "test-only-" + str(Time.get_ticks_usec())
	app.settings_endpoint.text = "http://invalid.example/v1/chat/completions"
	app.settings_model.text = "unit-model"
	app.settings_key.text = fresh
	app.settings_save.pressed.emit()
	check("remote plaintext rejected without storing key", app.settings_form != null and app.ai.api_key.is_empty())
	app.settings_endpoint.text = "https://api.deepseek.com/chat/completions"
	app.settings_model.text = ""
	app.settings_save.pressed.emit()
	check("empty model rejected in place", app.settings_form != null and app.settings_model.has_focus())
	app.settings_model.text = "deepseek-flash"
	check("key widget always masks characters", app.settings_key.secret)
	app.settings_save.pressed.emit()
	check("save config without contacting any model", app.settings_form == null and not app.ai.busy and app.ai.rounds == 0 and app.ai.api_key == fresh)
	var cfg := ConfigFile.new()
	var path: String = app.data_directory.path_join("settings.cfg")
	check("only endpoint and model persist", cfg.load(path) == OK and cfg.get_section_keys("api").size() == 2 and cfg.get_value("api","model") == "deepseek-flash" and not FileAccess.get_file_as_string(path).contains(fresh))
	check("transcript contains no key", not app.transcript.get_parsed_text().contains(fresh))
	app.settings_button.pressed.emit()
	check("existing host and model populated, key never repopulated", app.settings_endpoint.text == app.ai.endpoint and app.settings_model.text == app.ai.model and app.settings_key.text.is_empty())
	app.settings_model.text = "changed-model"
	app.settings_save.pressed.emit()
	check("blank key retains only the same endpoint's in-memory credential", app.ai.model == "changed-model" and app.ai.api_key == fresh)
	app.settings_button.pressed.emit()
	app.settings_model.text = "discard-this-model"
	app.settings_key.text = fresh + "-draft"
	app.settings_key.grab_focus()
	var e := InputEventKey.new()
	e.keycode = KEY_ESCAPE
	e.pressed = true
	root.push_input(e, true)
	check("Esc discards unsaved input and leaves active configuration unchanged", app.settings_form == null and app.ai.model == "changed-model" and app.ai.api_key == fresh)
	app.settings_button.pressed.emit()
	check("cancelled key draft unavailable on reopen", app.settings_key.text.is_empty())
	app.settings_endpoint.text = "http://127.0.0.1:1234/v1/chat/completions"
	app.settings_save.pressed.emit()
	check("new endpoint cannot inherit old key, localhost supported", app.ai.endpoint.begins_with("http://127.0.0.1:1234") and app.ai.api_key.is_empty())
	app.settings_button.pressed.emit()
	app.settings_key.text = fresh
	app.settings_cancel.pressed.emit()
	check("cancel dismisses without network or credential mutation", app.settings_form == null and app.ai.api_key.is_empty() and app.ai.rounds == 0)
	if DisplayServer.get_name() != "headless":
		app.settings_button.pressed.emit()
		app.settings_endpoint.text = "https://api.deepseek.com/chat/completions"
		app.settings_model.text = "deepseek-flash"
		for f in 4: await RenderingServer.frame_post_draw
		var pic: Image = root.get_texture().get_image()
		check("actual form frame saved with no filled-in key", pic != null and pic.save_png(app.data_directory.path_join("api-settings.png")) == OK)
	quit(1 if failures else 0)
