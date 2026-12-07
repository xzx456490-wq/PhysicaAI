extends Node
var app
func _ready() -> void: call_deferred("run")
func run() -> void:
	await get_tree().create_timer(2.0).timeout
	app.submit_chat("/暂停")
	var driver: String = RenderingServer.get_current_rendering_driver_name()
	var state: Dictionary = app.sim.snapshot()
	var path: String = app.data_directory.path_join("export-smoke-state.json")
	var save_result: Dictionary = app.save_experiment(path)
	app.submit_chat("/实验 刚体")
	var load_result: Dictionary = app.load_experiment(path)
	app.transcript.hide()
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(app.data_directory.path_join("exported-app.png"))
	var ok: bool = driver == "metal" and save_result.ok and load_result.ok and app.sim.mode == state.mode and app.sim.paused and ResourceLoader.exists("res://assets/textures/earth_day.jpg") and app.find_children("*", "Button", true, false).is_empty()
	app.Storage.write_json(app.data_directory.path_join("export-smoke-results.json"), {"passed": ok, "driver": driver, "renderer": RenderingServer.get_current_rendering_method(), "gpu": RenderingServer.get_video_adapter_name(), "independent_native_executable": OS.get_executable_path(), "packed_project": not OS.has_feature("editor"), "state_time": app.sim.time, "save": save_result, "load": load_result})
	get_tree().quit(0 if ok else 1)
