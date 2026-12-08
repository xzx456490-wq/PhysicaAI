extends SceneTree
const Sim = preload("res://scripts/simulation.gd")
const Ref = preload("res://tests/solar_reference_points.gd")
var app
var lab
var count := 0
var failures := 0

func _initialize() -> void: run.call_deferred()
func check(ok: bool, name_: String, metric = null) -> void:
	count += 1
	if not ok: failures += 1
	print(("PASS " if ok else "FAIL ")+name_+" "+JSON.stringify(metric))
func cmd(value: String) -> void:
	app.submit_chat(value)
	app.transcript.hide()
	app.prompt_box.release_focus()
func slot(name_: String) -> int:
	for i in app.sim.bodies.size():
		if str(app.sim.bodies[i].name)==name_: return i
	return -1
func save_path(label: String) -> String:
	return app.data_directory.path_join("experiments").path_join(label+".json")
func push_body(name_: String, p: Array, v: Array) -> bool:
	return app.run_tool("spawn_object",{"kind":"planet","name":name_,"mass":3e-6,
		"radius_km":6371.0,"position":p,"velocity":v},false).ok
func latest_trail(i: int) -> PackedFloat64Array:
	return lab.capture_view(true).solar_paths_au[i]
func assert_trail(i: int, raw: PackedFloat64Array, tag: String) -> void:
	var cached: Vector3 = lab.paths[i].back()
	var last := raw.size()-3
	var point := [raw[last],raw[last+1],raw[last+2]]
	var err := Ref.world_center_error(lab,cached+lab.trail_node.position,point)
	check(lab.paths[i].size()*3==raw.size() and err<1e-5 and lab._solar_paths[i]==raw,tag,err)
func run() -> void:
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	app.set_physics_process(false)
	await process_frame
	lab=app.lab
	cmd("/暂停")
	check(push_body("远端轨迹验证",[30.0,0.00,0.0],[0.003,0.001,0.04]),"add an actual editable body at 30 AU")
	var i:=slot("远端轨迹验证")
	if i<0: quit(2); return
	cmd("/继续")
	for n in 12: app._physics_process(0.05)
	cmd("/暂停")
	var model: Dictionary = app.sim.snapshot()
	var history := latest_trail(i)
	check(history.size()==36 and lab.trail_node.mesh.get_surface_count()>0,"real elapsed physics produced twelve trajectory samples")
	cmd("/保存 renderOriginBefore")
	var incoming_light: Vector3=lab.celestial.sun_direction(lab.bodies_visual[i])
	cmd("/聚焦 远端轨迹验证");cmd("/跳过")
	check(incoming_light.distance_to(lab.celestial.sun_direction(lab.bodies_visual[i]))<1e-6
		and lab.sun_light.position.distance_to(lab.celestial.primary_star.position)<1e-9,
		"the same Sun direction and light node remain anchored across local re-centering")
	check(absf(float(lab.render_origin_au[0])-30.0)<0.001 and not lab.trail_node.visible,"30 AU close uses its local origin while hiding the portrait trail")
	assert_trail(i,history,"hidden rebase translates the cached sample without inventing new history")
	cmd("/保存 renderOriginAfter")
	var bare := FileAccess.get_file_as_string(save_path("renderOriginBefore"))
	check(not bare.is_empty() and bare==FileAccess.get_file_as_string(save_path("renderOriginAfter"))
		and not "render_origin" in bare and not "solar_paths_au" in bare and app.sim.snapshot()==model,
		"origin shift leaves golden save bytes and exact solver state unchanged")
	var stable_origin: Array = lab.render_origin_au.duplicate()
	var camera_only: Dictionary=lab.capture_view()
	cmd("/继续")
	for n in 3: app._physics_process(0.05)
	cmd("/暂停")
	var advanced := latest_trail(i)
	lab.restore_view(camera_only)
	check(not camera_only.has("solar_paths_au") and advanced.size()==45 and latest_trail(i)==advanced,
		"restoring a plain camera view never rewinds newly sampled trail")
	var before_edit: Dictionary=app.sim.snapshot()
	cmd("/半径 远端轨迹验证 7000 保质量")
	cmd("/总览");cmd("/跳过")
	cmd("/撤销")
	i=slot("远端轨迹验证")
	check(app.sim.snapshot()==before_edit and lab.focus_id==i and lab.render_origin_au==stable_origin,
		"one undo restores exact model, original camera origin and focused identity")
	assert_trail(i,advanced,"undo restores numeric history and attached trail, not obsolete render xyz")
	cmd("/总览");cmd("/跳过")
	check(lab.trail_node.visible and lab.trail_node.mesh.get_surface_count()>0,
		"overview reveals a valid cached trail after returning to the barycentric origin")
	assert_trail(i,advanced,"wide trajectory retains the same real sampled endpoint after rebase")
	# Attach a real nearby second planet and drive it through material contact.
	cmd("/聚焦 远端轨迹验证");cmd("/跳过")
	var parent: Dictionary=app.sim.bodies[i]
	var start: Array=parent.p.duplicate()
	start[0]+=float(parent.physical_radius)*4.0
	var speed: Array=parent.v.duplicate(); speed[0]-=3.0
	check(push_body("远端真实接触",start,speed),"add a real incoming second body")
	cmd("/继续")
	for n in 35:
		app._physics_process(0.15)
		if not app.sim.events.is_empty(): break
	cmd("/暂停")
	check(app.sim.events.size()==1 and app.sim.events[0].type=="merge" and app.sim.collision_frames.size()==1,
		"operator and rebased display still get a true swept merge at 30 AU")
	if app.sim.events.is_empty(): quit(1);return
	var actual: Dictionary=app.sim.snapshot()
	var recorded:=latest_trail(slot("远端轨迹验证"))
	var origin: Array=lab.render_origin_au.duplicate()
	var mark: Dictionary=app.sim.events[0]
	var event_id:=int(mark.event_id)
	var contact: Array=mark.contact_position
	cmd("/回看 %d 后"%event_id)
	check(app.replay_source!=null and absf(float(lab.render_origin_au[0])-float(contact[0]))<1e-10,
		"read-only replay centers locally on the actual remote contact point")
	cmd("/返回现场")
	check(app.replay_source==null and app.sim.snapshot()==actual and lab.render_origin_au==origin
		and latest_trail(slot("远端轨迹验证"))==recorded,
		"return restores the live solver and 64-bit historical path without modifying the event")
	cmd("/移除 太阳")
	i=slot("远端轨迹验证")
	var p: Array = app.sim.bodies[i].p
	var framed: bool = lab.impact_demo_view(p,0.003,0.18)
	var direction := Vector3.ZERO
	for row in lab.celestial.planet_materials:
		if row.node==lab.bodies_visual[i]:
			direction = row.material.get_shader_parameter("sun_direction")
	check(framed and lab.impact_demo_lighting and lab.celestial.star_nodes.is_empty()
		and direction.length()>0.99,"starless cinematic local frame sets light uniformly without adding a physical star",direction)
	print("SOLAR_RENDER_BOUNDARY_CHECKS=%d FAILURES=%d"%[count,failures])
	quit(1 if failures else 0)
