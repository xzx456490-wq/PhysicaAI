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
	var n0: int = app.sim.bodies.size()
	# Display-contact rule (user decision 2026-12-09, "画面即判定"): the edited
	# pair merges as soon as the drawn discs touch, even though the true gap
	# here is still ~115,656 km. The old "projection-only overlap is safe"
	# premise no longer holds for an edit; it only holds for passive overlap
	# (direct state setup below, no tool move).
	var r_pos: Dictionary = move_at(pos)
	var ev0: Dictionary = {} if app.sim.events.is_empty() else app.sim.events.back()
	check(r_pos.ok and not ev0.is_empty() and ev0.type == "merge"
		and "地球" in [ev0.survivor, ev0.removed] and "水星" in [ev0.survivor, ev0.removed]
		and app.sim.bodies.size() == n0 - 1
		and bool((r_pos.get("edit_collision", {}) as Dictionary).get("display_contact", false)),
		"edited pair merges at first disc touch (display contact)", ev0.get("type"))
	check(is_equal_approx(app.sim.bodies[id("地球")].m, masses[0] + masses[1]),
		"display-contact merge conserves mass", app.sim.bodies[id("地球")].m)
	app.local_command("/撤销")
	check(app.sim.bodies.size() == n0 and id("水星") >= 0 and app.sim.events.is_empty(),
		"undo restores the display-contact merge", app.sim.bodies.size())
	# Undo rebuilds the scene (lab.setup resets the camera), so re-frame the
	# same close-up the drag below depends on. Earth is back at its preset
	# position (~1 AU away, off-screen in this close-up), so place it next to
	# Mercury by direct state setup first — a tool move here would itself
	# merge on display contact before the drag even starts.
	mercury = id("水星")
	m = S.vector(app.sim.bodies[mercury].p)
	earth = id("地球")
	app.sim.bodies[earth].p = [m.x + axis.x * 0.0007 + depth.x * 0.00045,
		m.y + axis.y * 0.0007 + depth.y * 0.00045,
		m.z + axis.z * 0.0007 + depth.z * 0.00045]
	app.sim.rebaseline()
	lab.release_view()
	lab.skip_flight()
	# Origin-relative target: update_camera recenters the render origin onto
	# the target, so an absolute m*5 here would double-count the origin that
	# the top framing already moved onto Mercury.
	var _o: Array = lab.render_origin_au
	lab.target = Vector3((m.x - float(_o[0])) * lab.WORLD_PER_AU, (m.y - float(_o[1])) * lab.WORLD_PER_AU, (m.z - float(_o[2])) * lab.WORLD_PER_AU)
	lab.distance = 0.018
	lab.elevation = 0.12
	lab.azimuth = 0.6
	lab.update_camera()
	lab.update_visuals()
	# The same rule through a real Option-drag: Earth dragged onto Mercury's
	# pixel merges instead of parking on top of it.
	earth = id("地球")
	mercury = id("水星")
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
	var ev_drag:Dictionary={} if app.sim.events.is_empty() else app.sim.events.back()
	check(not ev_drag.is_empty() and ev_drag.type=="merge"
		and "地球" in [ev_drag.survivor,ev_drag.removed] and "水星" in [ev_drag.survivor,ev_drag.removed]
		and app.sim.bodies.size()==n0-1,
		"actual Option drag onto Mercury's pixel merges on display contact",ev_drag.get("type"))
	app.local_command("/撤销")
	check(app.sim.bodies.size()==n0 and id("水星")>=0 and app.sim.events.is_empty(),
		"undo restores the Option-drag merge", app.sim.bodies.size())
	# Passive overlap still proves "not touching" and never merges: the same
	# geometry, placed by direct state setup (no tool move), keeps both bodies
	# and the negative ruler annotation.
	earth = id("地球")
	mercury = id("水星")
	m=S.vector(app.sim.bodies[mercury].p)
	app.sim.bodies[earth].p=[m.x+axis.x*0.0007+depth.x*0.00045,m.y+axis.y*0.0007+depth.y*0.00045,m.z+axis.z*0.0007+depth.z*0.00045]
	app.sim.rebaseline()
	lab.update_visuals()
	ruler.watch(int(app.sim.bodies[earth].uid))
	ruler.refresh(true)
	app.refresh_encounter_hint()
	check(app.encounter_hint.visible and "表面间距" in app.encounter_hint.text,"rendered negative annotation",ruler.caption)
	await shoot("negative-projected-overlap")
	app.local_command("/继续")
	app._physics_process(1e-6)
	check(app.sim.events.is_empty() and app.sim.bodies.size()>=10,"resume at a projection-only overlap causes no collision")
	app.local_command("/暂停")
	m=S.vector(app.sim.bodies[mercury].p)
	var n:int=app.sim.bodies.size()
	check(move_at(m+axis*sum_r*0.85).ok,"place endpoint just inside physical contact")
	ruler.refresh(true)
	app.refresh_encounter_hint()
	var ev:Dictionary={} if app.sim.events.is_empty() else app.sim.events.back()
	check(not ev.is_empty() and ev.type=="merge" and not ev.has("fragment_uids") and "地球" in [ev.survivor,ev.removed] and "水星" in [ev.survivor,ev.removed] and app.sim.bodies.size()==n-1,"paused placement inside contact settles at once at the crossing point",ev.get("type"))
	check(ruler.status=="confirmed" and app.encounter_hint.visible and "已碰撞" in app.encounter_hint.text,"bottom status confirms the settled collision without waiting for resume",ruler.caption)
	await shoot("positive-before-resume")
	app.local_command("/继续")
	app._physics_process(1e-6)
	check(app.sim.events.size()==1,"resume after a settled merge causes no second event")
	app.local_command("/撤销")
	check(ruler.edited<0 or ruler.status!="confirmed","undo suppresses historical collision cue")
	app.create_experiment("orbit")
	app.local_command("/暂停")
	mercury=id("水星")
	earth=id("地球")
	m=S.vector(app.sim.bodies[mercury].p)
	# Direct state setup for the start: a tool move here could itself sweep
	# across Mercury, so the crossing must be the single tool move below.
	app.sim.bodies[earth].p=[m.x-sum_r*4.0,m.y,m.z]
	app.sim.rebaseline()
	lab.update_visuals()
	ruler.watch(int(app.sim.bodies[earth].uid))
	var before_n:int=app.sim.bodies.size()
	check(move_at(m+Vector3.RIGHT*sum_r*4.0).ok,"tool teleport across Mercury")
	ruler.refresh(true)
	app.refresh_encounter_hint()
	ev={} if app.sim.events.is_empty() else app.sim.events.back()
	check(not ev.is_empty() and ev.type=="merge" and "地球" in [ev.survivor,ev.removed] and "水星" in [ev.survivor,ev.removed] and app.sim.bodies.size()==before_n-1,"paused teleport across Mercury merges at the crossing point",ev.get("type"))
	check(ruler.status=="confirmed" and "已碰撞" in app.encounter_hint.text,"bottom status confirms the swept merge",ruler.caption)
	# Fresh experiment for the in-flight part: the integrator's own CCD must
	# still catch a crossing that no tool move caused.
	app.create_experiment("orbit")
	app.local_command("/暂停")
	mercury=id("水星")
	earth=id("地球")
	m=S.vector(app.sim.bodies[mercury].p)
	app.sim.bodies[earth].p=[m.x-sum_r*4.0,m.y,m.z]
	app.sim.rebaseline()
	lab.update_visuals()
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
