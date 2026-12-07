extends SceneTree
## Disk persistence for real collision history plus corrupt fixture rejection.
const Simulation = preload("res://scripts/simulation.gd")
const Storage = preload("res://scripts/storage.gd")
var app
var failures := 0

func _initialize() -> void: call_deferred("run")

func check(label: String, ok: bool, context: String = "") -> void:
	print(("PASS " if ok else "FAIL ") + label + (" | " + context if not context.is_empty() else ""))
	if not ok: failures += 1

func add_body(label: String, mass: float, p: Array, v: Array, r: float) -> Dictionary:
	var b := Simulation.body(label, mass, p, v, 0.045)
	b.merge({"kind": "planet", "uid": app.sim.allocate_uid(), "physical_radius": r})
	app.sim.bodies.append(b)
	return b

# JSON integers reload as floats, and floating scalar text can round slightly.
func same_payload(a, b) -> bool:
	if (a is float or a is int) and (b is float or b is int):
		if a is int or b is int: return float(a) == float(b)
		return absf(float(a) - float(b)) <= maxf(maxf(absf(a), absf(b)) * 1e-12, 1e-15)
	if a is Dictionary and b is Dictionary:
		return a.size() == b.size() and a.keys().all(func(k): return b.has(k) and same_payload(a[k], b[k]))
	if a is Array and b is Array:
		for i in a.size():
			if i >= b.size() or not same_payload(a[i], b[i]): return false
		return a.size() == b.size()
	return a == b

func current_state() -> String:
	return JSON.stringify(app.sim.snapshot(), "", true, true)

func rejects(label: String, invalid: Dictionary) -> void:
	var before := current_state()
	var steps: int = app.undo_stack.size()
	var path: String = app.data_directory.path_join("bad-impact-fixture.json")
	var wrote := Storage.write_json(path, invalid)
	var result: Dictionary = app.load_experiment(path)
	check(label, wrote == OK and not result.ok and current_state() == before and app.undo_stack.size() == steps, result.get("error", ""))

