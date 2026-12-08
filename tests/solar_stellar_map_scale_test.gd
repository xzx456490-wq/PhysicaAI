extends SceneTree
## Verify physical versus chart presentation through the actual app controls.
## Use PHYSICA_STELLAR_MAP_SHOTS=/existing/path for native Forward+ captures.
const S = preload("res://scripts/simulation.gd")
const PLANETS := ["水星","金星","地球","火星","木星","土星","天王星","海王星"]
var app
var lab
var errors := 0
var total := 0
var out := OS.get_environment("PHYSICA_STELLAR_MAP_SHOTS")
var recorded := {}

func _initialize() -> void: run.call_deferred()

func ck(label: String, ok: bool, data = null) -> void:
	total += 1
	if not ok: errors += 1
	print(("PASS " if ok else "FAIL ")+label+("  "+str(data) if data != null else ""))

func cmd(line: String) -> void:
	app.submit_chat(line)
	app.transcript.hide()
	app.prompt_box.release_focus()

func h_key() -> void:
	var e := InputEventKey.new()
	e.keycode = KEY_H
	e.pressed = true
	root.push_input(e,true)
	cmd("/跳过")

func id(name: String) -> int:
	for i in app.sim.bodies.size():
		if app.sim.bodies[i].name==name: return i
	return -1

func body(name: String) -> Dictionary:
	return app.sim.bodies[id(name)]

func r(name: String) -> float:
	var n: MeshInstance3D = lab.bodies_visual[id(name)]
	return n.mesh.radius*n.global_basis.x.length()

func physical(name: String) -> float:
	return float(body(name).physical_radius)*lab.WORLD_PER_AU

func radii() -> Dictionary:
	var v := {"太阳":r("太阳")}
	for p in PLANETS: v[p] = r(p)
	return v

func same_planets(ref: Dictionary) -> bool:
	return PLANETS.all(func(p):return is_equal_approx(r(p),float(ref[p])))

func geo() -> Dictionary:
	var camera: Camera3D = lab.camera
	var px := {}
	for p in ["太阳"]+PLANETS:
		var n: MeshInstance3D = lab.bodies_visual[id(p)]
		var a := camera.global_basis.x*r(p)
		px[p] = camera.unproject_position(n.position-a).distance_to(camera.unproject_position(n.position+a))*0.5
	return {"world_radii":radii(),"pixel_radii":px,"eye":str(camera.global_position),"basis":str(camera.global_basis),
		"distance":lab.distance,"viewport":str(app.viewport3d.size),"metric":lab.capture_scale_policy()}

func shot(tag: String) -> void:
	recorded[tag] = geo()
	if out.is_empty(): return
	await RenderingServer.frame_post_draw
	var begin := Time.get_ticks_usec()
	var count := Engine.get_frames_drawn()
	for _n in 3: await RenderingServer.frame_post_draw
	var elapsed := maxf(1e-6,(Time.get_ticks_usec()-begin)*1e-6)
	var drawn := Engine.get_frames_drawn()-count
	var image := root.get_texture().get_image()
	ck("native frame "+tag,drawn>=2 and image!=null and not image.is_empty() and image.save_png(out.path_join(tag+".png"))==OK,
		{"draws":drawn,"fps":drawn/elapsed,"gpu":RenderingServer.get_video_adapter_name()})

func position(name: String, at: Array) -> Dictionary:
	return app.run_tool("modify_property",{"name":name,"property":"position","value":at},false)

func inner_chart() -> void:
	# Fixed optical position for before/after evidence (not an alternate renderer).
	h_key()
	lab.distance = 16.0
	lab.update_camera()

