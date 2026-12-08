extends SceneTree

# Native visual inspection fixture, not an orbital/relativistic physics test.
# Invoke with --script res://tests/black_hole_optics_visual.gd --
# --optics-output=/absolute/existing/output --data-dir=/isolated/test/data
# Only local tool routing and a local slash command are used. No AI endpoint.
const SAMPLE_FRAMES := 5
var app
var out := ""
var failed := false
var measurements: Array = []

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var method := RenderingServer.get_current_rendering_method()
	if DisplayServer.get_name() == "headless" or method != "forward_plus":
		push_error("Native window and Forward+ required; got %s/%s" % [DisplayServer.get_name(), method])
		quit(2)
		return
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--optics-output="):
			out = arg.trim_prefix("--optics-output=")
	if not out.is_absolute_path() or not DirAccess.dir_exists_absolute(out):
		push_error("--optics-output must point to an existing absolute directory")
		quit(2)
		return

	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	app.create_experiment("orbit")
	app.run_tool("set_paused", {"paused": true}, false)
	var result: Dictionary = app.router.execute("spawn_object", {
		"kind": "black_hole", "name": "透镜验收", "mass": 7.0,
		"position": [12, 0, 2], "velocity": [0, 0, 0],
	})
	if not result.get("ok", false):
		push_error(str(result))
		quit(1)
		return
	app.submit_chat("/聚焦 透镜验收")
	app.lab.skip_flight()
	app.transcript.hide()
	app.lab.set_process(false)
	app.lab.celestial.update(1.5)
	var id: int = result.id
	var focus_distance: float = app.lab.distance
	app.prompt_box.release_focus()
	if "--film-sequence" in OS.get_cmdline_user_args():
		await film_sequence(id, focus_distance)
	else:
		var angles := [
			["inclined", 0.55, 0.07], ["edge", 0.5, -0.09], ["face", 0.5, 1.3],
			["default", app.lab.azimuth, app.lab.elevation], ["three_quarter", 2.10, 0.37],
		]
		for view in angles:
			pose(view[1], view[2], focus_distance if view[0] == "default" else app.lab.visual_radius(id)*13.5)
			await capture(view[0])
	var file := FileAccess.open(out.path_join("render-metrics.json"), FileAccess.WRITE)
	if file == null:
		failed = true
	else:
		file.store_string(JSON.stringify(measurements, "  "))
	quit(1 if failed else 0)

func pose(az: float, el: float, distance: float) -> void:
	app.lab.azimuth = az
	app.lab.elevation = el
	app.lab.distance = distance
	app.lab.skip_flight()
	app.lab.update_camera()

