extends SceneTree
## Reproduce the user's mass-edit sequence on the real application and solver.
## Native optional: PHYSICA_HOLE_MASS_SHOTS=/absolute/existing/output .
const S = preload("res://scripts/simulation.gd")
const HOLE := "对面黑洞"
const TEMPLATE := "临时预设黑洞"
const HOLE_P := [0.65,1.45,0.05]
var app
var lab
var failures := 0
var checks := 0
var metrics := {}
var out := OS.get_environment("PHYSICA_HOLE_MASS_SHOTS")

func _initialize() -> void: run.call_deferred()

func ck(label: String, ok: bool, data = null) -> void:
	checks += 1
	if not ok: failures += 1
	print(("PASS " if ok else "FAIL ")+label+("  "+str(data) if data != null else ""))

func id(name: String) -> int:
	for i in app.sim.bodies.size():
		if app.sim.bodies[i].name == name: return i
	return -1

func body(name: String) -> Dictionary:
	var i := id(name)
	return app.sim.bodies[i] if i>=0 else {}

func tool(name: String,a: Dictionary={}) -> Dictionary:
	return app.run_tool(name,a,false)

func cmd(line: String) -> void:
	app.submit_chat(line)
	app.prompt_box.release_focus()
	app.transcript.hide()

func spawn_hole(label: String, at: Array, mass: float) -> Dictionary:
	return tool("spawn_object",{"kind":"black_hole","name":label,"position":at,"velocity":[0,0,0],"mass":mass})

func mesh_r(name: String) -> float:
	var i := id(name)
	if i<0: return 0.0
	var mesh: MeshInstance3D = lab.bodies_visual[i]
	return (mesh.mesh as SphereMesh).radius*mesh.global_basis.x.length()

func axes() -> Dictionary:
	var camera: Camera3D = lab.camera
	return {"eye":str(camera.global_position),"basis":str(camera.global_basis),"viewport":str(app.viewport3d.size),
		"near":camera.near,"far":camera.far}

func bodies_metrics(names: Array) -> Dictionary:
	var data := {}
	var c: Camera3D = lab.camera
	for n: String in names:
		var b := body(n)
		if b.is_empty(): continue
		var m: MeshInstance3D = lab.bodies_visual[id(n)]
		var p := c.unproject_position(m.position)
		data[n]={"at":b.p.duplicate(),"m":b.m,"physical_radius":b.physical_radius,"world_radius":mesh_r(n),
			"pixel_radius":p.distance_to(c.unproject_position(m.position+c.global_basis.x*mesh_r(n))),
			"visible":m.visible,"in_frame":not c.is_position_behind(m.position) and app.viewport3d.get_visible_rect().has_point(p)}
	return data

func identical_radii(before: Dictionary, after: Dictionary) -> bool:
	return before.keys().all(func(n): return after.has(n) and is_equal_approx(float(before[n].world_radius),float(after[n].world_radius)) and before[n].visible==after[n].visible)

func screenshot(key: String,subject: Array) -> void:
	metrics[key]={"axes":axes(),"bodies":bodies_metrics(subject),"locked_uids":lab.capture_scale_policy()}
	if out.is_empty(): return
	app.transcript.hide()
	app.prompt_box.release_focus()
	await RenderingServer.frame_post_draw
	var begin := Time.get_ticks_usec()
	var frames := Engine.get_frames_drawn()
	for _n in 3: await RenderingServer.frame_post_draw
	var actual := Engine.get_frames_drawn()-frames
	var pixels := root.get_texture().get_image()
	ck("native screenshot "+key,actual>=2 and pixels!=null and not pixels.is_empty() and pixels.save_png(out.path_join(key+".png"))==OK,
		{"draws":actual,"fps":float(actual)*1e6/maxi(1,Time.get_ticks_usec()-begin),"gpu":RenderingServer.get_video_adapter_name()})

func pose(dist: float) -> void:
	cmd("/总览"); cmd("/跳过")
	lab.distance = dist
	lab.azimuth = 0.39
	lab.elevation = 0.33
	lab.update_camera()

