extends SceneTree
## Swept manual edits: a position edit must route through the solver's own
## swept contact check (Simulation.sweep_move / apply_swept_edit) instead of
## teleporting through another body. Run headless:
## godot --headless --path . --script tests/solar_edit_sweep_test.gd
const Sim = preload("res://scripts/simulation.gd")
const KM := 149597870.7
var app
var failures := 0

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, label: String, extra = null) -> void:
	print(("PASS " if ok else "FAIL ") + label + (" " + JSON.stringify(extra) if extra != null else ""))
	if not ok:
		failures += 1

func make_body(uid: int, label: String, mass: float, p: Array, v: Array, radius_km: float, kind: String) -> Dictionary:
	var b := Sim.body(label, mass, p, v, 0.085)
	b.merge({"uid": uid, "kind": kind, "physical_radius": radius_km / KM}, true)
	return b

func fixture() -> void:
	app.sim.reset("orbit")
	app.sim.bodies = [
		make_body(0, "地球", 3.00349e-6, [0.0, 0.0, 0.0], [0.0, 0.0, 0.0], 6371.0, "planet"),
		make_body(1, "水星", 1.66011e-7, [0.001, 0.0, 0.0], [0.0, 0.0, 0.0], 2440.0, "planet"),
	]
	app.sim.rebaseline()

func edit_position(uid: int, target: Array) -> Dictionary:
	return app.router.execute("modify_property", {"uid": uid, "property": "position", "value": target})

