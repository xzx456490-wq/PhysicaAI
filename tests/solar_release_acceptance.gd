extends SceneTree
## Called by solar_release_fixture.py in a fresh run directory. Never open real user data.
var app
var checks: Array = []
var failed := 0
var phase := ""
var port := 0
var baseline := false
var out := ""

func _initialize(): call_deferred("run")
func ck(label: String, ok: bool) -> void:
	checks.append({"test":label,"ok":ok})
	print(("PASS " if ok else "FAIL ")+label)
	if not ok: failed += 1

func chat(line: String):
	app.prompt_box.grab_focus()
	app.prompt_box.edit()
	app.prompt_box.text = line
	for state in [true,false]:
		var e := InputEventKey.new()
		e.pressed = state
		e.keycode = KEY_ENTER
		e.physical_keycode = KEY_ENTER
		root.push_input(e,true)

func capture_native(label:String):
	if DisplayServer.get_name()=="headless": return
	for i in 4: await RenderingServer.frame_post_draw
	var pic:Image=root.get_texture().get_image()
	ck("native stage: "+label,pic!=null and pic.save_png(out.path_join(label+".png"))==OK)

func first():
	var ids := {}
	for b in app.sim.bodies: ids[b.name]=b.uid
	ck("cold launch: ten catalog bodies, solar overview, no account needed",ids.size()==10 and ids.has("太阳") and ids.has("月球") and app.lab.overview_composed and app.ai.endpoint.is_empty() and not app.ai.busy)
	ck("gear and entry share the bottom composer",app.chat_panel.is_ancestor_of(app.settings_button) and app.chat_panel.is_ancestor_of(app.prompt_box) and app.chat_panel.global_position.y > app.size.y*0.5)
	chat("/暂停")
	ck("physical Enter pauses simulation",app.sim.paused)
	app.prompt_box.release_focus(); app.transcript.hide()
	var before:Dictionary=app.sim.snapshot()
	var distance:float=app.lab.distance
	var point := Vector2(root.size)*Vector2(0.3,0.32)
	var pinch:=InputEventMagnifyGesture.new()
	pinch.position=point;pinch.factor=1.18
	root.push_input(pinch,true)
	ck("magnify gesture zooms without changing physics",app.lab.distance < distance and app.sim.snapshot()==before)
	var pivot:Vector3=app.lab.target
	var pan:=InputEventPanGesture.new()
	pan.position=point;pan.delta=Vector2(2.0,-1.0)
	root.push_input(pan,true)
	ck("pan gesture moves pivot, not a planet",app.lab.target.distance_to(pivot)>0.0001 and app.sim.snapshot()==before)
	if not baseline:
		chat("/同框 太阳 地球");chat("/跳过")
		ck("two-body framing through bottom chat",app.lab.get("pair_mode")=="frame" and app.lab.get("pair_uids")==Vector2i(int(ids["太阳"]),int(ids["地球"])))
		chat("/瞄准 地球 月球");chat("/跳过")
		ck("aim follows named origin and target",app.lab.get("pair_mode")=="aim" and app.lab.get("pair_uids")==Vector2i(int(ids["地球"]),int(ids["月球"])))
		if app.sim.snapshot()!=before: ck("pair controls preserve model",false)
	app.settings_button.pressed.emit()
	app.settings_endpoint.text="http://127.0.0.1:%d/v1/chat/completions" % port
	app.settings_model.text="offline-contract"
	app.settings_key.text=""
	app.settings_save.pressed.emit()
	ck("inline settings persist loopback host without sending request",not app.ai.busy and app.ai.rounds==0 and app.ai.api_key.is_empty() and app.settings_form==null)
	var undo_before:int=app.undo_stack.size()
	chat("在地球旁边沿 X 轴正向 0.03 AU 放一颗十倍太阳质量的黑洞，名称叫验收黑洞，初速度与地球相同。" if not baseline else "读取目前实验的天体数据。")
	var deadline:=Time.get_ticks_msec()+75000
	while app.ai.busy and Time.get_ticks_msec()<deadline: await process_frame
	ck("localhost read then write returned actual receipts",not app.ai.busy and app.ai.call_count==(1 if baseline else 2) and app.ai.rounds==(2 if baseline else 3))
	if baseline:
		ck("read-only request left scene unchanged",app.sim.snapshot()==before and undo_before==app.undo_stack.size())
	else:
		var earth_id:int=app.Router.lookup_name(app.sim.bodies,"地球")
		var bh_id:int=app.Router.lookup_name(app.sim.bodies,"验收黑洞")
		ck("typed natural-language request adds exactly one live black hole without confirmation",bh_id>=0 and app.sim.bodies.size()==11 and app.undo_stack.size()==undo_before+1)
		if bh_id>=0 and earth_id>=0:
			var earth:Dictionary=app.sim.bodies[earth_id]
			var hole:Dictionary=app.sim.bodies[bh_id]
			ck("mass, offset and velocity match requested live Earth state",hole.kind=="black_hole" and absf(hole.m-10.0)<1e-9 and app.sim.distance64(hole.p,[earth.p[0]+0.03,earth.p[1],earth.p[2]])<1e-8 and app.sim.distance64(hole.v,earth.v)<1e-8)
		ck("direct edit preserves original clock and pause policy",app.sim.paused and absf(app.sim.time-float(before.time))<1e-9)
		await capture_native("live-edit")
		var with_hole: Dictionary = app.sim.snapshot()
		var sun_id: int = app.Router.lookup_name(app.sim.bodies,"太阳")
		var far: Array = app.sim.bodies[bh_id].p.duplicate()
		far[0] += 0.040
		chat("/批量修改 "+JSON.stringify({"edits":[{"tool":"modify_property","arguments":{"name":"太阳","property":"position","value":far}}]}))
		var far_scene: Dictionary = app.sim.snapshot()
		var initial_sun_radius: float = app.lab.visual_radius(sun_id)
		var undo_far: int = app.undo_stack.size()
		ck("bottom-chat position edit applied without a confirmation",app.sim.distance64(app.sim.bodies[sun_id].p,far)<1e-10 and app.sim.paused)
		chat("把太阳移到验收黑洞沿 X 轴正方向 0.012 AU 的位置，保持暂停。")
		deadline = Time.get_ticks_msec() + 75000
		while app.ai.busy and Time.get_ticks_msec() < deadline: await process_frame
		ck("loopback AI position edit was directly executed once",not app.ai.busy and app.ai.call_count==2 and app.ai.rounds==3 and app.undo_stack.size()==undo_far+1)
		ck("AI position edit respects pause, true centres, immutable radius/mass and no false contact",
			app.sim.paused and app.sim.time==with_hole.time and app.sim.events.is_empty()
			and app.sim.bodies[sun_id].physical_radius==with_hole.bodies[sun_id].physical_radius
			and app.sim.bodies[sun_id].m==with_hole.bodies[sun_id].m
			and absf(app.sim.distance64(app.sim.bodies[sun_id].p,app.sim.bodies[bh_id].p)-0.012)<1e-9)
		var relocated_sun_radius: float = app.lab.visual_radius(sun_id)
		ck("relocating a star beside a black hole does not squeeze the stellar surface",initial_sun_radius>0.0 and absf(initial_sun_radius-relocated_sun_radius)<initial_sun_radius*1e-5)
		chat("/同框 太阳 验收黑洞")
		chat("/跳过")
		app.lab.edit_encounter.refresh(true)
		app.refresh_encounter_hint()
		var model_after_edit: Dictionary = app.sim.snapshot()
		# Exercise actual root mouse input against the measured bottom receipt,
		# not a synthetic action handler invocation.
		await process_frame
		var move := InputEventMouseMotion.new()
		move.position = app.encounter_hint.get_global_rect().get_center()
		root.push_input(move,true)
		for pressed: bool in [true,false]:
			var click := InputEventMouseButton.new()
			click.position = app.encounter_hint.get_global_rect().get_center()
			click.button_index = MOUSE_BUTTON_LEFT
			click.pressed = pressed
			root.push_input(click,true)
		app.lab.skip_flight()
		ck("clicking the black-hole receipt focuses the real body and never changes physics",
			app.lab.focus_id==bh_id and app.sim.snapshot()==model_after_edit)
		var focal_depth: float = -app.lab.camera.to_local(app.lab.bodies_visual[bh_id].global_position).z
		ck("small real black hole has visible close framing outside the near plane",
			focal_depth>app.lab.camera.near+app.lab.visual_radius(bh_id) and app.lab.black_hole_psf_rect.visible)
		await capture_native("focused-real-black-hole")
		chat("/保存 encounterScaleSmoke")
		var scale_save: Dictionary = app.Storage.read_experiment(out.path_join("experiments/encounterScaleSmoke.json"))
		ck("native save records only valid resolved scale UIDs",scale_save.ok and scale_save.data.get("encounter_scale_uids",[]).any(func(uid): return int(uid)==int(app.sim.bodies[sun_id].uid)))
		if scale_save.ok:
			var bad: Dictionary = scale_save.data.duplicate(true)
			bad.encounter_scale_uids = [999999999999]
			ck("bogus saved scale identifier is rejected",not app.Storage.validate(bad).is_empty())
		chat("/撤销")
		ck("single undo restores the pre-move black-hole scene and the displayed solar radius",
			app.sim.snapshot()==far_scene and is_equal_approx(app.lab.visual_radius(sun_id),initial_sun_radius))
		chat("/撤销")
		ck("second undo restores exact pre-move scene",app.sim.snapshot()==with_hole)
		chat("/撤销")
		ck("third undo restores original live state",app.sim.snapshot()==before)
	chat("/添加 恒星 验收星")
	chat("/保存 releaseSmoke")
	ck("saved a distinct eleven-body scene",app.sim.bodies.size()==11 and FileAccess.file_exists(out.path_join("experiments/releaseSmoke.json")))
	chat("/移除 验收星")
	ck("live state differs from saved state",app.sim.bodies.size()==10)
	if not baseline:
		chat("/撞击演示")
		app.set_physics_process(false)
		app.sim.paused=false
		for i in 900:
			if app.sim.events.size() >= 2: break
			app._physics_process(0.0004)
		ck("simulated contacts emitted two successive merges and no fragments",app.sim.events.size()>=2 and app.sim.events.all(func(e):return e.type=="merge" and not e.has("fragment_uids")))
		if app.sim.events.size() >= 2:
			chat("/暂停")
			var live:Dictionary=app.sim.snapshot()
			var event_id:int=app.sim.events[0].event_id
			chat("/碰撞时间线"); chat("/碰撞详情 %d"%event_id)
			await capture_native("impact-detail")
			chat("/回看 %d 前"%event_id)
			ck("history enters paused snapshot, no invented rewind",app.get("replay_source")!=null and app.sim.paused and app.sim.time < float(live.time))
			app._on_chat_action("/返回现场")
			ck("leaving history restores exact live scene",app.get("replay_source")==null and app.sim.snapshot()==live)
	chat("/总览");chat("/跳过");app.transcript.hide()

