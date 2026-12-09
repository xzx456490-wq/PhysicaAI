extends SceneTree
## Targeted solar tool boundary checks. No real model, HTTP, or credentials required.
const Router = preload("res://scripts/tool_router.gd")
const Sim = preload("res://scripts/simulation.gd")
var app
var failures := 0

func _initialize() -> void: call_deferred("run")

func check(label: String, ok: bool) -> void:
	print(("PASS " if ok else "FAIL ") + label)
	if not ok: failures += 1

func state() -> String: return JSON.stringify(app.sim.snapshot(), "", true, true)
func t(name: String, args := {}) -> Dictionary: return app.router.execute(name, args)

func submit_fixture(port: int, path: String, prompt: String) -> void:
	app.ai.api_key = ""
	app.ai.endpoint = "http://127.0.0.1:%d%s" % [port, path]
	app.ai.model = "local-solar-fixture"
	app.submit_chat(prompt)
	var deadline: int = Time.get_ticks_msec() + 8000
	while app.ai.busy and Time.get_ticks_msec() < deadline: await process_frame

func run_http_cases(port: int) -> void:
	var baseline := state()
	var depth: int = app.undo_stack.size()
	await submit_fixture(port, "/direct", "新增HTTP恒星，在地球旁添加HTTP黑洞，并把太阳体积改成原来的十分之一。不要预演，直接执行。")
	check("HTTP validated edit batch visible without confirmation or time advance", not app.ai.busy and app.ai.rounds == 3 and app.ai.call_count == 4 and absf(app.sim.bodies[0].m - 0.1) < 1e-12 and app.sim.bodies.size() == 12 and app.sim.paused and app.undo_stack.size() == depth + 1 and "已核对实际现场" in app.transcript.get_parsed_text())
	app.submit_chat("/撤销")
	check("one chat undo restores entire HTTP batch", baseline == state() and app.undo_stack.size() == depth)
	await submit_fixture(port, "/invalid", "增加一个测试天体，然后修改它的质量。")
	check("invalid final edit rolls back whole HTTP transaction", not app.ai.busy and app.ai.call_count == 1 and "已拒绝整组" in app.transcript.get_parsed_text() and baseline == state() and app.undo_stack.size() == depth)
	await submit_fixture(port, "/duplicate", "增加两颗测试天体。")
	check("duplicated HTTP call IDs reject both scene writes", not app.ai.busy and app.ai.call_count == 0 and baseline == state() and app.undo_stack.size() == depth)
	# Explicitly exercise AIClient even if submit_chat recognizes a no-op locally.
	app.ai.endpoint = "http://127.0.0.1:%d/hypothesis" % port
	app.ai.send_prompt("如果在地球旁边放一个黑洞会怎样？先别执行，只解释。")
	var deadline := Time.get_ticks_msec() + 8000
	while app.ai.busy and Time.get_ticks_msec() < deadline: await process_frame
	check("malicious tool on hypothetical turn cannot modify live scene", not app.ai.busy and "只读通过" in app.transcript.get_parsed_text() and state() == baseline and app.undo_stack.size() == depth)

func impact_body(uid: int, label: String, x: float, vx: float) -> Dictionary:
	var body := Sim.body(label, 1e-7, [x,0.0,0.0], [vx,0.0,0.0])
	body.merge({"uid": uid, "kind": "planet", "physical_radius": 0.001}, true)
	return body

