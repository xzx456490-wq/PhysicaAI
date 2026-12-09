extends "res://tests/solar_focus_zoom_scale_test.gd"
## Native root-window input regression: zoom is not /skip, and a two-body
## framing never shrinks either subject while dollying closer. Absolute-world
## subpixel precision on stock float32 builds is a SEPARATE open issue.
var evidence := OS.get_environment("PHYSICA_FLIGHT_PAIR_SHOTS")
func capture_named(label_:String)->void:
	if evidence.is_empty():return
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var im:=root.get_texture().get_image()
	check(label_+" native screenshot",im!=null and im.save_png(evidence.path_join(label_+".png"))==OK)
func scroll_in(up:bool)->void:
	for down in [true,false]:
		var e:=InputEventMouseButton.new()
		e.position=pointer;e.global_position=pointer;e.button_index=MOUSE_BUTTON_WHEEL_UP if up else MOUSE_BUTTON_WHEEL_DOWN
		e.factor=1.0;e.pressed=down;root.push_input(e,true)
func at_fraction(fraction:float)->void:
	lab.flight_start_us=Time.get_ticks_usec()-int(fraction*lab.FLIGHT_SECONDS*1e6)
	lab.update_camera()
func flight_probe(name_:String,use_wheel:bool)->void:
	home();cmd("/聚焦 "+name_)
	at_fraction(0.27)
	if not use_wheel and name_=="地球":
		await capture_named("earth-in-flight-before")
		at_fraction(0.27) # freeze the same pre-input fraction even on slow GPUs
	var shown:float=lab.shown_distance;var target:float=lab.distance
	var before:float=px_radius(name_)
	if use_wheel:scroll_in(true)
	else:pinch(1.10)
	var now:float=lab.shown_distance;var after:float=px_radius(name_)
	# The destination changes in response to this event. The rendered camera
	# is still in flight, not snapped to that destination or detached.
	var tag:=name_+(" wheel" if use_wheel else " pinch")
	check(tag+" changes fly-to destination without skipping/focus loss",
		lab.focus_id==slots[name_] and lab.flight_start_us>=0 and lab.distance<target and now>shown*0.60 and now<shown*1.02,
		{"shown_before":shown,"shown_after":now,"radius_before":before,"radius_after":after})
	if not use_wheel and name_=="地球":await capture_named("earth-in-flight-after")
	cmd("/跳过")
	check(tag+" explicit skip alone finishes arrival",lab.flight_start_us<0 and lab.focus_id==slots[name_])
func pair_probe(command:String,names:Array)->void:
	home();cmd(command);cmd("/跳过")
	var initial:Dictionary={};var previous:Dictionary={};var radii_before:Dictionary={};var uid:Vector2i=lab.pair_uids
	for n:String in names:
		initial[n]=px_radius(n);previous[n]=initial[n];radii_before[n]=radius(n)
	var frozen:Dictionary=app.sim.snapshot()
	var mode:String=lab.pair_mode;var earth:bool=lab.earth_moon_composed
	var lock_ok:=true;var monotone:=true;var max_loss_px:=0.0;var snap_free:=true;var clear_eye:=true
	var key:=command.trim_prefix("/").replace(" ","-")
	if command=="/地月":await capture_named("earth-moon-framed-before")
	for i in 6:
		if i%2==0:scroll_in(true)
		else:pinch(1.0/0.88)
		lock_ok=lock_ok and lab.pair_mode==mode and lab.earth_moon_composed==earth and lab.pair_uids==uid
		for n:String in names:
			var here:=px_radius(n)
			max_loss_px=maxf(max_loss_px,previous[n]-here)
			monotone=monotone and here>=float(previous[n])*0.999
			snap_free=snap_free and is_equal_approx(radius(n),radii_before[n])
			var c:Vector3=node_for(n).global_position
			clear_eye=clear_eye and not lab.camera.is_position_behind(c) and lab.camera.position.distance_to(c)>radius(n) and node_for(n).visible
			previous[n]=here
	check(key+" inward dolly monotonically enlarges BOTH existing meshes without altering either radius",monotone and snap_free and clear_eye and lock_ok,
		{"first_px":initial,"near_px":previous,"max_shrink_px":max_loss_px})
	if command=="/地月":await capture_named("earth-moon-framed-closer")
	for i in 6:
		if i%2==0:pinch(0.88)
		else:scroll_in(false)
	var repeat_ok:=true
	for n:String in names:repeat_ok=repeat_ok and absf(px_radius(n)-float(initial[n]))<0.025
	check(key+" reverse dolly restores framing without touching physics",repeat_ok and app.sim.snapshot()==frozen and not lab.earth_locator.visible)
func run()->void:
	if DisplayServer.get_name()=="headless" or RenderingServer.get_current_rendering_method()!="forward_plus":
		printerr("Requires native Forward+ window; synthetic event test does not exercise physical trackpad.");quit(2);return
	app=load("res://main.tscn").instantiate();root.add_child(app);app.set_physics_process(false)
	await process_frame;lab=app.lab;lab.set_process(false)
	for i in app.sim.bodies.size():slots[app.sim.bodies[i].name]=i
	cmd("/暂停")
	# Negative timestamps mean no flight; obtain enough uptime even on a fast GPU.
	if Time.get_ticks_usec()<int(lab.FLIGHT_SECONDS*0.3e6):
		await create_timer(lab.FLIGHT_SECONDS*0.30,true,false,true).timeout
	for n:String in ["地球","月球","海王星"]:
		await flight_probe(n,false);await flight_probe(n,true)
	await pair_probe("/地月",["地球","月球"])
	await pair_probe("/同框 地球 月球",["地球","月球"])
	await pair_probe("/同框 地球 水星",["地球","水星"])
	print("FLIGHT_PAIR_ZOOM_CHECKS=%d FAILURES=%d" % [checks,failures]);quit(1 if failures else 0)
