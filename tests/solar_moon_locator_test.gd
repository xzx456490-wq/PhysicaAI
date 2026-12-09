extends SceneTree
## Regression for the removed overview annotation. PHYSICA_MOON_MAP_SHOTS can
## point to a directory for actual native framebuffer evidence (not headless).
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
	app.refresh_chat_actions()

func click_viewport(screen: Vector2) -> void:
	for pressed in [true,false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		event.position = screen
		app.viewport_box.gui_input.emit(event)

func has_badge() -> bool:
	return app.find_child("MoonBadgeThumbnail",true,false) != null

func take(tag: String) -> void:
	if out.is_empty(): return
	app.transcript.hide()
	app.prompt_box.release_focus()
	await RenderingServer.frame_post_draw
	var start := Time.get_ticks_usec()
	for i in 4: await RenderingServer.frame_post_draw
	var dt := (Time.get_ticks_usec()-start)*1e-6
	print("DRAWN frames=4 elapsed_s=",dt," fps=",4.0/dt," gpu=",RenderingServer.get_video_adapter_name())
	expect("native "+tag, root.get_texture().get_image().save_png(out.path_join(tag+".png")) == OK)

func run() -> void:
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	var l = app.lab
	var cam: Camera3D = l.camera
	var ids: Vector2i = l._earth_moon_ids()
	expect("initial scene has both real objects and no lunar badge",ids.x>=0 and ids.y>=0 and not has_badge())
	app.run_tool("set_paused",{"paused":true},false)
	go("/总览")
	var frozen: Dictionary = app.sim.snapshot()
	expect("overview suppresses unresolved Moon without a replacement card or chat direction",
		not l.bodies_visual[ids.y].visible and not has_badge() and l.lunar_view_hint().is_empty()
		and app.connection_hint.tooltip_text.is_empty())
	await take("overview-no-lunar-card")
	var moon_px := cam.unproject_position(l.bodies_visual[ids.y].global_position)
	var vp := cam.get_viewport().get_visible_rect()
	# This is inside the former badge (offset from the real Moon). It must
	# behave like the empty sky, never secretly switch into a paired view.
	var old_badge := moon_px + Vector2(62 if vp.end.x-moon_px.x>=200 else -62,-40 if moon_px.y>78 else 40)
	expect("former card test point is on-screen",vp.has_point(old_badge))
	click_viewport(old_badge)
	expect("old badge has no invisible framing hot spot",not l.earth_moon_composed and l.focus_id<0)
	expect("ordinary sky clicks do not mutate the live model",app.sim.snapshot()==frozen)
	go("/地月")
	expect("explicit chat still frames both real bodies",l.earth_moon_composed and l.bodies_visual[ids.x].visible and l.bodies_visual[ids.y].visible and not has_badge())
	var pos := cam.unproject_position(l.bodies_visual[ids.y].global_position)
	expect("actual lunar surface is on screen",vp.has_point(pos) and not cam.is_position_behind(l.bodies_visual[ids.y].global_position))
	click_viewport(pos)
	expect("click selects the actual Moon mesh",l.selected_id==ids.y)
	var material: ShaderMaterial = l.bodies_visual[ids.y].material_override
	var albedo = material.get_shader_parameter("albedo_map")
	var relief = material.get_shader_parameter("height_map")
	expect("planetary model still uses LROC and LOLA textures",
		albedo is Texture2D and albedo.get_width()==2048 and relief is Texture2D and relief.get_width()==1024)
	await take("real-earth-moon-pair")
	go("/总览")
	expect("returning to overview never recreates the annotation",not has_badge() and l.lunar_view_hint().is_empty())
	expect("view and selection do not alter lunar orbit or any simulation state",app.sim.snapshot()==frozen)
	quit(1 if failures else 0)
