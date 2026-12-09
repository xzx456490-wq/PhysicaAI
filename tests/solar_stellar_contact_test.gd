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
	var n: Vector3 = app.lab.camera.global_basis.z.normalized()
	# Slightly off centre to reveal the heated footprint's curvature.
	n = (n + app.lab.camera.global_basis.x*0.86 + app.lab.camera.global_basis.y*0.28).normalized()
	launch("试验行星" if hit else "掠过行星",n,hit,1)

func launch(label: String, n: Vector3, hit: bool, target_event_count: int) -> void:
	var b: Dictionary = app.sim.bodies[0]
	var r := 0.0065 if hit else 0.45
	if not hit:
		n=app.lab.camera.global_basis.x
		# Keep both imaged discs visibly apart as well as physically separated.
		app.lab.distance=8.5;app.lab.update_camera()
	var p := Vector3(b.p[0],b.p[1],b.p[2]) + n*r
	var v := Vector3(b.v[0],b.v[1],b.v[2])
	v += (-n*60.0 if hit else n.cross(Vector3.UP).normalized()*sqrt(float(app.sim.g_constant)/r))
	app.submit_chat("/添加 行星 %s 0.000003 %.9f %.9f %.9f %.9f %.9f %.9f 6371" % [label,p.x,p.y,p.z,v.x,v.y,v.z])
	app.submit_chat("/继续")
	for i in 90:
		app._physics_process(0.0005)
		if app.sim.events.size() >= target_event_count: break
	app.submit_chat("/暂停")

func shot(label: String) -> Image:
	var begin := Time.get_ticks_usec()
	var previous := Engine.get_frames_drawn()
	for i in 3: await RenderingServer.frame_post_draw
	var draws := Engine.get_frames_drawn()-previous
	print("Completed native frames for %s: %d, %.2f FPS (short window)" % [label,draws,float(draws)*1e6/maxi(1,Time.get_ticks_usec()-begin)])
	var pix: Image = app.viewport3d.get_texture().get_image()
	pix.convert(Image.FORMAT_RGB8)
	check(label+": native screenshot from completed draws",
		draws>=2 and not pix.is_empty() and pix.save_png(out.path_join(label+".png"))==OK)
	return pix

func impact_spot(fx) -> Vector3:
	return fx.global_position+fx.normal*float(app.lab.visual_radius(0))*1.012

func caption_geometry(fx, label: String) -> void:
	var camera: Camera3D = app.lab.camera
	var true_pin := camera.unproject_position(impact_spot(fx))
	check(label+": exact projected photosphere anchor",fx.annotation.pin.distance_to(true_pin) < 0.01)
	var a = fx.annotation.get("hit_box")
	var b = fx.annotation.get("name_box")
	if not a is Rect2 or not b is Rect2:
		check(label+": separate readable lines",false)
		return
	var hit: Rect2 = a
	var name_rect: Rect2 = b
	var viewport := camera.get_viewport().get_visible_rect()
	var reserved_bottom := minf(76.0,(viewport.size.y-32.0)*0.22)
	var allowed := Rect2(viewport.position,viewport.size-Vector2(0,reserved_bottom))
	var edge_gap := name_rect.position.y-hit.end.y
	var label_edge := true_pin.clamp(hit.merge(name_rect).position,hit.merge(name_rect).end)
	var pin_gap := true_pin.distance_to(label_edge)
	var needed := Vector2(fx.annotation.face.get_string_size(fx.annotation.hit_line,HORIZONTAL_ALIGNMENT_LEFT,-1,15).x,
		fx.annotation.face.get_string_size(fx.annotation.target_name,HORIZONTAL_ALIGNMENT_LEFT,-1,13).x)
	check(label+": separate readable lines",edge_gap >= 8.0 and hit.size.x >= needed.x and name_rect.size.x >= needed.y)
	check(label+": expanded glyphs fit viewport and keep contact point clear",
		allowed.encloses(hit.grow(2.0)) and allowed.encloses(name_rect.grow(2.0)) and pin_gap >= 20.0)
	check(label+": leader ends outside both text outlines",not hit.merge(name_rect).grow(6.0).has_point(fx.annotation.leader_end))
	print("Contact layout %s: viewport=%s, anchor=%s, gap=%.1f, anchor-to-text=%.1f" % [label,viewport.size,true_pin,edge_gap,pin_gap])

func frame_front(fx, distance_radii: float) -> void:
	var camera: Camera3D = app.lab.camera
	var host: Vector3 = app.lab.bodies_visual[0].global_position
	camera.look_at_from_position(host+fx.normal*float(app.lab.visual_radius(0))*distance_radii,host,Vector3.UP)

