extends SceneTree
## godot --headless --path . -s tests/main_belt_test.gd
## For native (Forward+) development evidence append -- --belt-output=/absolute/dir.
const Belt = preload("res://scripts/main_belt.gd")
const Simulation = preload("res://scripts/simulation.gd")
var failures: Array = []
var belt
var sim
var camera: Camera3D
var world: Node3D

func _initialize() -> void:
	call_deferred("run")

func check(test: bool, what: String) -> void:
	if not test: failures.append(what)
	print("BELT ", "OK " if test else "FAIL ", what)

func run() -> void:
	world=Node3D.new()
	root.add_child(world)
	belt=Belt.new()
	world.add_child(belt)
	sim=Simulation.new()
	sim.reset("orbit")
	var before: Dictionary = sim.snapshot()
	belt.sync(sim)
	var total := 0
	for child in belt.get_children():
		total += child.multimesh.instance_count
	check(total == Belt.SAMPLE_COUNT and belt.get_child_count()==6,"bounded instances/six batches")
	var mx_inc := 0.0
	var d_min := INF
	var d_max := -INF
	var h_min := INF
	var h_max := -INF
	var gap := 0
	var neighbors := 0
	for i in total:
		var s: Dictionary = belt.sample_elements(i)
		d_min=minf(d_min,s.a); d_max=maxf(d_max,s.a); mx_inc=maxf(mx_inc,s.i)
		var p: Vector3 = belt.sample_world(i,0.0)-belt.position
		h_min=minf(h_min,p.y); h_max=maxf(h_max,p.y)
		if absf(float(s.a)-2.501)<0.012: gap+=1
		if absf(float(s.a)-2.46)<0.012 or absf(float(s.a)-2.54)<0.012: neighbors+=1
	check(d_min>=2.08 and d_max<=3.32 and d_min<2.15 and d_max>3.23,"spread of semimajor axes")
	check(gap+1 < neighbors/2.0, "depleted 3:1 semimajor axes (%d vs %d neighbors)" % [gap,neighbors])
	check(h_min < -2.2 and h_max>2.2 and mx_inc>0.30,"inclined belt is 3D")
	var s: Dictionary = belt.sample_elements(0)
	var p0: Vector3 = belt.sample_world(0,0.0)
	var period: float = pow(float(s.a),1.5)
	check(belt.sample_world(0,period).distance_to(p0)<0.00001 and belt.sample_world(0,period/2.0).distance_to(p0)>20,"representative follows Kepler clock")
	check(belt.view_pose(sim,"close").target==p0,"close targets real rendered tracer")
	check(belt.view_pose(sim,"top").elevation>1.43 and belt.view_pose(sim,"oblique").elevation<0.6,"oblique/top separated")
	var old_sample: Dictionary=belt.sample_elements(0)
	belt.set_survey_active(true)
	check(belt.sample_world(0,0.0)==p0 and belt.sample_elements(0)==old_sample,"survey changes neither position nor radius")
	belt.set_survey_active(false)
	var other=Belt.new()
	world.add_child(other)
	other.sync(sim)
	check(other.sample_world(0,period/9)==belt.sample_world(0,period/9) and other.sample_elements(437)==belt.sample_elements(437),"deterministic across instances")
	other.free()
	check(before==sim.snapshot(),"visual population does not change solver or snapshot")
	var old: Array=sim.bodies[0].p.duplicate()
	sim.bodies[0].p[0]+=1.0
	belt.sync(sim)
	check(absf(belt.sample_world(0,0.0).x-p0.x-5.0)<0.00001,"moves with live solar origin")
	sim.bodies[0].p=old
	sim.bodies[0].m=0.5
	check(belt.view_pose(sim,"top").is_empty() and not belt.visible,"changed central mass disables reference population")
	sim.reset("three_body")
	belt.sync(sim)
	check(not belt.visible,"no illustrative belt in unrelated experiment")
	sim.reset("orbit")
	belt.sync(sim)
	# P0-3: a 1-solar-mass black hole parked inside the belt must visibly
	# perturb the rocks over 0.5 yr, against a no-hole Kepler control.
	var control := []
	var control0 := []
	for i in total:
		control.append(belt.sample_world(i, 0.5))
		control0.append(belt.sample_world(i, 0.0))
	var bh := Simulation.body("黑洞", 1.0, [2.6, 0.0, 0.0], [0.0, 0.0, 0.0], 0.14)
	bh.merge({"uid": sim.allocate_uid(), "kind": "black_hole",
		"physical_radius": Simulation.schwarzschild_radius_au(1.0)}, true)
	sim.bodies.append(bh)
	sim.rebaseline()
	sim.time = 0.0
	belt.sync(sim)
	# Activation alone (no clock advance) must not move any rock: the CPU
	# state starts exactly on the Kepler orbit.
	var still := true
	for i in total:
		if belt.sample_world(i, 0.0).distance_to(control0[i]) > 0.00001:
			still = false
			break
	check(still, "CPU layer activates exactly on the Kepler orbit")
	for step in 10:
		sim.time = 0.05 * float(step + 1)
		belt.sync(sim)
	var moved := 0
	var max_dev := 0.0
	for i in total:
		var dev: float = belt.sample_world(i, 0.5).distance_to(control[i])
		max_dev = maxf(max_dev, dev)
		if dev > 0.01:
			moved += 1
	check(moved >= 20 and max_dev > 0.5, "1 Msun hole in the belt visibly perturbs rocks over 0.5 yr (moved=%d, max_dev=%.3f world)" % [moved, max_dev])
	# Removing the perturber restores exact Kepler positions.
	sim.bodies.erase(bh)
	sim.rebaseline()
	belt.sync(sim)
	var restored := true
	for i in total:
		if belt.sample_world(i, 0.5).distance_to(control[i]) > 0.00001:
			restored = false
			break
	check(restored, "belt returns to exact Kepler positions after the perturber leaves")
	var out := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--belt-output="): out=arg.get_slice("=",1)
	if not out.is_empty() and DisplayServer.get_name() != "headless": await render_views(out)
	print("MAIN_BELT ",JSON.stringify({"failures":failures,"total":total}))
	quit(0 if failures.is_empty() else 1)

