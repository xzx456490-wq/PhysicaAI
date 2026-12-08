extends "res://tests/solar_alt_drag_input_test.gd"
var key_ok:=true
var work:=OS.get_environment("PHYSICA_RELATIVE_MOTION_SHOTS")
func key_(code:int)->void:
	for down in [true,false]:
		var e:=InputEventKey.new()
		e.keycode=code;e.physical_keycode=code;e.pressed=down
		root.push_input(e,true)

func chat(s:String,collapse:=true)->String:
	# Model an IME-committed value in the actual LineEdit, followed by a
	# physical Return at the Window: no direct submit_chat/signal invocation.
	if not app.prompt_box.has_focus():key_(KEY_ENTER)
	key_ok=key_ok and app.prompt_box.has_focus()
	app.prompt_box.clear()
	app.prompt_box.insert_text_at_caret(s)
	var index:int=app.transcript.get_parsed_text().length()
	key_(KEY_ENTER)
	var response:String=app.transcript.get_parsed_text().substr(index)
	key_ok=key_ok and app.prompt_box.text.is_empty() and s in response
	if collapse:key_(KEY_ESCAPE)
	return response

func tool_(name_:String,args:Dictionary)->String:
	return chat("/工具 "+JSON.stringify({"name":name_,"arguments":args}))

func mag_(factor:float)->void:
	var e:=InputEventMagnifyGesture.new();e.position=physical(Vector2(390,220));e.factor=factor
	root.push_input(e,false)

func frame()->Image:
	for j in 2:await RenderingServer.frame_post_draw
	return app.viewport3d.get_texture().get_image()

const AUX_KMS := 149597870.7/(365.25*86400.0)
var nchecks:=0
func yes(key:String,ok:bool,value=null)->void:
	nchecks+=1
	check(ok,key,value)

func target_pos(id:int)->Vector3:return app.lab.bodies_visual[id].global_position
func value3(label:String,field:String,v:Array)->Dictionary:
	return {"tool":"modify_property","arguments":{"name":label,"property":field,"value":v}}
func batch(v:Array)->String:return chat("/批量修改 "+JSON.stringify({"edits":v}))

func indices_gap(threshold:float)->int:
	var m:Mesh=app.lab.trail_node.mesh
	if not m or m.get_surface_count()==0:return -1
	var arr:=m.surface_get_arrays(0)
	var v:PackedVector3Array=arr[Mesh.ARRAY_VERTEX]
	var ind:PackedInt32Array=arr[Mesh.ARRAY_INDEX]
	var gaps:=0
	for k in range(0,ind.size()-2,3):
		var p:Vector3=v[ind[k]]
		var q:Vector3=v[ind[k+1]]
		var c:Vector3=v[ind[k+2]]
		if maxf(p.distance_to(q),maxf(q.distance_to(c),c.distance_to(p)))>threshold:gaps+=1
	return gaps

func trails()->void:
	var l=app.lab
	chat("/总览");chat("/跳过")
	chat("/继续")
	for k in 15:app._physics_process(1.0/60.0)
	chat("/暂停")
	var id:=slot("火星");var other:=slot("木星")
	var orig:Array=app.sim.bodies.duplicate(true)
	var pre:PackedFloat64Array=l._solar_paths[id].duplicate()
	var others:PackedFloat64Array=l._solar_paths[other].duplicate()
	var reloc:Array=[4.8,0.14,-2.13]
	var v:Array=app.sim.bodies[id].v.duplicate()
	var ops:Array=[value3("火星","position",[2.18,0.31,-1.27]),value3("火星","velocity",v),value3("火星","position",reloc)]
	batch(ops)
	yes("batch teleport commits the last physical placement and keeps all actual history samples without appending any",app.sim.bodies[id].p==reloc and pre.size()>=15 and l._solar_paths[id]==pre and l._solar_paths[other]==others, [pre.size(),l._solar_paths[id].size()])
	chat("/撤销")
	yes("one undo restores physical state, both bodies' actual samples",orig==app.sim.bodies and l._solar_paths[id]==pre and l._solar_paths[other]==others)
	batch(ops)
	chat("/继续")
	for k in 6:app._physics_process(1.0/60.0)
	chat("/暂停");chat("/总览");chat("/跳过")
	var raw:PackedFloat64Array=l._solar_paths[id]
	var kept:bool=(raw.size()>=pre.size()+18 and raw.slice(0,pre.size())==pre)
	var jumps:=indices_gap(1.0)
	if l.get("_solar_path_starts")!=null:
		var flags:PackedByteArray=l._solar_path_starts[id]
		yes("only first genuine post-edit sample creates a new stroke",flags.size()==21 and flags.count(1)==2 and flags[0]==1 and flags[15]==1,flags)
	yes("resumed genuine samples retain pre-edit segment; native ribbon has no bridging triangles across AU jump",kept and jumps==0,[raw.size()/3,pre.size()/3,jumps])
	# True Option-drag path at close Earth; collect old raw samples, undo
	# in a single click (root coordinate transforms, not a synthetic moved signal).
	chat("/聚焦 地球");chat("/跳过")
	id=slot("地球")
	var predrag:PackedFloat64Array=l._solar_paths[id].duplicate()
	var initial_state:Array=app.sim.bodies.duplicate(true)
	var p:=px(id)
	button(p,true);motion(p+Vector2(14,2),p);motion(p+Vector2(37,5),p+Vector2(14,2));button(p+Vector2(37,5),false)
	var moved:bool=app.sim.bodies[id].p!=initial_state[id].p
	yes("real root Option drag accepted, old line retained and no false point while paused",moved and predrag.size()>0 and predrag==l._solar_paths[id],predrag.size()/3)
	chat("/撤销")
	yes("undo real drag restores UID, all scalar values and the existing sampled line",app.sim.bodies==initial_state and l._solar_paths[id]==predrag)

