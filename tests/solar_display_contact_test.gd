extends SceneTree
## Display-contact rule for the edited pair (user decision 2026-12-09,
## "画面即判定"): when the dragged body and another body's drawn discs touch
## on screen while the true gap is inside near_band, the edit settles as a
## merge. The integrator is untouched: pairs that drift together in
## simulation never merge this way.
##
## Headless: guardrail unit tests with synthetic discs injected into
## display_contact_partner (no live camera needed).
## Native + shots: xvfb-run godot --path . --script tests/solar_display_contact_test.gd
##   with PHYSICA_DISPLAY_SHOTS=<absolute directory>.
const Sim = preload("res://scripts/simulation.gd")
const KM := 149597870.7
const CONTACT_KM := 6371.0 + 6052.0 # Earth + Venus physical radii
const NEAR_BAND_KM := 24.0 * CONTACT_KM # ~298,152 km
var app
var lab
var failures := 0
var shots := OS.get_environment("PHYSICA_DISPLAY_SHOTS")

func _initialize() -> void:
	run.call_deferred()

func ck(ok: bool, label: String, extra = null) -> void:
	print(("PASS " if ok else "FAIL ") + label + (" " + JSON.stringify(extra) if extra != null else ""))
	if not ok:
		failures += 1

func slot(label: String) -> int:
	for i in app.sim.bodies.size():
		if app.sim.bodies[i].name == label:
			return i
	return -1

func make_body(uid: int, label: String, mass: float, p: Array, v: Array, radius_km: float, kind: String) -> Dictionary:
	var b := Sim.body(label, mass, p, v, 0.085)
	b.merge({"uid": uid, "kind": kind, "physical_radius": radius_km / KM}, true)
	return b

func make_black_hole(uid: int, label: String, mass: float, p: Array) -> Dictionary:
	var b := Sim.body(label, mass, p, [0.0, 0.0, 0.0], 0.085)
	b.merge({"uid": uid, "kind": "black_hole", "physical_radius": Sim.schwarzschild_radius_au(mass)}, true)
	return b

func fixture_earth_venus() -> void:
	app.sim.reset("orbit")
	app.sim.bodies = [
		make_body(0, "地球", 3.00349e-6, [0.0, 0.0, 0.0], [0.0, 0.0, 0.0], 6371.0, "planet"),
		make_body(1, "金星", 2.44784e-6, [0.001, 0.0, 0.0], [0.0, 0.0, 0.0], 6052.0, "planet"),
	]
	app.sim.rebaseline()

func edit_position(uid: int, target: Array) -> Dictionary:
	return app.router.execute("modify_property", {"uid": uid, "property": "position", "value": target})

func discs_touching(a_center: Vector2, a_r: float, b_center: Vector2, b_r: float) -> Dictionary:
	return {0: Vector4(a_center.x, a_center.y, a_r, a_r), 1: Vector4(b_center.x, b_center.y, b_r, b_r)}