func render_views(out: String) -> void:
	DirAccess.make_dir_recursive_absolute(out)
	root.size=Vector2i(1024,640)
	camera=Camera3D.new()
	world.add_child(camera)
	camera.current=true
	camera.fov=48.0
	camera.near=0.002
	var env := Environment.new()
	env.background_mode=Environment.BG_COLOR
	env.background_color=Color(0.018,0.021,0.029)
	camera.environment=env
	for mode in ["top","oblique","close"]:
		belt.set_survey_active(mode != "close")
		var pose: Dictionary=belt.view_pose(sim,mode)
		var a:float=pose.azimuth; var e:float=pose.elevation
		var eye:Vector3=pose.target+Vector3(sin(a)*cos(e),sin(e),cos(a)*cos(e))*float(pose.distance)
		camera.position=eye
		camera.look_at(pose.target)
		for frame in 4: await RenderingServer.frame_post_draw
		var img := root.get_texture().get_image()
		check(img.save_png(out.path_join("belt_"+mode+".png"))==OK,"native "+mode)
	# Isolated rock-pass comparisons, not the application's FPS or M5 results.
	for enabled in [false,true,false,true]:
		belt.visible=enabled
		for i in 4: await RenderingServer.frame_post_draw
		var start := Time.get_ticks_usec()
		var count := 0
		while Time.get_ticks_usec()-start < 1400000:
			await RenderingServer.frame_post_draw
			count+=1
		var elapsed := (Time.get_ticks_usec()-start)/1000000.0
		print("BELT_NATIVE ",JSON.stringify({"visible":enabled,"completed":count,"seconds":elapsed,"fps":count/elapsed,"driver":RenderingServer.get_current_rendering_driver_name(),"gpu":RenderingServer.get_video_adapter_name(),"size":str(root.size)}))
