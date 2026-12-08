extends SceneTree
const Sim = preload("res://scripts/simulation.gd")
const Storage = preload("res://scripts/storage.gd")
const Router = preload("res://scripts/tool_router.gd")
var results: Array = []
var app

func _initialize() -> void:
	call_deferred("run")

func check(name: String, passed: bool, measured = null) -> void:
	results.append({"test": name, "passed": passed, "measured": measured})
	print(("PASS " if passed else "FAIL ") + name + " " + JSON.stringify(measured))

func run() -> void:
	var sim = Sim.new()
	sim.reset("orbit")
	var e0: float = sim.energy()
	var max_drift: float = 0.0
	var initial: Array = []
	# Compare consistently in heliocentric coordinates; the new barycentric preset has nonzero Sun position.
	for k in 3: initial.append(sim.bodies[1].p[k] - sim.bodies[0].p[k])
	for i in 10000:
		sim.step(0.001)
		max_drift = maxf(max_drift, abs((sim.energy() - e0) / e0))
		if i == 999:
			var relative: Array = []
			for k in 3: relative.append(sim.bodies[1].p[k] - sim.bodies[0].p[k])
			var closure: float = Sim.distance64(relative, initial)
			check("地球相对太阳一年闭合误差 < 0.001 AU", closure < 0.001, closure)
	check("太阳系10年最大相对能量误差 < 1e-6", max_drift < 1e-6, max_drift)
	var momentum: Array = [0.0, 0.0, 0.0]
	for b in sim.bodies:
		for k in 3: momentum[k] += b.v[k] * b.m
	var magnitude: float = Sim.distance64(momentum, [0.0, 0.0, 0.0])
	check("太阳系动量模 < 1e-10", magnitude < 1e-10, magnitude)
	sim.reset("three_body")
	e0 = sim.energy()
	max_drift = 0.0
	for _i in 10000:
		sim.step(0.001)
		max_drift = maxf(max_drift, abs((sim.energy() - e0) / e0))
	check("三体10时间单位能量漂移 < 1e-4", max_drift < 1e-4, max_drift)
	sim.reset("double_pendulum")
	e0 = sim.energy()
	max_drift = 0.0
	for _i in 10000:
		sim.step(0.002)
		max_drift = maxf(max_drift, abs((sim.energy() - e0) / e0))
	check("双摆20秒最大能量误差 < 1e-6", max_drift < 1e-6, max_drift)
	sim.reset("lorenz")
	var fine = Sim.new()
	fine.reset("lorenz")
	for _i in 500:
		sim.step(0.002)
	for _i in 10000:
		fine.step(0.0001)
	var lorenz_error: float = Sim.distance64(sim.chaos[0], fine.chaos[0])
	check("Lorenz 1时间单位对细步长参考差 < 1e-4", lorenz_error < 1e-4, {"difference": lorenz_error, "rk4": sim.chaos[0], "reference": fine.chaos[0]})
	app = load("res://main.tscn").instantiate()
	app.solar_only = false
	root.add_child(app)
	await process_frame
	app.router.execute("set_paused", {"paused": true})
	var invalids = [["set_time_scale", {"scale": 0}], ["set_time_scale", {"scale": INF}], ["set_time_scale", {"scale": "2"}], ["create_experiment", {"mode": "shell"}], ["spawn_object", {"position": [0, 0], "velocity": [0, 0, 0], "mass": 1}], ["modify_property", {"id": 0.5, "property": "mass", "value": 2}], ["modify_property", {"id": 0, "property": "script", "value": "x"}], ["modify_property", {"id": 0, "property": "mass", "value": -1}], ["get_scene_state", {"extra": true}], ["set_paused", {"paused": 1}], ["get_scene_state", []], ["shell", {}], ["set_gravity", {"value": 1.62}]]
	var before: String = JSON.stringify(app.sim.snapshot())
	var rejects: bool = true
	for call in invalids:
		var result: Dictionary = app.router.execute(call[0], call[1])
		rejects = rejects and not result.ok and before == JSON.stringify(app.sim.snapshot())
	check("13类非法工具请求被拒绝且状态不变", rejects)
	app.router.execute("set_quality", {"level": "eco"})
	app.router.execute("focus_object", {"id": 4})
	app.router.execute("set_quality", {"level": "high"})
	check("画质和相机聚焦不改变物理状态", before == JSON.stringify(app.sim.snapshot()))
	var result: Dictionary = app.router.execute("modify_property", {"id": 1, "property": "mass", "value": 6e-6})
	check("合法工具实际修改对象质量", result.ok and app.sim.bodies[1].m == 6e-6, app.sim.bodies[1].m)
	before = JSON.stringify(app.sim.snapshot())
	result = app.router.execute("compare_experiments", {"duration": 1.0, "perturbation": 0.00001})
	check("对照实验计算非零差且不修改现场", result.ok and result.final_position_difference > 0 and before == JSON.stringify(app.sim.snapshot()), result)
	app.create_experiment("three_body")
	app.router.execute("set_paused", {"paused": true})
	app.router.execute("configure_system", {"property": "g_constant", "value": 2.0})
	check("三体数据单位显示当前引力常数", app.router.execute("get_experiment_data").data.units.contains("当前 G=2"))
	before = JSON.stringify(app.sim.snapshot())
	var overlapping: Dictionary = app.router.execute("modify_property", {"id": 0, "property": "position", "value": app.sim.bodies[1].p})
	check("拒绝把天体移到已有天体的位置且不改现场", not overlapping.ok and before == JSON.stringify(app.sim.snapshot()))
	app.create_experiment("lorenz")
	app.router.execute("set_paused", {"paused": true})
	before = JSON.stringify(app.sim.snapshot())
	result = app.router.execute("compare_experiments", {"duration": 0.08, "perturbation": 0.001})
	var points: Array = result.get("timeline", [])
	check("对照返回带单位的积分序列、末态和峰值", points.size() == 11 and points[0].elapsed == 0.0 and is_equal_approx(points[0].distance, 0.001) and is_equal_approx(points[-1].elapsed, 0.08) and points[-1].distance == result.final_position_difference and result.peak_position_difference >= result.final_position_difference and result.distance_unit == "无量纲" and before == JSON.stringify(app.sim.snapshot()))
	var reference_1 = Sim.new()
	var reference_2 = Sim.new()
	reference_1.restore(app.sim.snapshot())
	reference_2.restore(app.sim.snapshot())
	reference_2.chaos[0][0] += 0.001
	var expected_peak: float = 0.001
	for _i in 80:
		reference_1.step(0.001)
		reference_2.step(0.001)
		expected_peak = maxf(expected_peak, Sim.distance64(reference_1.chaos[0], reference_2.chaos[0]))
	var ref_end: float = Sim.distance64(reference_1.chaos[0], reference_2.chaos[0])
	check("对照峰值与末态差通过更细步长数值参考", abs(result.get("final_position_difference", -1.0) - ref_end) < 1e-8 and abs(result.get("peak_position_difference", -1.0) - expected_peak) < 1e-8)
	app.create_experiment("orbit")
	app.router.execute("set_paused", {"paused": true})
	for index in 25:
		app.sim.bodies.append(Sim.body("预算测试", 1e-6, [float(index) + 12.0, 0.0, 0.0], [0.0, 0.0, 0.0]))
	before = JSON.stringify(app.sim.snapshot())
	result = app.router.execute("compare_experiments", {"duration": 10, "perturbation": 0.001})
	check("超预算引力对照在积分前拒绝，不改现场", not result.ok and before == JSON.stringify(app.sim.snapshot()))
	app.create_experiment("rigid")
	app.router.execute("set_paused", {"paused": true})
	app.lab.clear_objects()
	var cube = app.lab.add_rigid([0, 3, 0], [0, 0, 0], 1.0, 0.5, "box")
	cube.rotation.z = PI / 4
	app.lab.capture_rigids()
	before = JSON.stringify(app.sim.snapshot())
	var below: Dictionary = app.router.execute("modify_property", {"id": 0, "property": "position", "value": [0, 0.6, 0]})
	check("拒绝让已旋转立方体穿过地面且不改现场", not below.ok and before == JSON.stringify(app.sim.snapshot()))
	check("允许把旋转立方体移动到合法高度", app.router.execute("modify_property", {"id": 0, "property": "position", "value": [0, 0.8, 0]}).ok and abs(cube.position.y - 0.8) < 1e-6)
	for mode in Sim.MODES:
		app.create_experiment(mode)
		app.sim.paused = true
		app.lab.freeze_rigids(true)
		app.lab.capture_rigids()
		app.sim.sample()
		var path: String = "res://records/test-user/roundtrip_" + mode + ".json"
		var saved: Dictionary = app.sim.snapshot()
		var ok: bool = app.save_experiment(path).ok
		app.sim.gravity = 2.0
		result = app.load_experiment(path)
		app.lab.capture_rigids()
		var body_error: float = 0.0
		if app.sim.bodies.size() == saved.bodies.size():
			for i in app.sim.bodies.size():
				body_error = maxf(body_error, Sim.distance64(app.sim.bodies[i].p, saved.bodies[i].p))
				body_error = maxf(body_error, Sim.distance64(app.sim.bodies[i].v, saved.bodies[i].v))
				body_error = maxf(body_error, abs(app.sim.bodies[i].m - saved.bodies[i].m))
		else:
			body_error = INF
		check("存档往返 " + mode, ok and result.ok and app.sim.mode == mode and is_equal_approx(app.sim.gravity, saved.gravity) and app.sim.history.size() == saved.history.size() and body_error < 1e-14 and app.sim.rigid_state.size() == saved.rigid_state.size(), {"state_error": body_error, "load": result})
	var corrupt: Dictionary = app.sim.snapshot()
	corrupt["gravity"] = "bad"
	check("存档拒绝损坏数值", not Storage.validate(corrupt).is_empty())
	var badpath: String = "res://records/test-user/corrupt.json"
	Storage.write_json(badpath, corrupt)
	before = JSON.stringify(app.sim.snapshot())
	result = app.load_experiment(badpath)
	check("非法存档不修改当前场景", not result.ok and JSON.stringify(app.sim.snapshot()) == before)
	app.create_experiment("rigid")
	app.sim.paused = false
	app.sim.gravity = 9.81
	app.lab.clear_objects()
	var falling = app.lab.add_rigid([0.0, 5.0, 0.0], [0.0, 0.0, 0.0], 1.0, 0.25)
	# 首次物理同步后记录起点，以引擎真实速度和时间作比较。
	await physics_frame
	await process_frame
	var y0: float = falling.position.y
	var v0: float = falling.linear_velocity.y
	var t0: float = app.sim.time
	for _i in 60:
		await physics_frame
	await process_frame
	var elapsed: float = app.sim.time - t0
	var expected: float = y0 + v0 * elapsed - 0.5 * 9.81 * elapsed * elapsed
	check("Godot刚体自由落体与解析解差 < 0.06m", abs(falling.position.y - expected) < 0.06, {"elapsed": elapsed, "actual_y": falling.position.y, "expected_y": expected, "difference": abs(falling.position.y - expected)})
	var pause_velocity: float = falling.linear_velocity.y
	app.router.execute("set_paused", {"paused": true})
	# 暂停在下一次物理同步时生效；不把已在飞行中的一步算作暂停漂移。
	await physics_frame
	await process_frame
	var frozen_y: float = falling.position.y
	t0 = app.sim.time
	for _i in 30:
		await physics_frame
	await process_frame
	check("暂停冻结实际刚体和仿真时间", abs(falling.position.y - frozen_y) < 1e-6 and app.sim.time == t0)
	app.lab.capture_rigids()
	check("暂停保留刚体速度供继续和存档", abs(app.sim.rigid_state[0].velocity[1] - pause_velocity) < 0.1, {"before_pause": pause_velocity, "saved": app.sim.rigid_state[0].velocity[1]})
	falling.gravity_scale = 0.0
	app.router.execute("set_paused", {"paused": false})
	for _i in 3: await physics_frame
	await process_frame
	check("继续恢复暂停前刚体速度", abs(falling.linear_velocity.y - pause_velocity) < 0.1, falling.linear_velocity.y)
	app.lab.clear_objects()
	app.sim.gravity = 0.0
	app.sim.paused = false
	var left = app.lab.add_rigid([-1.5, 2.0, 0.0], [2.0, 0.0, 0.0], 1.0, 0.5)
	var right = app.lab.add_rigid([1.5, 2.0, 0.0], [-2.0, 0.0, 0.0], 1.0, 0.5)
	left.physics_material_override.bounce = 0.5
	right.physics_material_override.bounce = 0.5
	for _i in 120:
		await physics_frame
	await process_frame
	var energy: float = 0.5 * (left.linear_velocity.length_squared() + right.linear_velocity.length_squared())
	check("实际刚体弹性碰撞交换速度并守恒能量", left.linear_velocity.x < -1.9 and right.linear_velocity.x > 1.9 and abs(energy - 4.0) < 0.08, {"left_vx": left.linear_velocity.x, "right_vx": right.linear_velocity.x, "kinetic_energy": energy})
	app.lab.clear_objects()
	app.lab.make_floor()
	app.sim.gravity = 9.81
	var slippery = app.lab.add_rigid([-3.0, 0.55, -2.0], [3.0, 0.0, 0.0], 1.0, 0.5, "box")
	var rough = app.lab.add_rigid([-3.0, 0.55, 2.0], [3.0, 0.0, 0.0], 1.0, 0.5, "box")
	slippery.physics_material_override.friction = 0.0
	rough.physics_material_override.friction = 0.8
	for _i in 120: await physics_frame
	await process_frame
	check("真实地面接触的摩擦参数生效", slippery.linear_velocity.x > 2.8 and abs(rough.linear_velocity.x) < 1.5, {"mu0_vx": slippery.linear_velocity.x, "mu08_vx": rough.linear_velocity.x})
	app.sim.paused = true
	app.lab.freeze_rigids(true)
	app.lab.capture_rigids()
	app.sim.sample()
	result = app.write_report()
	check("报告与CSV实际写入且引用实测样本", result.ok and FileAccess.file_exists(result.get("report", "")) and FileAccess.file_exists(result.get("csv", "")), result)
	var Client = preload("res://scripts/ai_client.gd")
	check("API地址拒绝明文远端和用户信息", not Client.valid_endpoint("http://example.com/v1/chat/completions") and not Client.valid_endpoint("https://name:secret@example.com/x") and Client.valid_endpoint("http://127.0.0.1:18765/v1/chat/completions") and Client.valid_endpoint("https://api.example.com/v1/chat/completions"))
	var failures: int = results.filter(func(row): return not row.passed).size()
	Storage.write_json("res://records/core-test-results.json", {"engine": Engine.get_version_info().string, "platform": OS.get_name(), "results": results, "failures": failures})
	app.queue_free()
	await process_frame
	quit(1 if failures > 0 else 0)