func film_sequence(id: int, focus_distance: float) -> void:
	var lab = app.lab
	var radius: float = lab.visual_radius(id)
	var body: MeshInstance3D = lab.bodies_visual[id]
	var disk := body.get_node_or_null("AccretionEmission") as MeshInstance3D
	if disk == null: # Baseline builds predate the named emission plane.
		disk = body.get_child(0) as MeshInstance3D
	var fixed_az: float = lab.azimuth
	var fixed_el: float = lab.elevation
	var has_controls: bool = lab.has_method("set_black_hole_psf_enabled")
	if "--require-psf" in OS.get_cmdline_user_args() and not has_controls:
		push_error("Candidate has no working optical A/B control")
		failed = true
		return
	# Every matching baseline/candidate label has identical position, clock,
	# FOV and quality. All interpolation here is camera-only, not a baked disk.
	pose(0.55, 0.07, radius*13.5)
	await capture("wide")
	pose(fixed_az, fixed_el, focus_distance)
	await capture("default")
	pose(0.63, 0.30, radius*3.65)
	await capture("skimming")
	pose(0.63, 0.055, radius*5.5)
	var close_on: Image = await capture("close")
	if "--film-preview" in OS.get_cmdline_user_args(): return
	if has_controls:
		lab.set_black_hole_psf_enabled(false)
		var close_off: Image = await capture("close_no_psf")
		verify_signal(close_on, close_off, true, "visible disk scatters into dark pixels")
		lab.set_black_hole_psf_enabled(true)
		# A deliberately opaque TEST-ONLY witness over a bright part of the
		# scene, on the same canvas as the chat, must not acquire an optical
		# halo or change any of its pixels. Not a production UI element.
		var witness := ColorRect.new()
		witness.color = Color("32394a")
		witness.mouse_filter = Control.MOUSE_FILTER_IGNORE
		witness.size = Vector2(48,32)
		app.add_child(witness)
		witness.position = app.size*Vector2(0.49,0.495)
		var witness_on: Image = await capture("ui_witness")
		lab.set_black_hole_psf_enabled(false)
		var witness_off: Image = await capture("ui_witness_no_psf")
		var witness_uv: Vector2 = (witness.position + witness.size*0.5)/app.size
		verify_same(witness_on, witness_off, "opaque UI is downstream of PSF", witness_uv)
		witness.free()
		lab.set_black_hole_psf_enabled(true)
		disk.hide()
		lab.update_camera()
		var source_off: Image = await capture("dark_no_source")
		lab.set_black_hole_psf_enabled(false)
		verify_same(source_off, await capture("dark_no_source_no_psf"), "no source means no PSF")
		disk.show()
		lab.set_black_hole_psf_enabled(true)
		lab.update_camera()
		# Test an opaque black foreground blocker obscuring ALL candidate
		# emission: bright disk pixels behind it must not leak through it.
		var blocker := MeshInstance3D.new()
		var mesh := QuadMesh.new()
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_color = Color.BLACK
		mesh.size = Vector2.ONE*maxf(lab.camera.near*10.0, radius*0.04)
		blocker.mesh = mesh
		blocker.material_override = mat
		lab.camera.add_child(blocker)
		blocker.position = Vector3(0, 0, -lab.camera.near*1.2)
		var blocked: Image = await capture("blocked")
		lab.set_black_hole_psf_enabled(false)
		verify_same(blocked, await capture("blocked_no_psf"), "opaque foreground blocks emission")
		blocker.free()
		lab.set_black_hole_psf_enabled(true)
	if "--flyby-film" in OS.get_cmdline_user_args():
		await continuous_flyby(radius)
	for i in 6:
		var f := i/5.0
		pose(lerpf(0.43,0.94,f), lerpf(0.04,0.15,f), radius*lerpf(10.0,4.7,f))
		lab.celestial.update(1.5+2.5*f)
		await capture("fly_%02d" % i)
	# Fixed camera, different procedural evolution; derive temporal change
	# without confusing camera tracking or unrelated physics for flow.
	pose(0.63, 0.055, radius*5.5)
	lab.celestial.update(4.0)
	verify_signal(await capture("close_time_4"), close_on, false, "fixed camera disk evolves with visual time")
	if has_controls:
		app.submit_chat("/聚焦 太阳")
		lab.skip_flight()
		app.transcript.hide()
		lab.celestial.update(1.5)
		var sun: Image = await capture("sun")
		lab.set_black_hole_psf_enabled(false)
		verify_same(sun, await capture("sun_no_psf"), "Sun has no black-hole PSF")

