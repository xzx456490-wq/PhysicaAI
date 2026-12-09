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
	check(r_pos.ok and not ev0.is_empty() and ev0.type == "merge" and ev0.get("cause")=="display_disc_contact"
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
	check(not ev_drag.is_empty() and ev_drag.type=="merge" and ev_drag.get("cause")=="display_disc_contact"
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
	app._seed_disc_contacts() # load the pre-existing overlap without a collision
	ruler.watch(int(app.sim.bodies[earth].uid))
	ruler.refresh(true)
	app.refresh_encounter_hint()
	check(app.encounter_hint.visible and "表面间距" in app.encounter_hint.text,"rendered negative annotation",ruler.caption)
	await shoot("negative-projected-overlap")
	app.local_command("/继续")
	app._physics_process(1e-6)
	check(app.sim.events.is_empty() and app.sim.bodies.size()>=10,"resume at a projection-only overlap causes no collision")
	app.local_command("/暂停")
	# Keep the passive baseline, but do not use it as the positive: a persistent
	# overlap is not a second edge. First put Earth well beyond the viewport.
	m=S.vector(app.sim.bodies[mercury].p)
	var n:int=app.sim.bodies.size()
	var far_pos:=m+axis*.08
	var away:=move_at(far_pos)
	var d:Array=lab.contact_discs()
	check(away.ok and not d[earth].visible and d[mercury].visible and d[earth].bounds.position.x>d[mercury].bounds.end.x and app.sim.events.is_empty(),"old overlap is cleared; real current camera sees Mercury but not Earth")
	var landed:=move_at(m)
	ruler.refresh(true);app.refresh_encounter_hint()
	var ev:Dictionary={} if app.sim.events.is_empty() else app.sim.events.back()
	check(landed.ok and ev.get("cause")=="display_disc_contact" and ev.type=="merge" and not ev.has("fragment_uids") and "地球" in [ev.survivor,ev.removed] and "水星" in [ev.survivor,ev.removed] and app.sim.bodies.size()==n-1,"paused placement visibly onto Mercury resolves from this sampled endpoint",ev.get("type"))
	check(ruler.status=="confirmed" and app.encounter_hint.visible and "已碰撞" in app.encounter_hint.text and "显示圆盘" in ruler.detail,"bottom status confirms exactly the observed display edge without claiming a physical measurement",ruler.caption)
	var active:Array=get_nodes_in_group(&"confirmed_contact_waves").filter(func(node):return is_instance_valid(node) and not node.is_queued_for_deletion())
	check(active.size()==1 and active[0].event_id==ev.get("event_id"),"a single live wave carries this contact's confirmed event ID")
	await shoot("positive-before-resume")
	app.local_command("/继续");app._physics_process(1e-6)
	check(app.sim.events.size()==1,"resuming a settled merge does not duplicate its effect")
	app.local_command("/撤销")
	check(ruler.edited<0 or ruler.status!="confirmed","undo suppresses historical collision cue")
	# A jump has no intermediate rendered frame. Endpoints +/-0.08 AU are
	# on opposite sides of Mercury, both outside this narrow viewport.
	app.create_experiment("orbit");app.local_command("/暂停")
	var earth_copy:Dictionary=app.sim.bodies[id("地球")].duplicate(true)
	var merc_copy:Dictionary=app.sim.bodies[id("水星")].duplicate(true)
	app.sim.bodies.assign([earth_copy,merc_copy]);app.sim.rebaseline()
	lab.setup();lab.skip_flight();app._seed_disc_contacts()
	earth=id("地球");mercury=id("水星");n=app.sim.bodies.size()
	m=S.vector(app.sim.bodies[mercury].p)
	lab.release_view();lab.skip_flight();lab.target=lab.orbit_world(app.sim.bodies[mercury].p);lab.distance=.018;lab.elevation=.12;lab.azimuth=.6;lab.update_camera()
	axis=lab.camera.global_basis.x
	var start_far:=m-axis*.08;var end_far:=m+axis*.08
	app.sim.bodies[earth].p=[start_far.x,start_far.y,start_far.z]
	app.sim.rebaseline();lab.update_visuals();app._seed_disc_contacts()
	var before_far:Array=lab.contact_discs()
	var jump:=move_at(end_far);var after_far:Array=lab.contact_discs()
	ruler.refresh(true);app.refresh_encounter_hint()
	check(jump.ok and not before_far[earth].visible and not after_far[earth].visible and before_far[mercury].visible and after_far[mercury].visible,"teleport has two sampled invisible Earth endpoints and Mercury stays in frame")
	check(app.sim.bodies.size()==n and app.sim.events.is_empty() and ruler.status!="confirmed","no screen sample at a geometric chord crossing: no silent ordinary merge, status or wave")
	# Even an actual physical impact outside the viewport remains out of the
	# desktop contact policy. The identical clone under numerical-only policy
	# must still solve the swept contact, with real event state and conserved mass.
	lab.release_view();lab.skip_flight();lab.focus_id=-1;lab.set_process(false)
	lab.target=Vector3.ZERO;lab.distance=1.65;lab.azimuth=0.;lab.elevation=0.;lab.update_camera()
	# Place both centers *behind* this specific camera, rather than guessing
	# which direction astronomical coordinates project in a floating origin.
	var back:Vector3=lab.camera.global_position+lab.camera.global_basis.z*3.
	var start_p:Array=lab.orbit_model(back)
	app.sim.bodies[mercury].p=start_p.duplicate()
	var to:=Vector3.RIGHT*sum_r*4.
	for k in 3:app.sim.bodies[earth].p[k]=float(start_p[k])-to[k]
	var v:Array=app.sim.bodies[mercury].v.duplicate();v[0]+=500.
	app.sim.bodies[earth].v=v;app.sim.rebaseline();lab.update_visuals();app._seed_disc_contacts()
	var hidden:Array=lab.contact_discs()
	check(not hidden[earth].visible and not hidden[mercury].visible,"physical fly-through begins with both material spheres offscreen",[hidden[earth].visible,hidden[mercury].visible])
	var science:=S.new();science.restore(app.sim.snapshot())
	var actual0:float=S.distance64(science.bodies[earth].p,science.bodies[mercury].p)
	var dt:=10.*sum_r/500.
	var before_mass:float=science.bodies[earth].m+science.bodies[mercury].m
	science.step(dt)
	app.local_command("/继续");app._physics_process(dt/app.SOLAR_YEARS_PER_SECOND)
	var after_hidden:Array=lab.contact_discs()
	check(actual0>sum_r and not after_hidden[earth].visible and not after_hidden[mercury].visible and app.sim.events.is_empty() and app.sim.bodies.size()==n,"real in-flight crossing is not an offscreen desktop merger")
	var sensed:Dictionary={} if science.events.is_empty() else science.events[0]
	check(science.events.size()==1 and sensed.type=="merge" and not sensed.has("cause") and sensed.time>0. and sensed.time<dt and is_equal_approx(sensed.mass_after,before_mass) and "地球" in [sensed.survivor,sensed.removed] and "水星" in [sensed.survivor,sensed.removed],"offline integrator detects the true mid-step surface contact with correct IDs, time and mass",sensed.get("time"))
	app.queue_free()
	await process_frame
	quit(1 if fails else 0)
