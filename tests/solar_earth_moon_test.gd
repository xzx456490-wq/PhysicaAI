extends SceneTree
const ReferencePoints = preload("res://tests/solar_reference_points.gd")
## Geometry QA uses actual world-space sphere meshes, not the model's nominal radius alone.
const S = preload("res://scripts/simulation.gd")
var app
var failures := 0
var runs := 0
var min_gap := INF
var drawn_pairs := 0
var max_center_delta := 0.0
var first_violation: Dictionary = {}

func _initialize() -> void:
	call_deferred("run")

func ck(ok: bool, label: String, extra = null) -> void:
	if not ok:
		failures += 1
	print(("PASS " if ok else "FAIL ") + label + " " + JSON.stringify(extra))

func body_id(label: String) -> int:
	for i in app.sim.bodies.size():
		if app.sim.bodies[i].name == label: return i
	return -1

func envelope(n: Node3D, center: Vector3) -> float:
	var r := 0.0
	if n is MeshInstance3D and n.mesh is SphereMesh:
		var radius_scale := maxf(n.global_basis.x.length(), maxf(n.global_basis.y.length(), n.global_basis.z.length()))
		r = n.mesh.radius * radius_scale + n.global_position.distance_to(center)
	for c in n.get_children():
		if c is Node3D:
			r = maxf(r, envelope(c, center))
	return r

func normal_geometry(tag: String) -> Dictionary:
	var e := body_id("地球")
	var m := body_id("月球")
	if e < 0 or m < 0 or app.lab.bodies_visual.size() <= maxi(e,m):
		if first_violation.is_empty(): first_violation = {"view":tag,"missing":"Earth or Moon"}
		return first_violation
	var earth: Node3D = app.lab.bodies_visual[e]
	var moon: Node3D = app.lab.bodies_visual[m]
	var dc := maxf(ReferencePoints.world_center_error(app.lab,earth.global_position,app.sim.bodies[e].p), ReferencePoints.world_center_error(app.lab,moon.global_position,app.sim.bodies[m].p))
	var actual_gap := earth.global_position.distance_to(moon.global_position) - envelope(earth,earth.global_position) - envelope(moon,moon.global_position)
	var both_drawn := earth.is_visible_in_tree() and moon.is_visible_in_tree()
	# An unresolved satellite may intentionally have no drawn surface in the
	# system view. Never exempt a hidden Earth, a settled local close-up, a
	# resolved pair, or the physical centres, even on the frame that changes LOD.
	var free_wide: bool = app.lab.focus_id < 0 and not app.lab.earth_moon_composed and app.lab.pair_mode.is_empty() and app.lab.camera.global_position.distance_to(earth.global_position)>earth.global_position.distance_to(moon.global_position)*8.0
	var moon_may_be_hidden: bool = app.lab.overview_composed or app.lab.flight_start_us>=0 or free_wide
	var visible_ok := earth.is_visible_in_tree() and (both_drawn or moon_may_be_hidden)
	var info := {"view":tag,"gap_world":actual_gap if both_drawn else null,"center_delta":dc,"both_drawn":both_drawn,"visibility_ok":visible_ok}
	max_center_delta = maxf(max_center_delta, dc)
	if both_drawn:
		drawn_pairs += 1
		min_gap = minf(min_gap, actual_gap)
	runs += 1
	if (not visible_ok or (both_drawn and actual_gap < -1e-6) or dc > 1e-5 or not is_finite(actual_gap)) and first_violation.is_empty():
		first_violation = info.duplicate(true)
	return info

func settle(label: String) -> void:
	var end := Time.get_ticks_msec() + 1275
	while Time.get_ticks_msec() < end:
		normal_geometry(label)
		await create_timer(0.055, true, false, true).timeout

func paired_projection() -> Dictionary:
	var camera: Camera3D = app.lab.camera
	var earth: Node3D = app.lab.bodies_visual[body_id("地球")]
	var moon: Node3D = app.lab.bodies_visual[body_id("月球")]
	var earth_px := camera.unproject_position(earth.global_position)
	var moon_px := camera.unproject_position(moon.global_position)
	var axis: Vector3 = camera.global_basis.x.normalized()
	var earth_r := maxf(earth_px.distance_to(camera.unproject_position(earth.global_position + axis * envelope(earth, earth.global_position))), earth_px.distance_to(camera.unproject_position(earth.global_position - axis * envelope(earth, earth.global_position))))
	var moon_r := maxf(moon_px.distance_to(camera.unproject_position(moon.global_position + axis * envelope(moon, moon.global_position))), moon_px.distance_to(camera.unproject_position(moon.global_position - axis * envelope(moon, moon.global_position))))
	var bounds := camera.get_viewport().get_visible_rect()
	return {"gap_px":earth_px.distance_to(moon_px)-earth_r-moon_r,
		"inside":earth.is_visible_in_tree() and moon.is_visible_in_tree() and bounds.has_point(earth_px) and bounds.has_point(moon_px) and not camera.is_position_behind(earth.global_position) and not camera.is_position_behind(moon.global_position)}

