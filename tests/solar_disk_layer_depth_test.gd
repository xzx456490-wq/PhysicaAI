extends SceneTree
## Native, fixed-camera optical depth controls. Not a dynamics fixture.
## The opaque witness has a known depth just BEHIND the billboard centre;
## real gas exists on both sides. A single depth for the whole emissive pixel
## cannot pass this gate. The last pair uses the actual textured photosphere.
const Bodies = preload("res://scripts/celestial.gd")
var view: SubViewport
var world: Node3D
var hole: MeshInstance3D
var star: MeshInstance3D
var witness: MeshInstance3D
var camera: Camera3D
var shots := OS.get_environment("PHYSICA_SHEET_SHOTS")
var failed := 0
var draws := 0

func _initialize() -> void: run.call_deferred()

func check(ok: bool, desc: String, data = null) -> void:
	if not ok: failed += 1
	print(("PASS " if ok else "FAIL ")+desc+" "+str(data))

func frame(label: String) -> Image:
	for i in 3: await RenderingServer.frame_post_draw
	var im := view.get_texture().get_image()
	if not shots.is_empty(): check(im.save_png(shots.path_join(label+".png"))==OK,"saved "+label)
	return im

func radiance(im: Image, x: int, y: int) -> float:
	var c := im.get_pixel(x,y)
	return c.r*0.3+c.g*0.59+c.b*0.11

func run() -> void:
	if DisplayServer.get_name()=="headless" or RenderingServer.get_current_rendering_method()!="forward_plus":
		push_error("Run with Godot Forward+ and a display."); quit(2); return
	if not shots.is_empty(): DirAccess.make_dir_recursive_absolute(shots)
	view=SubViewport.new()
	view.size=Vector2i(640,400)
	view.own_world_3d=true
	view.render_target_update_mode=SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	world=Node3D.new()
	view.add_child(world)
	camera=Camera3D.new()
	camera.fov=37.0
	camera.near=0.02
	camera.far=50.0
	var env:=Environment.new()
	env.background_mode=Environment.BG_COLOR
	env.background_color=Color.BLACK
	env.tonemap_mode=Environment.TONE_MAPPER_ACES
	camera.environment=env
	world.add_child(camera)
	camera.position=Vector3(0,0,8)
	camera.current=true
	var bodies=Bodies.new()
	hole=bodies.make_body("黑洞",0.48,false,0,"black_hole")
	world.add_child(hole)
	hole.rotation.x=0.44
	var disk:=hole.get_node("AccretionEmission")
	# Disable the small artistic axis roll in THIS fixture only; far side
	# then maps to the upper half, directly grazing near side to the lower.
	disk.rotation.z=0.0
	bodies.update(1.5)
	witness=MeshInstance3D.new()
	var screen:=QuadMesh.new()
	screen.size=Vector2(12,9)
	var matte:=StandardMaterial3D.new()
	matte.shading_mode=BaseMaterial3D.SHADING_MODE_UNSHADED
	matte.albedo_color=Color.BLACK
	witness.mesh=screen
	witness.material_override=matte
	world.add_child(witness)
	witness.position.z=-0.04
	witness.hide()
	var start_draws:=Engine.get_frames_drawn()
	var t:=Time.get_ticks_usec()
	var clear:=await frame("01-disk-clear")
	witness.show()
	var sliced:=await frame("02-disk-depth-cross-section")
	var cx:=320
	var cy:=200
	var r:=float(view.size.y)*0.48/(2.0*tan(deg_to_rad(camera.fov*.5))*8.0)
	# Rays on either side of the central shadow, well clear of its photon
	# ring. Integrate useful signal, not black background or AA boundaries.
	var far_sum:=0.0
	var far_visible:=0.0
	var near_sum:=0.0
	var near_visible:=0.0
	for y in range(cy-int(2.2*r),cy+int(2.2*r)):
		for x in range(cx-int(4.1*r),cx+int(4.1*r)):
			var p:=Vector2(x-cx,y-cy)/r
			if p.length()<1.45 or absf(p.y)<0.3 or absf(p.x)<1.2: continue
			var c:=radiance(clear,x,y)
			if c<0.04: continue
			if p.y<0:
				far_sum+=c
				far_visible+=radiance(sliced,x,y)
			else:
				near_sum+=c
				near_visible+=radiance(sliced,x,y)
	var ratios:=Vector2(far_visible/maxf(1e-5,far_sum),near_visible/maxf(1e-5,near_sum))
	check(far_sum>25 and near_sum>25,"unoccluded disk emits on both sides",Vector2(far_sum,near_sum))
	check(ratios.x<0.5 and ratios.y>0.55 and ratios.y-ratios.x>0.35,"opaque midplane removes far gas but retains near gas",ratios)
	witness.hide()
	star=bodies.make_body("太阳",2.25,true,0,"star")
	world.add_child(star)
	bodies.update(1.5)
	star.position=Vector3(0,0,3.25)
	hole.hide()
	var front_sun:=await frame("03-front-sun-only")
	hole.show()
	var hidden:=await frame("04-front-sun-hidden-hole")
	var behind_delta:=0.0
	for y in range(cy-45,cy+45):
		for x in range(cx-65,cx+65):
			behind_delta=maxf(behind_delta,absf(radiance(front_sun,x,y)-radiance(hidden,x,y)))
	check(behind_delta<=1.5/255.0,"deep foreground photosphere covers both hole and disk",behind_delta)
	star.position=Vector3(0,0,-3.60)
	hole.hide()
	var back_sun:=await frame("05-back-sun-only")
	hole.show()
	var foremost:=await frame("06-back-sun-visible-disk")
	var visible_pixels:=0
	for y in range(cy-28,cy+28):
		for x in range(cx-84,cx+84):
			if absf(x-cx)<r: continue
			if radiance(foremost,x,y)-radiance(back_sun,x,y)>0.025: visible_pixels+=1
	check(visible_pixels>35,"true foreground disk still lights pixels over rear photosphere",visible_pixels)
	# Same producer/material as the simulated trajectory ribbons. Depth must
	# remove only the section *behind* the photosphere, never all tracks.
	hole.hide()
	var builder=load("res://scripts/lab.gd").new()
	var path:=MeshInstance3D.new()
	var ribbon:=ShaderMaterial.new()
	ribbon.shader=preload("res://shaders/trail.gdshader")
	path.material_override=ribbon
	world.add_child(path)
	for front: bool in [false,true]:
		var depth: float = 0.0 if front else -6.5
		path.mesh=builder.ribbon_mesh([[Vector3(-3,0,depth),Vector3(0,0,depth),Vector3(3,0,depth)]],[Color(0,1,1,1)])
		var line:=await frame("08-front-trail" if front else "07-back-trail")
		var changed:=0
		for y in range(cy-4,cy+5):
			for x in range(cx-52,cx+52):
				var d:=line.get_pixel(x,y)-back_sun.get_pixel(x,y)
				if maxf(absf(d.r),maxf(absf(d.g),absf(d.b)))>0.012: changed+=1
		check(changed>40 if front else changed==0,"only foreground trajectory may cross photosphere" if front else "trajectory behind photosphere is hidden",changed)
	for helper in [builder.edit_encounter,builder.orbit_vector,builder.main_belt,builder.placement_cue]:
		if helper is Node and helper.get_parent()==null: builder.add_child(helper)
	builder.free()
	draws=Engine.get_frames_drawn()-start_draws
	print("SHEET_NATIVE completed_draws=%d wall_seconds=%.3f" % [draws,(Time.get_ticks_usec()-t)*1e-6])
	quit(1 if failed else 0)
