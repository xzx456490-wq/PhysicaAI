extends SceneTree
## Default /实验, 6289b4ff real saved scenario, first resumed tick; Godot 4.5.2.
## Actions write only to an explicitly supplied disposable --data-dir.
const Catalog=preload("res://scripts/solar_catalog.gd")
const S=preload("res://scripts/simulation.gd")
var app
var fails:=0
var n:=0
func _initialize() -> void: run.call_deferred()
func ck(ok: bool,label: String,detail = null) -> void:
	n+=1
	if not ok: fails+=1
	print(("PASS " if ok else "FAIL ")+label+" "+JSON.stringify(detail))
func chat(s: String) -> void:
	app.prompt_box.text = s
	if DisplayServer.get_name()=="headless":
		app.prompt_box.text_submitted.emit(s)
	else:
		# Exercise the focused native composer and its Enter key, not a
		# direct call into the application command or tool router.
		app.prompt_box.grab_focus()
		app.prompt_box.edit()
		var key := InputEventKey.new()
		key.keycode=KEY_ENTER
		key.physical_keycode=KEY_ENTER
		key.pressed=true
		root.push_input(key,true)
		key=key.duplicate()
		key.pressed=false
		root.push_input(key,true)

func run() -> void:
	if not Array(OS.get_cmdline_user_args()).any(func(a): return a.begins_with("--data-dir=")):
		push_error("Use a disposable --data-dir");quit(2);return
	app=load("res://main.tscn").instantiate();root.add_child(app)
	app.set_physics_process(false)
	await process_frame
	chat("/实验 太阳系");chat("/暂停")
	var fresh: Array=app.sim.bodies.duplicate(true)
	var orig: Array=Catalog._legacy_approximate_bodies()
	ck(fresh.size()==10,"new scene opens with ten bodies")
	var immutable:=true
	for i in 10:
		var a: Dictionary=fresh[i].duplicate();var b: Dictionary=orig[i].duplicate()
		for field in ["p","v"]: a.erase(field);b.erase(field)
		immutable=immutable and a==b
	ck(immutable,"old IDs, kinds, masses, both radii, names and all other body fields unchanged")
	var pack = JSON.parse_string(FileAccess.get_file_as_string("res://docs/reference/horizons_j2000/vectors.json"))
	var pmax:=0.0;var vmax:=0.0;var pm:=[0.0,0.0,0.0];var vm:=[0.0,0.0,0.0]
	for i in 10:
		var parent:int=1 if i==9 else 0
		for k in 3:
			var j:int=[0,2,1][k];var row:Dictionary=pack.bodies[i];var ref:Dictionary=pack.bodies[parent]
			var p:float=fresh[i].p[k]-fresh[parent].p[k];var v:float=fresh[i].v[k]-fresh[parent].v[k]
			pmax=maxf(pmax,absf(p-(row.p_au[j]-ref.p_au[j])))
			vmax=maxf(vmax,absf(v-(row.v_au_per_day[j]-ref.v_au_per_day[j])*365.25))
			pm[k]+=fresh[i].p[k]*fresh[i].m;vm[k]+=fresh[i].v[k]*fresh[i].m
	ck(pmax<2e-14 and vmax<2e-13,"all relative states match offline source (+correct axis, units)",[pmax,vmax])
	ck(S.distance64(pm,[0.,0.,0.])<1e-15 and S.distance64(vm,[0.,0.,0.])<1e-15,"ten-body COM and momentum centered",[pm,vm])
	ck(app.sim.time==0 and app.sim.events.is_empty() and app.sim.history.is_empty(),"new seed creates no synthetic events or history")
	ck(Catalog._decode_seed("damaged").is_empty(),"corrupt data cannot be accepted as JPL")
	var old_text:=FileAccess.get_file_as_string("res://tests/fixtures/jpl_before_6289b4ff.fixture")
	var old=JSON.parse_string(old_text)
	var label:="jpllegacy"+str(Time.get_ticks_usec())
	var file:=FileAccess.open(str(app.data_directory).path_join("experiments").path_join(label+".json"),FileAccess.WRITE)
	if file==null: push_error("cannot create disposable legacy test");quit(2);return
	file.store_string(old_text);file.close()
	chat("/载入 "+label)
	var err:=0.0
	if app.sim.bodies.size()==old.bodies.size():
		for i in old.bodies.size():
			for prop in ["p","v"]: err=maxf(err,S.distance64(app.sim.bodies[i][prop],old.bodies[i][prop]))
	else: err=INF
	ck(app.sim.bodies.size()==11 and app.sim.bodies[10].name=="种子回归测试星" and err<1e-14,"actual old save keeps all physical states and added star",err)
	ck(app.sim.time==old.time and app.sim.history==old.history and app.sim.events==old.events,"old time, observations and events survive load")
	var old_earth=app.sim.bodies[1].p.duplicate()
	chat("/继续");app._physics_process(1./60.)
	ck(app.sim.time>old.time and S.distance64(old_earth,app.sim.bodies[1].p)>0 and app.sim.bodies.size()==11,"first resumed tick evolves the saved sandbox without reseeding")
	chat("/实验 太阳系");chat("/暂停")
	ck(app.sim.time==0. and app.sim.bodies==fresh and app.sim.history.is_empty() and app.sim.events.is_empty(),"only explicit new experiment restores this same seed and clears old run")
	# New-generation custom sandbox: even view changes, edits and save/load
	# after time has elapsed must never turn it back into a seed snapshot.
	var edited := [1.15,0.02,-0.18]
	chat("/工具 "+JSON.stringify({"name":"modify_property","arguments":{
		"name":"地球","property":"position","value":edited}}))
	chat("/添加 行星 新版留存测试 0.000001 3.5 0.1 0.2 0.01 0.0 3.2 3000")
	ck(app.sim.bodies.size()==11 and app.sim.bodies[1].p==edited and app.sim.bodies[10].name=="新版留存测试",
		"editing a new sandbox changes its live physical state rather than the bundled seed")
	chat("/继续")
	for _i in 14: app._physics_process(1./60.)
	chat("/暂停")
	var modified: Dictionary = app.sim.snapshot()
	chat("/总览");chat("/跳过");chat("/聚焦 月球");chat("/跳过");chat("/数据")
	ck(app.sim.snapshot()==modified and app.sim.time>0.0 and not modified.history.is_empty(),
		"viewing and reporting a changed live system cannot reseed it")
	var new_label:="jplnew"+str(Time.get_ticks_usec())
	chat("/保存 "+new_label)
	var new_path: String=str(app.data_directory).path_join("experiments").path_join(new_label+".json")
	var reread = JSON.parse_string(FileAccess.get_file_as_string(new_path))
	ck(reread is Dictionary and reread.bodies.size()==11 and reread.time>0.0,"actual current save writes non-default state to disk")
	if reread is Dictionary:
		chat("/实验 太阳系");chat("/暂停")
		chat("/载入 "+new_label)
		var maximum:=0.0
		if app.sim.bodies.size()!=11: maximum=INF
		else:
			for i in 11:
				for attr in ["p","v"]:
					maximum=maxf(maximum,S.distance64(app.sim.bodies[i][attr],reread.bodies[i][attr]))
		ck(maximum<1e-14 and app.sim.bodies[10].name=="新版留存测试"
			and app.sim.time==reread.time and app.sim.history==reread.history,
			"new-generation disk snapshot restores arbitrary added/edited state and history",maximum)
		var copy: Array = app.sim.bodies[1].p.duplicate()
		chat("/继续");app._physics_process(1./60.)
		ck(app.sim.bodies.size()==11 and app.sim.time>reread.time and S.distance64(copy,app.sim.bodies[1].p)>0.0,
			"loaded current scene continues from disk, not from the J2000 preset")
	print("JPL_NEW_DEFAULT ",n," checks; failures=",fails);quit(1 if fails else 0)
