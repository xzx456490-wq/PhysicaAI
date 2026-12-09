extends RefCounted
## Collision facts are sampled from the live model at contact, not the camera or particle FX.
## Units: AU, Julian years, solar masses. Time zero is the experiment epoch.
const AU_YEAR_KMS := 149597870.7 / (365.25 * 86400.0)
const FRAME_LIMIT := 8

static func delta(a: Array,b: Array) -> Array:
	return [a[0]-b[0],a[1]-b[1],a[2]-b[2]]
static func norm2(v: Array) -> float:
	return v[0]*v[0]+v[1]*v[1]+v[2]*v[2]
static func cross3(a: Array,b: Array) -> Array:
	return [a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0]]

# Kepler elements describe the instantaneous unsoftened two-body equivalent.
# They are not long-term N-body predictions; reject near-softening-scale separations.
static func elements(target: Dictionary, reference: Dictionary, g: float, soft: float) -> Dictionary:
	var dr := delta(target.p,reference.p)
	var dv := delta(target.v,reference.v)
	var r := sqrt(norm2(dr))
	var mu := g*(float(target.m)+float(reference.m))
	if r <= maxf(1e-15,10.0*soft) or mu<=0.0:
		return {"ok":false,"reason":"参考距离过小或引力参数无效"}
	var h := cross3(dr,dv)
	var vxh := cross3(dv,h)
	var evec := [vxh[0]/mu-dr[0]/r,vxh[1]/mu-dr[1]/r,vxh[2]/mu-dr[2]/r]
	var energy := 0.5*norm2(dv)-mu/r
	var result := {"ok":true,"eccentricity":sqrt(norm2(evec)),"distance_au":r,"speed_au_yr":sqrt(norm2(dv))}
	# A parabola does not have finite semimajor axis.
	if absf(energy)>1e-10*mu/r: result["a_au"]=-0.5*mu/energy
	if not _orbit_ok(result): return {"ok":false,"reason":"超出轨道量的有限数值范围"}
	return result

static func before_contact(bodies:Array,a:Dictionary,b:Dictionary,g:float,soft:float) -> Dictionary:
	var central: bool = a.get("kind") in ["star","black_hole"]
	var witness := {}
	var strongest := -1.0
	for c in bodies:
		if c.uid==a.uid or c.uid==b.uid: continue
		# A reference smaller than either planet is not a meaningful primary.
		# For a central impact, use the nearest strongly attracted external observer.
		if not central and c.m < maxf(float(a.m),float(b.m)): continue
		var d2 := norm2(delta(c.p,a.p))
		if d2<=0.0: continue
		var score := (float(a.m) if central else float(c.m))/d2
		if score>strongest:
			strongest=score
			witness=c
	var result := {"mass_a_before":float(a.m),"mass_b_before":float(b.m),"v_before":a.v.duplicate(),"central":central}
	if witness.is_empty():
		result["reason"]="无合适的外部参考天体"
	else:
		result["witness_uid"]=int(witness.uid)
		result["target_name"]=str(witness.name) if central else str(a.name)
		result["reference_name"]=str(a.name) if central else str(witness.name)
		result["before_orbit"]=elements(witness,a,g,soft) if central else elements(a,witness,g,soft)
	return result

static func after_contact(tele:Dictionary,bodies:Array,a:Dictionary,g:float,soft:float) -> Dictionary:
	tele["retained_mass"]=float(a.m)
	tele["retained_delta_v_kms"]=sqrt(norm2(delta(a.v,tele.v_before)))*AU_YEAR_KMS
	tele.erase("v_before")
	if tele.has("witness_uid"):
		for c in bodies:
			if int(c.uid)==int(tele.witness_uid):
				tele["after_orbit"]=elements(c,a,g,soft) if tele.central else elements(a,c,g,soft)
				break
	return tele