func run() -> void:
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	app.run_tool("set_paused", {"paused": true}, false)
	app.sim.bodies.clear()
	add_body("靶星", 3e-6, [-0.002, 0.0, 0.0], [5.0, 0.0, 0.0], 0.001)
	add_body("撞体", 1e-6, [0.002, 0.0, 0.0], [-2.0, 0.0, 0.0], 0.001)
	app.sim.step(0.001)
	var created: Array = app.sim.events
	check("real first impact generated gravitating fragments", created.size() == 1 and created[0].type == "fragment" and created[0].fragment_uids.size() >= 3)
	if created.size() != 1 or created[0].type != "fragment":
		quit(1)
		return
	var first: Dictionary = created[0]
	var descendant: Dictionary = app.sim.bodies[0]
	var branch: float = float(descendant.physical_radius)
	var desired: Array = descendant.p.duplicate()
	desired[0] += branch * 0.9 # Deliberate physical contact, not display-size overlap.
	add_body("二次撞体", descendant.m * 0.25, desired, descendant.v.duplicate(), branch * 0.2)
	app.sim.step(1e-7)
	check("real secondary impact points to parent event", created.size() >= 2 and int(created[-1].generation) == 1 and int(first.event_id) in created[-1].parent_event_ids)
	if created.size() < 2:
		quit(1)
		return
	var good: Dictionary = app.sim.snapshot()
	var path: String = app.data_directory.path_join("actual-impact-fixture.json")
	var saved: Dictionary = app.save_experiment(path)
	app.sim.reset("orbit")
	var loaded: Dictionary = app.load_experiment(path)
	check("actual app saves and reloads collision data and descendant lineage", saved.ok and loaded.ok and same_payload(app.sim.events, good.events) and same_payload(app.sim.bodies, good.bodies), loaded.get("error", ""))
	if not loaded.ok:
		quit(1)
		return
	var report: Dictionary = app.write_report()
	var content := FileAccess.get_file_as_string(report.get("report", ""))
	check("experiment report describes coupled energy, up to six pieces, and historical parents", report.ok and content.contains("耦合能超过") and content.contains("最多6块") and content.contains("父事件 ID") and content.contains("|2|"))

	var older: Dictionary = good.duplicate(true)
	older.events.pop_front()
	check("history may legitimately start after referenced parent rolls out", Storage.validate(older).is_empty())
	path = app.data_directory.path_join("retained-impact-fixture.json")
	var old_write := Storage.write_json(path, older)
	var old_loaded: Dictionary = app.load_experiment(path)
	check("actual importer preserves reference to old event no longer in retained window", old_write == OK and old_loaded.ok and app.sim.events[0].parent_event_ids.any(func(x): return int(x) == 1))

	var legacy: Dictionary = good.duplicate(true)
	for item in legacy.events:
		for field in ["fragment_details", "generation", "parent_event_ids", "coupled_energy", "impact_direction", "contact_position", "contact_normal", "incidence", "projectile_mass_fraction"]:
			item.erase(field)
	for body in legacy.bodies:
		body.erase("last_impact_id")
		body.erase("impact_generation")
	check("legacy saves without optional lineage still pass", Storage.validate(legacy).is_empty())

	var corrupt: Dictionary = good.duplicate(true)
	corrupt.events[1].parent_event_ids = [2]
	rejects("disk rejects self-reference", corrupt)
	corrupt = good.duplicate(true)
	corrupt.events[1].parent_event_ids = [1, 1]
	rejects("disk rejects duplicate parent", corrupt)
	corrupt = good.duplicate(true)
	corrupt.events[1].parent_event_ids = [3]
	rejects("disk rejects future parent", corrupt)
	corrupt = good.duplicate(true)
	corrupt.events[1].event_id = 3
	corrupt.events[1].parent_event_ids = [2]
	corrupt.next_event = 4
	rejects("disk rejects reference to hole in retained history", corrupt)
	corrupt = good.duplicate(true)
	corrupt.events[1].generation = 0
	rejects("disk rejects generation inconsistent with a retained parent", corrupt)
	corrupt = good.duplicate(true)
	corrupt.events[0].fragment_uids.append(corrupt.events[0].fragment_uids[0])
	rejects("disk rejects duplicate debris UID", corrupt)
	corrupt = good.duplicate(true)
	corrupt.events[0].fragment_uids = [0, 1, 2, 3, 4, 5, 6]
	rejects("disk rejects more than six debris in one event", corrupt)
	corrupt = good.duplicate(true)
	corrupt.events[0].fragment_details[-1].uid = corrupt.events[0].fragment_details[0].uid
	rejects("disk rejects duplicate physical debris entries", corrupt)
	corrupt = good.duplicate(true)
	corrupt.events[0].fragment_details[0].mass_solar *= 0.1
	rejects("disk rejects forged total fragment mass", corrupt)
	corrupt = good.duplicate(true)
	corrupt.events[0].fragment_details[0].velocity_au_yr = [0, 0, "速度"]
	rejects("disk rejects nonnumeric debris velocity", corrupt)
	corrupt = good.duplicate(true)
	corrupt.events[0].coupled_energy = corrupt.events[0].impact_energy * 2.0
	rejects("disk rejects coupled energy above delivered energy", corrupt)
	corrupt = good.duplicate(true)
	corrupt.events[0].impact_direction = [1, 1, 1]
	rejects("disk rejects invalid direction vector", corrupt)
	corrupt = good.duplicate(true)
	corrupt.events[0].incidence = -0.2
	rejects("disk rejects invalid incidence", corrupt)
	corrupt = good.duplicate(true)
	corrupt.bodies[0].last_impact_id = corrupt.next_event
	rejects("disk rejects live body reference to a future impact", corrupt)
	corrupt = good.duplicate(true)
	corrupt.bodies[0].erase("impact_generation")
	rejects("disk rejects incomplete descendant lineage", corrupt)
	# A high severity central impact exercises capacity above the old two/three
	# hardcoded schema. Both bodies are still classical toy model bodies.
	app.sim.reset("orbit")
	app.sim.bodies.clear()
	add_body("高能样本 0.00000000004 \"引号\" \\路径", 1e-9, [-9.99e-5, 0, 0], [2.0, 0, 0], 1e-4)
	add_body("高能样本二", 1e-9, [9.99e-5, 0, 0], [-2.0, 0, 0], 1e-4)
	app.sim.step(1e-9)
	var six: Dictionary = app.sim.snapshot()
	var six_path: String = app.data_directory.path_join("six-impact-fixture.json")
	var six_saved: Dictionary = app.save_experiment(six_path)
	var six_loaded: Dictionary = app.load_experiment(six_path)
	check("actual six-piece strike survives app disk round trip", six.events.size() == 1 and six.events[0].get("fragment_uids", []).size() == 6 and six_saved.ok and six_loaded.ok and same_payload(app.sim.events, six.events) and same_payload(app.sim.bodies, six.bodies), six_loaded.get("error", ""))
	# Pre-fix Godot wrote long fixed decimals; these older files remain usable.
	var old_fixed := six_path + ".legacy.json"
	var raw := FileAccess.open(old_fixed, FileAccess.WRITE)
	raw.store_string(JSON.stringify(six, "\t", true, true))
	raw.close()
	check("existing fixed-decimal six-piece save still opens", app.load_experiment(old_fixed).ok)
	var new_raw := FileAccess.get_file_as_string(six_path)
	check("new save uses scientific notation for tiny numeric masses only", new_raw.contains("8.60000000000000029e-10") and same_payload(app.sim.bodies[0].name, six.bodies[0].name))
	var lexical := Storage.exponent_for_small_numbers(JSON.stringify({"text":"中文 0.00000000004 \"引号\" \\路径", "n":-1.25e-20, "x":10.000000005, "npc":17}, "", true, true))
	var decoded = JSON.parse_string(lexical)
	check("scientific conversion preserves literal quoted and escaped text, -tiny number and ordinary fields", decoded is Dictionary and decoded.text == "中文 0.00000000004 \"引号\" \\路径" and absf(decoded.n / (-1.25e-20) - 1.0) < 1e-12 and decoded.x == 10.000000005 and decoded.npc == 17)
	print("IMPACT_STORAGE_FAILURES=", failures)
	quit(1 if failures else 0)