func speed_response(b:String,ref:String)->String:
	return chat("/速度矢量 "+b+" "+ref)

func projection(c:Camera3D,at:Vector3,vector:Vector3)->Vector2:
	var v:=vector.normalized()
	var z:float=-c.to_local(at).z
	return (c.unproject_position(at+v*z*0.001)-c.unproject_position(at)).normalized()

func line_pixels(a:Image,b:Image,start:Vector2,end:Vector2)->int:
	# A real colour change on the interior 60% of the specified line; no
	# success from a numeric readout, the starting halo or text elsewhere.
	var c:=0
	var u:=(end-start).normalized()
	var perp:=Vector2(-u.y,u.x)
	var points:={}
	for j in range(25,85):
		for d in range(-2,3):
			var k:=Vector2i((start.lerp(end,j/100.0)+perp*d).round())
			if k.x<0 or k.y<0 or k.x>=a.get_width() or k.y>=a.get_height() or k in points:continue
			points[k]=true
			var delta:=a.get_pixel(k.x,k.y)-b.get_pixel(k.x,k.y)
			if maxf(absf(delta.r),maxf(absf(delta.g),absf(delta.b)))>0.08:c+=1
	return c

func check_arrow(au:float)->void:
	var l=app.lab
	var id:=slot("审查星");var rid:=slot("参照星")
	var base:Array=[au,0.023,0.031]
	batch([value3("审查星","position",base),value3("审查星","velocity",[4.0,-2.0,3.0]),
		value3("参照星","position",[au,0.023,0.072]),value3("参照星","velocity",[1.0,2.0,3.0])])
	chat("/聚焦 审查星");chat("/跳过")
	# Dolly from the actual requested follow target; use a front-on
	# framing to compare screen direction independently to camera basis.
	l.azimuth=0;l.elevation=0;l.distance=0.0004010752273;l.update_camera()
	var c:Camera3D=l.camera
	var o=l.get("orbit_vector")
	if not is_instance_valid(o): yes("rendered vector module exists",false);return
	var start_state:Array=app.sim.bodies.duplicate(true)
	var nochange:int=app.undo_stack.size()
	var response:=speed_response("审查星","参照星")
	var expected:=projection(c,target_pos(id),Vector3(3.0,-4.0,0.0))
	var start:Vector2=o.start_px;var end:Vector2=o.end_px
	var d:=(end-start).normalized()
	var km:float=o.speed_kms
	yes("%sAU real bottom chat sets target and reference, km/s from live relative v; no physical writes"%au,
		"审查星" in response and "参照星" in response and "km/s" in response and absf(km-5.0*AUX_KMS)<1e-5 and start_state==app.sim.bodies and app.undo_stack.size()==nochange,[response,km])
	yes("%sAU actual visible arrow follows physical 3D projection"%au,o.is_visible_in_tree() and o.center_px.distance_to(px(id))<0.015 and d.dot(expected)>0.995 and start.distance_to(end)>8.0,[start,end,expected,d.dot(expected)])
	mag_(1.18)
	var z1:float=l.distance
	mag_(1.0/1.18)
	yes("%sAU root pinch keeps UID and reprojects without touching simulation"%au,l.focus_id==id and l.distance>z1 and (o.end_px-o.start_px).normalized().dot(expected)>0.995 and start_state==app.sim.bodies)
	var pixels_on:Image=await frame()
	chat("/速度矢量 关闭")
	var pixels_off:Image=await frame()
	var changed:=line_pixels(pixels_on,pixels_off,start,end)
	yes("%sAU opt-in actual framebuffer arrow, no permanent panel or line after turning off"%au,changed>=9 and not app.transcript.visible,[changed,pixels_on.get_size()])
	if au==30 and not work.is_empty():
		pixels_on.save_png(work.path_join("30au-on.png"));pixels_off.save_png(work.path_join("30au-off.png"))
	# Single named reference must anchor to the ordinary selected UID,
	# not whatever was once followed or an inferred primary star.
	var p:=px(id);button(p,true,false);button(p,false,false)
	var selected:=chat("/速度矢量 参照星")
	yes("single-name form uses actual clicked subject, only stated reference",l.selected_id==id and "审查星" in selected and "参照星" in selected and absf(o.speed_kms-5*AUX_KMS)<1e-5,[selected,l.selected_id,rid])
	# Equal velocities (nonzero in heliocentric frame) mean no fake arrow.
	batch([value3("审查星","velocity",[1.0,2.0,3.0])])
	var same:=speed_response("审查星","参照星")
	var zero_state:bool=not o.is_visible_in_tree() and o.speed_kms<1e-10 and "零" in o.reason
	var zero_on:Image=await frame()
	chat("/速度矢量 关闭")
	var zero_off:Image=await frame()
	yes("zero relative speed does not produce a transverse arrow",zero_state and not same.is_empty() and line_pixels(zero_on,zero_off,start,end)<4,[same])
	# Direction exactly away from the observer: magnitude real, no sideways arrow.
	batch([value3("审查星","velocity",[1.0,2.0,8.0])]);var behind:=speed_response("审查星","参照星")
	var magnitude:float=o.speed_kms
	var axial:bool=not o.is_visible_in_tree() and "视线" in o.reason
	var front_on:=await frame();chat("/速度矢量 关闭");var front_off:=await frame()
	yes("radial velocity stays measurable but no fabricated 2D direction",axial and absf(magnitude-5.0*AUX_KMS)<1e-5 and line_pixels(front_on,front_off,start,end)<4,[behind,magnitude])
