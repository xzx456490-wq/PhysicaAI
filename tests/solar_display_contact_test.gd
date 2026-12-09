extends SceneTree
## Native app integration for first contact. No synthetic camera disc is fed to
## the observer. The corresponding pure edge/black-ball test is
## solar_disc_contact_tracker_test.gd. Optional PNGs via PHYSICA_DISPLAY_SHOTS.
const S=preload("res://scripts/simulation.gd")
const Store=preload("res://scripts/storage.gd")
var app
var lab
var bad:=0
var out:=OS.get_environment("PHYSICA_DISPLAY_SHOTS")
func ck(ok:bool,label:String,info=null):
	if not ok:bad+=1
	print(("PASS " if ok else "FAIL ")+label," ",info)
func body(id:int,n:String,k:String,p:Array,m:float,r:float)->Dictionary:
	var b:=S.body(n,m,p,[0.,0.,0.],.10);b.merge({"uid":id,"kind":k,"physical_radius":r});return b
func setup():
	app.sim.reset();app.sim.bodies=[body(1,"母星","planet",[0.,0.,0.],.001,.00012),body(2,"邻星","planet",[.7,0.,-.6],.0001,.00011)]
	app.sim.paused=true;app.sim.rebaseline();lab.setup();lab.release_view();lab.skip_flight();lab.focus_id=-1
	lab.target=Vector3.ZERO;lab.azimuth=0.;lab.elevation=0.;lab.distance=12.;lab.update_visuals();lab.update_camera();app._seed_disc_contacts()
func shot(tag:String):
	if out.is_empty():return
	var first:=Engine.get_frames_drawn()
	for i in 3:await RenderingServer.frame_post_draw
	var img:Image=app.viewport3d.get_texture().get_image()
	ck(Engine.get_frames_drawn()-first>=2 and img!=null and not img.is_empty() and img.save_png(out.path_join(tag+".png"))==OK,"native frame "+tag)
func run():
	if not out.is_empty():
		if DisplayServer.get_name()=="headless" or not out.is_absolute_path():push_error("Native window + absolute PNG directory required");quit(2);return
		DirAccess.make_dir_recursive_absolute(out)
	app=load("res://main.tscn").instantiate();root.add_child(app);app.set_physics_process(false);await process_frame;lab=app.lab;lab.set_process(false)
	setup()
	var d:Array=lab.contact_discs();ck(d.size()==2 and d[0].visible and d[1].visible and d[0].center.distance_to(d[1].center)>d[0].radius+d[1].radius,"initial actual camera discs are visible and separate",d)
	var t:float=app.sim.time;var p_before:Array=app.sim.bodies[1].p.duplicate()
	await shot("01-separate")
	var res:Dictionary=app.router.execute("modify_property",{"uid":2,"property":"position","value":[0.,0.,-.6]})
	var ev:Dictionary=app.sim.events.back() if not app.sim.events.is_empty() else {}
	ck(res.ok and ev.get("cause")=="display_disc_contact" and ev.type=="merge" and app.sim.bodies.size()==1 and app.sim.time==t and res.edit_collision.display_contact,"paused edit; depth-separated objects touch in the picture, one immediate merge, accurate receipt",res.get("edit_collision"))
	await shot("02-merged")
	var undo:Dictionary=app.undo_last();ck(undo.ok and app.sim.bodies.size()==2 and app.sim.bodies[1].p==p_before and app.sim.events.is_empty(),"one undo restores both bodies and edited position")
	# Real spawning/validation and batch commit. Intentional parent association
	# uses the stable UID, survives JSON restore, and is not a blanket moon exemption.
	setup()
	var m:Dictionary=app.router.execute("spawn_object",{"kind":"moon","name":"卫一","mass":1.e-6,"radius_km":1000.,"relative_to":"母星","position":[.002,.001,.002],"velocity":[0.,.51,0.]})
	ck(m.ok and m.retained and app.sim.events.is_empty() and app.sim.bodies.size()==3 and app.sim.bodies[2].get("parent_uid",-1)==1,"creating a satellite already within its parent's apparent disc does not merge it",m.get("contact_events"))
	if not m.ok or app.sim.bodies.size()!=3:quit(1);return
	var restored:=S.new();var snap:Dictionary=app.sim.snapshot();var stored:=Store.validate(snap);restored.restore(JSON.parse_string(JSON.stringify(snap,"",true,true)))
	ck(stored.is_empty() and int(restored.bodies[2].parent_uid)==1,"parent relationship survives validated JSON archive",stored)
	var corrupt:=snap.duplicate(true);corrupt.bodies[2].parent_uid=corrupt.bodies[2].uid
	ck(not Store.validate(corrupt).is_empty(),"a corrupt self-parent link is rejected without requiring every old save to declare a parent")
	var selected:int=m.uid
	var state:Dictionary=app.sim.snapshot()
	var invalid:Dictionary=app.router.execute("apply_scene_edits",{"edits":[{"tool":"modify_property","arguments":{"uid":selected,"property":"mass","value":2.e-6}},{"tool":"modify_property","arguments":{"uid":selected,"property":"velocity","value":[1.e30,0,0]}}]})
	ck(not invalid.ok and app.sim.snapshot()==state,"rejected batch leaves satellite, contact state and original experiment untouched")
	var batch:Dictionary=app.router.execute("apply_scene_edits",{"edits":[{"tool":"modify_property","arguments":{"uid":selected,"property":"mass","value":2.e-6}},{"tool":"modify_property","arguments":{"uid":selected,"property":"velocity","value":[0.,.52,0.]}}]})
	ck(batch.ok and batch.contact_events.size()==1 and app.sim.events.size()==1 and app.sim.events[0].cause=="display_disc_contact" and app.sim.bodies.size()==2,"valid multi-edit resolves once after atomic commit, to the original parent")
	var back:Dictionary=app.undo_last();ck(back.ok and app.sim.bodies.size()==3 and app.sim.events.is_empty(),"whole batch including immediate contact is undone together")
	print("DISPLAY_CONTACT_FAILURES=",bad);quit(1 if bad else 0)
func _initialize():run.call_deferred()
