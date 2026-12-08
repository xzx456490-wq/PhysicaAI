extends SceneTree
## Inject native Godot gesture event classes into the ROOT window. This checks
## SceneTree → viewport container → game, not Cocoa's recognizer on hardware.
var app
var lab
var q := Vector2.ZERO
var ids := {}
var slots := {}
var failed := 0
var count := 0

func _initialize(): call_deferred("run")
func ck(label:String, ok:bool):
	count += 1
	if not ok: failed += 1
	print(("PASS " if ok else "FAIL ")+label)

func cmd(line:String):
	app.submit_chat(line)
	app.transcript.hide()
	app.prompt_box.release_focus()

func pan(shift:=false):
	var e:=InputEventPanGesture.new()
	e.position=q; e.delta=Vector2(0.7,-0.23); e.shift_pressed=shift
	root.push_input(e,true)

func pinch(factor:float):
	var e:=InputEventMagnifyGesture.new()
	e.position=q; e.factor=factor
	root.push_input(e,true)

func button(index:MouseButton, down:bool, pos:Vector2):
	var e:=InputEventMouseButton.new()
	e.position=pos; e.global_position=pos; e.button_index=index; e.pressed=down
	root.push_input(e,true)

func drag(index:MouseButton, mask:MouseButtonMask):
	button(index,true,q)
	var e:=InputEventMouseMotion.new()
	e.relative=Vector2(39,-17); e.position=q+e.relative; e.global_position=e.position
	e.button_mask=mask
	root.push_input(e,true)
	button(index,false,e.position)

func locked(name:String)->bool:
	return lab.focus_id==int(slots[name]) and lab.target.is_equal_approx(lab.bodies_visual[slots[name]].position)

