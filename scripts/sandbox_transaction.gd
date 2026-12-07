extends RefCounted
## Counterfactuals, not predictions of today's ephemerides. Only the caller's
## explicit confirmation handler may install edited_snapshot (at the ORIGINAL epoch).
const S = preload("res://scripts/simulation.gd")
const R = preload("res://scripts/tool_router.gd")
const ALLOWED := ["modify_property","spawn_object","remove_object","configure_system"]
const MAX_EDITS := 8
const INTERVALS := 120
const PAIR_LIMIT := 480000 # per branch (both branches have independent identical allowances)
const WALL_MS := 1500 # per branch; partial results carry their own real end time
const YEAR := 365.25

# Adapter has no UI, disk, network, clock or live reference. Delegate actual
# bounds/coupled mass-radius policy/UID handling to the real allowlisted router.
class IsolatedApp extends RefCounted:
	var sim
	var solar_only := true
	var placement_draft := {}
	var transaction_draft := {}
	func drag_checkpoint_already_taken() -> bool: return true
	func refresh_celestial_after_edit() -> void: pass
	func commit_undo(_entry) -> void: pass

static func _copy(state: Dictionary, softening: float):
	var twin := S.new()
	twin.restore(state)
	twin.softening = softening
	return twin

static func is_current(live, draft: Dictionary) -> bool:
	return live != null and draft.has("base_snapshot") and draft.get("topology_before",-1)==live.topology_revision and draft.get("softening_before",-1.0)==live.softening and draft.base_snapshot==live.snapshot()

static func _uid(bodies: Array, label: String) -> int:
	var i := R.lookup_name(bodies,label)
	return int(bodies[i].uid) if i >= 0 else -1

static func _coord(bodies: Array, who: int, ref_uid: int) -> Array:
	var i := R.solar_index(bodies,{"uid":who})
	var j := R.solar_index(bodies,{"uid":ref_uid}) if ref_uid>=0 else -1
	if i<0 or (ref_uid>=0 and j<0): return []
	var pos: Array = bodies[i].p.duplicate()
	if j>=0:
		for k in 3: pos[k] -= bodies[j].p[k]
	return pos

static func _run(snapshot: Dictionary, soft: float, who: int, ref_uid: int, days: float, budget: int) -> Dictionary:
	var twin = _copy(snapshot,soft)
	var start: float = twin.time
	var path: Array = []
	var times: Array = []
	var initial := _coord(twin.bodies,who,ref_uid)
	var current := initial
	var pairs := 0
	var reason := ""
	var elapsed := 0.0
	var deadline := Time.get_ticks_msec()+WALL_MS
	if initial.is_empty():
		reason = "此分支起始时没有对应的目标或参考天体；无轨迹。"
	else:
		path.append(initial)
		times.append(0.0)
		for n in range(1,INTERVALS+1):
			var end := start+(days/YEAR)*n/INTERVALS
			while end-float(twin.time)>1e-13:
				if Time.get_ticks_msec()>=deadline or pairs>=budget:
					reason="达到实际时间或天体对预算。"
					break
				var old: float = twin.time
				twin.orbit_work_limit=S.LIMIT_STEPS
				twin.orbit_pair_limit=budget-pairs
				twin.step(minf(0.002,end-old))
				pairs+=int(twin.last_orbit_pairs)
				if not twin.step_issue.is_empty() or twin.time<=old:
					reason=twin.step_issue if not twin.step_issue.is_empty() else "时间未推进。"
					break
			current=_coord(twin.bodies,who,ref_uid)
			elapsed=(float(twin.time)-start)*YEAR
			if current.is_empty():
				reason="目标或参考天体在积分中消失；轨迹止于最后有效采样。"
				break
			if elapsed>float(times.back()):
				times.append(elapsed)
				path.append(current)
			if not reason.is_empty(): break
	var done := reason.is_empty() and absf(elapsed-days)<maxf(1e-8,days*1e-8)
	var metrics := {"complete":done,"requested_days":days,"elapsed_days":elapsed,"start_year":start,"end_year":twin.time,"last_sample_days":times.back() if not times.is_empty() else null,"pair_work":pairs,"stop_reason":reason,"start_distance_au":S.distance64(initial,[0,0,0]) if not initial.is_empty() else null,"end_distance_au":S.distance64(current,[0,0,0]) if not current.is_empty() else null,"sample_count":path.size()}
	return {"path":path,"times":times,"metrics":metrics}

# Show the operation ledger before asking for confirmation; a comparison alone
# must not conceal an unrelated removal or a change to another body's state.
static func _describe_edit(item: Dictionary, receipt: Dictionary) -> String:
	var a: Dictionary=item.arguments
	match item.tool:
		"spawn_object":
			var b: Dictionary=receipt.object
			return "新增 %s（%s，%s 太阳质量，半径 %s km；位置 %s AU，速度 %s AU/年）" % [b.name,b.kind,str(b.mass_solar),str(b.radius_km),str(b.position_au),str(b.velocity_au_yr)]
		"remove_object": return "移除 %s（uid %s）" % [receipt.name,str(receipt.uid)]
		"configure_system": return "引力常数 G → %s（AU³ / 太阳质量 / 年²）" % str(a.value)
		"modify_property":
			var left: Dictionary=receipt.before
			var right: Dictionary=receipt.after
			match receipt.property:
				"mass": return "%s 质量 %s → %s 太阳质量" % [right.name,str(left.mass_solar),str(right.mass_solar)]
				"position": return "%s 位置 %s → %s AU" % [right.name,str(left.position_au),str(right.position_au)]
				"velocity": return "%s 速度 %s → %s AU/年" % [right.name,str(left.velocity_au_yr),str(right.velocity_au_yr)]
				_: return "%s 半径 %s → %s km；%s，质量 %s → %s 太阳质量" % [right.name,str(left.radius_km),str(right.radius_km),"保持密度" if receipt.mass_policy=="constant_density" else "保持质量",str(left.mass_solar),str(right.mass_solar)]
	return ""