static func frame(sim,id:int,side:String) -> Dictionary:
	if side not in ["before","after"]: return {"ok":false,"error":"回看方向必须是 before 或 after。"}
	for item in sim.collision_frames:
		if int(item.id)==id:
			return {"ok":true,"state":item[side].duplicate(true),"softening":float(item.softening),"event_id":id,"side":side}
	return {"ok":false,"error":"没有该事件的碰撞瞬间快照：仅保留本次现场最近 %d 次；读取旧存档不会编造历史画面。"%FRAME_LIMIT}

static func fmt(v) -> String:
	if typeof(v) not in [TYPE_FLOAT,TYPE_INT] or not is_finite(float(v)): return "未记录"
	return String.num_scientific(float(v)) if absf(float(v))<0.001 and float(v)!=0.0 else String.num(float(v),5)

static func describe(sim,event_id:int=0) -> String:
	if sim.events.is_empty(): return "当前没有实算碰撞事件。"
	if event_id==0:
		var lines:=PackedStringArray(["最近的实算碰撞（从实验开始计时）"])
		for e in sim.events.slice(maxi(0,sim.events.size()-12)):
			var tag:String={"capture":"捕获","fragment":"碎裂","merge":"合并"}.get(e.type,"接触")
			if e.get("cause")=="display_disc_contact":tag="显示圆盘贴合合并"
			if e.type=="surface_transit":
				lines.append("#%d  %s 天｜%s 接触 %s 的物理表面，未吞入"%[int(e.event_id),fmt(float(e.time)*365.25),e.source_name,e.survivor])
				continue
			if e.get("cause")=="tidal_disruption":
				lines.append("#%d  %s 天｜%s 受 %s 潮汐解体，未计入吞并"%[int(e.event_id),fmt(float(e.time)*365.25),e.removed,e.source_name])
				continue
			var parents:Array=e.get("parent_event_ids",[])
			var speed := fmt(float(e.impact_speed)*AU_YEAR_KMS)+" km/s" if e.has("impact_speed") else "未记录"
			lines.append("#%d  %s 天｜%s 与 %s：%s｜%s%s"%[int(e.event_id),fmt(float(e.time)*365.25),e.survivor,e.removed,tag,speed,"｜来自 "+str(parents) if not parents.is_empty() else ""])
		lines.append("输入 /碰撞详情 编号 查看质量、轨道和来源；/回看 编号 前 或 后 查看本次现场快照。")
		return "\n".join(lines)
	for e in sim.events:
		if int(e.event_id)!=event_id: continue
		if e.type=="surface_transit":
			return "物理表面接触 #%d｜%s 与 %s｜实测中心距 %s AU，目标半径 %s AU，黑洞视界 %s AU。此次接触本身未吞入、未转移质量；未求解流体动力学。"%[event_id,e.source_name,e.survivor,fmt(e.separation_au),fmt(e.target_radius_au),fmt(e.horizon_au)]
		if e.get("cause")=="tidal_disruption":
			return "潮汐解体 #%d｜%s 受 %s 潮汐作用｜%s 模拟天。\n实测中心距 %s AU；牛顿潮汐阈值 %s AU；视界 %s AU。\n原体 %s M☉ 分为两个继续积分的质量团。此事件未给黑洞增加质量；不代表完整流体模拟或预测吸积份额。"%[event_id,e.removed,e.source_name,fmt(float(e.time)*365.25),fmt(e.separation_au),fmt(e.tidal_radius_au),fmt(e.horizon_au),fmt(e.mass_after)]
		var speed := fmt(float(e.impact_speed)*AU_YEAR_KMS)+" km/s" if e.has("impact_speed") else "未记录"
		var lines:=PackedStringArray(["碰撞 #%d｜%s 与 %s｜%s 模拟天｜接触相对速度 %s"%[event_id,e.survivor,e.removed,fmt(float(e.time)*365.25),speed]])
		if e.get("cause")=="display_disc_contact":lines[0]="显示圆盘贴合 #%d｜%s 与 %s｜%s 模拟天｜相对速度 %s；不表示真实物理表面接触。"%[event_id,e.survivor,e.removed,fmt(float(e.time)*365.25),speed]
		var parents:Array=e.get("parent_event_ids",[])
		lines.append("前序碰撞："+str(parents) if not parents.is_empty() else ("无前序事件" if e.has("parent_event_ids") else "前序事件未记录"))
		lines.append("碰后产物总质量："+fmt(e.mass_after)+" M☉")
		var t=e.get("measurement")
		if not t is Dictionary:
			lines.append("旧记录没有逐体质量和撞前/后轨道采样。")
			return "\n".join(lines)
		lines.append("撞前 %s + %s M☉；保留 UID 的产物 %s M☉，其速度矢量变化量 %s km/s。"%[fmt(t.get("mass_a_before")),fmt(t.get("mass_b_before")),fmt(t.get("retained_mass")),fmt(t.get("retained_delta_v_kms"))])
		var x=t.get("before_orbit")
		var y=t.get("after_orbit")
		if x is Dictionary and y is Dictionary and x.get("ok")==true and y.get("ok")==true:
			var ax:=fmt(x.a_au) if x.has("a_au") else "近抛物线，未定义"
			var ay:=fmt(y.a_au) if y.has("a_au") else "近抛物线，未定义"
			lines.append("%s 相对 %s 的瞬时二体近似：半长轴 %s → %s AU；离心率 %s → %s。不是未来轨道预测。"%[str(t.get("target_name","?")),str(t.get("reference_name","?")),ax,ay,fmt(x.get("eccentricity")),fmt(y.get("eccentricity"))])
		else: lines.append("瞬时二体轨道未定义："+str(t.get("reason","所选参考距离太小或记录不完整"))+"。")
		return "\n".join(lines)
	return "找不到碰撞 #%d；最多保留最近 64 条事件。"%event_id