func run():
	if DisplayServer.get_name()=="headless" or RenderingServer.get_current_rendering_method()!="forward_plus":
		printerr("Native Forward+ window required to test input routing.")
		quit(2)
		return
	app=load("res://main.tscn").instantiate(); root.add_child(app)
	await process_frame
	lab=app.lab
	cmd("/暂停")
	if not app.sim.paused:
		ck("fixture paused",false); quit(2); return
	q=Vector2(root.size)*Vector2(0.3,0.28)
	for i in app.sim.bodies.size():
		var b:Dictionary=app.sim.bodies[i]
		ids[b.name]=b.uid; slots[b.name]=i
	var phys:Dictionary=app.sim.snapshot()
	var undo:int=app.undo_stack.size()
	for body_name in ["地球","木星","月球"]:
		cmd("/聚焦 "+body_name); cmd("/跳过")
		ck("chat focuses "+body_name,locked(body_name))
		var prev:float=lab.distance
		pan(); pinch(1.25); pan(); pinch(1.04)
		ck(body_name+" mixed pan-pinch-pan magnifies AND keeps actual pivot",locked(body_name) and lab.distance<prev)
		# Deliberately enter a *fresh* arrival per gesture so a prior failure
		# cannot turn later probes into false positives on a free camera.
		for move in ["pinch","wheel","left-orbit"]:
			cmd("/总览"); cmd("/跳过")
			cmd("/聚焦 "+body_name)
			if lab.flight_start_us<0:
				ck("fixture starts in flight before "+move,false);continue
			# Sample an early point of the actual follow flight, without slow
			# renderer frame pacing changing which section is exercised.
			lab.flight_start_us=Time.get_ticks_usec()-320000
			lab.update_camera()
			var started:int=lab.flight_start_us
			var shown_before:float=lab.shown_distance
			var goal_zoom:float=lab.distance; var yaw:float=lab.azimuth
			match move:
				"pinch": pinch(1.1)
				"wheel": button(MOUSE_BUTTON_WHEEL_UP,true,q);button(MOUSE_BUTTON_WHEEL_UP,false,q)
				"left-orbit": drag(MOUSE_BUTTON_LEFT,MOUSE_BUTTON_MASK_LEFT)
			if move=="left-orbit":
				ck(body_name+" left-orbit during arrival acts, stays following",not is_equal_approx(lab.azimuth,yaw) and locked(body_name))
			else:
				var zoom_ratio:float=1.0/1.1 if move=="pinch" else 0.88
				ck(body_name+" "+move+" during arrival retargets zoom without skipping",is_equal_approx(lab.distance,goal_zoom*zoom_ratio)
					and locked(body_name) and lab.flight_start_us==started and lab.shown_distance>shown_before*0.80
					and lab.shown_distance<shown_before)
				var new_goal:float=lab.distance
				cmd("/跳过")
				ck(body_name+" explicit skip still reaches its new zoom goal",locked(body_name)
					and lab.flight_start_us<0 and is_equal_approx(lab.shown_distance,new_goal))
	for pair in [["/同框 地球 月球","frame","地球","月球",0.36],["/瞄准 地球 木星","aim","地球","木星",0.5]]:
		cmd(pair[0])
		var u:=Vector2i(ids[pair[2]],ids[pair[3]])
		var started:int=lab.flight_start_us
		pan(); pinch(1.4); pan()
		ck(pair[1]+" keeps both selected UIDs and continuous flight during mixed gestures",
			lab.pair_mode==pair[1] and lab.pair_uids==u and lab.pair_zoom<1.0 and started>=0 and lab.flight_start_us==started)
		for _n in 15: pinch(2.0)
		ck(pair[1]+" finite minimum and still tracking",lab.pair_mode==pair[1] and lab.pair_uids==u and is_equal_approx(lab.pair_zoom,pair[4]))
		for _n in 16: pinch(0.5)
		ck(pair[1]+" finite maximum and still tracking",lab.pair_mode==pair[1] and lab.pair_uids==u and is_equal_approx(lab.pair_zoom,50.0))
		cmd(pair[0]); cmd("/跳过")
		var original:Basis=lab.camera.global_basis
		drag(MOUSE_BUTTON_LEFT,MOUSE_BUTTON_MASK_LEFT)
		ck(pair[1]+" left orbit changes camera without losing either UID",lab.pair_mode==pair[1] and lab.pair_uids==u and not original.is_equal_approx(lab.camera.global_basis))
	cmd("/地月"); pan(); pinch(1.2); pan()
	ck("dedicated Earth + Moon composition survives mixed input",lab.earth_moon_composed and lab.earth_moon_zoom<1.0)
	cmd("/聚焦 水星"); cmd("/跳过")
	var safe:float=lab.distance
	for bad in [0.0,-1.0,NAN,INF]: pinch(bad)
	ck("invalid pinch factors leave camera unchanged",locked("水星") and is_equal_approx(safe,lab.distance))
	for _n in 48: pinch(2.0)
	ck("single-body close zoom stops outside actual drawn surface",locked("水星") and is_equal_approx(lab.distance,lab.focus_physical_anchor*1.12)
		and absf(float(lab.visual_radius(slots["水星"]))/lab.focus_physical_anchor-1.0)<1e-4)
	for _n in 64: pinch(0.5)
	ck("single-body far zoom stops at limit without detaching",locked("水星") and is_equal_approx(lab.distance,2.0e6))
	for action in ["Shift+Pan","middle-drag","/解锁"]:
		cmd("/聚焦 火星");cmd("/跳过")
		match action:
			"Shift+Pan":pan(true)
			"middle-drag":drag(MOUSE_BUTTON_MIDDLE,MOUSE_BUTTON_MASK_MIDDLE)
			"/解锁":cmd("/解锁")
		ck(action+" still deliberately detaches",lab.focus_id==-1 and lab.pair_mode.is_empty() and not lab.earth_moon_composed)
		var prev:Vector3=lab.target; pan()
		ck("plain free pan translates pivot after "+action,lab.target.distance_to(prev)>0.0000001 and lab.focus_id==-1)
	ck("all camera gestures leave full solver snapshot and undo unchanged",app.sim.snapshot()==phys and app.undo_stack.size()==undo)
	# Separate from the frozen-model assertion: deliberately advance the live
	# simulation, verify the attached pivot follows the MOVED body, not just
	# a stale coordinate or a preserved integer ID.
	cmd("/聚焦 地球");cmd("/跳过");pan();pinch(1.2)
	var prev:Vector3=lab.bodies_visual[slots["地球"]].position
	app.sim.paused=false
	app.sim.step(0.001)
	app.sim.paused=true
	lab.update_visuals()
	await process_frame
	ck("camera follows Earth after a real solver step",prev.distance_to(lab.bodies_visual[slots["地球"]].position)>0.000001 and locked("地球"))
	print("TRACKPAD_FOCUS_CHECKS=%d FAILURES=%d display=%s" % [count,failed,DisplayServer.get_name()])
	quit(1 if failed else 0)