func run_budget_cases() -> void:
	app.sim.reset("orbit")
	app.sim.paused = true
	var pristine := state()
	var regular: Dictionary = app.router.solar_preview({"name": "月球", "reference_name": "地球", "duration_days": 3.0})
	check("internal integration runs full requested time and bills only actual pair work", regular.ok and regular.complete and regular.stop_reason.is_empty() and absf(regular.calculated_days - 3.0) < 1e-8 and regular.orbital_pair_work == 45 * regular.orbital_substeps and regular.orbital_pair_work <= regular.pair_work_budget and state() == pristine)

	var successful_comparison := t("compare_experiments", {"duration": 0.01, "perturbation": 0.000001})
	check("ordinary comparison returns both actual aligned endpoints", successful_comparison.ok and successful_comparison.complete and absf(successful_comparison.calculated_duration - 0.01) < 1e-10 and is_equal_approx(successful_comparison.timeline[-1].elapsed, successful_comparison.calculated_duration) and successful_comparison.orbital_pair_work <= successful_comparison.pair_work_budget and state() == pristine)
	var partial_comparison := Router.compare_numeric_system(app.sim, 0.10, 0.000001, 1200)
	check("comparison shares the hard pair budget and reports only its actual overlapping elapsed time", not partial_comparison.ok and not partial_comparison.complete and not partial_comparison.has("timeline") and partial_comparison.error.contains("预算") and partial_comparison.error.contains("共同实算") and partial_comparison.orbital_pair_work <= 1200 and partial_comparison.calculated_duration > 0 and partial_comparison.calculated_duration < partial_comparison.requested_duration and partial_comparison.calculated_duration == minf(partial_comparison.first_calculated_duration, partial_comparison.second_calculated_duration) and state() == pristine)

	# Three bodies initially cost three pairs. Once an ordinary contact
	# coalesces them there are two bodies left, so the rescan costs one.
	app.sim.bodies = [impact_body(0, "飞船A", -0.00095, 75.0), impact_body(1, "飞船B", 0.00095, -75.0), impact_body(2,"远处天体",1.0,0.0)]
	app.sim.rebaseline()
	pristine = state()
	var blocked: Dictionary = app.router.solar_preview({"name": "飞船A", "duration_days": 0.01}, 3)
	check("post-merge rescan needs budget before any time can be spent", blocked.ok and not blocked.complete and blocked.calculated_days == 0.0 and blocked.stop_reason.contains("预算") and blocked.orbital_pair_work == 3 and blocked.events.size() == 1 and blocked.events[0].type=="merge" and not blocked.events[0].has("fragment_uids") and state() == pristine)
	var advanced: Dictionary = app.router.solar_preview({"name": "飞船A", "duration_days": 0.001}, 4)
	check("same contact advances with the reduced post-merge pair count", advanced.ok and advanced.complete and absf(advanced.calculated_days - 0.001) < 1e-8 and advanced.orbital_pair_work == 4 and advanced.events.size() == 1 and state() == pristine)

