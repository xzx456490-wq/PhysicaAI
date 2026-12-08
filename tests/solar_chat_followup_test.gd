extends SceneTree
const S=preload("res://scripts/simulation.gd")
var app
var count:=0
var bad:=0
func _initialize():call_deferred("run")
func check(ok:bool,label:String,v=null):
	count+=1;print(("PASS " if ok else "FAIL ")+label+" "+str(v))
	if not ok: bad+=1
func say(t:String):
	app.prompt_box.text=t
	if DisplayServer.get_name()=="headless":
		app.prompt_box.text_submitted.emit(t)
	else:
		# Real LineEdit, GUI focus and Enter handling through the native viewport;
		# do not invoke submit_chat or directly emit the control's signal here.
		app.prompt_box.grab_focus()
		app.prompt_box.edit()
		var k:=InputEventKey.new();k.keycode=KEY_ENTER;k.physical_keycode=KEY_ENTER;k.pressed=true
		root.push_input(k,true);k=k.duplicate();k.pressed=false;root.push_input(k,true)
func body(t:String)->Dictionary:
	for b in app.sim.bodies:
		if b.name==t:return b
	return {}
func reset():
	app.create_experiment("orbit");app.set_physics_process(false);app.sim.paused=true
func gap(a:String,b:String)->float:return S.distance64(body(a).p,body(b).p)
func close(a:String,b:String,au:float)->bool:return absf(gap(a,b)-au)<1e-11
func text()->String:return app.transcript.get_parsed_text()
func recent()->String:return text().strip_edges().split("\n")[-1]
func ambiguous_checks():
	for line in ["把地球的轨道距离或自身半径改成0.5AU","把地球的质量和距离都改为2AU","把地球的质量和距离改为2AU","将地球的距离和半径改为0.2AU","把地球的物理半径或质量改到0.01AU","请同时把地球的轨道距离和自身半径设置为0.2AU吧"]:
		reset();var pre:Dictionary=app.sim.snapshot();var n:int=app.undo_stack.size();say(line)
		check(app.sim.snapshot()==pre and app.undo_stack.size()==n and not app.ai.busy and recent().count("？")==1,"one question/no write or HTTP: "+line,recent())
	reset();var either:Dictionary=app.sim.snapshot();say("把地球的质量改为0.000003太阳质量，或把距离改为2AU");check(app.sim.snapshot()==either and not app.ai.busy,"two explicitly valued alternatives are not a batch request")
	reset();say("看看地球半径和轨道距离");var snap:Dictionary=app.sim.snapshot();say("改为0.6AU")
	check(app.sim.snapshot()==snap and "自身半径" in recent() and "轨道距离" in recent(),"earlier BOTH properties do not collapse into position")
	say("轨道距离");check(close("地球","太阳",.6) and body("地球").physical_radius==snap.bodies[body_slot("地球")].physical_radius,"one clarification resolves just the selected distance")
	for term in ["轨道半长轴","直径","轨道周期","轨道偏心率","轨道倾角"]:
		reset();say("火星的"+term+"是多少");snap=app.sim.snapshot();say("改成0.00003AU")
		check(app.sim.snapshot()==snap and "？" in recent(),"incompatible or unsupported antecedent never teleports Mars: "+term)
	reset();var old_gap:=gap("火星","太阳");say("把火星的直径改成0.00003AU");say("按直径改")
	check(absf(float(body("火星").physical_radius)-.000015)<1e-15 and absf(gap("火星","太阳")-old_gap)<1e-14,"confirmed diameter changes half-radius, not orbital position")
	reset();say("把地球的轨道半径改成1.15AU");check(close("地球","太阳",1.15),"compound word orbital radius is one property")
func body_slot(label:String)->int:
	for i in app.sim.bodies.size():
		if app.sim.bodies[i].name==label:return i
	return -1