static func _finite(v) -> bool:
	return typeof(v) in [TYPE_FLOAT,TYPE_INT] and is_finite(float(v))

static func _orbit_ok(o) -> bool:
	if not o is Dictionary or not o.get("ok") is bool: return false
	if not o.ok: return o.get("reason") is String and o.reason.length() <= 125
	for key in ["eccentricity","distance_au","speed_au_yr"]:
		if not _finite(o.get(key)) or o[key] < 0: return false
	return o.distance_au > 0 and (not o.has("a_au") or (_finite(o.a_au) and o.a_au != 0.0))

# Optional for schema-one legacy saves; present observation fields must be coherent.
static func measurement_ok(event: Dictionary) -> bool:
	if not event.has("measurement"): return true
	var t=event.measurement
	if not t is Dictionary or not t.get("central") is bool: return false
	for key in ["mass_a_before","mass_b_before","retained_mass"]:
		if not _finite(t.get(key)) or t[key]<=0.0: return false
	var total:float=event.mass_after
	var eps:=maxf(total*1e-8,1e-300)
	if absf(t.mass_a_before+t.mass_b_before-total)>eps or t.retained_mass>total+eps: return false
	if event.type!="fragment" and absf(t.retained_mass-total)>eps: return false
	if event.type=="fragment" and event.get("fragment_details") is Array:
		for piece in event.fragment_details:
			if not piece is Dictionary or not _finite(piece.get("mass_solar")) or not _finite(piece.get("uid")): return false
			if int(piece.uid)==int(event.survivor_uid) and absf(piece.mass_solar-t.retained_mass)>eps: return false
	if not _finite(t.get("retained_delta_v_kms")) or t.retained_delta_v_kms<0.0: return false
	if not t.has("witness_uid"):
		return t.get("reason") is String and t.reason.length()<=125 and not t.has("before_orbit") and not t.has("after_orbit")
	if not _finite(t.witness_uid) or t.witness_uid<0 or t.witness_uid>1e12 or floor(t.witness_uid)!=t.witness_uid: return false
	if int(t.witness_uid) in [int(event.survivor_uid),int(event.removed_uid)]: return false
	for key in ["target_name","reference_name"]:
		if not t.get(key) is String or t[key].length()>100: return false
	return _orbit_ok(t.get("before_orbit")) and _orbit_ok(t.get("after_orbit"))
