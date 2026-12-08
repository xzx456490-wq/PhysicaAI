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
	await submit_fixture(port, "/fixture", "用实际计算说明这套沙盒的物理行为。")
	var transcript: String = app.transcript.get_parsed_text()
	check("HTTP real five solar tool calls and numerical readback", not app.ai.busy and app.ai.rounds == 4 and app.ai.call_count == 5 and transcript.contains("本机夹具已核对太阳体积") and app.sim.bodies.size() == 12 and absf(app.sim.bodies[0].m - 0.1) < 1e-12)
	# Reproduce the observed elapsed time and number of retained measurements.
	app.sim.time = 90.0
	app.sim.sample()
	app.sim.time = 90.1
	app.sim.sample()
	app.sim.time = 90.15
	var frozen := state()
	var undo_depth: int = app.undo_stack.size()
	await submit_fixture(port, "/retry-loop", "请预演地球未来十年的轨道。")
	transcript = app.transcript.get_parsed_text()
	check("oversize request is rejected twice then stops before six rounds", not app.ai.busy and app.ai.rounds == 3 and app.ai.call_count == 3 and transcript.contains("已停止重复预演") and transcript.contains("不会自动缩短") and not transcript.contains("达到6轮"))
	check("failed preview keeps measures and pre-existing successful edits", frozen == state() and undo_depth == app.undo_stack.size() and transcript.contains("此前已执行的操作保留"))
	await submit_fixture(port, "/retry-corrected", "我改成只看未来 30 天，请预演地球。")
	transcript = app.transcript.get_parsed_text()
	check("separate request with correct parameter recovers after one reject", not app.ai.busy and app.ai.rounds == 4 and app.ai.call_count == 3 and transcript.contains("本机夹具已核对实际预演 30 天") and frozen == state())
	await submit_fixture(port, "/retry-mixed", "分别预演地球十年、一天和两天。")
	transcript = app.transcript.get_parsed_text()
	check("valid previews mixed with repeated invalid ones are preserved without evading retry limit", not app.ai.busy and app.ai.rounds == 3 and app.ai.call_count == 5 and transcript.contains("成功的预演结果和此前已执行的操作保留") and not transcript.contains("达到6轮") and frozen == state())

func impact_body(uid: int, label: String, x: float, vx: float) -> Dictionary:
	var body := Sim.body(label, 1e-7, [x,0.0,0.0], [vx,0.0,0.0])
	body.merge({"uid": uid, "kind": "planet", "physical_radius": 0.001}, true)
	return body

func run_budget_cases() -> void:
	app.sim.reset("orbit")
	app.sim.paused = true
	var pristine := state()
	var regular := t("preview_orbits", {"name": "月球", "reference_name": "地球", "duration_days": 3.0})
	check("ordinary preview runs full requested time and bills only actual pair work", regular.ok and regular.complete and regular.stop_reason.is_empty() and absf(regular.calculated_days - 3.0) < 1e-8 and regular.orbital_pair_work == 45 * regular.orbital_substeps and regular.orbital_pair_work <= regular.pair_work_budget and state() == pristine)

	var successful_comparison := t("compare_experiments", {"duration": 0.01, "perturbation": 0.000001})
	check("ordinary comparison returns both actual aligned endpoints", successful_comparison.ok and successful_comparison.complete and absf(successful_comparison.calculated_duration - 0.01) < 1e-10 and is_equal_approx(successful_comparison.timeline[-1].elapsed, successful_comparison.calculated_duration) and successful_comparison.orbital_pair_work <= successful_comparison.pair_work_budget and state() == pristine)
	var partial_comparison := Router.compare_numeric_system(app.sim, 0.10, 0.000001, 1200)
	check("comparison shares the hard pair budget and reports only its actual overlapping elapsed time", not partial_comparison.ok and not partial_comparison.complete and not partial_comparison.has("timeline") and partial_comparison.error.contains("预算") and partial_comparison.error.contains("共同实算") and partial_comparison.orbital_pair_work <= 1200 and partial_comparison.calculated_duration > 0 and partial_comparison.calculated_duration < partial_comparison.requested_duration and partial_comparison.calculated_duration == minf(partial_comparison.first_calculated_duration, partial_comparison.second_calculated_duration) and state() == pristine)

	# Force a real high-energy, already-touching impact. First pass costs one
	# pair and creates six bodies. Their first step costs 15, not 1 or 3.
	app.sim.bodies = [impact_body(0, "飞船A", -0.00095, 75.0), impact_body(1, "飞船B", 0.00095, -75.0)]
	app.sim.rebaseline()
	pristine = state()
	var blocked: Dictionary = app.router.solar_preview({"name": "飞船A", "duration_days": 0.01}, 15)
	check("six-fragment rescan is charged before any time can be spent", blocked.ok and not blocked.complete and blocked.calculated_days == 0.0 and blocked.stop_reason.contains("预算") and blocked.orbital_pair_work == 1 and blocked.events.size() == 1 and blocked.events[0].fragment_details.size() == 6 and state() == pristine)
	var advanced: Dictionary = app.router.solar_preview({"name": "飞船A", "duration_days": 0.001}, 16)
	check("same actual six-fragment impact advances when exactly enough pair budget is supplied", advanced.ok and advanced.complete and absf(advanced.calculated_days - 0.001) < 1e-8 and advanced.orbital_pair_work == 16 and advanced.events.size() == 1 and state() == pristine)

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
	var large := t("modify_property", {"uid":made.uid,"property":"radius_km","value":1e11,"mass_policy":"constant_mass"})
	check("extreme physical radius preserved; visual limit explicitly reported", large.ok and large.display_scale_limited and absf(large.after.radius_km/1e11 - 1.0)<1e-12 and large.after.display_radius == 10.0)
	check("extreme resize undo exact", app.undo_last().ok and state() == identity_before)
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
	var snapshot_before_preview := state()
	app.submit_chat("/预演 地球 3652.5 太阳")
	check("local command also rejects long horizon instead of silently clipping", state() == snapshot_before_preview and app.transcript.get_parsed_text().contains("不会自动缩短"))
	var preview := t("preview_orbits", {"name":"地球", "reference_name":"太阳", "duration_days":0.005})
	check("short preview computes actual elapsed and leaves scene intact", preview.ok and preview.complete and absf(preview.calculated_days - 0.005) < 1e-8 and preview.target_survives and preview.final_distance_au > 0.0 and state() == snapshot_before_preview)
	run_budget_cases()
	print("sandbox_router failures=", failures)
	quit(1 if failures else 0)
