extends SceneTree
## True-scale ghost overlay: when an edited pair's drawn discs overlap on
## screen while the pair is physically separate, the lab must draw the REAL
## physical radius of each body as a ring plus the REAL surface gap as a line,
## without resizing the solid discs. Run headless:
## godot --headless --path . --script tests/solar_true_scale_ghost_test.gd
## Optional: PHYSICA_GHOST_SHOTS=<absolute directory>, native Forward+.
const KM := 149597870.7
var app
var lab
var errors := 0
var shots := OS.get_environment("PHYSICA_GHOST_SHOTS")

func _initialize(): run.call_deferred()

func ck(ok: bool, label: String, extra = null) -> void:
	print(("PASS " if ok else "FAIL ") + label + (" " + JSON.stringify(extra) if extra != null else ""))
	if not ok:
		errors += 1

func slot(label: String) -> int:
	for i in app.sim.bodies.size():
		if app.sim.bodies[i].name == label:
			return i
	return -1

func radius(label: String) -> float:
	var n: MeshInstance3D = lab.bodies_visual[slot(label)]
	return (n.mesh as SphereMesh).radius * n.global_basis.x.length()

func origin() -> Array:
	return lab.get("render_origin_au") if "render_origin_au" in lab else [0.0, 0.0, 0.0]

func absolute_au(point: Vector3) -> Array:
	var o := origin()
	return [float(o[0]) + float(point.x) / lab.WORLD_PER_AU,
		float(o[1]) + float(point.y) / lab.WORLD_PER_AU,
		float(o[2]) + float(point.z) / lab.WORLD_PER_AU]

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

func fresh() -> void:
	app.create_experiment("orbit")
	app.local_command("/暂停")
	lab.selected_id = -1

func save_frame(tag: String) -> void:
	if shots.is_empty():
		return
	await RenderingServer.frame_post_draw
	var a := Engine.get_frames_drawn()
	for _i in 2:
		await RenderingServer.frame_post_draw
	var image: Image = root.get_texture().get_image()
	ck(image != null and not image.is_empty() and image.save_png(shots.path_join(tag + ".png")) == OK and Engine.get_frames_drawn() > a,
		"completed native window draw: " + tag)

func ghost() -> Dictionary:
	return lab.true_scale_ghost

func run() -> void:
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	lab = app.lab

	# V scenario (night retest): Mercury 51,000 km surface gap from Earth,
	# camera 0.02 world units. Direct state setup + watch() instead of the
	# tool: the tool path is covered by solar_edit_sweep_test, and a tool
	# move across the scene could sweep-merge during setup. The ghost only
	# reads the edited pair, so watch() is the honest setup here.
	fresh()
	var e := slot("地球")
	var m := slot("水星")
	var earth: Dictionary = app.sim.bodies[e]
	var mercury: Dictionary = app.sim.bodies[m]
	var earth_true: float = float(earth.physical_radius) * lab.WORLD_PER_AU
	var mercury_true: float = float(mercury.physical_radius) * lab.WORLD_PER_AU
	freeze_view(earth.p.duplicate(), 0.02)
	lab.update_visuals()
	lab.update_camera()
	var before_earth := radius("地球")
	var before_mercury := radius("水星")
	var cam: Camera3D = lab.camera
	# Place Mercury along the camera x-axis, 51,000 km surface gap from Earth.
	var gap_world: float = 51000.0 / KM * lab.WORLD_PER_AU
	var target_world: Vector3 = lab.bodies_visual[e].global_position + cam.global_basis.x * (gap_world + earth_true + mercury_true)
	app.sim.bodies[m].p = absolute_au(target_world)
	app.sim.rebaseline()
	lab.update_visuals()
	lab.update_camera()
	# The discs overlap on screen at this camera: that is the bug's visible
	# symptom, and the ghost's precondition.
	var ea: Vector2 = cam.unproject_position(lab.bodies_visual[e].global_position)
	var ma: Vector2 = cam.unproject_position(lab.bodies_visual[m].global_position)
	var disc_a: float = ea.distance_to(cam.unproject_position(lab.bodies_visual[e].global_position + cam.global_basis.x * radius("地球")))
	var disc_b: float = ma.distance_to(cam.unproject_position(lab.bodies_visual[m].global_position + cam.global_basis.x * radius("水星")))
	ck(ea.distance_to(ma) < disc_a + disc_b,
		"drawn discs overlap on screen at 51,000 km separation (the symptom)",
		{"center_px": ea.distance_to(ma), "disc_radii_px": [disc_a, disc_b]})
	lab.edit_encounter.watch(int(mercury.uid))
	lab.update_visuals()
	lab.update_camera()
	var g := ghost()
	var rings: Array = g.get("ring_radii_world", [])
	var ring_ok := rings.size() == 2 and (
		(is_equal_approx(float(rings[0]), earth_true) and is_equal_approx(float(rings[1]), mercury_true))
		or (is_equal_approx(float(rings[0]), mercury_true) and is_equal_approx(float(rings[1]), earth_true)))
	ck(bool(g.get("visible", false)) and ring_ok,
		"ghost shows at 51,000 km separation with rings at the true physical radii",
		{"ghost": g, "earth_true_world": earth_true, "mercury_true_world": mercury_true})
	ck(bool(g.get("visible", false)) and absf(float(g.get("gap_km", 0.0)) - 51000.0) < 25.0,
		"ghost gap line reads the real 51,000 km surface gap", g)
	ck(is_equal_approx(radius("地球"), before_earth) and is_equal_approx(radius("水星"), before_mercury),
		"ghost does not resize either solid disc (no-zoom-no-resize rule)",
		{"earth": [before_earth, radius("地球")], "mercury": [before_mercury, radius("水星")]})
	lab.edit_encounter.refresh(true)
	app.refresh_encounter_hint()
	var txt: String = app.encounter_hint.text
	ck("51000" in txt and "真实尺寸虚影已显示" in txt and "未碰撞" in txt,
		"hint names the 51,000 km surface gap, the ghost, and the no-collision verdict", txt)
	if not shots.is_empty():
		await save_frame("ghost-separation-51k")

	# True contact: the pair is overlapping, so there is nothing to prove
	# separate and the ghost must hide.
	app.sim.bodies[m].p = [float(earth.p[0]) + 0.00001, float(earth.p[1]), float(earth.p[2])]
	app.sim.rebaseline()
	lab.update_visuals()
	lab.update_camera()
	lab.edit_encounter.refresh(true)
	lab.update_visuals()
	ck(not bool(ghost().get("visible", false)) and lab.edit_encounter.status == "overlap",
		"ghost hides at true contact (ruler reports overlap)", ghost())

	# No edit: a fresh scene has no edited pair, so no ghost.
	fresh()
	lab.update_visuals()
	lab.update_camera()
	ck(not bool(ghost().get("visible", false)),
		"ghost hides with no edited pair", ghost())

	print("TRUE_SCALE_GHOST ", JSON.stringify({"errors": errors}))
	quit(0 if errors == 0 else 1)
