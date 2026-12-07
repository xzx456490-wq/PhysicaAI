extends SceneTree
const Simulation = preload("res://scripts/simulation.gd")
const Planner = preload("res://scripts/placement_preview.gd")

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var sim := Simulation.new()
	sim.reset("orbit")
	var original: Dictionary = sim.snapshot()
	var failures := 0
	for mode in ["impact", "flyby", "orbit"]:
		var plan: Dictionary = Planner.build(sim, 1, mode, "测试候选")
		print(mode, " ok=", plan.get("ok"), " hit=", plan.get("target_hit"), " complete=", plan.get("complete"),
			" elapsed(days)=", plan.get("elapsed_days"), " count=", plan.get("path",[]).size(),
			" min_gap(km)=", plan.get("sampled_min_gap_km"), " result=", plan.get("summary",plan.get("error")))
		if not plan.get("ok",false): failures += 1; continue
		if plan.target_hit != (mode == "impact") or plan.complete != (mode != "impact"): failures += 1
		if plan.path.size() <= 3 or plan.path.size() != plan.relative_path.size() or plan.path.size() != plan.ref_path.size(): failures += 1
		if plan.spawn_args.position != plan.path[0] or plan.ref_path[0] != original.bodies[1].p: failures += 1
		if mode == "impact" and (plan.impact_position.size() != 3 or plan.relative_impact_position.size() != 3): failures += 1
		if mode == "impact" and (not plan.impact.has("event_id") or plan.impact_time_days <= 0.0): failures += 1
		for sample in plan.relative_path.size():
			for axis in 3:
				if absf(plan.path[sample][axis] - plan.ref_path[sample][axis] - plan.relative_path[sample][axis]) > 1e-14: failures += 1
		if not is_same(sim.snapshot(),original) and sim.snapshot() != original: failures += 1
	if Planner.build(sim, 1, "orbit", "月球").get("ok",false): failures += 1
	if Planner.build(sim, 99999, "impact", "测试候选").get("ok",false): failures += 1
	if Planner.build(sim, 1, "impact", "测试候选", 100).get("ok",false): failures += 1
	print("placement solver smoke failures=",failures)
	quit(1 if failures > 0 else 0)
