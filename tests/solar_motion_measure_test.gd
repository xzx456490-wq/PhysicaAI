extends SceneTree
## Verify the instantaneous third-body observable against the existing force
## evaluator; neither task nor comparison integrates even one physics step.
const S = preload("res://scripts/simulation.gd")
const Storage = preload("res://scripts/storage.gd")
const Motion = preload("res://scripts/solar_relative_motion.gd")
const AU_M := 149597870700.0
const YEAR_S := 365.25 * 86400.0
var app
var failures := 0
var n := 0
func _initialize() -> void: run.call_deferred()
func check(ok: bool,label: String,details=null) -> void:
	n += 1
	if not ok: failures += 1
	print(("PASS " if ok else "FAIL ")+label+" "+JSON.stringify(details))
func command(s: String) -> void:
	app.prompt_box.text_submitted.emit(s)
func run() -> void:
	if not Array(OS.get_cmdline_user_args()).any(func(a):return a.begins_with("--data-dir=")):
		push_error("Use a disposable --data-dir for the disk compatibility fixture.")
		quit(2)
		return
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	app.set_physics_process(false)
	await process_frame
	command("/暂停")
	var physical: Dictionary = app.sim.snapshot()
	var undo: int = app.undo_stack.size()
	check(app.lab.orbit_vector.pair[0]<0 and not app.lab.orbit_vector.visible,"no permanent motion overlay on launch")
	var plain_view: Dictionary = app.lab.capture_view()
	command("/速度矢量 月球 地球")
	var t: Dictionary = app.sim.bodies[9]
	var r: Dictionary = app.sim.bodies[1]
	var speed := S.distance64(t.v,r.v)*AU_M/(YEAR_S*1000.0)
	check(absf(app.lab.orbit_vector.speed_kms-speed)<1e-12 and "月球 相对 地球" in app.lab.orbit_vector.summary
		and "km/s" in app.lab.orbit_vector.summary,"real relative velocity names subject, reference and unit",speed)
	command("/速度矢量 月球 月球")
	check(app.lab.orbit_vector.pair==PackedInt64Array([int(t.uid),int(r.uid)]),"invalid self-reference does not silently retarget")
	var measured := Motion.differential_third_body(app.sim,9,1)
	var full: Array = app.sim.accelerations()
	var only := S.new()
	only.restore(physical)
	only.softening = app.sim.softening
	only.bodies = [t.duplicate(true),r.duplicate(true)]
	var pair: Array = only.accelerations()
	var desired := [0.0,0.0,0.0]
	for k in 3:
		desired[k] = (full[9][k]-full[1][k]-pair[0][k]+pair[1][k])*AU_M/(YEAR_S*YEAR_S)
	var err := S.distance64(desired,measured.components)
	check(measured.magnitude>0.0 and err<1e-14,"instantaneous third-body differential agrees with separate actual force evals",[desired,measured,err])
	var zero := Motion.differential_third_body(only,0,1)
	check(zero.magnitude==0.0 and zero.components==[0.0,0.0,0.0],"a true two-body system has zero third-body contribution")
	command("/第三体引力 月球 地球")
	var s: String=app.transcript.get_parsed_text()
	check("瞬时差分引力" in s and "m/s²" in s and "没有预测轨道" in s,"real bottom command gives only the current differential, not a trajectory")
	check(app.sim.snapshot()==physical and app.undo_stack.size()==undo and not app.ai.busy,"all measurements leave solver, history, undo and model I/O unchanged")
	app.lab.restore_view(plain_view)
	check(app.lab.orbit_vector.summary.is_empty() and not app.lab.orbit_vector.visible,"restoring an inactive view never leaves stale paint or readout")
	command("/速度矢量 月球 地球")
	command("/速度矢量 关闭")
	check(app.lab.orbit_vector.pair[0]<0 and app.lab.orbit_vector.summary.is_empty() and not app.lab.orbit_vector.visible,"explicit off removes both paint and live readout")
	# This UID is valid in old saved files and aliases Earth's UID 1 if
	# mistakenly packed into a signed Vector2i. Exercise actual disk loading.
	var legacy := physical.duplicate(true)
	var high_uid := 4294967297
	legacy.bodies[9].uid = high_uid
	var label := "relativeWideUid"+str(Time.get_ticks_usec())
	var file: String = app.data_directory.path_join("experiments").path_join(label+".json")
	var written := Storage.write_json(file,legacy)==OK
	if written:
		command("/载入 "+label)
		command("/速度矢量 月球 地球")
	check(written and app.lab.orbit_vector.pair==PackedInt64Array([high_uid,int(r.uid)])
		and absf(app.lab.orbit_vector.speed_kms-speed)<1e-12,"64-bit legacy IDs do not alias a different reference slot")
	print("SOLAR_MOTION_MEASURE_CHECKS=%d FAILURES=%d"%[n,failures])
	quit(1 if failures else 0)