func run() -> void:
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	lab = app.lab
	app.create_experiment("orbit")
	app.local_command("/暂停")

	# ---- U1. Discs touching, true gap inside near_band -> partner found ----
	fixture_earth_venus()
	app.sim.paused = true
	var d1 := discs_touching(Vector2(720, 450), 258.0, Vector2(720 + 480, 450), 230.0)
	ck(lab.edit_encounter.display_contact_partner(1, d1) == 0,
		"U1 discs touching + gap inside near_band reports Earth as partner",
		{"gap_km": (0.001 * KM - CONTACT_KM), "near_band_km": NEAR_BAND_KM})

	# ---- U2. Discs touching, true gap outside near_band -> no partner ----
	app.sim.bodies[1].p = [0.01, 0.0, 0.0]
	app.sim.rebaseline()
	ck(lab.edit_encounter.display_contact_partner(1, d1) == -1,
		"U2 discs touching but gap outside near_band reports no partner",
		{"gap_km": (0.01 * KM - CONTACT_KM), "near_band_km": NEAR_BAND_KM})

	# ---- U3. Discs not touching -> no partner ----
	fixture_earth_venus()
	app.sim.paused = true
	var d3 := discs_touching(Vector2(720, 450), 258.0, Vector2(720 + 600, 450), 230.0)
	ck(lab.edit_encounter.display_contact_partner(1, d3) == -1,
		"U3 discs separate reports no partner", {})

	# ---- U4. Black-hole partner excluded ----
	app.sim.reset("orbit")
	app.sim.bodies = [
		make_body(0, "地球", 3.00349e-6, [0.0, 0.0, 0.0], [0.0, 0.0, 0.0], 6371.0, "planet"),
		make_black_hole(1, "黑洞", 10.0, [0.001, 0.0, 0.0]),
	]
	app.sim.rebaseline()
	ck(lab.edit_encounter.display_contact_partner(0, d1) == -1,
		"U4 black-hole partner is excluded from display contact", {})

	# ---- U5. Edited body is a black hole -> no partner ----
	ck(lab.edit_encounter.display_contact_partner(1, d1) == -1,
		"U5 edited black hole reports no partner", {})

	# ---- U6. Nearest qualifying partner wins ----
	app.sim.reset("orbit")
	app.sim.bodies = [
		make_body(0, "地球", 3.00349e-6, [0.0, 0.0, 0.0], [0.0, 0.0, 0.0], 6371.0, "planet"),
		make_body(1, "金星", 2.44784e-6, [0.001, 0.0, 0.0], [0.0, 0.0, 0.0], 6052.0, "planet"),
		make_body(2, "火星", 3.213e-7, [0.0005, 0.0, 0.0], [0.0, 0.0, 0.0], 3390.0, "planet"),
	]
	app.sim.rebaseline()
	var d6 := {0: Vector4(720, 450, 258, 258), 1: Vector4(720 + 480, 450, 230, 230), 2: Vector4(720 + 300, 450, 200, 200)}
	ck(lab.edit_encounter.display_contact_partner(0, d6) == 2,
		"U6 nearest qualifying partner wins (Mars at 0.0005 AU, not Venus at 0.001 AU)", {})

	# ---- U7. Point parcels (physical_radius 0) have no surface -> no partner ----
	app.sim.reset("orbit")
	app.sim.bodies = [
		make_body(0, "碎流A", 1.0e-6, [0.0, 0.0, 0.0], [0.0, 0.0, 0.0], 0.0, "asteroid"),
		make_body(1, "碎流B", 1.0e-6, [0.001, 0.0, 0.0], [0.0, 0.0, 0.0], 0.0, "asteroid"),
	]
	app.sim.bodies[0].physical_radius = 0.0
	app.sim.bodies[1].physical_radius = 0.0
	app.sim.rebaseline()
	ck(lab.edit_encounter.display_contact_partner(1, d1) == -1,
		"U7 point parcels with no physical radius report no partner", {})

	if not shots.is_empty():
		await native_part()
	print("DISPLAY_CONTACT ", JSON.stringify({"failures": failures}))
	quit(0 if failures == 0 else 1)

func origin() -> Array:
	return lab.get("render_origin_au") if "render_origin_au" in lab else [0.0, 0.0, 0.0]

func local_point(p: Array) -> Vector3:
	var o := origin()
	return Vector3((float(p[0]) - float(o[0])) * lab.WORLD_PER_AU,
		(float(p[1]) - float(o[1])) * lab.WORLD_PER_AU,
		(float(p[2]) - float(o[2])) * lab.WORLD_PER_AU)

func freeze_view(p: Array, dist: float) -> void:
	lab.release_view()
	lab.skip_flight()
	lab.target = local_point(p)
	lab.distance = dist
	lab.azimuth = 0.0
	lab.elevation = 0.08
	lab.update_camera()

func disc_px(idx: int) -> Dictionary:
	var cam: Camera3D = lab.camera
	var c: Vector3 = lab.bodies_visual[idx].global_position
	var xy: Vector2 = cam.unproject_position(c)
	var r: float = lab.visual_radius(idx)
	var edge: Vector2 = cam.unproject_position(c + cam.global_basis.x * r)
	return {"center": [xy.x, xy.y], "radius_px": xy.distance_to(edge)}