func run() -> void:
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	app.create_experiment("orbit")
	app.local_command("/暂停")

	# 1. Running: drag Mercury straight across Earth. The segment passes
	# through the contact sphere, so the edit must settle at the crossing
	# point with a merge event instead of teleporting Mercury to the far side.
	fixture()
	app.sim.paused = false
	var before_count: int = app.sim.bodies.size()
	var r1: Dictionary = edit_position(1, [-0.001, 0.0, 0.0])
	var ev1: Dictionary = app.sim.events.back() if not app.sim.events.is_empty() else {}
	check(r1.ok and not (r1.get("edit_collision", {}) as Dictionary).is_empty()
		and String(r1.edit_collision.get("type", "")) == "merge"
		and app.sim.bodies.size() == before_count - 1
		and String(ev1.get("survivor", "")) == "地球"
		and String(ev1.get("removed", "")) == "水星",
		"running drag across Earth merges at crossing point", r1.get("edit_collision", {}))
	var undo1: Dictionary = app.undo_last()
	check(undo1.ok and app.sim.bodies.size() == before_count
		and app.sim.bodies[1].name == "水星",
		"merge from a swept edit is undoable")

	# 2. Paused: the same drag must settle at once, not wait for resume.
	fixture()
	app.sim.paused = true
	var r2: Dictionary = edit_position(1, [-0.001, 0.0, 0.0])
	check(r2.ok and not (r2.get("edit_collision", {}) as Dictionary).is_empty()
		and String(r2.edit_collision.get("type", "")) == "merge"
		and app.sim.bodies.size() == 1,
		"paused drag across Earth settles immediately", r2.get("edit_collision", {}))

	# 3. A move that stops short of contact must not invent a collision.
	fixture()
	app.sim.paused = true
	var r3: Dictionary = edit_position(1, [0.0002, 0.0, 0.0])
	check(r3.ok and (r3.get("edit_collision", {}) as Dictionary).is_empty()
		and app.sim.events.is_empty()
		and app.sim.bodies[1].p == [0.0002, 0.0, 0.0],
		"move stopping short of contact has no event and lands on target", r3)

	# 4a. Dragging a planet across the black ball captures it at the crossing
	# point, exactly like integrated motion. The planet starts outside the
	# ball (0.07 AU > 0.056 AU) and the drag crosses it.
	app.sim.reset("orbit")
	var hole := Sim.body("黑洞", 10.0, [0.0, 0.0, 0.0], [0.0, 0.0, 0.0], 0.14)
	hole.merge({"uid": 0, "kind": "black_hole", "physical_radius": Sim.schwarzschild_radius_au(10.0)}, true)
	var planet := make_body(1, "行星", 3.00349e-6, [0.07, 0.0, 0.0], [0.0, 0.0, 0.0], 6371.0, "planet")
	app.sim.bodies = [hole, planet]
	app.sim.rebaseline()
	app.sim.paused = true
	var r4: Dictionary = edit_position(1, [-0.07, 0.0, 0.0])
	var ev4: Dictionary = app.sim.events.back() if not app.sim.events.is_empty() else {}
	check(r4.ok and String(r4.edit_collision.get("type", "")) == "capture"
		and String(ev4.get("cause", "")) != "tidal_disruption"
		and app.sim.bodies.size() == 1,
		"drag across the black ball captures instead of teleporting",
		{"edit_collision": r4.get("edit_collision", {})})

	# 4b. Crossing a black hole's tidal radius (but not its ball) disrupts
	# the planet into tidal parcels, exactly like integrated motion. The
	# hole needs a small draw radius (0.0001) so its ball (4e-5 AU) stays
	# smaller than the tidal radius; with the default draw the drag in 4a
	# would capture first.
	app.sim.reset("orbit")
	var small_hole := Sim.body("黑洞", 10.0, [0.0, 0.0, 0.0], [0.0, 0.0, 0.0], 0.0001)
	small_hole.merge({"uid": 0, "kind": "black_hole", "physical_radius": Sim.schwarzschild_radius_au(10.0)}, true)
	var planet2 := make_body(1, "行星", 3.00349e-6, [0.01, 0.0, 0.0], [0.0, 0.0, 0.0], 6371.0, "planet")
	app.sim.bodies = [small_hole, planet2]
	app.sim.rebaseline()
	app.sim.paused = true
	var tide := Sim.tidal_radius_au(small_hole, planet2)
	var r4b: Dictionary = edit_position(1, [-0.01, 0.0, 0.0])
	var ev4b: Dictionary = app.sim.events.back() if not app.sim.events.is_empty() else {}
	check(r4b.ok and String(r4b.edit_collision.get("type", "")) == "fragment"
		and String(ev4b.get("cause", "")) == "tidal_disruption"
		and app.sim.bodies.size() == 3,
		"drag across tidal radius disrupts instead of teleporting",
		{"tidal_radius_au": tide, "edit_collision": r4b.get("edit_collision", {})})

	# 5. A velocity edit relocates nothing, so no sweep and no event.
	fixture()
	app.sim.paused = true
	var r5: Dictionary = app.router.execute("modify_property", {"uid": 1, "property": "velocity", "value": [0.5, 0.0, 0.0]})
	check(r5.ok and (r5.get("edit_collision", {}) as Dictionary).is_empty()
		and app.sim.events.is_empty()
		and app.sim.bodies[1].p == [0.001, 0.0, 0.0],
		"velocity edit moves no body and triggers no collision", r5)

	# 6. Sweep query itself: no crossing, grazing miss, and starting inside.
	var sim2 := Sim.new()
	sim2.reset("orbit")
	sim2.bodies = [
		make_body(0, "地球", 3.00349e-6, [0.0, 0.0, 0.0], [0.0, 0.0, 0.0], 6371.0, "planet"),
		make_body(1, "水星", 1.66011e-7, [0.001, 0.0, 0.0], [0.0, 0.0, 0.0], 2440.0, "planet"),
	]
	sim2.rebaseline()
	check(sim2.sweep_move(1, [0.001, 0.0, 0.0], [0.0002, 0.0, 0.0]).is_empty(),
		"sweep_move reports no hit for a stopping-short segment")
	var grazing := sim2.sweep_move(1, [0.001, 0.001, 0.0], [-0.001, 0.001, 0.0])
	check(grazing.is_empty(), "sweep_move reports no hit for a grazing miss at 0.001 AU")
	var inside := sim2.sweep_move(1, [0.0, 0.0, 0.0], [0.001, 0.0, 0.0])
	check(not inside.is_empty() and float(inside.fraction) == 0.0,
		"sweep_move reports fraction 0 when starting inside the contact sphere", inside)

	print("EDIT_SWEEP ", JSON.stringify({"failures": failures}))
	quit(0 if failures == 0 else 1)
