extends SceneTree
const Storage = preload("res://scripts/storage.gd")
const Simulation = preload("res://scripts/simulation.gd")
const Router = preload("res://scripts/tool_router.gd")
var app
var failures := 0

func _initialize() -> void:
	call_deferred("run")

func check(name: String, ok: bool) -> void:
	print(("PASS " if ok else "FAIL ") + name)
	if not ok: failures += 1

func click(pos: Vector2, button: int, pressed: bool, shift := false, double := false) -> void:
	var e := InputEventMouseButton.new()
	e.position = pos
	e.global_position = pos
	e.button_index = button
	e.pressed = pressed
	e.shift_pressed = shift
	e.double_click = double
	root.push_input(e, true)

func drag(pos: Vector2, delta: Vector2, shift := false) -> void:
	var e := InputEventMouseMotion.new()
	e.position = pos
	e.global_position = pos
	e.relative = delta
	e.button_mask = MOUSE_BUTTON_MASK_LEFT
	e.shift_pressed = shift
	root.push_input(e, true)

func key(code: int) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	e.pressed = true
	root.push_input(e, true)

func run() -> void:
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	app.run_tool("set_paused", {"paused": true}, false)
	app.transcript.hide()
	app.prompt_box.release_focus()
	var lab = app.lab
	check("startup solar gallery, no Earth follow", app.sim.mode == "orbit" and lab.overview_composed and lab.focus_id == -1)
	var physics: String = JSON.stringify(app.sim.snapshot(), "", true, true)
	var frozen_depth: int = app.undo_stack.size()
	var mode_gate: bool = not app.router.execute("create_experiment", {"mode": "lorenz"}).ok
	app.submit_chat("/实验 刚体")
	check("local and model router reject other labs", mode_gate and app.sim.mode == "orbit")
	var schema_ok := false
	for d in Router.definitions():
		if d.function.name == "create_experiment":
			schema_ok = d.function.parameters.properties.mode.enum == ["orbit"]
	check("AI tool catalog exposes orbit only", schema_ok and not Router.definitions().any(func(d): return d.function.name == "set_gravity"))
	var test_path: String = app.data_directory.path_join("experiments/archive_fixture.json")
	var older := Simulation.new()
	older.reset("lorenz")
	Storage.write_json(test_path, older.snapshot())
	var content := FileAccess.get_file_as_string(test_path)
	check("legacy file retained and cannot activate old mode", not content.is_empty() and not app.load_experiment(test_path).ok and FileAccess.get_file_as_string(test_path) == content)
	var solar_path: String = app.data_directory.path_join("experiments/solar_fixture.json")
	check("solar save and load stay available", app.save_experiment(solar_path).ok and app.load_experiment(solar_path).ok)
	physics = JSON.stringify(app.sim.snapshot(), "", true, true)
	frozen_depth = app.undo_stack.size()
	app.transcript.hide()
	app.prompt_box.release_focus()
	lab.skip_flight()
	var start: Vector2 = Vector2(root.size) * Vector2(0.26, 0.29)
	var yaw: float = lab.azimuth
	click(start, MOUSE_BUTTON_LEFT, true)
	drag(start + Vector2(80, 24), Vector2(80, 24))
	click(start + Vector2(80, 24), MOUSE_BUTTON_LEFT, false)
	check("left drag rotates through main viewport", absf(lab.azimuth - yaw) > 0.3 and lab.focus_id == -1)
	var base_distance: float = lab.distance
	click(start, MOUSE_BUTTON_WHEEL_UP, true)
	var once: float = lab.distance
	click(start, MOUSE_BUTTON_WHEEL_UP, false)
	check("one scroll impulse, no second zoom on release", once < base_distance and is_equal_approx(lab.distance, once))
	var pinch := InputEventMagnifyGesture.new()
	pinch.factor = 1.2
	pinch.position = start
	root.push_input(pinch, true)
	check("pinch reaches viewport and zooms", lab.distance < once)
	lab.focus_body(4)
	lab.skip_flight()
	var fixed_pos: Vector3 = lab.camera.position
	click(start, MOUSE_BUTTON_LEFT, true, true)
	drag(start + Vector2(56, 18), Vector2(56, 18), true)
	click(start + Vector2(56, 18), MOUSE_BUTTON_LEFT, false, true)
	check("Shift-drag detaches from Saturn and pans", lab.focus_id == -1 and lab.camera.position.distance_to(fixed_pos) > 0.01)
	var pan_before: Vector3 = lab.target
	var pan := InputEventPanGesture.new()
	pan.position = start
	pan.delta = Vector2(2.0, -1.0)
	root.push_input(pan, true)
	check("pan gesture moves the independent pivot", pan_before.distance_to(lab.target) > 0.01)
	key(KEY_H)
	lab.skip_flight()
	check("H restores overview without resetting simulation", lab.overview_composed and lab.focus_id == -1 and app.undo_stack.size() == frozen_depth)
	var saturn: Node3D = lab.bodies_visual[4]
	var loc: Vector2 = lab.camera.unproject_position(saturn.position)
	click(loc, MOUSE_BUTTON_LEFT, true, false, true)
	click(loc, MOUSE_BUTTON_LEFT, false)
	check("double click follows a different planet", lab.focus_id == 4)
	lab.skip_flight()
	var camera_before: Vector3 = lab.camera.position
	key(KEY_ESCAPE)
	check("Esc frees a settled camera without jumping", lab.focus_id == -1 and lab.camera.position.is_equal_approx(camera_before))
	check("all view gestures preserve full simulation snapshot", JSON.stringify(app.sim.snapshot(), "", true, true) == physics)
	lab.overview()
	lab.skip_flight()
	if DisplayServer.get_name() != "headless":
		for n in 3: await RenderingServer.frame_post_draw
		var img: Image = root.get_texture().get_image()
		check("native solar overview screenshot captured", img != null and img.save_png(app.data_directory.path_join("solar-overview.png")) == OK)
	quit(1 if failures else 0)