func wait_model():
	var limit:=Time.get_ticks_msec()+14000
	while app.ai.busy and Time.get_ticks_msec()<limit:await process_frame
	check(not app.ai.busy,"localhost round trip completed")
	if app.ai.busy:app.ai.cancel()
func run():
	app=load("res://main.tscn").instantiate();root.add_child(app);await process_frame
	app.set_physics_process(false);reset()
	say("/总览")
	var depth:int=app.undo_stack.size()
	var original:Dictionary=app.sim.snapshot()
	say("你就改成 1 AU")
	check(app.sim.snapshot()==original and app.undo_stack.size()==depth and recent().count("？")==1 and "哪颗" in recent(),"no target: one question, never guesses",recent())
	var oldpos:Array=body("火星").p.duplicate()
	var oldv:Array=body("火星").v.duplicate()
	say("火星")
	check(close("火星","太阳",1) and body("火星").v==oldv and "中心距离" in recent(),"answer missing target once -> real center-distance edit + measured reply",recent())
	check(absf(S.vector(oldpos).normalized().dot(S.vector(body("火星").p).normalized())-1.)<1e-5,"does not move to arbitrary x axis")
	say("/撤销");check(app.sim.snapshot()==original,"one edit, one undo")
	say("/聚焦 木星");say("你就改成 1 AU")
	check(close("木星","太阳",1) and "木星" in recent(),"actual slash focus resolves UID with no repeat question")
	app.lab.skip_flight()
	var slot:int=app.lab.focus_id
	if slot>=0:
		app.lab.pick(app.lab.camera.unproject_position(app.lab.bodies_visual[slot].global_position))
		check(app.lab.selected_id==slot,"actual viewport pick resolves the displayed body")
		say("再改到1.2AU")
		check(close("木星","太阳",1.2),"clicked target resolves through normal bottom chat")
	if DisplayServer.get_name()!="headless" and not OS.get_environment("PHYSICA_FOLLOWUP_CAPTURE").is_empty():
		await RenderingServer.frame_post_draw;await RenderingServer.frame_post_draw
		check(root.get_texture().get_image().save_png(OS.get_environment("PHYSICA_FOLLOWUP_CAPTURE"))==OK,"captured actual chat confirmation")
	reset()
	var sun:Dictionary=body("太阳")
	var move_sun:=app.run_tool("modify_property",{"uid":sun.uid,"property":"position","value":[.1,.05,.34]},false) as Dictionary
	check(move_sun.ok,"non-origin anchor")
	say("看看地球距木星的位置");say("你就改成 0.7 AU")
	check(close("地球","木星",.7) and not close("地球","太阳",.7),"explicit prior anchor wins over default sun",recent())
	say("改为 0.65 AU");check(close("地球","木星",.65),"repeated edit preserves custom anchor")
	var untouched_ref:Dictionary=app.sim.snapshot();say("把地球到冥王星的距离改成0.03AU")
	check(app.sim.snapshot()==untouched_ref and "参考体" in recent(),"unknown explicit reference never silently defaults to Sun")
	say("月球");check(close("地球","月球",.03),"resolve only the missing reference")
	reset()
	say("地球和火星的位置");var untouched:Dictionary=app.sim.snapshot();say("你就改成 1 AU")
	check(app.sim.snapshot()==untouched and "地球" in recent() and "火星" in recent() and recent().count("？")==1,"two equal targets, one clarification")
	say("火星");check(close("火星","太阳",1),"choose second candidate")
	untouched=app.sim.snapshot()
	say("地球与月球之间的距离");say("你就改成0.01AU吧")
	check(app.sim.snapshot()==untouched and recent().count("？")==1,"symmetric pair asks just which member should move")
	say("月球");check(close("月球","地球",.01) and not close("月球","太阳",.01),"disambiguation keeps the OTHER member as orbital anchor")
	untouched=app.sim.snapshot()
	say("把不存在的测试星改成1AU")
	check(app.sim.snapshot()==untouched and "哪颗" in recent(),"explicit unknown target never maps to older valid one")
	say("/撤销")
	reset()
	say("把地球的物理半径改为0.00004 AU")
	check(absf(float(body("地球").physical_radius)-.00004)<1e-14 and not "中心距离" in recent(),"explicit physical radius, not orbital distance")
	say("改为0.00003AU");check(absf(float(body("地球").physical_radius)-.00003)<1e-14,"prior physical radius preserved")
	say("/撤销")
	var mass:Dictionary=app.run_tool("modify_property",{"uid":body("土星").uid,"property":"mass","value":.0002},false)
	untouched=app.sim.snapshot();say("你就改成 1 AU")
	check(mass.ok and app.sim.snapshot()==untouched and "半径" in recent() and recent().count("？")==1,"incompatible previous mass: ask only property")
	say("轨道距离");check(close("土星","太阳",1),"one slot answers incompatible prior property")
	reset()
	var orig:Dictionary=app.sim.snapshot()
	var r:Dictionary=app.run_tool("apply_scene_edits",{"edits":[{"tool":"modify_property","arguments":{"name":"地球","property":"position","value":[1.2,.12,.17]}},{"tool":"modify_property","arguments":{"name":"海王星","property":"position","value":[29.,.05,.09]}}]},false)
	untouched=app.sim.snapshot();say("你就改成 1 AU")
	check(r.ok and app.sim.snapshot()==untouched and "地球" in recent() and "海王星" in recent(),"batch does not guess last iteration as intended target")
	say("/撤销");check(app.sim.snapshot()==orig,"batch still atomic and undoable")
	say("/同框 地球 火星");untouched=app.sim.snapshot();say("你就改成1AU")
	check(app.sim.snapshot()==untouched and "地球" in recent() and "火星" in recent(),"paired camera is not a single edit target")
	say("/总览")
	say("看看水星的位置")
	var er:Dictionary=body("地球")
	var p:Array=er.p.duplicate();p[0]+=er.physical_radius*.3
	# Independent natural merger (no new user edit): remove stale UID, do not let
	# compacted array index silently redirect an outstanding reference.
	body("水星").p=p
	app.sim.paused=false;app.sim.step(1e-10);app.sim.paused=true
	app.lab.update_visuals()
	untouched=app.sim.snapshot();say("你就改成 1 AU")
	check(body("水星").is_empty() and app.sim.snapshot()==untouched and "原先" in recent(),"naturally merged stale UID never redirects to shifted row")
	reset()
	say("如果把火星改成1AU会怎样？");check(not close("火星","太阳",1),"conditional is not edit")
	say("你就改成1AU？");check(not close("火星","太阳",1),"interrogative is not edit")
	say("你就改成1AU");check(close("火星","太阳",1),"explicit subsequent authorization honors actual prior object")
	ambiguous_checks()
	reset()
	await process_frame;await process_frame
	if DisplayServer.get_name()!="headless":
		await RenderingServer.frame_post_draw
		# Full-size 3D framebuffer was captured above. Only native composer/input
		# and HTTP are used below; avoid 3D llvmpipe work while the event loop polls.
		var vp=app.lab.get_viewport()
		if vp is SubViewport:vp.render_target_update_mode=SubViewport.UPDATE_DISABLED
	for a in OS.get_cmdline_user_args():
		if not a.begins_with("--chat-fixture="):continue
		var base:String=a.trim_prefix("--chat-fixture=")
		app.ai.model="loopback-only";app.ai.endpoint=base+"/forbidden"
		say("/总览")
		var literal_before:Dictionary=app.sim.snapshot()
		var old_depth:int=app.undo_stack.size()
		say("1 AU")
		check(not app.ai.busy and app.sim.snapshot()==literal_before and app.undo_stack.size()==old_depth and recent().count("？")==1,"bare 1 AU without a request cannot reach a write-capable model")
		for line in ["把地球的轨道距离或自身半径改成0.5AU","把火星质量和轨道距离设置为2AU","把火星的轨道倾角改为2AU","把地球轨道半长轴改成3AU"]:
			var no_write:Dictionary=app.sim.snapshot();say(line);check(no_write==app.sim.snapshot() and not app.ai.busy,"connected model cannot receive ambiguous compound")
		for line in ["把地球和火星的轨道距离改为1.7 AU，同时把这两颗行星的质量改为0.000003太阳质量","把地球与火星的轨道距离改为1.7AU","把地球、火星的自身半径改为0.00003 AU","把它们的距离改为2AU","把地球和火星各自的轨道半径设置为1.7 AU","把这两颗行星的质量改为0.003太阳质量，同时把火星的距离改为1.7AU"]:
			var group_before:Dictionary=app.sim.snapshot()
			say(line);check(app.sim.snapshot()==group_before and not app.ai.busy and recent().count("？")==1,"shared subject refuses entire request without model "+line)
		for mode in ["two-explicit","two-half","two-same"]:
			reset();app.ai.endpoint=base+"/"+mode;var pre:Dictionary=app.sim.snapshot()
			say("把地球的轨道距离改为1.4 AU，同时把火星的轨道距离改为1.7 AU" if mode=="two-same" else "把地球的质量改为0.000003太阳质量，同时把火星的轨道距离改为1.7 AU")
			await wait_model()
			if mode=="two-half":check(app.sim.snapshot()==pre,"no partial response for separately named Earth and Mars")
			else:
				check(close("火星","太阳",1.7) and (close("地球","太阳",1.4) if mode=="two-same" else absf(float(body("地球").m)-.000003)<1e-16),"two explicit named clauses apply together "+mode)
				say("/撤销");check(app.sim.snapshot()==pre,"two named edits are exactly one undo")
		for mode in ["partial","wrong-body","complete"]:
			reset();app.ai.endpoint=base+"/"+mode
			var pre:Dictionary=app.sim.snapshot()
			say("把火星的质量改为0.000003太阳质量，同时把火星的轨道距离改为1.7 AU")
			await wait_model()
			if mode!="complete":check(app.sim.snapshot()==pre,"partial or wrong-target model output rejects whole compound "+mode)
			else:
				check(close("火星","太阳",1.7) and absf(float(body("火星").m)-.000003)<1e-16,"complete model group applies mass + position atomically")
				say("/撤销");check(app.sim.snapshot()==pre,"whole compound undo")
		reset();app.ai.endpoint=base+"/context"
		say("/聚焦 木星")
		say("读取一下这个目标的真实情况");await wait_model()
		check("CTX_OK" in text(),"model receives current stable observed focus with no raw older conversation")
		app.ai.endpoint=base+"/edit";say("换种说法，让火星的距离改得更远");await wait_model()
		check(body("火星").p==[2.,0.,0.],"localhost model actually edits through existing API")
		say("你就改成1AU");check(close("火星","太阳",1),"recent backend tool result wins over previously focused Jupiter")
		app.ai.endpoint=base+"/lie";orig=app.sim.snapshot();say("让火星的距离调远一点点");await wait_model()
		check(orig==app.sim.snapshot() and not "虚构数值12745" in text() and "没有成功执行" in recent(),"no fabricated text-only success")
		app.ai.endpoint=base+"/hyp-lie";orig=app.sim.snapshot();say("如果把火星改成2AU？");await wait_model()
		check(orig==app.sim.snapshot() and "虚构小天体" not in text() and "只读" in recent(),"read-only unsupported change claim is not shown")
		app.ai.endpoint=base+"/hyp";orig=app.sim.snapshot();say("如果把火星的距离改成2AU会怎样？");await wait_model()
		check(orig==app.sim.snapshot() and "READ_ONLY_OK" in text(),"hypothetical malicious model tool does not mutate")
	print("CHAT_FOLLOWUP assertions=%d failures=%d"%[count,bad])
	app.queue_free();await process_frame;quit(1 if bad else 0)
