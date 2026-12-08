extends SceneTree
## Godot 4.5.2. Use PHYSICA_MOON_MAP_SHOTS=/existing/dir without --headless
## for screenshots through the actual desktop viewport.
var app
var failures := 0
var out := OS.get_environment("PHYSICA_MOON_MAP_SHOTS")

func _initialize() -> void: call_deferred("run")

func expect(label: String, ok: bool) -> void:
	print(("PASS " if ok else "FAIL ") + label)
	if not ok: failures += 1

func go(text: String) -> void:
	app.submit_chat(text)
	app.lab.skip_flight()
	app.lab.update_camera()
	app.lab.moon_locator.refresh()

func take(name_: String) -> void:
	if out.is_empty(): return
	app.transcript.hide()
	app.prompt_box.release_focus()
	await RenderingServer.frame_post_draw
	var start := Time.get_ticks_usec()
	for i in 4: await RenderingServer.frame_post_draw
	var dt := (Time.get_ticks_usec()-start)*1e-6
	print("DRAWN frames=4 elapsed_s=",dt," fps=",4.0/dt," gpu=",RenderingServer.get_video_adapter_name())
	expect("native "+name_, root.get_texture().get_image().save_png(out.path_join(name_+".png")) == OK)

func run() -> void:
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	var l = app.lab
	var m = l.moon_locator
	var ids: Vector2i = l._earth_moon_ids()
	var cam: Camera3D = l.camera
	# Real cold startup in the normal main scene, no synthetic custom orbit.
	await take("moon-cold-start")
	app.run_tool("set_paused",{"paused":true},false)
	go("/总览")
	var frozen: Dictionary = app.sim.snapshot()
	expect("unresolved overview shows lunar label, not a second moon sphere",m.visible and m.caption.begins_with("月球") and not l.bodies_visual[ids.y].visible)
	var p: Vector2 = cam.unproject_position(l.bodies_visual[ids.y].position)
	expect("cross coincides with measured simulation projection",p.distance_to(m.anchor_px) < 0.001)
	expect("miniature is at least 44 logical px and visibly separate from the actual projection",m.thumbnail_rect.size.x>=44.0 and m.thumbnail_rect.size.y>=44.0 and m.caption_rect.encloses(m.thumbnail_rect) and not m.thumbnail_rect.grow(8).has_point(p))
	var albedo = m.get_node("MoonBadgeThumbnail").material.get_shader_parameter("moon_albedo")
	expect("map from real lunar albedo is available",albedo is Texture2D and albedo.get_width()==384 and albedo.get_height()==192)
	expect("label doesn't steal unresolved Earth's selection",not m.caption_rect.grow(3.0).has_point(p) and not m.activate(p))
	await take("moon-overview")
	if not out.is_empty():
		# A/B at the identical position: remove only the text to verify that the
		# lunar shape and maria still read without words. No production toggle.
		var saved_caption: String = m.caption
		var saved_subtitle: String = m.sub_caption
		m.set_process(false)
		m.caption = ""
		m.sub_caption = ""
		m.queue_redraw()
		await take("moon-thumbnail-only")
		m.caption = saved_caption
		m.sub_caption = saved_subtitle
		m.set_process(true)
		m.queue_redraw()
	var center: Vector2 = m.thumbnail_rect.get_center()
	for pressed in [true,false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		event.position = center
		app.viewport_box.gui_input.emit(event)
	l.skip_flight()
	l.update_camera()
	m.refresh()
	expect("actual viewport click on label frames the real pair",l.earth_moon_composed and l.bodies_visual[ids.y].visible and not m.visible)
	expect("no body pose or other model state changes after clicking",frozen==app.sim.snapshot())
	await take("moon-opened")
	go("/聚焦 地球")
	l.release_view()
	l.azimuth = l.sun_heading(ids.x) + 1.32
	l.elevation = 0.18
	l.target = l.bodies_visual[ids.x].position
	l.solar_zoom(0.8 / l.shown_distance)
	m.refresh()
	expect("large Earth in free view still identifies unresolved Moon",m.visible and not l.bodies_visual[ids.y].visible and m.anchor_px.distance_to(cam.unproject_position(l.bodies_visual[ids.y].position)) < 0.001)
	await take("moon-free-earth")
	go("/总览")
	var earth: Vector3 = l.bodies_visual[ids.x].global_position
	var moon: Vector3 = l.bodies_visual[ids.y].global_position
	var v := earth.direction_to(moon)
	cam.global_position = earth - v*1.20
	cam.look_at(earth,Vector3.UP if absf(v.y)<0.95 else Vector3.RIGHT)
	m.refresh()
	expect("actual geometric Earth occultation is labelled, not shown as opaque Moon",m.visible and m.blocker=="地球" and m.sub_caption.contains("遮挡") and not l.bodies_visual[ids.y].visible)
	# A different sightline: inflated survey art still hides the mesh, but the
	# physical Earth does NOT occult the lunar centre.
	cam.global_position = earth-v*1.20+Vector3.UP*0.45
	cam.look_at(earth,Vector3.UP)
	m.refresh()
	expect("artistic map overlap is not misreported as physical eclipse",m.visible and m.blocker.is_empty() and m.sub_caption.contains("示意"))
	cam.look_at(cam.global_position+v.cross(Vector3.UP),Vector3.UP)
	m.refresh()
	expect("no dangling locator when the Moon is offscreen",not m.visible)
	go("/聚焦 地球")
	expect("no locator over a normal Earth portrait",not m.visible)
	go("/总览")
	var old_projection: Vector2 = cam.unproject_position(l.bodies_visual[ids.y].position)
	var old_time: float = app.sim.time
	app.submit_chat("/继续")
	# Physics processes before the locator. Confirm the pin follows without
	# input when the actual simulation advances, rather than staying static.
	for i in 5: await physics_frame
	app.run_tool("set_paused",{"paused":true},false)
	m.refresh()
	var updated: Vector2 = cam.unproject_position(l.bodies_visual[ids.y].position)
	expect("live trajectory moves the annotation with its current physical projection",app.sim.time > old_time and old_projection.distance_to(updated)>0.001 and m.visible and m.anchor_px.distance_to(updated)<0.001)
	await take("moon-live")
	app.submit_chat("/移除 月球")
	l.update_visuals()
	m.refresh()
	expect("removing the real Moon removes its annotation",not m.visible and not m.activate(center))
	quit(1 if failures else 0)
