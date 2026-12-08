extends SceneTree
# Native optional -- --stellar-output=/existing/path . No paid endpoint or recorded events.
var app
var failed := 0
var out := ""
var native := false
func _initialize() -> void: call_deferred("run")
func check(label: String, ok: bool) -> void:
	print(("PASS " if ok else "FAIL ")+label)
	if not ok: failed += 1

func scenario(hit: bool) -> void:
	app.create_experiment("orbit")
	app.submit_chat("/暂停")
	app.submit_chat("/聚焦 太阳")
	app.submit_chat("/跳过")
	var b: Dictionary = app.sim.bodies[0]
	var n: Vector3 = app.lab.camera.global_basis.z.normalized()
	# Slightly off centre to reveal the heated footprint's curvature.
	n = (n + app.lab.camera.global_basis.x*0.86 + app.lab.camera.global_basis.y*0.28).normalized()
	var r := 0.0065
	var p := Vector3(b.p[0],b.p[1],b.p[2]) + n*r
	var v := Vector3(b.v[0],b.v[1],b.v[2])
	v += (-n*60.0 if hit else n.cross(Vector3.UP).normalized()*sqrt(float(app.sim.g_constant)/r))
	app.submit_chat("/添加 行星 %s 0.000003 %.9f %.9f %.9f %.9f %.9f %.9f 6371" % ["试验行星" if hit else "掠过行星",p.x,p.y,p.z,v.x,v.y,v.z])
	app.submit_chat("/继续")
	for i in 90:
		app._physics_process(0.0005)
		if not app.sim.events.is_empty(): break
	app.submit_chat("/暂停")

func shot(label: String) -> Image:
	for i in 3: await RenderingServer.frame_post_draw
	var pix: Image = app.viewport3d.get_texture().get_image()
	pix.convert(Image.FORMAT_RGB8)
	pix.save_png(out.path_join(label+".png"))
	return pix

func run() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--stellar-output="): out = arg.trim_prefix("--stellar-output=")
	native = not out.is_empty()
	if native and (DisplayServer.get_name()=="headless" or RenderingServer.get_current_rendering_method()!="forward_plus"):
		push_error("Screenshots require native Forward+."); quit(2); return
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	app.set_physics_process(false)
	scenario(false)
	check("near-Sun orbit survives without impacts or optical afterglow",app.sim.bodies.size()==11 and app.sim.events.is_empty() and app.lab.get_node_or_null("StellarContact_1")==null)
	scenario(true)
	check("planet at finite approach speed really merged with the Sun",app.sim.bodies.size()==10 and app.sim.events.size()==1 and app.sim.events[0].type=="merge" and app.sim.events[0].removed=="试验行星")
	var fx = app.lab.get_node_or_null("StellarContact_1")
	check("ordinary physics and visual update create both surface and plume",fx!=null and fx.has_node("PhotosphericWave") and fx.has_node("HeatedFilaments"))
	if fx==null: quit(1); return
	fx.set_process(false)
	app.lab.set_process(false)
	app.lab.celestial.update(1.0)
	app.submit_chat("/聚焦 太阳")
	app.submit_chat("/跳过")
	app.prompt_box.release_focus()
	app.transcript.hide()
	fx.present_at(fx.born+700000)
	check("fresh event anchors to actual survivor UID and outward side",fx.uid==app.sim.bodies[0].uid and fx.position.distance_to(app.lab.bodies_visual[0].position)<1e-6 and fx.status=="")
	if native:
		await shot("stellar-front-flash")
		fx.annotation.hide()
		var fire: Image = await shot("stellar-surface-no-text")
		fx.hide()
		var clean: Image = await shot("stellar-equivalent-no-fx")
		var delta := Image.create_from_data(fire.get_width(),fire.get_height(),false,Image.FORMAT_RGB8,fire.get_data())
		var pixels := 0
		for y in range(0,delta.get_height(),3):
			for x in range(0,delta.get_width(),3):
				var a := delta.get_pixel(x,y)
				var b := clean.get_pixel(x,y)
				if maxf(absf(a.r-b.r),maxf(absf(a.g-b.g),absf(a.b-b.b)))>0.08: pixels+=1
		check("physical light footprint >100 sample pixels at same camera (no caption)",pixels>100)
		print("Native localized differencing: ",pixels," / ",(delta.get_width()/3)*(delta.get_height()/3))
		fx.show(); fx.annotation.show()
	fx.present_at(fx.born+2000000)
	check("readable for seconds even at accelerated/pause simulation time",not fx.is_queued_for_deletion() and fx.phase>0.5)
	if native: await shot("stellar-hot-wake")
	var cam: Camera3D = app.lab.camera
	var anchor: Vector3 = app.lab.bodies_visual[0].global_position
	var r: float = app.lab.visual_radius(0)
	cam.look_at_from_position(anchor-fx.normal*r*8.0,anchor,Vector3.UP)
	fx.present_at(fx.born+900000)
	check("true far-side contact is labelled as behind, never projected to front",fx.status=="背面" and "背面" in fx.annotation.caption)
	if native:
		fx.annotation.hide()
		var hidden: Image = await shot("stellar-far-side")
		fx.hide()
		var absent: Image = await shot("stellar-far-side-control")
		check("far-side plasma behind opaque Sun adds zero pixels",hidden.get_data()==absent.get_data())
		fx.show(); fx.annotation.show()
	cam.look_at(cam.global_position-fx.normal,Vector3.UP)
	fx.present_at(fx.born+1100000)
	check("offscreen event is explicitly marked rather than drawn as a fake hit",fx.status=="画外" and "画外" in fx.annotation.caption)
	app.submit_chat("/总览"); app.submit_chat("/跳过")
	fx.present_at(fx.born+1000000)
	if native: await shot("stellar-overview")
	check("overview offers collision identity without opening chat or log","试验行星 撞入 太阳" == fx.annotation.caption.split(" · ")[0])
	fx.present_at(fx.born+4500000)
	check("feedback expires cleanly without leaving a marker",fx.is_queued_for_deletion() and not fx.visible)
	app.create_experiment("orbit")
	await process_frame
	check("reset removes stale strike and does not replay the log",app.lab.get_node_or_null("StellarContact_1")==null)
	quit(1 if failed else 0)