func restart():
	ck("fresh process reloads endpoint/model but no secret",app.ai.endpoint=="http://127.0.0.1:%d/v1/chat/completions"%port and app.ai.model=="offline-contract" and app.ai.api_key.is_empty() and not app.ai.busy)
	if not baseline:
		chat("/载入 encounterScaleSmoke")
		var sun_idx: int = app.Router.lookup_name(app.sim.bodies,"太阳")
		var hole_idx: int = app.Router.lookup_name(app.sim.bodies,"验收黑洞")
		var valid := sun_idx >= 0 and hole_idx >= 0
		ck("fresh process restores the live scene and its stable solar render scale",
			valid and app.sim.paused and app.sim.events.is_empty()
			and absf(app.sim.distance64(app.sim.bodies[sun_idx].p,app.sim.bodies[hole_idx].p)-0.012)<1e-9
			and absf(app.lab.visual_radius(sun_idx)-5.0*float(app.sim.bodies[sun_idx].physical_radius))<1e-8)
	chat("/载入 releaseSmoke")
	var labels: Array=[]
	for b in app.sim.bodies: labels.append(b.name)
	ck("fresh process loads saved body identity, count and pause state",labels.has("验收星") and labels.size()==11 and app.sim.paused)

func run():
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--qa-port="): port=int(a.get_slice("=",1))
		if a.begins_with("--qa-phase="): phase=a.get_slice("=",1)
		if a.begins_with("--data-dir="): out=a.trim_prefix("--data-dir=")
		baseline=baseline or a=="--qa-baseline"
	if not phase in ["first","restart"] or port<=0 or out.is_empty() or not out.is_absolute_path() or not out.get_file().begins_with("physica-smoke-"):
		push_error("Use tests/solar_release_fixture.py with a fresh isolated directory.")
		quit(2);return
	app=load("res://main.tscn").instantiate();root.add_child(app)
	await process_frame
	if phase=="first": await first()
	else: restart()
	var result:Dictionary={"os":OS.get_name(),"arch":Engine.get_architecture_name(),"version":Engine.get_version_info().string,"display":DisplayServer.get_name(),"phase":phase,"baseline":baseline}
	if DisplayServer.get_name()!="headless":
		app.transcript.hide();app.prompt_box.release_focus()
		var driver:=RenderingServer.get_current_rendering_driver_name()
		var method:=RenderingServer.get_current_rendering_method()
		ck("native release renderer: Forward+ (Metal required on macOS)",method=="forward_plus" and (driver=="metal" if OS.get_name()=="macOS" else driver in ["vulkan","d3d12"]))
		for i in 4: await RenderingServer.frame_post_draw
		var start:=Time.get_ticks_usec()
		for i in 16: await RenderingServer.frame_post_draw
		var elapsed:float=(Time.get_ticks_usec()-start)/1e6
		var pic:Image=root.get_texture().get_image()
		ck("capture real native window",pic!=null and pic.save_png(out.path_join(phase+".png"))==OK)
		result.merge({"driver":driver,"renderer":method,"adapter":RenderingServer.get_video_adapter_name(),"drawn":16,"seconds":elapsed,"drawn_fps":16.0/elapsed,"resolution":str(root.size)})
	result["checks"]=checks;result["failures"]=failed
	var f=FileAccess.open(out.path_join(phase+".json"),FileAccess.WRITE)
	if f==null: quit(1); return
	f.store_string(JSON.stringify(result,"  "));f.close()
	print("DONE "+phase)
	quit(1 if failed>0 else 0)
