extends SceneTree

# Native visual inspection fixture, not an orbital/relativistic physics test.
# Invoke with --script res://tests/black_hole_optics_visual.gd --
# --optics-output=/absolute/existing/output --data-dir=/isolated/test/data
# Only local tool routing and a local slash command are used. No AI endpoint.
const SAMPLE_FRAMES := 5

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var method := RenderingServer.get_current_rendering_method()
	if DisplayServer.get_name() == "headless" or method != "forward_plus":
		push_error("Native window and Forward+ required; got %s/%s" % [DisplayServer.get_name(), method])
		quit(2)
		return
	var out := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--optics-output="):
			out = arg.trim_prefix("--optics-output=")
	if not out.is_absolute_path() or not DirAccess.dir_exists_absolute(out):
		push_error("--optics-output must point to an existing absolute directory")
		quit(2)
		return

	var app = load("res://main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	app.create_experiment("orbit")
	app.run_tool("set_paused", {"paused": true}, false)
	var result: Dictionary = app.router.execute("spawn_object", {
		"kind": "black_hole", "name": "透镜验收", "mass": 7.0,
		"position": [12, 0, 2], "velocity": [0, 0, 0],
	})
	if not result.get("ok", false):
		push_error(str(result))
		quit(1)
		return
	app.submit_chat("/聚焦 透镜验收")
	app.lab.skip_flight()
	app.transcript.hide()
	app.lab.set_process(false)
	app.lab.celestial.update(1.5)
	var id: int = result.id
	var focus_distance: float = app.lab.distance
	var angles := [
		["inclined", 0.55, 0.07], ["edge", 0.5, -0.09], ["face", 0.5, 1.3],
		["default", app.lab.azimuth, app.lab.elevation], ["three_quarter", 2.10, 0.37],
	]
	for view in angles:
		app.lab.azimuth = float(view[1])
		app.lab.elevation = float(view[2])
		app.lab.distance = focus_distance if view[0] == "default" else app.lab.visual_radius(id) * 13.5
		app.lab.skip_flight()
		app.lab.update_camera()
		for i in 2:
			await RenderingServer.frame_post_draw
		var start := Time.get_ticks_usec()
		var f0 := Engine.get_frames_drawn()
		for i in SAMPLE_FRAMES:
			await RenderingServer.frame_post_draw
		var elapsed := (Time.get_ticks_usec() - start) / 1e6
		var frames := Engine.get_frames_drawn() - f0
		var img := root.get_texture().get_image()
		if frames < SAMPLE_FRAMES or img == null or img.is_empty() or img.save_png(out.path_join(str(view[0]) + ".png")) != OK:
			push_error("No rendered frames or failed to write " + str(view[0]))
			quit(1)
			return
		print("%s frames=%d seconds=%.3f fps=%.2f png=%s cam=%s gpu=%s" % [
			view[0], frames, elapsed, frames / maxf(0.000001, elapsed), img.get_size(),
			app.lab.camera.transform.origin, RenderingServer.get_video_adapter_name(),
		])
	quit(0)
