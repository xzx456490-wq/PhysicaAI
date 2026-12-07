extends SceneTree
var app

func _initialize() -> void:
	call_deferred("run")

func measure(a, b, path: String, acc: Dictionary) -> void:
	if a is Dictionary and b is Dictionary and a.keys() == b.keys():
		for k in a:
			measure(a[k], b[k], path + "/" + str(k), acc)
	elif a is Array and b is Array and a.size() == b.size():
		for i in a.size():
			measure(a[i], b[i], path + "/" + str(i), acc)
	elif (a is float or a is int) and (b is float or b is int):
		var delta: float = absf(float(a) - float(b))
		if delta > 0:
			acc.max_delta = maxf(acc.max_delta, delta)
			if acc.differences.size() < 24: acc.differences[path] = delta
			if delta > 0.000001 or not path.begins_with("/rigid_state/"):
				acc.material += 1
	elif a != b:
		acc.differences[path] = "different"
		acc.material += 1

func diff(a: Dictionary, b: Dictionary) -> Dictionary:
	var acc := {"max_delta": 0.0, "differences": {}, "material": 0, "exact": JSON.stringify(a, "", true, true) == JSON.stringify(b, "", true, true)}
	measure(a, b, "", acc)
	return acc

func run() -> void:
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	app.run_tool("create_experiment", {"mode": "rigid"}, false)
	var settle := Time.get_ticks_msec() + 5000
	while app.sim.samples < 5 and Time.get_ticks_msec() < settle:
		await process_frame
	app.run_tool("set_paused", {"paused": true}, false)
	app.lab.capture_rigids()
	var baseline: Dictionary = app.sim.snapshot()
	await create_timer(1.5).timeout
	var reading: Dictionary = app.router.execute("get_experiment_data")
	await create_timer(1.5).timeout
	var mod: Dictionary = app.router.execute("set_gravity", {"value": 1.62})
	var stored: Dictionary = app.undo_stack.back().model
	var saved_native: Array = app.undo_stack.back().native_bodies.duplicate(true)
	app.submit_chat("/撤销")
	app.lab.capture_rigids()
	var restored: Dictionary = app.sim.snapshot()
	var same_native: bool = saved_native.size() == app.lab.rigids.size()
	for i in app.lab.rigids.size():
		var body: RigidBody3D = app.lab.rigids[i]
		same_native = same_native and saved_native[i].transform == body.transform and saved_native[i].sleeping == body.sleeping
	var offset := diff(baseline, stored)
	var check := diff(stored, restored)
	var ok: bool = reading.get("ok", false) and reading.data.retained_samples >= 5 and mod.get("ok", false) and restored.gravity == baseline.gravity and same_native and check.material == 0
	print("REPLAY " + JSON.stringify({"initial_to_saved": offset, "saved_to_restored": check, "restored_native_exact": same_native, "samples": restored.samples, "gravity": restored.gravity, "paused": restored.paused, "ok": ok}))
	quit(0 if ok else 1)