func mercury_side_case(system_names: Array) -> void:
	tool("create_experiment",{"mode":"orbit"})
	cmd("/暂停")
	var adjacent: Array = body("水星").p.duplicate()
	adjacent[0] += 0.004
	var planted := tool("spawn_object",{"kind":"black_hole","name":HOLE,"position":adjacent,
		"velocity":body("水星").v.duplicate(),"mass":0.001})
	cmd("/总览"); cmd("/跳过")
	var names := system_names.filter(func(n):return n!="水星")
	var before := bodies_metrics(names)
	var eye := axes()
	await screenshot("mercury-side-before",system_names+[HOLE])
	cmd("/工具 "+JSON.stringify({"name":"modify_property","arguments":{"name":HOLE,"property":"mass","value":10.0}}))
	ck("actual Mercury-side case: magnitude update is display-local before continuing; no solver body disappears",
		planted.ok and body(HOLE).m==10.0 and id("水星")>=0 and app.sim.events.is_empty() and axes()==eye
		and identical_radii(before,bodies_metrics(names)),lab.capture_scale_policy())
	await screenshot("mercury-side-updated",system_names+[HOLE])
	app.local_command("/继续")
	app._physics_process(1e-6)
	app.local_command("/暂停")
	if not app.sim.events.is_empty():
		var first: Dictionary = app.sim.events[0]
		ck("same Mercury-side scene: the grown ball swallows Mercury whole, distant discs remain",
			first.get("type")=="capture" and first.get("removed")=="水星" and id("水星")<0
			and absf(body(HOLE).m-10.0-1.66012e-7)<1e-9
			and identical_radii(before,bodies_metrics(names)),app.sim.events.size())
	else:
		ck("same Mercury-side scene: real capture was not disabled",false)
	await screenshot("mercury-side-post-tide",system_names+[HOLE])

