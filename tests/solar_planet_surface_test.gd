extends SceneTree
## Run after import. PHYSICA_PLANET_SURFACE_SHOTS optionally writes native
## framebuffer captures *after* normal public focus commands, not texture swatches.
const FILES := {"水星":"mercury.jpg","金星":"venus_atmosphere.jpg","地球":"earth_day.jpg",
	"火星":"mars.jpg","木星":"jupiter.jpg","土星":"saturn.jpg","天王星":"uranus.jpg","海王星":"neptune.jpg"}
const EARTH_ONLY := ["night_map","cloud_map","normal_map","specular_map"]
var failures := 0

func _initialize() -> void: call_deferred("run")

func check(label: String, ok: bool) -> void:
	print(("PASS " if ok else "FAIL ") + label)
	if not ok: failures += 1

func run() -> void:
	var app = load("res://main.tscn").instantiate()
	root.add_child(app)
	app.run_tool("set_paused",{"paused":true},false)
	var out := OS.get_environment("PHYSICA_PLANET_SURFACE_SHOTS")
	if not out.is_empty():
		if DisplayServer.get_name()=="headless" or DirAccess.make_dir_recursive_absolute(out)!=OK:
			push_error("Native window and writable screenshot directory required"); quit(1); return
		app.transcript.hide()
		app.prompt_box.release_focus()
	var found := {}
	for i in app.sim.bodies.size():
		var body: Dictionary = app.sim.bodies[i]
		var label := str(body.name)
		if body.kind!="planet" or not FILES.has(label): continue
		found[label]=true
		var node: MeshInstance3D = app.lab.bodies_visual[i]
		var mat: ShaderMaterial = node.material_override
		var optical: Texture2D = mat.get_shader_parameter("day_map")
		check(label+" uses "+str(FILES[label]), optical!=null and optical.resource_path=="res://assets/textures/"+str(FILES[label]))
		var declared := {}
		for uniform in mat.shader.get_shader_uniform_list(): declared[str(uniform.name)]=true
		for slot in EARTH_ONLY:
			if label=="地球":
				var tex: Texture2D = mat.get_shader_parameter(slot)
				check(label+" owns "+slot,tex!=null and tex.resource_path.get_file().begins_with("earth_"))
			else:
				check(label+" does not sample terrestrial "+slot, not declared.has(slot))
		if label=="土星":
			var ring: Texture2D = mat.get_shader_parameter("ring_shadow_map")
			check("Saturn's ring shadow remains enabled", mat.get_shader_parameter("ring_shadow")==true and ring!=null and ring.resource_path.ends_with("/saturn_ring.png"))
		if not out.is_empty():
			var focus: Dictionary = app.run_tool("focus_object",{"name":label},false)
			check("public focus "+label, focus.get("ok",false) and app.lab.focus_id==i)
			# Skip only real-time camera interpolation for repeatable frames.
			app.lab.skip_flight()
			await RenderingServer.frame_post_draw
			var start := Time.get_ticks_usec()
			for frame in 3: await RenderingServer.frame_post_draw
			var elapsed := maxf(0.000001,(Time.get_ticks_usec()-start)*1e-6)
			var im := root.get_texture().get_image()
			check("native portrait "+label,not im.is_empty() and im.save_png(out.path_join(str(FILES[label]).get_basename()+".png"))==OK)
			print("FRAME ",label," completed=3 elapsed_s=",elapsed," fps=",3.0/elapsed," adapter=",RenderingServer.get_video_adapter_name())
	check("all eight canonical planet materials covered", found.size()==FILES.size())
	quit(1 if failures else 0)
