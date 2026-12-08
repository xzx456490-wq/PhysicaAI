extends SceneTree

var app
var failures := 0

func _initialize() -> void: call_deferred("run")

func check(label: String, ok: bool) -> void:
	if not ok: failures += 1
	print(("PASS " if ok else "FAIL ") + label)

func tick(wall_seconds: float, ticks: int) -> void:
	# Exactly the delta Godot delivers to physics callbacks at this time scale.
	for i in ticks: app._physics_process(wall_seconds * Engine.time_scale / ticks)

func sun_relative(name: String) -> Vector3:
	var sun := Vector3.ZERO
	var planet := Vector3.ZERO
	for b in app.sim.bodies:
		var p := Vector3(b.p[0], b.p[1], b.p[2])
		if b.name == "太阳": sun = p
		if b.name == name: planet = p
	return planet - sun

func run() -> void:
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	app.set_physics_process(false)
	await process_frame
	var mercury := sun_relative("水星")
	var earth := sun_relative("地球")
	var start: float = app.sim.time
	tick(1.0, 120)
	var days: float = (app.sim.time - start) * 365.25
	var earth_degrees := rad_to_deg(earth.angle_to(sun_relative("地球")))
	var mercury_degrees := rad_to_deg(mercury.angle_to(sun_relative("水星")))
	print("One real second at 1x: %.6f simulated days; Earth %.4f degrees, Mercury %.4f degrees" % [days, earth_degrees, mercury_degrees])
	check("three simulated days per real second at startup", absf(days - 3.0) < 1e-7)
	check("real Sun-relative planetary motion is readable and period-dependent", earth_degrees > 2.5 and earth_degrees < 3.5 and mercury_degrees > 6.0 and mercury_degrees < 22.0)
	for scale in [0.1, 4.0]:
		app.local_command("/速度 %s" % str(scale))
		start = app.sim.time
		tick(1.0,120)
		days = (app.sim.time - start) * 365.25
		check("chat multiplier %.1fx applies exactly once (%.3f days)" % [scale, days], absf(days - 3.0 * scale) < 1e-7)
	app.local_command("/暂停")
	start = app.sim.time
	tick(1.0,120)
	check("pause freezes simulation time", app.sim.paused and app.sim.time == start)
	app.local_command("/继续")
	tick(0.25,30)
	check("resume retains chosen playback rate", not app.sim.paused and absf((app.sim.time - start) * 365.25 - 3.0) < 1e-7)
	var demo_path: String = app.data_directory.path_join("playback-demo-test.json")
	app.local_command("/撞击演示 确认")
	var saved: Dictionary = app.save_experiment(demo_path)
	app.local_command("/实验 太阳系")
	var loaded: Dictionary = app.load_experiment(demo_path)
	start = app.sim.time
	tick(0.01,4)
	check("save/load preserves demo clock rather than using ordinary solar pacing", saved.ok and loaded.ok and absf(app.sim.time - start - 0.001) < 1e-9)
	app.local_command("/实验 太阳系")
	check("leaving loaded demo restores regular speed", is_equal_approx(Engine.time_scale,4.0) and app.impact_demo_previous_scale < 0)
	quit(1 if failures else 0)
