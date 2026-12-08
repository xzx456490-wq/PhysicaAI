extends SceneTree
const S=preload("res://scripts/simulation.gd")
const Tx=preload("res://scripts/sandbox_transaction.gd")
var fails:=0
func check(label:String, ok:bool, detail=null):
	print(("PASS " if ok else "FAIL ")+label," ",JSON.stringify(detail))
	if not ok: fails+=1
func edit(tool:String,args:Dictionary) -> Dictionary: return {"tool":tool,"arguments":args}
func _initialize():
	var sim:=S.new()
	sim.reset("orbit")
	var before:=sim.snapshot()
	var e1:=edit("modify_property",{"name":"太阳","property":"volume_factor","value":0.1})
	var args:={"edits":[e1],"target_name":"地球","reference_name":"太阳","duration_days":365.25}
	var preview:=Tx.build(sim,args)
	check("year forecast built",preview.ok,preview.get("error"))
	if not preview.ok: quit(1); return
	check("live snapshot and topology untouched",sim.snapshot()==before and Tx.is_current(sim,preview))
	var pub: Dictionary=preview.public
	var full_year: bool = pub.complete and absf(pub.before.elapsed_days-365.25)<1e-7 and absf(pub.after.elapsed_days-365.25)<1e-7
	check("both branches cover full requested year",full_year,pub.summary)
	if not full_year:
		# An exhausted budget returns a valid partial result, but there is no
		# comparable endpoint. Quit here instead of comparing a number to Nil.
		quit(1)
		return
	var before_end = pub.before.get("end_distance_au")
	var after_end = pub.after.get("end_distance_au")
	var divergence = pub.get("end_divergence_au")
	var has_endpoints: bool = (before_end is float or before_end is int) and (after_end is float or after_end is int) and (divergence is float or divergence is int)
	check("shrinking Sun alters gravity and Earth trajectory",has_endpoints and before_end<1.03 and after_end>4.0 and divergence>1,
		divergence if has_endpoints else {"before_end_distance_au":before_end,"after_end_distance_au":after_end,"end_divergence_au":divergence})
	if not has_endpoints:
		quit(1)
		return
	check("all samples are actual paired initial-relative tracks",preview.before_path.size()==121 and preview.after_path.size()==121 and preview.before_path[0]==preview.after_path[0] and preview.before_times_days[0]==0 and absf(preview.after_times_days[-1]-365.25)<1e-7)
	check("atomic commit candidate is edited epoch, not forecast endpoint",preview.edited_snapshot.time==before.time and absf(preview.edited_snapshot.bodies[0].m-0.1)<1e-12 and absf(preview.edited_snapshot.bodies[0].physical_radius/before.bodies[0].physical_radius-pow(0.1,1.0/3.0))<1e-12)
	# Independent integration step schedule for the edited Earth–Sun separation.
	var control:=S.new()
	control.restore(preview.edited_snapshot)
	for i in 1000: control.step(0.001)
	check("edited year agrees with independent sampling schedule",absf(S.distance64(control.bodies[0].p,control.bodies[1].p)-pub.after.end_distance_au)<0.003)
	var many:={"edits":[edit("spawn_object",{"name":"新星","kind":"star","position":[0,3,2],"velocity":[0,0,0]}),edit("modify_property",{"name":"新星","property":"velocity","value":[0,0.2,0]}),edit("remove_object",{"name":"水星"}),edit("configure_system",{"property":"g_constant","value":30.0})],"target_name":"新星","duration_days":0.1}
	var q:=Tx.build(sim,many)
	check("ordered create/edit/remove/system edits; missing before target not invented",q.ok and q.before_path.is_empty() and q.after_path.size()>2 and q.edited_snapshot.g_constant==30 and q.edited_snapshot.bodies.back().v==[0,0.2,0] and sim.snapshot()==before)
	check("every change disclosed in confirm ledger",q.ok and q.public.edit_summaries.size()==4 and "移除 水星" in q.summary and "引力常数" in q.summary)
	var bad_base:=many.duplicate(true)
	bad_base.edits.append(edit("modify_property",{"name":"新星","property":"mass","value":-2}))
	var bad:=Tx.build(sim,bad_base)
	check("late invalid step rolls back all; UID/energy/time identical",not bad.ok and "5" in bad.error and sim.snapshot()==before)
	check("forbidden tool rejected before any live IO",not Tx.build(sim,{"edits":[edit("generate_report",{})]}).ok)
	check("unknown edit key and oversized request rejected",not Tx.build(sim,{"edits":[edit("remove_object",{"name":"地球","unvalidated":true})]}).ok and not Tx.build(sim,{"edits":[e1],"duration_days":400}).ok)
	var partial:=Tx.build(sim,args,5)
	check("bounded work reports actual horizon and no fake year-end difference",partial.ok and not partial.complete and partial.public.end_divergence_au==null and partial.public.before.elapsed_days<365.25 and partial.public.after.elapsed_days<365.25)
	sim.softening*=2.0
	check("unserialized softening change invalidates draft",not Tx.is_current(sim,preview))
	sim.softening=preview.softening_before
	sim.step(1e-5)
	check("later integration invalidates draft",not Tx.is_current(sim,preview))
	quit(1 if fails else 0)