func run() -> void:
	if not out.is_empty() and (DisplayServer.get_name()=="headless" or RenderingServer.get_current_rendering_method()!="forward_plus" or not DirAccess.dir_exists_absolute(out)):
		printerr("Native Forward+ and an existing output directory are needed."); quit(2); return
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	app.set_physics_process(false)
	cmd("/暂停")
	await process_frame
	lab=app.lab
	lab.set_process(false)
	lab.celestial.update(1.0)
	var frozen: Dictionary=app.sim.snapshot()
	h_key()
	var overview := radii()
	var all_smaller := PLANETS.all(func(p):return float(overview[p])<float(overview["太阳"]))
	ck("normal full H map's Sun disc is larger than all eight intact planets",all_smaller,
		{"Sun":r("太阳"),"Mercury":r("水星"),"Jupiter":r("木星"),"Saturn":r("土星")})
	var map_factor: float = r("地球")/physical("地球")
	var ratios_match := PLANETS.all(func(p):
		return is_equal_approx(r(p)/physical(p),map_factor) and lab.bodies_visual[id(p)].position.is_equal_approx(S.vector(body(p).p)*lab.WORLD_PER_AU))
	ck("all eight planets keep one common physical-radius magnification and real centers",
		ratios_match and app.sim.snapshot()==frozen,map_factor)
	var mercury_gap: float = S.distance64(body("太阳").p,body("水星").p)*lab.WORLD_PER_AU-r("太阳")-r("水星")
	ck("calibrated illustrative photosphere does not overrun Mercury's actual perihelion path",
		mercury_gap>0.1 and r("太阳")+r("水星")<1.45,mercury_gap)
	await shot("full-standard-overview")
	inner_chart()
	await shot("inner-standard-overview")
	for _n in 20:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_WHEEL_UP
		e.pressed = true
		e.position = Vector2(300,200)
		e.global_position = e.position
		e.factor = 1.15
		root.push_input(e,true)
	ck("free map dolly approaching the photosphere uses its original close radius and does not bury the eye",
		lab.overview_composed and is_equal_approx(r("太阳"),lab.close_radius(id("太阳")))
		and lab.camera.global_position.distance_to(lab.bodies_visual[id("太阳")].position)>r("太阳"),lab.distance)
	cmd("/同框 太阳 木星"); cmd("/跳过")
	ck("explicit Sun/Jupiter comparison uses the same world disc ordering without falsifying camera depth",
		lab.pair_mode=="frame" and r("太阳")>r("木星") and is_equal_approx(r("太阳"),float(overview["太阳"])))
	inner_chart()
	cmd("/聚焦 木星"); cmd("/跳过"); cmd("/解锁")
	lab.solar_zoom(30.0)
	ck("free survey keeps the same wide star/planet style without changing the camera mode",
		lab.focus_id<0 and lab.pair_mode.is_empty() and not lab.overview_composed and same_planets(overview)
		and is_equal_approx(r("太阳"),float(overview["太阳"])))

	# A position edit never changes the authored disc for a given view.
	var changed: Array = body("太阳").p.duplicate()
	changed[1] += 0.01
	var edit:=position("太阳",changed)
	cmd("/聚焦 太阳"); cmd("/跳过")
	ck("a real position edit leaves the solar portrait unchanged",
		edit.ok and lab.capture_scale_policy().is_empty() and is_equal_approx(r("太阳"),lab.close_radius(id("太阳"))))
	var moved: Dictionary = app.sim.snapshot()
	lab.restore_scale_policy([int(body("太阳").uid),int(body("水星").uid),int(body("木星").uid)])
	inner_chart()
	ck("explicit H uses the same map and seeded legacy encounter flags cannot shrink any disc",
		is_equal_approx(r("太阳"),float(overview["太阳"])) and r("太阳")>r("水星") and same_planets(overview)
		and lab.capture_scale_policy().is_empty() and app.sim.snapshot()==moved)
	await shot("inner-stale-precision-lock")
	cmd("/聚焦 太阳"); cmd("/跳过")
	ck("leaving the map returns the same edited star to its unchanged portrait",
		is_equal_approx(r("太阳"),lab.close_radius(id("太阳"))) and app.sim.snapshot()==moved)
	cmd("/撤销")
	h_key()
	ck("undo physically restores the whole scene and its correct calibration",app.sim.snapshot()==frozen and radii()==overview)

	# A live near pair in the same map is not a decorative historical lock.
	var near: Array = body("太阳").p.duplicate()
	near[0] += 0.045
	var hole: Dictionary = app.run_tool("spawn_object",{"kind":"black_hole","name":"近遇对照洞",
		"mass":10.0,"position":near,"velocity":body("太阳").v.duplicate()},false)
	inner_chart()
	ck("active Sun–BH near encounter keeps all chart discs stable; no collision is inferred",
		hole.ok and is_equal_approx(r("太阳"),float(overview["太阳"])) and same_planets(overview)
		and app.sim.events.is_empty(),{"solar":r("太阳"),"mercury":r("水星")})
	await shot("active-local-encounter")
	var retreat: Array=near.duplicate(); retreat[0] += 3.7
	var went:=position("近遇对照洞",retreat)
	ck("receding in the same view retains the same discs",
		went.ok and is_equal_approx(r("太阳"),float(overview["太阳"])) and same_planets(overview) and app.sim.events.is_empty())
	inner_chart()
	ck("deliberate H map reentry has the same illustrative solar size",
		is_equal_approx(r("太阳"),float(overview["太阳"])) and same_planets(overview) and app.sim.events.is_empty())
	await shot("deliberate-map-after-retreat")
	cmd("/日缘"); cmd("/跳过")
	ck("solar limb shot remains its intended local portrait after a physical encounter",is_equal_approx(r("太阳"),lab.close_radius(id("太阳"))))

	# Restore the unedited scene, then really shrink the Sun; an illustrative
	# map must not pretend it is still the old default star.
	ck("reset starts one fresh nominal Solar System",app.run_tool("create_experiment",{"mode":"orbit"},false).ok)
	cmd("/暂停")
	var p := physical("太阳")
	var size: Dictionary = app.run_tool("modify_property",{"name":"太阳","property":"volume_factor",
		"value":0.001,"mass_policy":"constant_mass"},false)
	h_key()
	ck("explicit physical solar resize shows the new radius, not a fabricated minimum ranking",
		size.ok and is_equal_approx(physical("太阳"),p*0.1) and is_equal_approx(r("太阳"),float(overview["太阳"])*0.1)
		and body("太阳").m==1.0 and r("太阳")<r("木星"))
	if not out.is_empty():
		var f:=FileAccess.open(out.path_join("stellar-map-metrics.json"),FileAccess.WRITE)
		if f: f.store_string(JSON.stringify(recorded,"\t"))
	print("STELLAR_MAP_SCALE_CHECKS=%d FAILURES=%d" % [total,errors])
	quit(1 if errors else 0)