static func build(live, args: Dictionary, branch_budget: int = PAIR_LIMIT) -> Dictionary:
	if live==null or live.mode!="orbit": return R.fail("事务预演只适用于太阳系。")
	for key in args:
		if key not in ["edits","target_name","reference_name","duration_days"]: return R.fail("不支持的预演参数："+str(key))
	var edits = args.get("edits",null)
	if not edits is Array or edits.size()<1 or edits.size()>MAX_EDITS:
		return R.fail("请提供 1–8 个顺序执行的编辑。")
	var days = args.get("duration_days",30.0)
	if not R.number(days,0.001,YEAR): return R.fail("预演时长须为 0.001–365.25 模拟天；不会擅自截短。")
	for key in ["target_name","reference_name"]:
		if args.has(key) and not R.usable_name(args[key]): return R.fail("指定的天体名称无效。")
	var frozen: Dictionary=live.snapshot()
	var shadow:=IsolatedApp.new()
	shadow.sim=_copy(frozen,live.softening)
	var router:=R.new(shadow)
	var receipts: Array=[]
	var descriptions: Array=[]
	for i in edits.size():
		var item=edits[i]
		if not item is Dictionary or item.size()!=2 or not item.get("tool") in ALLOWED or not item.get("arguments") is Dictionary:
			return R.fail("第 %d 步不是支持的场景编辑；整组未应用。" % (i+1))
		var result:=router.execute(item.tool,item.arguments)
		if not result.get("ok",false):
			return R.fail("第 %d 步无效：%s。整组未应用。" % [i+1,result.get("error","未知原因")])
		receipts.append(result)
		descriptions.append(_describe_edit(item,result))
	var edited: Dictionary=shadow.sim.snapshot()
	if edited==frozen: return R.fail("没有场景变化，无需提交。")
	var target: String=args.get("target_name","地球" if _uid(live.bodies,"地球")>=0 else live.bodies[0].name)
	var reference: String=args.get("reference_name","")
	if reference!="" and target.nocasecmp_to(reference)==0: return R.fail("参考天体不能是目标本身。")
	for label in [target,reference]:
		if label!="" and (R.lookup_name(live.bodies,label)==-2 or R.lookup_name(edited.bodies,label)==-2): return R.fail("天体名称不唯一："+label)
	var target_a:=_uid(live.bodies,target)
	var target_b:=_uid(edited.bodies,target)
	var ref_a:=_uid(live.bodies,reference)
	var ref_b:=_uid(edited.bodies,reference)
	if mini(target_a,target_b)>=0 and target_a!=target_b: return R.fail("同名但稳定编号不同，不能当作同一天体作对照。")
	if maxi(target_a,target_b)<0: return R.fail("两个分支都没有唯一目标："+target)
	if reference!="" and (maxi(ref_a,ref_b)<0 or (mini(ref_a,ref_b)>=0 and ref_a!=ref_b)): return R.fail("参考天体不唯一、不存在或已被同名替换。")
	var target_uid := maxi(target_a,target_b)
	var ref_uid := maxi(ref_a,ref_b)
	var origin: Array=[0.0,0.0,0.0]
	if ref_uid>=0:
		var list: Array=frozen.bodies if ref_a>=0 else edited.bodies
		origin=list[R.solar_index(list,{"uid":ref_uid})].p.duplicate()
	var a:=_run(frozen,live.softening,target_uid,ref_uid,days,clampi(branch_budget,0,PAIR_LIMIT))
	var b:=_run(edited,live.softening,target_uid,ref_uid,days,clampi(branch_budget,0,PAIR_LIMIT))
	var m1: Dictionary=a.metrics
	var m2: Dictionary=b.metrics
	var rel:=reference if reference!="" else "惯性原点"
	var summary:="只在副本中预演 %d 个编辑，%s 相对%s；请求 %.3f 天。" % [edits.size(),target,rel,days]
	for i in descriptions.size(): summary+="\n%d. %s" % [i+1,descriptions[i]]
	for pair in [["原场景",m1],["改动后",m2]]:
		var m: Dictionary=pair[1]
		summary+="\n%s：实算 %.3f 天%s。" % [pair[0],m.elapsed_days,"，末距 %.6f AU" % m.end_distance_au if m.end_distance_au!=null else ""]
		if not m.complete: summary+=" "+m.stop_reason
	var same_end: bool = m1.complete and m2.complete and not a.path.is_empty() and not b.path.is_empty()
	var divergence = S.distance64(a.path.back(),b.path.back()) if same_end else null
	if same_end: summary+="\n同一终点时刻，两条轨迹的相对位置相差 %.6f AU。" % divergence
	var pub:={"ok":true,"edits_count":edits.size(),"target_name":target,"target_uid":target_uid,"reference_name":reference,"reference_uid":ref_uid,"requested_days":days,"before":m1,"after":m2,"complete":same_end,"end_divergence_au":divergence,"summary":summary,"operations":receipts,"edit_summaries":descriptions}
	return {"ok":true,"base_snapshot":frozen,"edited_snapshot":edited,"softening_before":live.softening,"topology_before":live.topology_revision,"edits":edits.duplicate(true),"summary":summary,"origin":origin,"frames":"relative" if reference!="" else "inertial","before_path":a.path,"after_path":b.path,"before_times_days":a.times,"after_times_days":b.times,"public":pub,"complete":same_end}
