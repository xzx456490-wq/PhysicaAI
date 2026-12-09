extends SceneTree
const Simulation = preload("res://scripts/simulation.gd")
var app
var failures := 0
var evidence: Dictionary = {}

func _initialize() -> void:
	call_deferred("run")

func check(title: String, verdict: bool, values: Dictionary = {}) -> void:
	if not verdict: failures += 1
	evidence[title] = {"passed": verdict, "values": values}
	print(("PASS " if verdict else "FAIL ") + title + " " + JSON.stringify(values))

func save_picture(file_name: String) -> void:
	if DisplayServer.get_name() == "headless": return
	for i in 5: await RenderingServer.frame_post_draw
	var img: Image = root.get_texture().get_image()
	check(file_name + " rendered in native window", img != null and img.save_png(app.data_directory.path_join(file_name)) == OK)

func snapshot() -> String:
	return JSON.stringify(app.sim.snapshot(), "", true, true)

func projected_radius(index: int) -> float:
	var node: Node3D = app.lab.bodies_visual[index]
	var camera: Camera3D = app.lab.camera
	var center := camera.unproject_position(node.global_position)
	var limb := camera.unproject_position(node.global_position + camera.global_basis.x * float(app.lab.visual_radius(index)))
	return center.distance_to(limb)

func run() -> void:
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	# Reset and pause in the same callback so the independent comparison starts at t=0.
	app.create_experiment("orbit")
	app.run_tool("set_paused", {"paused": true}, false)
	var sim = app.sim
	var required := ["太阳", "水星", "金星", "地球", "火星", "木星", "土星", "天王星", "海王星", "月球"]
	var names: Array = sim.bodies.map(func(b): return b.name)
	check("Sun, eight planets and Moon preset", names.size() == 10 and required.all(func(n): return n in names), {"names": names})
	if names.size() < 10:
		quit(1)
		return
	var earth: int = names.find("地球")
	var moon: int = names.find("月球")
	var sun: int = names.find("太阳")
	if mini(sun, mini(earth, moon)) < 0:
		quit(1)
		return
	var old: Dictionary = sim.snapshot()
	var old_json := snapshot()
	var old_m: float = sim.bodies[sun].m
	var old_r: float = sim.bodies[sun].physical_radius
	var old_visual: float = sim.bodies[sun].radius
	var moon_km: float = Simulation.distance64(sim.bodies[earth].p, sim.bodies[moon].p) * 149597870.7
	check("Earth-Moon distance is physically initialized", moon_km > 350000 and moon_km < 410000, {"km": moon_km})
	app.lab.focus_body(sun)
	app.lab.skip_flight()
	app.transcript.hide()
	await save_picture("sun-before.png")
	var cam_before: Transform3D = app.lab.camera.transform
	var old_px := projected_radius(sun)
	var result: Dictionary = app.router.execute("modify_property", {"name": "太阳", "property": "volume_factor", "value": 0.1})
	var reduced: Dictionary = sim.snapshot()
	var factor: float = pow(0.1, 1.0 / 3.0)
	var mass_ratio: float = sim.bodies[sun].m / old_m
	var radius_ratio: float = sim.bodies[sun].physical_radius / old_r
	var render_ratio: float = sim.bodies[sun].radius / old_visual
	check("reducing Sun volume to one tenth changes physical mass and radius", result.ok and absf(mass_ratio - 0.1) < 1e-10 and absf(radius_ratio - factor) < 1e-9, {"mass_solar": sim.bodies[sun].m, "radius_ratio": radius_ratio})
	await save_picture("sun-after.png")
	var cam_delta: float = app.lab.camera.position.distance_to(cam_before.origin)
	var same_angle: bool = app.lab.camera.basis.is_equal_approx(cam_before.basis)
	var screen_ratio: float = projected_radius(sun) / old_px
	check("drawn disc shrinks by predicted ratio at the same eye point", absf(render_ratio - factor) < 1e-9 and absf(screen_ratio - factor) < 0.02 and cam_delta < 1e-5 and same_angle, {"scale": render_ratio, "projected_disc_ratio": screen_ratio, "camera_move": cam_delta, "same_angle": same_angle})
	var same_distance: float = Simulation.distance64(old.bodies[sun].p, old.bodies[earth].p)
	var unchanged_distance: float = Simulation.distance64(reduced.bodies[sun].p, reduced.bodies[earth].p)
	var gravity_ratio: float = mass_ratio * pow(same_distance / unchanged_distance, 2.0)
	check("Sun contribution at the same Earth distance falls to one tenth", absf(gravity_ratio - 0.1) < 1e-9 and old.bodies[earth].v == reduced.bodies[earth].v, {"ratio": gravity_ratio})
	var a = Simulation.new()
	var b = Simulation.new()
	a.restore(old)
	b.restore(reduced)
	var minimum_moon_km := INF
	var maximum_moon_km := 0.0
	var a_quarter := 0.0
	var b_quarter := 0.0
	for i in 1000:
		a.step(0.001)
		b.step(0.001)
		if i < 150:
			var separation: float = Simulation.distance64(a.bodies[earth].p, a.bodies[moon].p) * 149597870.7
			minimum_moon_km = minf(minimum_moon_km, separation)
			maximum_moon_km = maxf(maximum_moon_km, separation)
		if i == 249:
			a_quarter = Simulation.distance64(a.bodies[sun].p, a.bodies[earth].p)
			b_quarter = Simulation.distance64(b.bodies[sun].p, b.bodies[earth].p)
	check("Moon continues a bounded geocentric orbit over two approximate months", minimum_moon_km > 340000 and maximum_moon_km < 428000 and maximum_moon_km - minimum_moon_km > 15000, {"minimum_km": minimum_moon_km, "maximum_km": maximum_moon_km})
	check("quarter year independently cross-checked trajectories", absf(a_quarter - 0.999571) < 0.005 and absf(b_quarter - 1.798236) < 0.005, {"control_au": a_quarter, "edited_au": b_quarter})
	var control_au: float = Simulation.distance64(a.bodies[sun].p, a.bodies[earth].p)
	var edited_au: float = Simulation.distance64(b.bodies[sun].p, b.bodies[earth].p)
	check("paired physical integrations diverge over one simulated year", a.time - old.time > 0.99 and b.time - reduced.time > 0.99 and absf(control_au - edited_au) > 1.0 and is_finite(edited_au), {"control_au": control_au, "edited_au": edited_au, "control_elapsed_yr": a.time - old.time, "edited_elapsed_yr": b.time - reduced.time})
	app.submit_chat("/撤销")
	check("undo restores same complete simulation snapshot", snapshot() == old_json)
	var other_star: Dictionary = app.router.execute("spawn_object", {"kind":"star", "name":"第二颗太阳", "mass":0.8, "position":[10.0,0.0,12.0], "velocity":[0.0,0.0,1.0]})
	var black_hole: Dictionary = app.router.execute("spawn_object", {"kind":"black_hole", "name":"测试黑洞", "mass":7.0, "position":[-17.0,1.0,-12.0], "velocity":[1.0,0.0,0.0]})
	check("second sun and physical black hole add distinct mass sources", other_star.ok and black_hole.ok and sim.bodies.size() == 12 and sim.bodies[-2].m == 0.8 and sim.bodies[-1].m == 7.0 and sim.bodies[-1].kind == "black_hole" and sim.bodies[-1].physical_radius > 0.0, {"count": sim.bodies.size()})
	if other_star.ok and black_hole.ok:
		app.lab.overview()
		app.lab.skip_flight()
		app.transcript.hide()
		await save_picture("sandbox-multiple-stars.png")
		var focused: Dictionary = app.router.execute("focus_object", {"name": "测试黑洞"})
		check("named black hole can be focused", focused.ok and app.lab.focus_id == sim.bodies.size() - 1)
		app.lab.skip_flight()
		app.transcript.hide()
		await save_picture("sandbox-black-hole.png")
	var moon_focus: Dictionary = app.router.execute("focus_object", {"name": "月球"})
	check("named Moon can be focused", moon_focus.ok and app.lab.focus_id == moon)
	app.lab.skip_flight()
	app.transcript.hide()
	await save_picture("sandbox-moon.png")
	var anchor: Array = [68.0, 0.0, 48.0]
	var left: Dictionary = app.router.execute("spawn_object", {"kind":"planet", "name":"碰撞测试A", "mass":1e-6, "radius_km":10000.0, "position":[anchor[0]-0.0002,0.0,anchor[2]], "velocity":[8.0,0.0,0.0]})
	var right: Dictionary = app.router.execute("spawn_object", {"kind":"planet", "name":"碰撞测试B", "mass":1e-6, "radius_km":10000.0, "position":[anchor[0]+0.0002,0.0,anchor[2]], "velocity":[-8.0,0.0,0.0]})
	var impacts: int = sim.events.size()
	if left.ok and right.ok:
		app.router.execute("focus_object", {"name":"碰撞测试A"})
		app.lab.skip_flight()
		app.transcript.hide()
		sim.paused = false
		app._physics_process(0.00005 / app.SOLAR_YEARS_PER_SECOND)
		sim.paused = true
	var event: Dictionary = sim.events[-1] if sim.events.size() > impacts else {}
	check("head-on high energy contact triggers a real topology event", left.ok and right.ok and event.get("type", "") == "merge" and not event.has("fragment_uids"), {"event": event})
	app.transcript.hide()
	await save_picture("sandbox-impact.png")
	var f := FileAccess.open(app.data_directory.path_join("sandbox-acceptance.json"), FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(evidence, "\t"))
		f.close()
	quit(1 if failures else 0)
