extends SceneTree
var app

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	app.lab.near_earth(false)
	app.lab.skip_flight()
	await process_frame
	var basis: Basis = app.lab.camera.global_basis
	var start_time: float = app.sim.time
	var start_pivot: Vector3 = app.lab.shown_pivot
	var max_pivot_travel := 0.0
	var frames := 0
	var max_rotation := 0.0
	var max_follow_error := 0.0
	var end_us := Time.get_ticks_usec() + 2500000
	while Time.get_ticks_usec() < end_us:
		await process_frame
		var rotation: float = basis.get_rotation_quaternion().angle_to(app.lab.camera.global_basis.get_rotation_quaternion())
		max_rotation = maxf(max_rotation, rotation)
		max_follow_error = maxf(max_follow_error, app.lab.shown_pivot.distance_to(app.lab.bodies_visual[1].position))
		max_pivot_travel = maxf(max_pivot_travel, start_pivot.distance_to(app.lab.shown_pivot))
		frames += 1
	var before_mouse: Basis = app.lab.camera.global_basis
	var move := InputEventMouseMotion.new()
	move.relative = Vector2(100, 50)
	app.lab.handle_input(move)
	var hover_stable: bool = before_mouse.is_equal_approx(app.lab.camera.global_basis)
	var state: Dictionary = app.sim.snapshot()
	move.button_mask = MOUSE_BUTTON_MASK_RIGHT
	app.lab.handle_input(move)
	var manual_works: bool = not before_mouse.is_equal_approx(app.lab.camera.global_basis)
	var passed: bool = frames > 20 and max_rotation < 0.002 and max_pivot_travel > 1.0 and app.sim.time > start_time + 1.0 and hover_stable and manual_works and state == app.sim.snapshot()
	var result := {"passed": passed, "frames": frames, "max_camera_rotation_deg": rad_to_deg(max_rotation), "max_follow_error": max_follow_error, "max_pivot_travel": max_pivot_travel, "sim_elapsed": app.sim.time - start_time, "hover_stable": hover_stable, "manual_rotation_works": manual_works, "manual_input_preserves_physics": state == app.sim.snapshot()}
	print("CAMERA_FOLLOW " + JSON.stringify(result))
	app.Storage.write_json(app.data_directory.path_join("camera-follow-results.json"), result)
	quit(0 if passed else 1)