func run() -> void:
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	app.run_tool("set_paused", {"paused":true}, false)
	var frozen: Dictionary = app.sim.snapshot()
	var launch := normal_geometry("startup")
	ck(launch.get("visibility_ok",false) and (not launch.both_drawn or launch.gap_world>0.0),"startup draws no intersecting Earth/Moon shells",launch)
	app.submit_chat("/总览")
	await settle("overview transition + settled")
	app.submit_chat("/聚焦 地球")
	await settle("focus Earth transition + settled")
	app.submit_chat("/近轨 黄昏")
	await settle("dusk transition + settled")
	app.submit_chat("/聚焦 月球")
	await settle("focus Moon transition + settled")
	if app.lab.has_method("earth_moon_view"):
		app.submit_chat("/地月")
		await settle("Earth/Moon paired view transition + settled")
		var pair_pose := paired_projection()
		ck(pair_pose.inside and pair_pose.gap_px > 0.0,"paired view frames two separate visible silhouettes",pair_pose)
	else:
		ck(false,"Earth-Moon pair view command has implementation")
	var wheel := InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel.pressed = true
	for _i in 8:
		app.viewport_box.gui_input.emit(wheel)
		normal_geometry("wheel zoom in")
	wheel.button_index = MOUSE_BUTTON_WHEEL_DOWN
	for _i in 16:
		app.viewport_box.gui_input.emit(wheel)
		normal_geometry("wheel zoom out")
	var drag := InputEventMouseMotion.new()
	drag.button_mask = MOUSE_BUTTON_MASK_RIGHT
	drag.relative = Vector2(70,12)
	for _i in 12:
		app.viewport_box.gui_input.emit(drag)
		normal_geometry("orbiting camera")
	ck(frozen == app.sim.snapshot(),"all camera modes and mouse navigation preserve exact paused model")
	app.submit_chat("/聚焦 地球")
	app.lab.skip_flight()
	var camera_before: Transform3D = app.lab.camera.global_transform
	var resize: Dictionary = app.run_tool("modify_property",{"name":"地球","property":"radius_km","value":6000.0,"mass_policy":"constant_mass"},false)
	var camera_after: Transform3D = app.lab.camera.global_transform
	ck(resize.ok and camera_before.is_equal_approx(camera_after),"ordinary Earth resize preserves the same camera eye and angle",{"eye_delta":camera_after.origin.distance_to(camera_before.origin)})
	normal_geometry("Earth resize")
	app.submit_chat("/撤销")
	ck(frozen == app.sim.snapshot(),"ordinary Earth resize can still be undone exactly")
	normal_geometry("Undo size edit")
	# Evolve 31 simulated days with the real ongoing solver, checking actual mesh envelopes at each stage.
	var phases := 0
	for _i in 53:
		app.sim.step(31.0 / (365.25*53.0))
		if not app.sim.step_issue.is_empty():
			break
		app.lab.update_visuals()
		app.lab.update_camera()
		normal_geometry("real Moon phase")
		phases += 1
	ck(phases==53,"tested one real lunar orbit worth of geometry",{"steps":phases,"sim_days":app.sim.time*365.25})
	ck(first_violation.is_empty() and runs >= 160 and drawn_pairs>=53 and min_gap > 0.0 and max_center_delta <= 1e-5,"no mesh-shell overlap or position relocation over all captured views",{"samples":runs,"both_drawn":drawn_pairs,"min_gap":min_gap,"max_center_delta":max_center_delta,"first_violation":first_violation})
	# Compare the same experiment under the two documented policies.
	app.submit_chat("/地月");app.lab.skip_flight();app.lab.update_visuals();app.lab.update_camera()
	app._seed_disc_contacts()
	var before:=paired_projection()
	var n:int=app.sim.bodies.size();var t:float=app.sim.time
	var ei:=body_id("地球");var mi:=body_id("月球")
	var euid:int=app.sim.bodies[ei].uid;var muid:int=app.sim.bodies[mi].uid
	var enlarged:=500000./149597870.7
	var offline:=S.new();offline.restore(app.sim.snapshot());offline.bodies[ei].physical_radius=enlarged;offline.rebaseline()
	ck(before.inside and before.gap_px>0.,"both painted discs genuinely separate before the explicit Earth edit",before)
	var sep:=S.distance64(offline.bodies[ei].p,offline.bodies[mi].p)
	ck(sep<enlarged+offline.bodies[mi].physical_radius and offline.events.is_empty(),"independent numerical clone begins with true sphere overlap before stepping",sep)
	app.submit_chat("/半径 地球 500000 保质量")
	var ev:Dictionary={} if app.sim.events.is_empty() else app.sim.events.back()
	ck(app.sim.time==t and ev.get("cause")=="display_disc_contact" and ev.type=="merge" and int(ev.removed_uid)==muid and int(ev.survivor_uid)==euid and app.sim.bodies.size()==n-1,"paused bottom-bar radius change activates the visible Earth/Moon pair at once",ev.get("cause"))
	offline.step(1e-6)
	var phys:Dictionary={} if offline.events.is_empty() else offline.events.back()
	ck(offline.events.size()==1 and phys.type=="merge" and not phys.has("cause") and phys.removed_uid==muid and phys.survivor_uid==euid and offline.bodies.size()==n-1,"numerical run with no viewport still resolves the true surface overlap for the same stable IDs",phys.get("type"))
	quit(failures)
