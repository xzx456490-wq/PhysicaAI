extends SceneTree
const S = preload("res://scripts/simulation.gd")
var app
var fails := 0
var native := false
func _initialize(): run.call_deferred()
func check(ok: bool, msg: String, val=null) -> void:
	print(("PASS " if ok else "FAIL ")+msg+" "+str(val))
	if not ok: fails += 1
func id(n:String)->int:
	for i in app.sim.bodies.size():
		if app.sim.bodies[i].name==n: return i
	return -1
func move_at(p:Vector3)->Dictionary:
	return app.run_tool("modify_property",{"name":"地球","property":"position","value":[p.x,p.y,p.z]},false)
func shoot(tag:String)->void:
	if not native: return
	await process_frame
	await RenderingServer.frame_post_draw
	var dir := OS.get_environment("ENCOUNTER_SHOTS")
	DirAccess.make_dir_recursive_absolute(dir)
	var img:Image=root.get_texture().get_image()
	check(not img.is_empty() and img.save_png(dir.path_join(tag+".png"))==OK,"native Forward+ capture "+tag,img.get_size())
func run():
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	app.set_physics_process(false)
	await process_frame
	app.local_command("/暂停")
	var lab = app.lab
	var ruler = lab.edit_encounter
	native=not OS.get_environment("ENCOUNTER_SHOTS").is_empty()
	var earth:=id("地球")
	var mercury:=id("水星")
	var m:Vector3=S.vector(app.sim.bodies[mercury].p)
	var sum_r:float=app.sim.bodies[earth].physical_radius+app.sim.bodies[mercury].physical_radius
	var radii:Array=[app.sim.bodies[earth].physical_radius,app.sim.bodies[mercury].physical_radius]
	var masses:Array=[app.sim.bodies[earth].m,app.sim.bodies[mercury].m]
	check(not app.encounter_hint.visible and ruler.slots.x<0,"unmodified startup unaffected")
	lab.release_view()
	lab.skip_flight()
	lab.target=m*lab.WORLD_PER_AU
	lab.distance=0.018
	lab.elevation=0.12
	lab.azimuth=0.6
	lab.update_camera()
	var axis:Vector3=lab.camera.global_basis.x
	var depth:Vector3=lab.camera.global_basis.z
	var pos:=m+axis*0.0007+depth*0.00045
	var earth_before: float = lab.visual_radius(earth)
	var mercury_before: float = lab.visual_radius(mercury)
	check(move_at(pos).ok,"actual position tool")
	var er:float=lab.visual_radius(earth)
	check(ruler.slots==Vector2i(earth,mercury) and is_equal_approx(er,earth_before),"fixed camera retains the Earth mesh well before contact",er)
	check(is_equal_approx(lab.visual_radius(mercury),mercury_before),"fixed camera retains the other planet mesh")
	var start:Vector2=lab.camera.unproject_position(lab.bodies_visual[earth].position)
	var target:Vector2=lab.camera.unproject_position(lab.bodies_visual[mercury].position)
	var button:=InputEventMouseButton.new()
	button.button_index=MOUSE_BUTTON_LEFT
	button.alt_pressed=true
	button.position=start
	button.pressed=true
	app.viewport_box.gui_input.emit(button)
	var motion:=InputEventMouseMotion.new()
	motion.alt_pressed=true
	motion.position=target
	motion.relative=target-start
	motion.button_mask=MOUSE_BUTTON_MASK_LEFT
	app.viewport_box.gui_input.emit(motion)
	button.position=target
	button.pressed=false
	app.viewport_box.gui_input.emit(button)
	var projection:float=lab.camera.unproject_position(lab.bodies_visual[earth].position).distance_to(target)
	check(lab.selected_id==earth and projection<1.2 and ruler.gap_km>20000 and app.sim.events.is_empty(),"actual Option drag puts Earth on Mercury's pixel, not its depth",{"gap_km":ruler.gap_km,"offset_px":projection})
	check(is_equal_approx(er,lab.visual_radius(earth)) and app.sim.bodies[earth].m==masses[0] and app.sim.bodies[mercury].m==masses[1],"no dodge/resizing of mesh and no mass change")
	ruler.refresh(true)
	app.refresh_encounter_hint()
	check(app.encounter_hint.visible and "表面间距" in app.encounter_hint.text,"rendered negative annotation",ruler.caption)
	await shoot("negative-projected-overlap")
	app.local_command("/继续")
	app._physics_process(1e-6)
	check(app.sim.events.is_empty() and app.sim.bodies.size()>=10,"resume at a projection-only overlap causes no collision")
	app.local_command("/暂停")
	m=S.vector(app.sim.bodies[mercury].p)
	check(move_at(m+axis*sum_r*0.85).ok,"place endpoint just inside physical contact")
	ruler.refresh(true)
	app.refresh_encounter_hint()
	check(ruler.status=="overlap" and ruler.gap_km<0 and "继续后结算" in ruler.detail and app.sim.events.is_empty(),"paused placement shows current geometric contact, not a solved collision",ruler.gap_km)
	await shoot("positive-before-resume")
	var n:int=app.sim.bodies.size()
	app.local_command("/继续")
	app._physics_process(1e-6)
	ruler.refresh(true)
	app.refresh_encounter_hint()
	var ev:Dictionary={} if app.sim.events.is_empty() else app.sim.events.back()
	check(not ev.is_empty() and ev.type=="merge" and not ev.has("fragment_uids") and "地球" in [ev.survivor,ev.removed] and "水星" in [ev.survivor,ev.removed] and app.sim.bodies.size()!=n,"real solver confirmed same pair",ev.get("type"))
	check(ruler.status=="confirmed" and app.encounter_hint.visible and "已碰撞" in app.encounter_hint.text,"bottom status confirms only an actual solver event",ruler.caption)
	await shoot("positive-confirmed")
	app.local_command("/撤销")
	check(ruler.edited<0 or ruler.status!="confirmed","undo suppresses historical collision cue")
	app.create_experiment("orbit")
	app.local_command("/暂停")
	mercury=id("水星")
	earth=id("地球")
	m=S.vector(app.sim.bodies[mercury].p)
	move_at(m+Vector3.LEFT*sum_r*4.0)
	move_at(m+Vector3.RIGHT*sum_r*4.0)
	check(app.sim.events.is_empty() and ruler.gap_km>0.0,"paused teleport traversing Mercury does not sweep or fabricate a collision",ruler.gap_km)
	move_at(m+Vector3.LEFT*sum_r*4.0)
	var v:Array=app.sim.bodies[mercury].v.duplicate()
	v[0]=float(v[0])+500.0
	app.run_tool("modify_property",{"name":"地球","property":"velocity","value":v},false)
	app.local_command("/继续")
	# Ballistic start and hypothetical end both miss; the real solver slices the crossing.
	app._physics_process((10.0*sum_r/500.0)/app.SOLAR_YEARS_PER_SECOND)
	ev={} if app.sim.events.is_empty() else app.sim.events.front()
	check(not ev.is_empty() and "地球" in [ev.survivor,ev.removed] and "水星" in [ev.survivor,ev.removed],"in-flight crossing from outside to beyond actually hits",ev.get("type"))
	app.queue_free()
	await process_frame
	quit(1 if fails else 0)