func save_frame(tag: String) -> void:
	if shots.is_empty():
		return
	await RenderingServer.frame_post_draw
	var a := Engine.get_frames_drawn()
	for _i in 2:
		await RenderingServer.frame_post_draw
	var image: Image = root.get_texture().get_image()
	ck(image != null and not image.is_empty() and image.save_png(shots.path_join(tag + ".png")) == OK and Engine.get_frames_drawn() > a,
		"saved frame: " + tag)

func native_part() -> void:
	# ---- N1. Close-up (camera 0.02 on Earth): drag Venus toward Earth.
	# The merge must happen at first visual touch, while the true gap is
	# still > contact distance (12,423 km) — not at true contact.
	app.create_experiment("orbit")
	app.local_command("/暂停")
	lab.selected_id = -1
	var initial_bodies: int = app.sim.bodies.size()
	var e := slot("地球")
	var v := slot("金星")
	var earth: Dictionary = app.sim.bodies[e]
	var venus: Dictionary = app.sim.bodies[v]
	var cam: Camera3D = lab.camera
	freeze_view(earth.p.duplicate(), 0.02)
	lab.update_visuals()
	lab.update_camera()
	var cam_x := cam.global_basis.x
	var start_au: Array = [float(earth.p[0]) + float(cam_x.x) * 0.01,
		float(earth.p[1]) + float(cam_x.y) * 0.01,
		float(earth.p[2]) + float(cam_x.z) * 0.01]
	app.sim.bodies[v].p = start_au.duplicate()
	app.sim.rebaseline()
	lab.update_visuals()
	lab.update_camera()
	var end_au: Array = [float(earth.p[0]) - float(cam_x.x) * 0.005,
		float(earth.p[1]) - float(cam_x.y) * 0.005,
		float(earth.p[2]) - float(cam_x.z) * 0.005]
	var merge_step := -1
	var merge_gap_km := -1.0
	var merge_result := {}
	for s in range(1, 121):
		var f := float(s) / 120.0
		var target: Array = []
		for k in 3:
			target.append(lerpf(float(start_au[k]), float(end_au[k]), f))
		var r := edit_position(int(venus.uid), target)
		lab.update_visuals()
		lab.update_camera()
		if app.sim.bodies.size() < initial_bodies:
			merge_step = s
			merge_result = r
			merge_gap_km = (Sim.distance64(target, earth.p) - float(earth.physical_radius) - float(venus.physical_radius)) * KM
			print("N1 merged at step ", s, " gap_km=", merge_gap_km, " edit_collision=", r.get("edit_collision", {}))
			break
	ck(merge_step > 0, "N1 close-up drag merges when discs touch", {"merge_step": merge_step})
	ck(merge_gap_km > CONTACT_KM, "N1 merge happened BEFORE true contact (gap still > 12,423 km)",
		{"merge_gap_km": merge_gap_km})
	ck(merge_gap_km < NEAR_BAND_KM, "N1 merge gap is inside near_band", {"merge_gap_km": merge_gap_km, "near_band_km": NEAR_BAND_KM})
	var ev1: Dictionary = app.sim.events.back() if not app.sim.events.is_empty() else {}
	ck(String(ev1.get("type", "")) == "merge" and String(ev1.get("survivor", "")) == "地球"
		and String(ev1.get("removed", "")) == "金星",
		"N1 merge event names Earth survivor / Venus removed", ev1)
	ck(bool((merge_result.get("edit_collision", {}) as Dictionary).get("display_contact", false)),
		"N1 edit result is flagged as display contact", merge_result.get("edit_collision", {}))
	var summary1: String = app.summarize(merge_result, "modify_property")
	ck("已碰撞合并" in summary1 and "贴上" in summary1,
		"N1 bottom-bar text says 已碰撞合并 and 贴上", {"summary": summary1})
	await save_frame("display-touch-merge")
	var undo1: Dictionary = app.undo_last()
	ck(undo1.ok and app.sim.bodies.size() == initial_bodies and slot("金星") >= 0,
		"N1 display-contact merge is undoable", {"bodies": app.sim.bodies.size()})

	# ---- N2. Overview: Jupiter parked on the Sun's line of sight, discs
	# overlapping, true separation 5.2 AU far outside near_band (~0.12 AU).
	# Dragging it sideways must NOT merge.
	app.create_experiment("orbit")
	app.local_command("/暂停")
	lab.selected_id = -1
	initial_bodies = app.sim.bodies.size()
	var sun := slot("太阳")
	var jup := slot("木星")
	var sun_body: Dictionary = app.sim.bodies[sun]
	var jup_body: Dictionary = app.sim.bodies[jup]
	freeze_view(sun_body.p.duplicate(), 115.0)
	lab.update_visuals()
	lab.update_camera()
	var forward := -cam.global_basis.z
	var jup_start: Array = [float(sun_body.p[0]) + float(forward.x) * 5.2,
		float(sun_body.p[1]) + float(forward.y) * 5.2,
		float(sun_body.p[2]) + float(forward.z) * 5.2]
	app.sim.bodies[jup].p = jup_start.duplicate()
	app.sim.rebaseline()
	lab.update_visuals()
	lab.update_camera()
	var ds := disc_px(sun)
	var dj := disc_px(jup)
	var c_s := Vector2(float(ds.center[0]), float(ds.center[1]))
	var c_j := Vector2(float(dj.center[0]), float(dj.center[1]))
	var sep_px := c_s.distance_to(c_j)
	print("N2 overview discs: sun_px=", ds.radius_px, " jupiter_px=", dj.radius_px, " sep_px=", sep_px)
	ck(sep_px <= float(ds.radius_px) + float(dj.radius_px),
		"N2 precondition: Sun and Jupiter discs overlap at overview", {"sep_px": sep_px})
	var cam_x2 := cam.global_basis.x
	var merged_n2 := false
	for s in range(1, 11):
		var target2: Array = [float(jup_start[0]) + float(cam_x2.x) * 0.02 * s,
			float(jup_start[1]) + float(cam_x2.y) * 0.02 * s,
			float(jup_start[2]) + float(cam_x2.z) * 0.02 * s]
		var r2 := edit_position(int(jup_body.uid), target2)
		if not (r2.get("edit_collision", {}) as Dictionary).is_empty():
			merged_n2 = true
	ck(not merged_n2 and app.sim.bodies.size() == initial_bodies and app.sim.events.is_empty(),
		"N2 dragging Jupiter across the Sun's disc at overview does not merge",
		{"bodies": app.sim.bodies.size(), "events": app.sim.events.size()})

	# ---- N3. Simulation self-overlap does not merge (integrator untouched).
	# Same overlapping setup as N2, but the sim advances with no edits.
	app.sim.paused = true
	for _i in 20:
		app.sim.step(0.0005)
	ck(app.sim.bodies.size() == initial_bodies and app.sim.events.is_empty(),
		"N3 overlapping discs in running simulation do not merge without an edit",
		{"bodies": app.sim.bodies.size(), "events": app.sim.events.size()})

	# ---- N4. Drag toward a black hole still settles as one capture, never
	# a display merge on top of it.
	app.sim.reset("orbit")
	app.sim.bodies = [
		make_body(0, "地球", 3.00349e-6, [0.0, 0.0, 0.0], [0.0, 0.0, 0.0], 6371.0, "planet"),
		make_black_hole(1, "黑洞", 10.0, [0.01, 0.0, 0.0]),
	]
	app.sim.rebaseline()
	app.sim.paused = true
	lab.selected_id = -1
	freeze_view([0.01, 0.0, 0.0], 1.0)
	lab.update_visuals()
	lab.update_camera()
	var merged_n4 := false
	for s in range(1, 61):
		var f4 := float(s) / 60.0
		var target4: Array = [lerpf(0.0, 0.02, f4), 0.0, 0.0]
		var r4 := edit_position(0, target4)
		if app.sim.bodies.size() == 1:
			merged_n4 = true
			break
	var ev4: Dictionary = app.sim.events.back() if not app.sim.events.is_empty() else {}
	ck(merged_n4 and app.sim.events.size() == 1 and String(ev4.get("type", "")) == "capture",
		"N4 drag across a black hole settles as exactly one capture, no extra merge",
		{"events": app.sim.events.size(), "type": ev4.get("type", "")})
