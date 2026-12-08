extends SceneTree
const ReferencePoints = preload("res://tests/solar_reference_points.gd")
## Run with Godot --path . --headless -s tests/solar_view_scale_test.gd.
## For native screenshots, omit --headless and set PHYSICA_SCALE_SHOTS to an existing absolute directory.
const Solver = preload("res://scripts/simulation.gd")
var app
var ids := {}
var errors := 0
var shots := OS.get_environment("PHYSICA_SCALE_SHOTS")
var rows := {}

func _initialize() -> void: call_deferred("run")

func check(label: String, passed: bool, data = null) -> void:
	if not passed: errors += 1
	print(("PASS " if passed else "FAIL ") + label + " " + JSON.stringify(data))

func body(label: String) -> MeshInstance3D:
	return app.lab.bodies_visual[ids[label]]

func surface(n: MeshInstance3D) -> float:
	return (n.mesh as SphereMesh).radius * n.global_basis.x.length()

func envelope(n: Node3D, center: Vector3) -> float:
	if not n.is_visible_in_tree(): return 0.0
	var r := 0.0
	if n is MeshInstance3D and n.mesh is SphereMesh:
		r = n.global_position.distance_to(center) + n.mesh.radius * maxf(n.global_basis.x.length(), maxf(n.global_basis.y.length(), n.global_basis.z.length()))
	for child in n.get_children():
		if child is Node3D: r = maxf(r, envelope(child,center))
	return r

func projected_radius(n: MeshInstance3D, r: float) -> float:
	var c: Camera3D = app.lab.camera
	var axis := c.global_basis.x.normalized() * r
	return 0.5*c.unproject_position(n.global_position-axis).distance_to(c.unproject_position(n.global_position+axis))

func sample() -> Dictionary:
	var c: Camera3D = app.lab.camera
	var row := {}
	for label: String in ids:
		var n := body(label)
		var p := c.unproject_position(n.global_position)
		row[label] = {"r":surface(n), "proj_diameter":2.0*projected_radius(n,surface(n)), "cx":p.x, "cy":p.y,
			"front":not c.is_position_behind(n.global_position), "visible":n.is_visible_in_tree(),
			"drift":ReferencePoints.world_center_error(app.lab,n.global_position,app.sim.bodies[ids[label]].p)}
	return row

func pair_clearance() -> Dictionary:
	var e := body("地球")
	var m := body("月球")
	var c: Camera3D = app.lab.camera
	var er := envelope(e,e.global_position)
	var mr := envelope(m,m.global_position)
	return {"clear_world":e.global_position.distance_to(m.global_position)-er-mr,
		"both_visible":e.is_visible_in_tree() and m.is_visible_in_tree() and er>0 and mr>0,
		"gap_px":c.unproject_position(e.global_position).distance_to(c.unproject_position(m.global_position))-projected_radius(e,er)-projected_radius(m,mr)}

func inside_zoom_bounds(label: String) -> bool:
	var n := body(label)
	var c: Camera3D = app.lab.camera
	var vp := c.get_viewport().get_visible_rect()
	var p := c.unproject_position(n.global_position)
	# Leave room for the real composer at the bottom and avoid clipped limbs.
	return not c.is_position_behind(n.global_position) and p.x>vp.size.x*.07 and p.x<vp.size.x*.93 and p.y>vp.size.y*.08 and p.y<vp.size.y*.73

func shot(label: String) -> void:
	if shots.is_empty(): return
	app.transcript.hide()
	app.prompt_box.release_focus()
	# Only count completed frames; first post-draw is a timing boundary.
	await RenderingServer.frame_post_draw
	var t := Time.get_ticks_usec()
	for i in 5: await RenderingServer.frame_post_draw
	var elapsed := (Time.get_ticks_usec()-t)*1e-6
	var frame := root.get_texture().get_image()
	var ok := frame != null and not frame.is_empty() and frame.save_png(shots.path_join(label+".png"))==OK
	check("native "+label+" saved",ok,{"drawn_frames":5,"elapsed_s":elapsed,"fps":5.0/elapsed,"driver":RenderingServer.get_current_rendering_driver_name(),"method":RenderingServer.get_current_rendering_method(),"gpu":RenderingServer.get_video_adapter_name(),"image_px":str(root.size)})
	rows[label] = sample()