func at_screen_edge(fx, corner: Vector2) -> void:
	frame_front(fx,5.2)
	var camera: Camera3D = app.lab.camera
	var spot := impact_spot(fx)
	var depth := -camera.to_local(spot).z
	var position_for_corner := camera.project_position(corner,depth)
	camera.global_position += spot-position_for_corner
	fx.present_at(fx.born+700000)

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
	caption_geometry(fx,"original camera")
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
	check("far-side status never paints a pin or leader",fx.annotation.get("resolved_pin") == false)
	if native:
		await shot("stellar-far-side-status")
		fx.annotation.hide()
		var hidden: Image = await shot("stellar-far-side")
		fx.hide()
		var absent: Image = await shot("stellar-far-side-control")
		check("far-side plasma behind opaque Sun adds zero pixels",hidden.get_data()==absent.get_data())
		fx.show(); fx.annotation.show()
	cam.look_at(cam.global_position-fx.normal,Vector3.UP)
	fx.present_at(fx.born+1100000)
	check("offscreen event is explicitly marked rather than drawn as a fake hit",fx.status=="画外" and "画外" in fx.annotation.caption)
	check("offscreen status never paints a fake pin or leader",fx.annotation.get("resolved_pin") == false)
	app.submit_chat("/总览"); app.submit_chat("/跳过")
	fx.present_at(fx.born+1000000)
	if native: await shot("stellar-overview")
	check("overview offers collision identity without opening chat or log","试验行星 撞入 太阳" == fx.annotation.caption.split(" · ")[0])
	var initial_window := root.size
	var initial_content := root.content_scale_size
	for zoom_radii in [3.8,35.0]:
		frame_front(fx,zoom_radii)
		fx.present_at(fx.born+700000)
		caption_geometry(fx,"zoom %.1f radii" % zoom_radii)
	if native:
		root.size = Vector2i(1150,760)
		for i in 3: await RenderingServer.frame_post_draw
		print("Resized desktop window %s, standard logical viewport %s" % [root.size,app.viewport3d.size])
		check("actual native window resizes without losing the source",
			root.size == Vector2i(1150,760) and is_instance_valid(fx) and not fx.is_queued_for_deletion())
		fx.present_at(fx.born+700000)
		caption_geometry(fx,"actual desktop resize")
		# canvas_items can hold the original logical dimensions after an OS
		# resize. Also exercise the actual in-tree viewport at a smaller scale.
		root.content_scale_size = root.size
		for i in 3: await RenderingServer.frame_post_draw
	var view := cam.get_viewport().get_visible_rect()
	if native: check("smaller logical camera viewport actually drawn",view.size.x <= 1150.0 and view.size.y <= 760.0)
	for item in [["top-left",view.position+Vector2(5,6)],["bottom-right",view.end-Vector2(5,6)]]:
		var corner: Vector2 = item[1]
		at_screen_edge(fx,corner)
		check(str(item[0])+": true near-side spot stays in frame and resolved",
			cam.unproject_position(impact_spot(fx)).distance_to(corner) < 0.02 and fx.status == "")
		caption_geometry(fx,str(item[0]))
		var leader_end = fx.annotation.get("leader_end")
		check(str(item[0])+": edge leader uses nearby open space",leader_end is Vector2 and fx.annotation.pin.distance_to(leader_end)<160.0)
		if native: await shot("stellar-"+str(item[0]))
	if native:
		root.size = initial_window
		root.content_scale_size = initial_content
		for i in 3: await RenderingServer.frame_post_draw
	frame_front(fx,5.0)
	launch("第二行星",fx.normal,true,2)
	var later = app.lab.get_node_or_null("StellarContact_2")
	check("two actual consecutive mergers retain both physical flashes, only latest owns label",
		app.sim.events.size()==2 and app.sim.events[-1].removed=="第二行星" and later!=null and
		fx.visible and not fx.annotation.visible and later.annotation.visible)
	if later != null:
		later.set_process(false)
		frame_front(later,5.0)
		later.present_at(later.born+700000)
		caption_geometry(later,"second actual event")
		if native: await shot("stellar-consecutive-strikes")
	fx.present_at(fx.born+4500000)
	check("feedback expires cleanly without leaving a marker",fx.is_queued_for_deletion() and not fx.visible)
	app.create_experiment("orbit")
	await process_frame
	check("reset removes stale strike and does not replay the log",app.lab.get_node_or_null("StellarContact_1")==null)
	quit(1 if failed else 0)