func run() -> void:
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	t("set_paused", {"paused": true})
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--sandbox-http-port="):
			var port := arg.get_slice("=", 1).to_int()
			if port < 1 or port > 65535:
				quit(1)
				return
			await run_http_cases(port)
			quit(1 if failures else 0)
			return
	var rows: Array = t("list_objects").objects
	var sun: Dictionary = rows[0]
	var before := state()
	var undo_len: int = app.undo_stack.size()
	for args in [
		{"uid": sun.uid, "id": 0, "property": "mass", "value": 2},
		{"name":"?", "property":"mass", "value":2},
		{"name":"太阳", "property":"volume_factor", "value":1e55},
		{"name":"太阳", "property":"volume_factor", "value": INF},
		{"name":"太阳", "property":"volume_factor", "value":0.5, "mass_policy":"typo"},
		{"name":"太阳", "property":"mass", "value":2, "mass_policy":"constant_mass"},
		{"uid":0.25, "property":"velocity", "value":[0,0,1]},
		{"id":0, "property":"radius_km", "value":-1}]:
		check("invalid solar edit rejected " + str(args.keys()), not t("modify_property", args).ok)
	check("rejects are atomic for scene + undo", state() == before and app.undo_stack.size() == undo_len)
	# A chat tool may have looked up Earth an HTTP round earlier. The anchor must
	# come from the commit epoch, not coordinates cached at query time.
	var anchor_idx := Router.solar_index(app.sim.bodies, {"name":"地球"})
	var queried:Dictionary = t("list_objects").objects[anchor_idx]
	app.sim.paused=false
	app.sim.step(0.0002)
	app.sim.paused=true
	var earth_now:Dictionary=app.sim.bodies[anchor_idx]
	var move:float=Sim.distance64(queried.position_au, earth_now.p)
	var near := {"name":"相对测试黑洞","kind":"black_hole","relative_to":"地球","position":[0.0,0.02,0.0],"velocity":[0.0,0.1,0.0]}
	var live_epoch:=state()
	var relative := t("spawn_object", near)
	var expect_p:Array=[earth_now.p[0], earth_now.p[1]+0.02, earth_now.p[2]]
	var expect_v:Array=[earth_now.v[0], earth_now.v[1]+0.1, earth_now.v[2]]
	check("relative spawn resolves both offsets at live commit epoch rather than lookup epoch",relative.ok and move>0.0001 and Sim.distance64(relative.object.position_au,expect_p)<1e-12 and Sim.distance64(relative.object.velocity_au_yr,expect_v)<1e-12)
	check("undo live anchored spawn exactly", app.undo_last().ok and state()==live_epoch and app.undo_stack.size()==undo_len)
	near.relative_to = "不存在的星"
	check("unknown relative anchor has zero effects or undo entries", not t("spawn_object", near).ok and state()==live_epoch and app.undo_stack.size()==undo_len)
	var add_star := {"name":"附加恒星", "kind":"star", "mass":1.3, "position":[18,1,2], "velocity":[0,1,0]}
	var made := t("spawn_object", add_star)
	check("named second star actually participates", made.ok and made.object.kind == "star" and made.object.mass_solar == 1.3)
	if not made.ok: quit(1); return
	var n: int = app.sim.bodies.size()
	check("duplicate name cannot select wrong star", not t("spawn_object", add_star).ok and app.sim.bodies.size() == n)
	var bh := t("spawn_object", {"kind":"black_hole","name":"黑洞A","mass":1e5,"position":[20,0,0],"velocity":[0,0,0]})
	check("larger black hole mass & theoretical radius", bh.ok and absf(bh.object.radius_km / 1e5 - 2.953) < 0.01)
	if not bh.ok: quit(1); return
	var bh_before := state()
	check("black hole radius cannot be independently changed", not t("modify_property", {"uid":bh.uid,"property":"radius_km","value":100}).ok and state() == bh_before)
	var edited_bh := t("modify_property", {"uid":bh.uid,"property":"mass","value":2e5})
	check("black hole mass sets its radius", edited_bh.ok and absf(edited_bh.after.radius_km / edited_bh.before.radius_km - 2.0) < 1e-10)
	var mass_keep := t("modify_property", {"uid":made.uid,"property":"volume_factor","value":0.1,"mass_policy":"constant_mass"})
	check("explicit constant_mass changes only radius/density", mass_keep.ok and mass_keep.before.mass_solar == mass_keep.after.mass_solar and absf(mass_keep.after.density_kg_m3 / mass_keep.before.density_kg_m3 - 10.0) < 1e-8)
	var identity_before := state()
	var depth_before: int = app.undo_stack.size()
	var identity := t("modify_property", {"uid":made.uid,"property":"volume_factor","value":1.0})
	check("identity resize doesn't waste an undo or rebaseline history", identity.ok and depth_before == app.undo_stack.size() and identity_before == state())
	# This test measures validation and authoring clamps, not contact. A
	# 1e11-km surface when collisions are enabled would also engulf the
	# black hole in this fixture and the result would be a capture.
	var policy_before:String=app.sim.collision_mode
	app.sim.collision_mode="ignore"
	var before_clamp:=state()
	var large := t("modify_property", {"uid":made.uid,"property":"radius_km","value":1e11,"mass_policy":"constant_mass"})
	check("extreme physical radius preserved; visual limit explicitly reported", large.ok and large.display_scale_limited and absf(large.after.radius_km/1e11 - 1.0)<1e-12 and large.after.display_radius == 10.0)
	check("extreme resize undo exact", app.undo_last().ok and state() == before_clamp)
	app.sim.collision_mode=policy_before
	var by_volume := t("modify_property", {"uid":made.uid,"property":"volume_km3","value":mass_keep.after.volume_km3 * 2.0})
	check("absolute km³ changes volume and mass at default constant density", by_volume.ok and absf(by_volume.after.volume_km3 / by_volume.before.volume_km3 - 2.0)<1e-10 and absf(by_volume.after.mass_solar / by_volume.before.mass_solar - 2.0)<1e-10)
	check("absolute volume undo exact", app.undo_last().ok and state() == identity_before)
	var shrink := t("modify_property", {"name":"太阳","property":"volume_factor","value":0.1})
	check("default constant density changes solar mass and disc", shrink.ok and absf(shrink.after.mass_solar / shrink.before.mass_solar - 0.1) < 1e-12 and absf(shrink.after.display_radius / shrink.before.display_radius - pow(0.1, 1.0 / 3.0)) < 1e-10 and absf(shrink.after.density_kg_m3 / shrink.before.density_kg_m3 - 1.0) < 1e-10)
	var del_before := state()
	var removed := t("remove_object", {"uid": made.uid})
	var after := t("list_objects")
	var shifted: Array = after.objects.filter(func(x): return x.uid == bh.uid)
	check("delete only selected body, stable UID survives index shift", removed.ok and shifted.size() == 1 and shifted[0].id == bh.id-1 and shifted[0].name == "黑洞A")
	check("removed UID rejected", not t("modify_property", {"uid":made.uid, "property":"mass", "value":1.0}).ok)
	check("undo restores all fields and original stable IDs", app.undo_last().ok and state() == del_before)
	var frozen := state()
	var depth: int = app.undo_stack.size()
	for legacy_tool in ["preview_orbits", "propose_sandbox_edit", "propose_placement"]:
		check("AI adapter rejects removed user-facing tool: " + legacy_tool, not t(legacy_tool, {}).ok and state() == frozen and app.undo_stack.size() == depth)
	run_budget_cases()
	print("sandbox_router failures=", failures)
	quit(1 if failures else 0)