func go(cmd: String) -> void:
	app.submit_chat(cmd)
	app.lab.skip_flight()
	app.lab.update_camera()

# Sample the actual flight interpolation on a controlled timeline; no real-time sleep
# means slow software renderers exercise the same set of phase boundaries as a GPU.
func inspect_flight(cmd: String) -> Dictionary:
	app.submit_chat(cmd)
	var duration_us := int(app.lab.FLIGHT_SECONDS*1e6)
	var min_visible_gap := INF
	var max_drift := 0.0
	for frame in 61:
		app.lab.flight_start_us=Time.get_ticks_usec()-int(duration_us*frame/60.0)
		app.lab.update_camera()
		var pair := pair_clearance()
		if pair.both_visible: min_visible_gap=minf(min_visible_gap,pair.clear_world)
		for label in ["地球","月球"]:
			var n := body(label)
			max_drift=maxf(max_drift,ReferencePoints.world_center_error(app.lab,n.global_position,app.sim.bodies[ids[label]].p))
	app.lab.skip_flight()
	return {"min_visible_gap":min_visible_gap,"max_drift":max_drift,"samples":61}

func run() -> void:
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	app.run_tool("set_paused", {"paused":true},false)
	for i in app.sim.bodies.size():
		var label: String = app.sim.bodies[i].name
		ids[label]=i
	var frozen: Dictionary = app.sim.snapshot()
	go("/总览")
	# Actual startup geometry; overall perspective need not equal the world radius ratio.
	var full := sample()
	var ratio: float = full["地球"].r/full["水星"].r
	check("overview Earth has a larger mesh and projected disc than Mercury",body("地球").is_visible_in_tree() and ratio>1.15 and full["地球"].proj_diameter>full["水星"].proj_diameter,full)
	var prev := INF
	var ordered := true
	for planet in ["木星","土星","天王星","海王星","地球","金星","火星","水星"]:
		var r := surface(body(planet))
		ordered = ordered and r<prev
		prev=r
	var true_ratio: float = app.sim.bodies[ids["地球"]].physical_radius/app.sim.bodies[ids["水星"]].physical_radius
	check("default overview preserves the physical ordering of the eight planetary surfaces",ordered and absf(ratio/true_ratio-1.0)<0.05,{"draw_Earth_over_Mercury":ratio,"actual_Earth_over_Mercury":true_ratio})
	await shot("overview")
	var wheel := InputEventMouseButton.new()
	wheel.button_index=MOUSE_BUTTON_WHEEL_UP
	wheel.pressed=true
	for i in 80:
		app.viewport_box.gui_input.emit(wheel)
		if not inside_zoom_bounds("地球") or not inside_zoom_bounds("水星"):
			wheel.button_index=MOUSE_BUTTON_WHEEL_DOWN
			app.viewport_box.gui_input.emit(wheel)
			break
	var zoomed := sample()
	check("zoomed overview Earth is a visible disc independent of locator", zoomed["地球"].proj_diameter>4.0 and zoomed["地球"].proj_diameter>zoomed["水星"].proj_diameter and absf(zoomed["地球"].r/full["地球"].r-1.0)<0.01,zoomed)
	var ed := body("地球")
	var day_map = ed.material_override.get_shader_parameter("day_map") if ed.material_override is ShaderMaterial else null
	check("resolved Earth displays its day-map shader, not an overpainted locator",day_map is Texture2D and not app.lab.earth_locator.visible)
	var moon_pos := body("月球").global_position
	app.lab.pick(app.lab.camera.unproject_position(moon_pos))
	check("a hidden satellite cannot intercept a click on the visible Earth",not body("月球").visible and app.lab.selected_id==ids["地球"])

	await shot("inner")
	# flight_start_us uses negative values as the inactive sentinel. Ensure even
	# the final controlled offset below falls on the nonnegative clock.
	if Time.get_ticks_usec() < 1500000:
		await create_timer((1500000-Time.get_ticks_usec())*1e-6,true,false,true).timeout
	go("/同框 地球 水星")
	var compare := sample()
	var compare_ratio: float=compare["地球"].r/compare["水星"].r
	var c: Camera3D=app.lab.camera
	var bounds:=c.get_viewport().get_visible_rect()
	var inside:=true
	for target in ["地球","水星"]:
		var n:=body(target)
		var screen:=c.unproject_position(n.global_position)
		inside=inside and n.visible and not c.is_position_behind(n.global_position) and bounds.grow(-projected_radius(n,surface(n))).has_point(screen)
	check("wide Earth/Mercury pair frames both discs with the same scale as overview",inside and absf(compare_ratio/true_ratio-1.0)<0.05 and compare["地球"].proj_diameter>compare["水星"].proj_diameter and app.sim.snapshot()==frozen,{"world_ratio":compare_ratio,"earth":compare["地球"],"mercury":compare["水星"]})
	await shot("earth-mercury")
	go("/聚焦 地球")
	app.lab.release_view()
	app.lab.update_camera()
	var local_pair:=pair_clearance()
	app.lab.solar_zoom(140.0)
	var survey_ratio:=surface(body("地球"))/surface(body("水星"))
	check("free-camera close approach resolves Moon; dolly back restores the survey scale",local_pair.both_visible and local_pair.clear_world>0.0 and not body("月球").visible and absf(survey_ratio/true_ratio-1.0)<0.05 and app.sim.snapshot()==frozen,{"local_pair":local_pair,"wide_ratio":survey_ratio})
	go("/总览")
	var survey := {}
	for flight in ["/地月","/总览"]:
		var sweep := inspect_flight(flight)
		check("in-flight "+flight+" never draws intersecting surfaces or shifts centres",sweep.min_visible_gap>0 and sweep.max_drift<1e-5 and app.sim.snapshot()==frozen,sweep)
	for cmd in ["/地月","/同框 地球 月球","/聚焦 月球","/总览"]:
		go(cmd)
		var s := sample()
		survey[cmd]=pair_clearance()
		check(cmd+" preserves the exact paused model and geometry centres", app.sim.snapshot()==frozen and s.values().all(func(x): return x.drift<1e-5))
		if cmd in ["/地月","/同框 地球 月球"]:
			var pair: Dictionary = survey[cmd]
			var r: float = s["地球"].r/s["月球"].r
			check(cmd+" resolves two physically centred nonintersecting surfaces",pair.both_visible and pair.clear_world>0 and pair.gap_px>0 and r>3.5 and r<3.8, { "pair":pair,"r_ratio":r,"earth":s["地球"],"moon":s["月球"]})
			if cmd=="/地月": await shot("pair")
	check("return to overview recovers initial size",absf(surface(body("地球"))/full["地球"].r-1.0)<0.0001)
	var extrema := [INF,0.0,INF,0.0]
	var centers_ok := true
	# Step a complete Mercury orbit; reject pulsing/scale flips caused merely by normal orbital phases.
	for i in 32:
		app.sim.step(3.0/365.25)
		app.lab.update_visuals()
		app.lab.update_camera()
		var e := surface(body("地球"))
		var s := surface(body("太阳"))
		extrema=[minf(extrema[0],e),maxf(extrema[1],e),minf(extrema[2],s),maxf(extrema[3],s)]
		centers_ok=centers_ok and sample().values().all(func(x):return x.drift<1e-5)
	check("96 simulated days: stable nominal Earth and Sun discs; no centre offsets or events",centers_ok and extrema[1]/extrema[0]<1.005 and extrema[3]/extrema[2]<1.005 and app.sim.events.is_empty() and app.sim.step_issue.is_empty(),extrema)
	if not shots.is_empty():
		var f := FileAccess.open(shots.path_join("projection.json"),FileAccess.WRITE)
		if f: f.store_string(JSON.stringify(rows,"\t"))
	quit(1 if errors else 0)