func extra_edges()->void:
	var l=app.lab
	var o=l.orbit_vector
	var q:=slot("审查星");var r:=slot("参照星")
	# The physically measured acceleration difference is cross-checked by an
	# independent route: subtract the two-body-only forces from the actual
	# solver's full acceleration difference; do NOT call instrumentation.
	var a:=slot("月球");var b:=slot("地球")
	var sim=app.sim
	var all:Array=sim.accelerations()
	var small=S.new()
	small.reset("orbit")
	small.bodies=[sim.bodies[a].duplicate(true),sim.bodies[b].duplicate(true)]
	small.g_constant=sim.g_constant;small.softening=sim.softening
	var two:Array=small.accelerations()
	var norm:=0.0
	for k in 3:
		var u:float=(all[a][k]-all[b][k])-(two[0][k]-two[1][k])
		norm+=u*u
	norm=sqrt(norm)*149597870700.0/pow(365.25*86400,2)
	var now:Array=sim.bodies.duplicate(true);var history:int=app.undo_stack.size()
	var answer:=chat("/第三体引力 月球 地球")
	var re:=RegEx.new();re.compile("为 ([0-9.eE+\\-]+) m/s²")
	var match_=re.search(answer)
	var measured:float=match_.get_string(1).to_float() if match_ else -1.0
	yes("third-body chat value equals main solver minus isolated two-body solver, read-only",absf(measured-norm)<6e-11 and sim.bodies==now and app.undo_stack.size()==history,[answer,norm])
	# Numeric indices in the command resolve once to stable UID; deletion
	# of an earlier row must not retarget. Also test physical occlusion.
	var uid:=PackedInt64Array([sim.bodies[q].uid,sim.bodies[r].uid])
	chat("/速度矢量 #%d #%d"%[q,r]);chat("/移除 水星")
	yes("numeric selection stays on original UIDs after an unrelated catalogue index shifts",o.pair==uid and slot("审查星")==q-1 and slot("参照星")==r-1,[uid,o.pair])
	chat("/撤销")
	chat("/聚焦 审查星");chat("/跳过");l.azimuth=0;l.elevation=0;l.distance=0.0004010752273;l.update_camera()
	var base:Array=sim.bodies[q].p.duplicate();base[2]+=5500.0/149597870.7
	batch([value3("审查星","velocity",[4,-2,3]),value3("参照星","position",base)])
	speed_response("审查星","参照星")
	yes("foreground body on the real sightline hides the rear velocity arrow, preserves numeric readout",not o.visible and "遮挡" in o.reason and o.speed_kms>20.0,[o.reason,o.speed_kms])
	chat("/移除 参照星");yes("when reference is removed it never silently binds another body",o.pair==PackedInt64Array([-1,-1]) and not o.visible)
	# Deliberately prepare a legacy-compatible name collision in a private
	# synthetic save, not the user's data, then use normal /载入.
	chat("/保存 qa_names")
	var path:String=app.data_directory.path_join("experiments/qa_names.json")
	var data:Dictionary=app.Storage.read_experiment(path).data
	data.bodies[3].name="Old A";data.bodies[4].name="Old A"
	data.bodies[3].uid=4294967297;data.next_uid=4294967298;data.bodies[3].v=[2.718,-8.125,0.416]
	if app.Storage.write_json(path,data)==OK:
		chat("/载入 qa_names")
		var ambiguous:=chat("/速度矢量 Old A | 太阳")
		yes("ambiguous spaced names refuse, explicit list number works for the old save","重复" in ambiguous and o.pair==PackedInt64Array([-1,-1]),ambiguous)
		var chosen:=chat("/速度矢量 #3 | 太阳")
		yes("explicit numeric selection and | accept the intended old UID",o.pair==PackedInt64Array([app.sim.bodies[3].uid,app.sim.bodies[0].uid]) and "Old A" in chosen,chosen)

		var exact:=PackedInt64Array([4294967297,1])
		var published:=chat("/速度矢量 #3 | 地球")
		var live:float=S.distance64(app.sim.bodies[3].v,app.sim.bodies[1].v)*AUX_KMS
		yes("legal 4294967297 UID and existing UID 1 remain distinct in show-speed (not self relative)",o.pair==exact and live>1 and absf(live-o.speed_kms)<1e-7 and "Old A 相对 地球" in published,[o.pair,live,o.speed_kms,published])
		chat("/移除 太阳")
		yes("large UID survives shifted body indices after removing Sun; public speed does not alias Earth",o.pair==exact and app.sim.bodies[2].uid==4294967297 and app.sim.bodies[0].uid==1 and absf(o.speed_kms-live)<1e-7,[o.pair,o.speed_kms])