# Optional exports are one native draw per image, not interpolated stills.
# Playback timing is intentional: it is NOT measured hardware frame rate.
func continuous_flyby(radius: float) -> void:
	var dest := out.path_join("flyby")
	if DirAccess.make_dir_recursive_absolute(dest) != OK:
		failed = true
		return
	var start := Time.get_ticks_usec()
	var f0 := Engine.get_frames_drawn()
	for i in 48:
		var f := smoothstep(0.0, 1.0, float(i)/47.0)
		pose(lerpf(0.42,0.88,f),lerpf(0.09,0.24,f),radius*lerpf(13.2,4.3,f))
		app.lab.celestial.update(1.5+i/12.0)
		await RenderingServer.frame_post_draw
		var img := root.get_texture().get_image()
		if img == null or img.save_png(dest.path_join("frame_%03d.png" % i)) != OK:
			failed = true
			return
	var actual := Engine.get_frames_drawn()-f0
	print("FLYBY exported=48 completed_draws=%d elapsed_with_readback_seconds=%.3f" % [actual,(Time.get_ticks_usec()-start)/1e6])
	if actual < 47: # frame post-draw can precede the counter update by one
		failed = true
		push_error("Flyby did not produce sequential draws")

# Sample two renders without attributing camera or cursor motion to optics.
# Four display-code values beat rounding; sparse sampling keeps the checks cheap.
func verify_signal(a: Image, b: Image, dark_only: bool, label: String) -> void:
	if a == null or b == null:
		failed = true
		return
	var changed := 0
	for y in range(0, int(a.get_height()*0.82), 4):
		for x in range(0, a.get_width(), 4):
			var ca := a.get_pixel(x,y)
			var cb := b.get_pixel(x,y)
			var d := ca.get_luminance()-cb.get_luminance()
			if (dark_only and cb.get_luminance()<0.13 and d>0.016) or (not dark_only and absf(d)>0.016):
				changed += 1
	if changed < 25:
		failed = true
		push_error("%s: only %d changed samples" % [label,changed])
	else:
		print("PASS %s: %d samples" % [label,changed])

func verify_same(a: Image, b: Image, label: String, witness_uv := Vector2(-1,-1)) -> void:
	if a == null or b == null or a.get_size()!=b.get_size():
		failed = true
		return
	if witness_uv.x < 0.0:
		if a.get_data() == b.get_data():
			print("PASS "+label+": exact framebuffer match")
			return
	else:
		var pos := Vector2i(witness_uv*Vector2(a.get_size()))
		var area := Rect2i(pos-Vector2i(5,5),Vector2i(10,10))
		if a.get_region(area).get_data() == b.get_region(area).get_data():
			print("PASS "+label+": exact witness match")
			return
	failed = true
	push_error("A/B pixel mismatch: "+label)

func capture(label: String) -> Image:
	for i in 2:
		await RenderingServer.frame_post_draw
	var start := Time.get_ticks_usec()
	var f0 := Engine.get_frames_drawn()
	for i in SAMPLE_FRAMES:
		await RenderingServer.frame_post_draw
	var elapsed := (Time.get_ticks_usec()-start) / 1e6
	var frames := Engine.get_frames_drawn()-f0
	var img := root.get_texture().get_image()
	if frames < SAMPLE_FRAMES or img == null or img.is_empty() or img.save_png(out.path_join(label + ".png")) != OK:
		push_error("No rendered frames or failed to write "+label)
		failed = true
		return null
	var lab = app.lab
	var active := false
	if lab.has_method("set_black_hole_psf_enabled") and is_instance_valid(lab.black_hole_psf_rect):
		active = lab.black_hole_psf_rect.visible
	measurements.append({"label":label,"frames":frames,"seconds":elapsed,"fps":frames/maxf(0.000001,elapsed),
		"width":img.get_width(),"height":img.get_height(),"psf_visible":active,
		"camera_position":str(lab.camera.global_position),"camera_basis":str(lab.camera.global_basis),
		"renderer":RenderingServer.get_current_rendering_method(),"driver":RenderingServer.get_current_rendering_driver_name(),
		"gpu":RenderingServer.get_video_adapter_name()})
	print("%s frames=%d seconds=%.3f fps=%.2f png=%s cam=%s psf=%s gpu=%s" % [
		label,frames,elapsed,frames/maxf(0.000001,elapsed),img.get_size(),lab.camera.global_position,active,RenderingServer.get_video_adapter_name()])
	return img