func run() -> void:
	if not out.is_empty() and (DisplayServer.get_name()=="headless" or RenderingServer.get_current_rendering_method()!="forward_plus" or not DirAccess.dir_exists_absolute(out)):
		printerr("Screenshot evidence requires a native Forward+ window and an existing folder.")
		quit(2); return
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	app.set_physics_process(false)
	cmd("/暂停")
	await process_frame
	lab=app.lab
	lab.set_process(false)
	lab.celestial.update(1.0)
	var system_names := ["太阳","水星","金星","地球","火星","木星","土星","天王星","海王星","月球"]
	var subjects: Array = system_names+[HOLE]
	var small := spawn_hole(HOLE,HOLE_P,0.001)
	ck("normal tool spawns original 0.001-solar-mass hole, physical and authored radii are distinct",
		small.ok and body(HOLE).m==0.001 and body(HOLE).physical_radius==S.schwarzschild_radius_au(0.001)
		and is_equal_approx(body(HOLE).radius,0.14))
	pose(27.5)
	var old_eye := axes()
	var original := bodies_metrics(system_names)
	var old_r := mesh_r(HOLE)
	var old_flags: Array = lab.capture_scale_policy()
	await screenshot("before-mass-edit",subjects)
	var preset := spawn_hole(TEMPLATE,[0,300,0],10.0)
	var intended: float = body(TEMPLATE).get("m",0.0)
	var removed := tool("remove_object",{"name":TEMPLATE})
	ck("same 300 AU temporary-preset lookup/delete did not touch neighboring render scales or camera",
		preset.ok and intended==10.0 and removed.ok and id(TEMPLATE)<0 and axes()==old_eye
		and identical_radii(original,bodies_metrics(system_names)) and lab.capture_scale_policy()==old_flags)
	var mass := tool("modify_property",{"name":HOLE,"property":"mass","value":intended})
	var updated := body(HOLE)
	ck("normal model-tool mass edit requested authored 1400, stored cap 10, physical horizon grows by 10,000",
		mass.ok and mass.display_scale_limited and absf(mass.requested_display_radius-1400.0)<1e-6
		and updated.radius==10.0 and updated.m==10.0 and updated.physical_radius==S.schwarzschild_radius_au(10.0)
		and absf(updated.physical_radius/float(small.object.physical_radius_au)-10000.0)<1e-6)
	ck("same nine unused planets/star and Moon keep original size/visibility, no spurious scale locks or events",
		identical_radii(original,bodies_metrics(system_names)) and app.sim.events.is_empty()
		and lab.capture_scale_policy()==old_flags and app.sim.bodies.size()==system_names.size()+1,
		{"scale_locks":lab.capture_scale_policy(),"Earth":mesh_r("地球"),"Mercury":mesh_r("水星"),"Saturn":mesh_r("土星")})
	ck("local portrait/sheet size stays bounded but hole still grows; camera does not shift",
		mesh_r(HOLE)>old_r and mesh_r(HOLE)<old_r*1.6 and axes()==old_eye,{"old_hole":old_r,"new_hole":mesh_r(HOLE)})
	await screenshot("after-mass-edit",subjects)
	cmd("/撤销")
	ck("undo of the mass edit retains the original hole, planet sizes and no temporary object",
		body(HOLE).m==0.001 and is_equal_approx(mesh_r(HOLE),old_r) and id(TEMPLATE)<0
		and identical_radii(original,bodies_metrics(system_names)) and lab.capture_scale_policy()==old_flags)
	cmd("/工具 "+JSON.stringify({"name":"modify_property","arguments":{"name":HOLE,"property":"mass","value":10.0}}))
	ck("same operation from actual bottom-chat tool syntax",body(HOLE).m==10.0 and identical_radii(original,bodies_metrics(system_names)))
	var earth_saved: Dictionary = app.sim.snapshot()
	var giant := spawn_hole("远处的超大视界",[0,5000,0],1e8)
	var physical: float = giant.object.get("physical_radius_au",0.0)*lab.WORLD_PER_AU if giant.ok else 0.0
	ck("the actual horizon of a genuinely massive hole is not clamped to the artistic silhouette",
		giant.ok and physical>5.0 and is_equal_approx(mesh_r("远处的超大视界"),physical) and identical_radii(original,bodies_metrics(system_names)),physical)
	cmd("/撤销")
	ck("removing the giant test fixture by undo restores ordinary state",app.sim.snapshot()==earth_saved)

	# Recreate the real consequence of the mass edit: put the actual Mercury
	# inside the grown black ball. Resuming the genuine solver swallows only
	# Mercury (with the old Rs rule this same placement disrupted it; the
	# ball is now larger than Rt, so capture is the honest outcome).
	var h := body(HOLE)
	var incoming := body("水星")
	var rt := S.tidal_radius_au(h,incoming)
	var r_s: float = h.physical_radius
	var ph: Array = h.p
	var peripheral := [ph[0]+0.001,ph[1],ph[2]]
	# Set the velocity first: the position edit below swallows Mercury at the
	# ball crossing, so a later edit by name would find no such body.
	var moved_speed := tool("modify_property",{"name":"水星","property":"velocity","value":[0,20,0]})
	var mercury_mesh_before := mesh_r("水星")
	var changed := tool("modify_property",{"name":"水星","property":"position","value":peripheral})
	ck("Mercury physically inside the black ball still uses the unchanged authoring radius at fixed camera",
		changed.ok and moved_speed.ok and 0.001<rt and 0.001>r_s*1000.0
		and is_equal_approx(mercury_mesh_before,float(original["水星"].world_radius)),
		{"tide":rt,"horizon":r_s})
	app.local_command("/继续")
	app._physics_process(1e-10/app.SOLAR_YEARS_PER_SECOND)
	app.local_command("/暂停")
	var e: Dictionary = app.sim.events.front() if not app.sim.events.is_empty() else {}
	var survivors := original.duplicate()
	survivors.erase("水星")
	ck("real capture consumes Mercury whole, not a tide; unrelated bodies still normal",
		e.get("type")=="capture" and e.get("removed")=="水星"
		and id("水星")<0 and absf(body(HOLE).m-10.0-1.66012e-7)<1e-9 and identical_radii(survivors,bodies_metrics(system_names)),
		{"event":e.get("type"),"planet_exists":id("水星")>=0,"hole_mass":body(HOLE).m,"locked":lab.capture_scale_policy()})
	await screenshot("only-real-tidal-body-removed",subjects)

	# Real centre inside the black ball; capture takes priority over tidal display.
	ph=body(HOLE).p
	var probe := tool("spawn_object",{"kind":"planet","name":"确实越界的质点","position":[ph[0]+r_s*0.55,ph[1],ph[2]],
		"velocity":body(HOLE).v.duplicate(),"mass":1e-10,"radius_km":0.1})
	app.local_command("/继续")
	app._physics_process(1e-14/app.SOLAR_YEARS_PER_SECOND)
	app.local_command("/暂停")
	var last: Dictionary = app.sim.events.back() if not app.sim.events.is_empty() else {}
	ck("genuine black-ball capture still consumes exactly its crossing body, not unconnected planets",
		probe.ok and last.get("type")=="capture" and last.get("removed")=="确实越界的质点" and id("确实越界的质点")<0
		and absf(float(body(HOLE).m)-10.0-1.66012e-7-1e-10)<1e-9 and identical_radii(survivors,bodies_metrics(system_names))
		and not get_nodes_in_group(&"live_capture_marks").is_empty(),
		{"event":last.get("type"),"hole_mass":body(HOLE).m})

	await mercury_side_case(system_names)
	if not out.is_empty():
		var file := FileAccess.open(out.path_join("mass-display-metrics.json"),FileAccess.WRITE)
		if file: file.store_string(JSON.stringify(metrics,"\t"))
	print("BLACK_HOLE_MASS_DISPLAY_CHECKS=%d FAILURES=%d driver=%s" % [checks,failures,DisplayServer.get_name()])
	quit(1 if failures else 0)
