extends RefCounted
const Simulation = preload("res://scripts/simulation.gd")
const Router = preload("res://scripts/tool_router.gd")

static func write_json(path: String, data: Dictionary) -> Error:
	var file = FileAccess.open(path + ".tmp", FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(exponent_for_small_numbers(JSON.stringify(data, "\t", true, true)))
	file.flush()
	file.close()
	return DirAccess.rename_absolute(path + ".tmp", path)

# Godot 4.5 writes some tiny scalars in fixed notation, then its own parser
# retains only the first ~17 decimal places. Scientific notation retains the
# actual significand. Rewrite number tokens outside JSON strings only.
static func exponent_for_small_numbers(document: String) -> String:
	var chunks := PackedStringArray()
	var inside := false
	var escaped := false
	var begin := 0
	var i := 0
	while i < document.length():
		var ch := document.unicode_at(i)
		if inside:
			if escaped: escaped = false
			elif ch == 92: escaped = true # backslash
			elif ch == 34: inside = false
		elif ch == 34:
			inside = true
		elif ch == 48 and i + 2 < document.length() and document.unicode_at(i + 1) == 46:
			var before := document.unicode_at(i - 1) if i > 0 else 32
			if not (before >= 48 and before <= 57):
				var first := i + 2
				while first < document.length() and document.unicode_at(first) == 48: first += 1
				if first >= i + 9 and first < document.length() and document.unicode_at(first) >= 49 and document.unicode_at(first) <= 57:
					var tail := first + 1
					while tail < document.length() and document.unicode_at(tail) >= 48 and document.unicode_at(tail) <= 57: tail += 1
					if tail == document.length() or document.unicode_at(tail) not in [69, 101]:
						chunks.append(document.substr(begin, i - begin))
						chunks.append(document.substr(first, 1))
						if tail > first + 1: chunks.append("." + document.substr(first + 1, tail - first - 1))
						chunks.append("e-" + str(first - i - 1))
						begin = tail
						i = tail
						continue
		i += 1
	if begin == 0: return document
	chunks.append(document.substr(begin))
	return "".join(chunks)

static func read_experiment(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return Router.fail("文件不存在")
	var file = FileAccess.open(path, FileAccess.READ)
	if file == null:
		return Router.fail("无法读取存档")
	var length: int = file.get_length()
	file.close()
	if length > 4 * 1024 * 1024:
		return Router.fail("存档上限4MB")
	var parsed = Router.parse_json(FileAccess.get_file_as_string(path))
	var error: String = validate(parsed)
	if not error.is_empty():
		return Router.fail(error)
	return {"ok": true, "data": parsed}

static func validate(d) -> String:
	if not d is Dictionary:
		return "存档必须是JSON对象"
	for key in ["schema", "mode", "time", "gravity", "g_constant", "sigma", "rho", "beta", "bodies", "chaos", "pendulum", "initial_energy", "baseline_energy", "baseline_time", "rigid_state", "history", "samples", "paused", "time_scale"]:
		if not d.has(key):
			return "存档缺少字段: " + key
	if d.schema != 1 or not d.mode is String or not d.mode in Simulation.MODES:
		return "存档版本/实验类型无效"
	var ranges = {"time": [0, 1e9], "baseline_time": [0, 1e9], "gravity": [0, 30], "g_constant": [0.01, 100], "sigma": [0.1, 30], "rho": [1, 60], "beta": [0.1, 8], "time_scale": [0.1, 4], "samples": [0, 1e12], "initial_energy": [-1e20, 1e20], "baseline_energy": [-1e20, 1e20]}
	if d.mode == "orbit":
		ranges.initial_energy = [-1e80, 1e80]
		ranges.baseline_energy = [-1e80, 1e80]
	for key in ranges:
		if not Router.number(d[key], ranges[key][0], ranges[key][1]):
			return "存档数值超限: " + key
	if not d.paused is bool or not d.bodies is Array or d.bodies.size() > 64 or not d.rigid_state is Array or d.rigid_state.size() > 128:
		return "存档对象数量/暂停标志无效"
	if d.mode in ["orbit", "three_body"] and d.bodies.is_empty():
		return "天体存档不能为空"
	if not d.get("collision_mode", "merge") in ["merge", "ignore"] or not d.get("step_issue", "") is String or d.get("step_issue", "").length() > 512:
		return "碰撞或积分状态无效"
	for key in ["next_uid", "next_event"]:
		if d.has(key) and (not Router.number(d[key], 0 if key == "next_uid" else 1, 2e12) or d[key] != floor(d[key])):
			return "存档标识计数无效"
	var seen := {}
	for b in d.bodies:
		if not b is Dictionary or not b.get("name") is String or b.name.length() > 100 or not Router.number(b.get("m"), 1e-300 if d.mode == "orbit" else 1e-9, 1e15 if d.mode == "orbit" else 100.0) or not Router.number(b.get("radius"), 1e-4 if d.mode == "orbit" else 0.02, 10.0 if d.mode == "orbit" else 2.0) or not Router.vector_ok(b.get("p"), 1e9) or not Router.vector_ok(b.get("v"), 1e9):
			return "天体数据无效"
		if b.has("uid"):
			if not Router.number(b.uid, 0, 1e12) or b.uid != floor(b.uid) or seen.has(int(b.uid)):
				return "天体唯一标识重复或无效"
			seen[int(b.uid)] = true
		if b.has("kind") and not b.kind in Simulation.KINDS:
			return "天体类别无效"
		# A moon may outlive its removed parent. Only the stable identifier, not
		# current parent membership, is required; schema-1 archives may omit it.
		if b.has("parent_uid") and (b.get("kind")!="moon" or not integer_in(b.parent_uid,0,MAX_SAVED_ID) or (b.has("uid") and int(b.uid)==int(b.parent_uid))):
			return "卫星母体标识无效"
		if b.has("physical_radius") and not Router.number(b.physical_radius, 0, 1e9):
			return "物理半径无效"
		# Simulator restore always derives the horizon from mass. Keeping the redundant
		# radius field backward compatible permits Godot JSON to round very small AU values.
		if b.get("kind") == "black_hole" and b.has("physical_radius"):
			var derived := Simulation.schwarzschild_radius_au(b.m)
			if absf(b.physical_radius - derived) > maxf(2e-17, 1e-8 * derived):
				return "黑洞视界半径与质量不一致"
	# Optional renderer metadata only; legacy saves without it are valid.
	if d.has("encounter_scale_uids"):
		if d.mode != "orbit" or not d.encounter_scale_uids is Array or d.encounter_scale_uids.size() > 64:
			return "近遇显示尺度标识列表无效"
		var locked := {}
		for uid in d.encounter_scale_uids:
			if not integer_in(uid,0,MAX_SAVED_ID) or locked.has(int(uid)) or not seen.has(int(uid)):
				return "近遇显示尺度标识重复或不存在"
			locked[int(uid)] = true
	if d.has("surface_transits"):
		if not d.surface_transits is Array or d.surface_transits.size()>1024: return "表面接触状态无效"
		var by_uid:={}
		for b in d.bodies:
			if b.has("uid"): by_uid[int(b.uid)]=b
		var active:={}
		for pair in d.surface_transits:
			if not pair is Array or pair.size()!=2 or not integer_in(pair[0],0,MAX_SAVED_ID) or not integer_in(pair[1],0,MAX_SAVED_ID): return "表面接触标识无效"
			var tid:=int(pair[0]); var hid:=int(pair[1])
			var key:="%d:%d"%[tid,hid]
			if active.has(key) or not by_uid.has(tid) or not by_uid.has(hid): return "表面接触天体缺失或重复"
			var target:Dictionary=by_uid[tid]; var hole:Dictionary=by_uid[hid]
			if target.get("kind")=="black_hole" or hole.get("kind")!="black_hole" or float(target.get("physical_radius",0.0))<=0.0: return "表面接触类型错误"
			if Simulation.distance64(target.p,hole.p)>Simulation.material_surface_au(target,hole)*(1.0+1e-9): return "表面接触与三维间距不符"
			active[key]=true
	var impact_error := validate_impacts(d)
	if not impact_error.is_empty(): return impact_error
	for key in ["chaos", "pendulum"]:
		if not d[key] is Array or d[key].size() != 2:
			return "混沌状态必须有两组"
		for state in d[key]:
			if not state is Array or state.size() != (3 if key == "chaos" else 4):
				return "混沌状态维度错误"
			for value in state:
				if not Router.number(value, -1e9, 1e9):
					return "混沌状态数值无效"
	for b in d.rigid_state:
		if not b is Dictionary:
			return "刚体数据无效"
		for key in ["position", "velocity", "rotation", "angular_velocity"]:
			if not Router.vector_ok(b.get(key), 1e9):
				return "刚体向量无效"
		if not Router.number(b.get("mass"), 0.01, 100) or not Router.number(b.get("radius"), 0.02, 2) or not b.get("shape") in ["sphere", "box"] or not Router.number(b.get("friction"), 0, 1) or not Router.number(b.get("bounce"), 0, 1) or not Router.number(b.get("speed"), 0, 1e10) or not Router.number(b.get("rotational_energy"), 0, 1e20):
			return "刚体属性无效"
	if not d.history is Array or d.history.size() > 1800:
		return "历史样本超限"
	var previous: float = -1.0
	for row in d.history:
		if not row is Dictionary:
			return "历史样本格式错误"
		for key in ["time", "energy", "speed", "distance", "signal"]:
			if not Router.number(row.get(key), -1e80 if d.mode == "orbit" else -1e20, 1e80 if d.mode == "orbit" else 1e20):
				return "历史样本数值无效"
		if row.time < previous or row.time > d.time + 0.001:
			return "历史样本时间顺序错误"
		previous = row.time
	return ""

const MAX_SAVED_ID := 1_000_000_000_000
const MAX_IMPACT_GENERATION := MAX_SAVED_ID - 1
# Accept two or more remnants, up to the six resolved pieces of the model.
# Each piece is bounded & matched to a real, unique output ID below.
const MAX_SAVED_FRAGMENTS := 6

static func integer_in(value, minimum: int, maximum: int) -> bool:
	return Router.number(value, minimum, maximum) and float(value) == floor(float(value))

static func direction_ok(value) -> bool:
	if not Router.vector_ok(value, 1.000001): return false
	var square := float(value[0]) * float(value[0]) + float(value[1]) * float(value[1]) + float(value[2]) * float(value[2])
	return square == 0.0 or absf(square - 1.0) <= 1e-5

static func impact_outputs(event: Dictionary) -> Array:
	return event.get("fragment_uids", [event.survivor_uid]).map(func(id): return int(id))

# Optional metadata only on a tidal record. Masses here are the progenitor
# and the unmodified external source, NOT two merging masses.
static func valid_tidal_event(e: Dictionary) -> bool:
	if not e.has("cause"): return true # Schema-one saves predate the tidal model.
	if e.cause=="display_disc_contact":return e.type=="merge" and e.has("measurement")
	if e.cause != "tidal_disruption" or e.type != "fragment" or e.has("measurement"): return false
	if not integer_in(e.get("source_uid"),0,MAX_SAVED_ID) or not e.get("source_name") is String or e.source_name.length()>100: return false
	if int(e.source_uid) == int(e.removed_uid) or int(e.source_uid) in impact_outputs(e): return false
	if not Router.number(e.get("source_mass_solar"),1e-300,1e15) or not Router.number(e.get("progenitor_radius_au"),0.0,1e9): return false
	for key in ["tidal_radius_au","horizon_au","separation_au"]:
		if not Router.number(e.get(key),0.0,1e120): return false
	var expected_tide := float(e.progenitor_radius_au)*pow(float(e.source_mass_solar),1.0/3.0)/pow(float(e.mass_after),1.0/3.0)
	var expected_horizon := Simulation.schwarzschild_radius_au(e.source_mass_solar)
	return e.has("fragment_details") and e.fragment_details.size()==2 and expected_tide>expected_horizon and absf(e.tidal_radius_au-expected_tide)<=1e-7*expected_tide and absf(e.horizon_au-expected_horizon)<=1e-7*expected_horizon and e.separation_au>e.horizon_au and e.separation_au<=e.tidal_radius_au*(1.0+1e-7)

static func valid_surface_transit(e:Dictionary) -> bool:
	if not e.get("target_kind") in Simulation.KINDS or e.target_kind=="black_hole": return false
	var cause:="stellar_envelope_contact" if e.target_kind=="star" else "material_surface_contact"
	if e.get("cause")!=cause or not integer_in(e.get("removed_uid"),-1,-1) or e.get("removed")!="": return false
	for key in ["survivor_uid","target_uid","source_uid","hole_uid"]:
		if not integer_in(e.get(key),0,MAX_SAVED_ID): return false
	if int(e.target_uid)!=int(e.survivor_uid) or int(e.hole_uid)!=int(e.source_uid) or int(e.target_uid)==int(e.hole_uid): return false
	if e.target_kind=="star" and (not integer_in(e.get("star_uid"),0,MAX_SAVED_ID) or int(e.star_uid)!=int(e.target_uid)): return false
	if not e.get("survivor") is String or e.survivor.length()>100 or not e.get("source_name") is String or e.source_name.length()>100: return false
	if not Router.vector_ok(e.get("position"),1e9) or not Router.vector_ok(e.get("contact_position"),2e9) or not direction_ok(e.get("contact_normal")): return false
	for key in ["measurement","fragment_uids","fragment_details","parent_event_ids","generation"]:
		if e.has(key): return false
	if not Router.number(e.get("source_mass_solar"),1e-300,1e15) or not Router.number(e.get("target_radius_au"),0,1e9) or e.target_radius_au<=0.0: return false
	if not Router.number(e.get("separation_au"),0,2e9) or not Router.number(e.get("horizon_au"),0,1e9): return false
	var rs:=Simulation.schwarzschild_radius_au(e.source_mass_solar)
	var surface:=float(e.target_radius_au)+rs
	var rt:=float(e.target_radius_au)*pow(float(e.source_mass_solar),1./3.)/pow(float(e.mass_after),1./3.)
	if rt>=surface or e.separation_au<rt*(1.-1e-7) or e.separation_au<=rs or e.separation_au>surface*(1.+1e-7): return false
	if absf(e.horizon_au-rs)>maxf(1e-300,rs*1e-8): return false
	if Simulation.CollisionTimeline.norm2(e.contact_normal)<0.99: return false
	for axis in 3:
		var expected:=float(e.position[axis])+float(e.target_radius_au)*float(e.contact_normal[axis])
		if absf(expected-float(e.contact_position[axis]))>maxf(1e-15,5e-15*maxf(absf(expected),absf(float(e.position[axis])))): return false
	return true

static func validate_impacts(d: Dictionary) -> String:
	var saved_events = d.get("events", [])
	if not saved_events is Array or saved_events.size() > Simulation.EVENT_LIMIT:
		return "碰撞事件数量无效"
	var retained: Dictionary = {}
	var last_event := 0
	var first_event := 0
	var prior_time := -1.0
	for e in saved_events:
		if not e is Dictionary or not e.get("type") in ["merge", "capture", "fragment","surface_transit"] or not Router.number(e.get("time"), 0, d.time + 1e-10) or not Router.number(e.get("mass_after"), 1e-300, 1e15):
			return "碰撞事件数据无效"
		if not integer_in(e.get("event_id"), 1, MAX_SAVED_ID) or int(e.event_id) <= last_event or float(e.time) + 1e-10 < prior_time:
			return "碰撞事件序号或时间顺序无效"
		var eid := int(e.event_id)
		last_event = eid
		prior_time = float(e.time)
		if first_event == 0: first_event = eid
		if e.type=="surface_transit":
			# No object is removed or created. A transit cannot be a merger/fragment parent.
			if not valid_surface_transit(e): return "物质表面接触事件无效"
			continue
		for key in ["survivor_uid", "removed_uid"]:
			if not integer_in(e.get(key), 0, MAX_SAVED_ID): return "碰撞事件标识无效"
		if int(e.survivor_uid) == int(e.removed_uid): return "同一天体不能同时保留和移除"
		for key in ["survivor", "removed"]:
			if not e.get(key) is String or e[key].length() > 100: return "碰撞事件名称无效"
		for key in ["position", "contact_position"]:
			if e.has(key) and not Router.vector_ok(e[key], 1e9): return "碰撞位置无效"
		for key in ["impact_direction", "contact_normal"]:
			if e.has(key) and not direction_ok(e[key]): return "碰撞方向必须是单位或零向量"
		for key in ["impact_energy", "impact_speed", "binding_estimate", "coupled_energy"]:
			if e.has(key) and not Router.number(e[key], 0.0, 1e80): return "碰撞诊断无效"
		for key in ["incidence", "projectile_mass_fraction"]:
			if e.has(key) and not Router.number(e[key], 0.0, 1.0): return "碰撞角度或质量比例无效"
		if e.has("coupled_energy") and e.has("impact_energy") and float(e.coupled_energy) > float(e.impact_energy) * (1.0 + 1e-10):
			return "耦合能量超过总撞击动能"
		if e.has("fragment_suppressed") and (e.type != "merge" or not e.fragment_suppressed is String or e.fragment_suppressed.is_empty() or e.fragment_suppressed.length() > 120):
			return "碎裂受限说明无效"
		if e.type == "fragment":
			if not e.get("fragment_uids") is Array or e.fragment_uids.size() < 2 or e.fragment_uids.size() > MAX_SAVED_FRAGMENTS:
				return "碎片清单无效"
			var ids: Dictionary = {}
			for id in e.fragment_uids:
				if not integer_in(id, 0, MAX_SAVED_ID) or ids.has(int(id)) or int(id) == int(e.removed_uid):
					return "碎片标识无效或重复"
				ids[int(id)] = true
			if not ids.has(int(e.survivor_uid)): return "碎片清单缺少保留天体"
			if e.has("fragment_details"):
				if not e.fragment_details is Array or e.fragment_details.size() != ids.size(): return "碎片物理数据数量无效"
				var total := 0.0
				var detailed: Dictionary = {}
				for piece in e.fragment_details:
					if not piece is Dictionary or not integer_in(piece.get("uid"), 0, MAX_SAVED_ID) or not ids.has(int(piece.uid)) or detailed.has(int(piece.uid)):
						return "碎片物理数据的标识无效或重复"
					if not Router.number(piece.get("mass_solar"), 1e-300, 1e15) or not Router.number(piece.get("radius_au"), 0.0, 1e9) or not Router.vector_ok(piece.get("position_au"), 1e9) or not Router.vector_ok(piece.get("velocity_au_yr"), 1e9):
						return "碎片质量、半径、位置或速度无效"
					detailed[int(piece.uid)] = true
					total += float(piece.mass_solar)
				# Legacy fixed decimals may be rounded by one last token digit per piece.
				var legacy_roundoff := (ids.size() + 1) * 1e-17
				if absf(total - float(e.mass_after)) > maxf(legacy_roundoff, absf(float(e.mass_after)) * 1e-8):
					return "碎片总质量与碰撞后质量不符"
		elif e.has("fragment_uids") or e.has("fragment_details"):
			return "非碎裂事件不能包含碎片"
		if e.has("generation") != e.has("parent_event_ids"):
			return "碰撞谱系字段不完整"
		if e.has("parent_event_ids"):
			if not e.parent_event_ids is Array or e.parent_event_ids.size() > 2 or not integer_in(e.generation, 0, mini(MAX_IMPACT_GENERATION, eid - 1)):
				return "碰撞谱系或代数无效"
			var previous_parent := 0
			var max_parent_generation := -1
			var all_generations_known := true
			for entry in e.parent_event_ids:
				if not integer_in(entry, 1, eid - 1) or int(entry) <= previous_parent:
					return "碰撞父事件不可重复、逆序、自我指向或指向未来"
				var parent := int(entry)
				previous_parent = parent
				if parent < first_event:
					all_generations_known = false
					continue # This parent can predate the bounded saved history.
				if not retained.has(parent): return "保存历史中缺少被引用的父碰撞"
				var ancestor: Dictionary = retained[parent]
				var ancestors := impact_outputs(ancestor)
				if not (int(e.survivor_uid) in ancestors or int(e.removed_uid) in ancestors): return "父碰撞与参与天体无关"
				if ancestor.has("generation"):
					max_parent_generation = maxi(max_parent_generation, int(ancestor.generation))
				else:
					all_generations_known = false
			if (not e.parent_event_ids.is_empty() and int(e.generation) == 0) or int(e.generation) <= max_parent_generation or (all_generations_known and int(e.generation) != max_parent_generation + 1):
				return "碰撞谱系的代数与父事件不一致"
		if not valid_tidal_event(e): return "潮汐事件的来源、质量或边界不一致"
		if not Simulation.CollisionTimeline.measurement_ok(e): return "碰撞实测的质量、轨道量或参考天体无效"
		retained[eid] = e
	var next_event: int = int(d.get("next_event", 1))
	if next_event <= last_event:
		return "下一事件序号错误"
	for body in d.bodies:
		if body.has("last_impact_id") != body.has("impact_generation"):
			return "天体的碰撞谱系字段不完整"
		if not body.has("last_impact_id"): continue # Old disk saves remain valid.
		if not body.has("uid") or not integer_in(body.last_impact_id, 1, next_event - 1) or not integer_in(body.impact_generation, 0, mini(MAX_IMPACT_GENERATION, int(body.last_impact_id) - 1)):
			return "天体最近碰撞事件的标识或代数无效"
		var eid := int(body.last_impact_id)
		if retained.has(eid):
			var event: Dictionary = retained[eid]
			if not int(body.uid) in impact_outputs(event) or (event.has("generation") and int(body.impact_generation) != int(event.generation)):
				return "天体碰撞谱系与事件不一致"
		elif first_event != 0 and eid >= first_event:
			return "保存历史中缺少天体引用的碰撞"
	return ""

static func report(sim, directory: String, audit: Array) -> Dictionary:
	var absolute = ProjectSettings.globalize_path(directory)
	var err = DirAccess.make_dir_recursive_absolute(absolute)
	if err != OK:
		return Router.fail("无法创建报告目录")
	var stamp = Time.get_datetime_string_from_system().replace(":", "-") + "-" + str(Time.get_ticks_msec())
	var stem: String = directory.path_join("实验报告_" + stamp)
	var statistics: Dictionary = sim.statistics()
	var content = "# Physica AI 实验报告\n\n生成时间：%s\n\n实验：%s\n\n单位：%s\n\n" % [Time.get_datetime_string_from_system(), sim.mode, sim.units()]
	content += "## 实际测量\n\n- 仿真时间：%.6f\n- 累计样本：%d；保留最近 %d 条\n- 距离 / 双轨迹分离：%.9f\n- 最大速度 / 状态变化率：%.9f\n" % [sim.time, sim.samples, sim.history.size(), sim.separation(), sim.max_speed()]
	if sim.mode != "lorenz":
		content += "- 总机械能：%.12f\n- 能量比较基线时刻：%.6f\n- 相对基线变化：%.9f\n" % [sim.energy(), sim.baseline_time, statistics.relative_energy_change]
	else:
		content += "- Lorenz系统没有机械能定义，图表显示 x(t)；速度字段表示三维状态导数的欧氏范数，不是SI物体速度。\n"
	content += "\n## 方法与局限\n\n太阳系采用牛顿 N 体引力、极小 Plummer 软化（ε=1e-9 AU）及局部自适应 Velocity Verlet；子步长≤0.002 年，极端近遇超预算暂停。普通天体按物理球面检测接触。普通实体一旦真接触即完全非弹性合并，不生成碰撞碎片；位置为质心，线动量与质量守恒，采用等体积合并半径。合并体仍参与引力，之后若真实接触其他天体会产生下一次合并。动能及近似耦合量仅作为测量记录，不驱动碎裂。旧存档的碎裂记录和原有天体可读，但不会重播效果。系统不解材料、冲击波、自旋、气体、热辐射或流体动力学；画面闪光不代表辐射测量。黑洞采用牛顿外场；碰到黑色球体（按绘制半径，上限 0.40 世界单位）即捕获合并，不模拟广义相对论。视界外的有限半径对象可在 R×(M黑洞/m)^(1/3) 内发生近似潮汐解体。两个等质量、初速继承的质量团继续参与引力计算；只有质量团随后碰到黑球才计作捕获。不解材料强度、部分解体或具体吸积率。合并可导致机械能跳变。夸大显示的黑球就是捕获边界，碰到即吞噬；亮盘是示意，不是边界。三体独立实验使用 ε=0.0001 的约化单位。\n\n双摆为等长等质量无摩擦点质量模型；Lorenz和双摆采用RK4，子步长≤0.002。双轨迹初值差默认1e-5（Lorenz x / 双摆第一角，角度单位弧度）。混沌长时间轨迹不作为精确预测。\n\n刚体采用Godot 3D求解器，120Hz；包括球和立方体接触/摩擦/弹性。能量含解析惯量的转动项，接触耗散和离散求解误差均可改变能量。SI地面基准y=0。\n\n图表/CSV保留最近1800条样本；采样每0.1仿真时间，参数/对象编辑会清空样本并重设能量基线。导入存档恢复动力学状态，但不承诺重建接触缓存或逐位相同回放。\n\n本报告由软件根据实际状态生成，无大模型编造数值；未运行的验证不能由本报告推断通过。\n\n## 当前统计 JSON\n\n```json\n" + JSON.stringify(statistics, "  ") + "\n```\n\n## 最近工具执行审计\n\n```json\n" + JSON.stringify(audit.slice(maxi(0, audit.size() - 30)), "  ") + "\n```\n"
	if sim.mode == "orbit" and not sim.events.is_empty():
		var rows := "\n## 最近的接触、潮汐与捕获\n\n父事件指向参与天体最近一次撞击；列表较旧的父事件可能已滚出保存窗口。\n\n"
		rows += "|事件 ID|仿真时刻（年）|结果|父事件 ID|代数|真实残片数|\n|---|---|---|---|---|---|\n"
		for event in sim.events.slice(maxi(0, sim.events.size() - 16)):
			var parents := PackedStringArray()
			for id in event.get("parent_event_ids", []): parents.append(str(int(id)))
			var label: String = {"merge": "吸积合并", "fragment": "碎裂（旧记录）", "capture": "黑洞捕获","surface_transit":"物质表面接触（未吞入）"}.get(event.type, "其他")
			if event.get("cause")=="display_disc_contact": label="显示圆盘贴合合并"
			if event.get("cause")=="tidal_disruption": label="潮汐解体（非吞并）"
			if event.has("fragment_suppressed"): label += "（排布受限）"
			rows += "|%d|%.9f|%s|%s|%s|%d|\n" % [event.event_id, event.time, label, ", ".join(parents) if not parents.is_empty() else "—", str(int(event.generation)) if event.has("generation") else "—", event.get("fragment_uids", []).size()]
		content += rows
	var file = FileAccess.open(stem + ".md", FileAccess.WRITE)
	if file == null:
		return Router.fail("报告写入失败")
	file.store_string(content)
	file.close()
	file = FileAccess.open(stem + ".csv", FileAccess.WRITE)
	if file == null:
		return Router.fail("CSV写入失败")
	file.store_csv_line(PackedStringArray(["time", "energy", "max_speed", "distance", "signal"]))
	for row in sim.history:
		file.store_csv_line(PackedStringArray([str(row.time), "" if sim.mode == "lorenz" else str(row.energy), str(row.speed), str(row.distance), str(row.signal)]))
	file.close()
	return {"ok": true, "report": ProjectSettings.globalize_path(stem + ".md"), "csv": ProjectSettings.globalize_path(stem + ".csv"), "samples": sim.history.size()}