func run()->void:
	if DisplayServer.get_name()=="headless" or RenderingServer.get_current_rendering_method()!="forward_plus" or not Array(OS.get_cmdline_user_args()).any(func(a):return a.begins_with("--data-dir=")):
		push_error("Use a native Forward+ window and a disposable --data-dir for this GUI fixture.")
		quit(2)
		return
	if not work.is_empty(): DirAccess.make_dir_recursive_absolute(work)
	app=load("res://main.tscn").instantiate();root.add_child(app);app.set_physics_process(false)
	await process_frame
	app.set_process(false);app.lab.set_process(false)
	chat("/暂停");chat("/跳过")
	trails()
	var l=app.lab
	if not is_instance_valid(l.get("orbit_vector")):
		yes("baseline lacks opt-in arrow",false);print("GUI TRACE BASELINE ",misses);quit(1);return
	tool_("spawn_object",{"name":"审查星","kind":"moon","mass":0.000001,"radius_km":120.0,"position":[1.0,0.023,0.031],"velocity":[4,-2,3]})
	tool_("spawn_object",{"name":"参照星","kind":"moon","mass":0.000001,"radius_km":35.0,"position":[1.0,0.023,0.072],"velocity":[1,2,3]})
	var hint:=chat("/速度矢量")
	yes("no-reference bare form prints usage rather than guessing","/" in hint and "参照" in hint,hint)
	for au:float in [1.0,30.0]:await check_arrow(au)
	speed_response("审查星","参照星")
	chat("/保存 velread");chat("/实验 太阳系");chat("/载入 velread")
	var restored:=slot("审查星")
	yes("actual save/reload retains edited position/velocity but no path across a missing history",
		restored>=0 and app.sim.bodies[restored].v==[1.0,2.0,8.0] and l._solar_paths[restored].size()==0 and l.orbit_vector.pair==PackedInt64Array([-1,-1]) and not l.orbit_vector.visible)
	extra_edges()
	yes("all commands traversed native composer and no API/keys/other panels were needed",key_ok and not app.ai.busy and app.settings_form==null)
	print("OPT-IN GUI ",nchecks-misses,"/",nchecks)
	quit(1 if misses else 0)
