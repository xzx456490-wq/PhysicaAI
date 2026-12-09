extends RefCounted
## 所有 UI / LLM 的修改走同一白名单。验证先于任何变更。
const Simulation = preload("res://scripts/simulation.gd")
const MIN_CELESTIAL_SEPARATION: float = 0.02
# 两套系统共享成对计算工作量上限；轨道求解器逐次按当下天体数量记账。
const COMPARISON_PAIR_BUDGET: int = 500000
const COMPARISON_INTERVALS: int = 10
var app
var audit: Array = []

func _init(owner_app = null) -> void:
	app = owner_app

static func number(v, lo: float, hi: float) -> bool:
	return (v is float or v is int) and is_finite(float(v)) and float(v) >= lo and float(v) <= hi

static func vector_ok(v, limit: float = 1000.0) -> bool:
	return v is Array and v.size() == 3 and number(v[0], -limit, limit) and number(v[1], -limit, limit) and number(v[2], -limit, limit)

static func fail(message: String) -> Dictionary:
	return {"ok": false, "error": message}

static func parse_json(value: String):
	var json = JSON.new()
	return json.data if json.parse(value) == OK else null

func execute(tool_name: String, a = {}) -> Dictionary:
	if not a is Dictionary:
		return fail("参数必须是 JSON 对象")
	# Replay is an actual, immutable past frame. Never edit or persist it.
	if tool_name in ["apply_scene_edits","spawn_object","remove_object","modify_property","create_experiment","configure_system","set_gravity","set_paused","set_time_scale","generate_report"]:
		if app.get("replay_source") != null: return fail("历史回看是只读的。")
	var schemas: Array = definitions(app.solar_only)
	var schema: Dictionary = {}
	for item in schemas:
		if item.function.name == tool_name:
			schema = item.function.parameters
	if schema.is_empty():
		return fail("未知工具")
	for key in a:
		if not schema.properties.has(key):
			return fail("不支持的参数: " + str(key))
	for key in schema.get("required", []):
		if not a.has(key):
			return fail("缺少参数: " + key)
	# No await between validation, snapshot, mutation and commit, including AI tool calls.
	var tx: Dictionary = {}
	var result: Dictionary = dispatch(tool_name, a, tx)
	if result.get("ok", false) and tx.has("before"):
		app.commit_undo(tx.before)
	if app is Node and app.solar_only and result.get("ok",false) and app.get("chat_scene")!=null:
		app.chat_scene.successful(app,tool_name,result)
	# Rejected argument strings are unrestricted user/model text. Don't retain them
	# in the audit (which can later be written into a report).
	audit.append({"tool": tool_name, "arguments": a.duplicate(true) if result.get("ok", false) else {}, "ok": result.get("ok", false), "simulation_time": app.sim.time})
	if audit.size() > 200:
		audit.pop_front()
	return result

func stage(tx: Dictionary, action: String) -> void:
	if not app.drag_checkpoint_already_taken():
		tx.before = app.capture_undo(action)

# Solar sandbox quantities are defined in AU, Julian years and solar masses.
# Display radius is a *separate*, intentionally exaggerated rendering quantity.
const AU_KM := 149597870.7
const SOLAR_KG := 1.98847e30
const MIN_DRAW_SOLAR := 1e-4
const MAX_DRAW_SOLAR := 10.0
const PREVIEW_PAIR_WORK := 125000
const PREVIEW_SUBSTEPS := 2500
const PREVIEW_MIN_DAYS := 0.001
const PREVIEW_MAX_DAYS := 365.25
const DAYS_PER_YEAR := 365.25
const BATCH_EDIT_NAMES := ["modify_property","spawn_object","remove_object","configure_system"]
const MIN_MASS_SOLAR := 1e-16
const MAX_MASS_SOLAR := 1e8
const KINDS := ["star", "planet", "moon", "black_hole"]
const DEFAULT_MASS := {"star": 1.0, "planet": 3.00349e-6, "moon": 3.6943e-8, "black_hole": 10.0}
const DEFAULT_RADIUS_KM := {"star": 695700.0, "planet": 6371.0, "moon": 1737.4}
const DEFAULT_DRAW := {"star": 0.24, "planet": 0.085, "moon": 0.035, "black_hole": 0.14}
const LABELS := {"star": "恒星", "planet": "行星", "moon": "卫星", "black_hole": "黑洞"}
const SIZE_PROPERTIES := ["radius_km", "physical_radius", "volume_factor", "volume_km3"]

static func usable_name(label) -> bool:
	if not label is String or label.is_empty() or label.length() > 48 or label != label.strip_edges():
		return false
	for i in label.length():
		if label.unicode_at(i) < 32 or label.unicode_at(i) == 127:
			return false
	return true

static func lookup_name(bodies: Array, label: String) -> int:
	var found := -1
	for i in bodies.size():
		if str(bodies[i].name).nocasecmp_to(label) == 0:
			if found >= 0: return -2 # Old user snapshots may contain duplicate names.
			found = i
	return found

static func solar_index(bodies: Array, a: Dictionary) -> int:
	if int(a.has("id")) + int(a.has("uid")) + int(a.has("name")) != 1: return -1
	if a.has("name"):
		return lookup_name(bodies, a.name) if usable_name(a.name) else -1
	var stable: bool = a.has("uid")
	var selector = a.uid if stable else a.id
	if not number(selector, 0, 9007199254740991.0) or float(selector) != floor(float(selector)):
		return -1
	if not stable: return int(selector) if int(selector) < bodies.size() else -1
	for i in bodies.size():
		if int(bodies[i].get("uid", -1)) == int(selector): return i
	return -1

static func detail(body: Dictionary, id: int) -> Dictionary:
	var r_au := float(body.get("physical_radius", 0.0))
	var r_km := r_au * AU_KM
	var vol := (4.0 * PI / 3.0) * pow(r_km, 3.0)
	return {"id": id, "uid": body.get("uid", -1), "kind": body.get("kind", "planet"), "name": body.name,
		"mass_solar": body.m, "radius_km": r_km, "physical_radius_au": r_au, "volume_km3": vol,
		"density_kg_m3": float(body.m) * SOLAR_KG / (vol * 1e9) if vol > 0.0 else null,
		"display_radius": body.radius, "position_au": body.p.duplicate(), "velocity_au_yr": body.v.duplicate()}

# ValidationScene deliberately has no camera: evaluate picture-space contact
# once, on the committed live edit, inside the same original undo transaction.
func _settle_live_discs(edited:Array,created:Array=[])->Array:
	if app is Node and app.has_method("settle_display_contact_edits"):
		return app.settle_display_contact_edits(edited,created)
	return []

func solar_spawn(a: Dictionary, tx: Dictionary) -> Dictionary:
	var sim = app.sim
	if sim.bodies.size() >= 64: return fail("当前桌面沙盒最多64个天体")
	var kind = a.get("kind", "planet")
	if not kind is String or kind not in KINDS or a.get("shape", "sphere") != "sphere": return fail("类型仅支持 star/planet/moon/black_hole，显示形状须为球体")
	if not vector_ok(a.position, 1e5) or not vector_ok(a.velocity, 1e4): return fail("位置须为三分量 AU（各≤1e5），速度须为三分量 AU/年（各≤1e4），均须为有限数")
	# Resolve an anchor at execution time (a running planet may have moved
	# several simulated days while the user was waiting for a model reply).
	var parent_uid:=-1
	if a.has("relative_to"):
		var anchor_id := solar_index(sim.bodies, {"name":a.relative_to})
		if anchor_id < 0: return fail("相对放置的参照天体不存在或名称不唯一。")
		var anchor: Dictionary = sim.bodies[anchor_id]
		if kind=="moon" and anchor.get("kind")=="planet":parent_uid=int(anchor.uid)
		a = a.duplicate(true)
		for k in 3:
			a.position[k] = float(a.position[k]) + float(anchor.p[k])
			a.velocity[k] = float(a.velocity[k]) + float(anchor.v[k])
		if not vector_ok(a.position,1e5) or not vector_ok(a.velocity,1e4):
			return fail("相对偏移换算为现场位置或速度后超出数值范围。")
	var mass = a.get("mass", DEFAULT_MASS[kind])
	if not number(mass, MIN_MASS_SOLAR, MAX_MASS_SOLAR): return fail("质量须在 1e-16–1e8 太阳质量")
	for b in sim.bodies:
		if Simulation.distance64(a.position, b.p) < 1e-12: return fail("中心与现有天体完全重合；请选择不同位置")
	var label = a.get("name", "")
	if not a.has("name"):
		var suffix: int = sim.bodies.size()
		label = "%s %d" % [LABELS[kind], suffix]
		while lookup_name(sim.bodies, label) != -1:
			suffix += 1
			label = "%s %d" % [LABELS[kind], suffix]
	if not usable_name(label) or lookup_name(sim.bodies, label) != -1: return fail("名称须唯一、1–48字符且无首尾空格或控制符")
	var draw = a.get("radius", DEFAULT_DRAW[kind])
	if not number(draw, MIN_DRAW_SOLAR, MAX_DRAW_SOLAR): return fail("radius 是夸张显示半径，范围0.0001–10；真实半径请用radius_km")
	var phys: float
	if kind == "black_hole":
		if a.has("radius_km"): return fail("黑洞的物理边界按非旋转史瓦西半径 2GM/c² 由质量确定，不可另设")
		phys = sim.schwarzschild_radius_au(float(mass))
	else:
		var radius_km = a.get("radius_km", DEFAULT_RADIUS_KM[kind])
		if not number(radius_km, 1e-6, 1e12): return fail("radius_km 须在 1e-6–1e12 千米")
		phys = float(radius_km) / AU_KM
	stage(tx, "spawn_object")
	var body := Simulation.body(label, mass, a.position, a.velocity, draw)
	body.merge({"kind": kind, "physical_radius": phys, "uid": sim.allocate_uid()}, true)
	if parent_uid>=0:body["parent_uid"]=parent_uid
	sim.bodies.append(body)
	sim.topology_revision += 1
	sim.rebaseline()
	app.refresh_celestial_after_edit()
	var object := detail(body, sim.bodies.size() - 1)
	var collisions:=_settle_live_discs([], [int(body.uid)])
	return {"ok":true,"id":solar_index(sim.bodies,{"uid":body.uid}),"uid":object.uid,"name":label,"object":object,
		"created_state":object,"retained":solar_index(sim.bodies,{"uid":body.uid})>=0,"contact_events":collisions}

func solar_edit(a: Dictionary, tx: Dictionary) -> Dictionary:
	var sim = app.sim
	var id := solar_index(sim.bodies, a)
	if id < 0: return fail("请选择一个有效且唯一的目标：name、稳定uid或当前id（三选一）；可先list_objects")
	if not a.property is String: return fail("属性必须为字符串")
	var prop: String = a.property
	if prop not in SIZE_PROPERTIES and prop not in ["mass", "position", "velocity"]: return fail("未知天体属性")
	var policy = a.get("mass_policy", "constant_density")
	if not policy is String or policy not in ["constant_density", "constant_mass"] or (a.has("mass_policy") and prop not in SIZE_PROPERTIES):
		return fail("mass_policy 仅用于尺寸修改，可选 constant_density / constant_mass")
	var body: Dictionary = sim.bodies[id]
	var before := detail(body, id)
	var copy := body.duplicate(true)
	var physical_event:Dictionary={}
	var contact_events:Array=[]
	var edit_hit := {}
	var black_hole: bool = before.kind == "black_hole"
	var requested_draw := float(body.radius)
	if prop in ["position", "velocity"]:
		if not vector_ok(a.value, 1e5 if prop == "position" else 1e4): return fail("位置/速度须为范围内的有限三元向量（AU / AU/年）")
		if prop == "position":
			for j in sim.bodies.size():
				if j != id and Simulation.distance64(a.value, sim.bodies[j].p) < 1e-12: return fail("中心不能与另一物体完全重合")
		copy["p" if prop == "position" else "v"] = a.value.duplicate()
	elif prop == "mass":
		if not number(a.value, MIN_MASS_SOLAR, MAX_MASS_SOLAR): return fail("质量须在 1e-16–1e8 太阳质量")
		copy.m = float(a.value)
		if black_hole:
			copy.physical_radius = sim.schwarzschild_radius_au(copy.m)
			requested_draw = float(body.radius) * copy.m / float(body.m)
			copy.radius = clampf(requested_draw, MIN_DRAW_SOLAR, MAX_DRAW_SOLAR)
	else:
		if black_hole: return fail("黑洞仅可改质量；物理半径随 2GM/c² 自动变化，不能独立指定体积或半径")
		var r0: float = before.physical_radius_au
		if r0 <= 0.0: return fail("旧存档中此天体缺少可信物理半径，无法按比例推算；请重新添加或加载新版预设")
		if not number(a.value, 1e-30, 1e60): return fail("尺寸或比例必须为有限正数")
		var r: float
		match prop:
			"radius_km": r = float(a.value) / AU_KM
			"physical_radius": r = float(a.value)
			"volume_km3": r = pow(3.0 * float(a.value) / (4.0 * PI), 1.0 / 3.0) / AU_KM
			_: r = r0 * pow(float(a.value), 1.0 / 3.0)
		if not number(r * AU_KM, 1e-6, 1e12): return fail("结果半径超出沙盒范围（1e-6–1e12千米）；未修改")
		var scale: float = r / r0
		var new_m: float = float(body.m)
		if policy == "constant_density": new_m *= float(a.value) if prop == "volume_factor" else pow(scale, 3.0)
		if not number(new_m, MIN_MASS_SOLAR, MAX_MASS_SOLAR): return fail("按所选密度策略计算的质量超出 1e-16–1e8 太阳质量；未修改任何字段")
		copy.physical_radius = r
		copy.m = new_m
		requested_draw = float(body.radius) * scale
		copy.radius = clampf(requested_draw, MIN_DRAW_SOLAR, MAX_DRAW_SOLAR)
	if copy != body:
		stage(tx, "modify_property")
		sim.bodies[id] = copy
		if prop == "position" and app is Node and app.get("lab") != null:
			# Watch BEFORE the swept settlement: watch() snapshots the latest
			# event id, and the settlement below may create the merge event
			# the ruler must notice. Watching after would swallow it.
			app.lab.edit_encounter.watch(int(copy.uid))
		if prop == "position":
			# A manual move is a straight relocation, not integrated motion:
			# route it through the solver's own swept contact check so a
			# drag across another body settles at the crossing point instead
			# of teleporting through it. Velocities and clock are untouched.
			edit_hit = sim.apply_swept_edit(id, body.p, a.value)
			if not edit_hit.is_empty():physical_event=sim.events.back()
		sim.rebaseline()
		app.refresh_celestial_after_edit()
		contact_events=_settle_live_discs([int(copy.uid)])
	var after_body := copy
	var after_id := id
	var edit_collision := {}
	var ev:Dictionary=physical_event
	for entry in contact_events:
		if int(entry.survivor_uid)==int(before.uid) or int(entry.removed_uid)==int(before.uid):
			ev=entry
			break
	if not ev.is_empty():
		edit_collision = {"kind": String(ev.get("type","")), "type": String(ev.get("type", "")),
			"event_id": int(ev.get("event_id", 0)), "survivor": String(ev.get("survivor", "")),
			"removed": String(ev.get("removed", "")),
			"display_contact": ev.get("cause","")=="display_disc_contact"}
		var idx := solar_index(sim.bodies, {"uid": before.uid})
		if idx >= 0:
			after_body = sim.bodies[idx]
			after_id = idx
		else:
			var sidx := solar_index(sim.bodies, {"uid": int(ev.get("survivor_uid", -1))})
			if sidx >= 0:
				after_body = sim.bodies[sidx]
				after_id = sidx
	return {"ok": true, "id": id, "uid": before.uid, "name": before.name, "property": prop, "value": a.value,
		"mass_policy": policy if prop in SIZE_PROPERTIES else "not_applicable", "before": before, "after": detail(after_body, after_id),
		"display_scale_limited": float(copy.radius) != requested_draw, "requested_display_radius": requested_draw,
		"edit_collision": edit_collision,"contact_events":contact_events,
		"display_note": "夸张显示比例已达渲染范围，但物理半径与质量仍按实际计算" if float(copy.radius) != requested_draw else "显示半径已按比例更新"}

func solar_remove(a: Dictionary, tx: Dictionary) -> Dictionary:
	var sim = app.sim
	var id := solar_index(sim.bodies, a)
	if id < 0: return fail("请选择现有天体的唯一name、uid或id")
	if sim.bodies.size() <= 1: return fail("需保留至少一个天体作为可模拟场景，可先添加替代天体")
	var removed := detail(sim.bodies[id], id)
	stage(tx, "remove_object")
	sim.bodies.remove_at(id)
	sim.topology_revision += 1
	sim.rebaseline()
	app.refresh_celestial_after_edit()
	return {"ok": true, "uid": removed.uid, "name": removed.name, "removed": removed, "remaining": sim.bodies.size(), "undoable": true}

# A synchronous transaction, not a forecast: validate dependent operations on
# the same starting state, never stepping the clock or creating presentation.
class ValidationScene extends RefCounted:
	var sim
	var solar_only := true
	var replay_source = null
	func drag_checkpoint_already_taken() -> bool: return true
	func refresh_celestial_after_edit() -> void: pass
	func commit_undo(_entry) -> void: pass

func apply_scene_edits(a: Dictionary, tx: Dictionary) -> Dictionary:
	var edits = a.get("edits")
	if not edits is Array or edits.is_empty() or edits.size() > 8:
		return fail("一次批量修改需要 1–8 项操作。")
	var live = app.sim
	var original: Dictionary = live.snapshot()
	var stage_scene := ValidationScene.new()
	stage_scene.sim = Simulation.new()
	stage_scene.sim.restore(original)
	stage_scene.sim.softening = live.softening
	stage_scene.sim.display_contact_mode=live.display_contact_mode
	var validator = get_script().new(stage_scene)
	var operations: Array = []
	var moving: Array = []
	var touched:Array=[]
	var created:Array=[]
	var contact_events:Array=[]
	for n in edits.size():
		var item = edits[n]
		if not item is Dictionary or item.size() != 2 or not item.get("tool") in BATCH_EDIT_NAMES or not item.get("arguments") is Dictionary:
			return fail("第 %d 项不是支持的天体编辑；整组未执行。" % (n+1))
		var checked: Dictionary = validator.execute(item.tool,item.arguments)
		if not checked.ok: return fail("第 %d 项无效：%s；整组未执行。" % [n+1,checked.error])
		operations.append(checked)
		if item.tool=="spawn_object":created.append(int(checked.uid))
		elif item.tool=="modify_property" and checked.before!=checked.after:touched.append(int(checked.uid))
		if item.tool == "modify_property" and checked.property == "position" and checked.before != checked.after:
			moving.append(checked.uid)
	var edited: Dictionary = stage_scene.sim.snapshot()
	if edited != original:
		stage(tx, "apply_scene_edits")
		# Match the regular edit path, leaving the running engine, sampled
		# collision history and softening untouched. Nothing advanced in staging.
		var kept_history: Array = live.collision_frames.duplicate()
		var kept_softening: float = live.softening
		# Watch BEFORE restoring the staged result: watch() snapshots the
		# latest event id, and the staged edits may already have settled a
		# merge whose event the ruler must notice, not swallow.
		if app is Node and app.get("lab") != null:
			for uid in moving:
				if solar_index(live.bodies,{"uid":uid}) >= 0: app.lab.edit_encounter.watch(uid)
		live.restore(edited)
		live.softening = kept_softening
		live.collision_frames.assign(kept_history)
		app.refresh_celestial_after_edit()
		contact_events=_settle_live_discs(touched,created)
	return {"ok":true,"contact_events":contact_events,"edits_count":edits.size(),"operations":operations,"model_time":live.time,"changed":edited != original}

# Pair work is one full n·(n−1)/2 charge per orbital substep or post-contact
# rescan, measured by Simulation before each pass, not a count of individual
# force evaluations. Newly created fragments change the very next pass's cost.
func solar_preview(a: Dictionary, pair_budget: int = PREVIEW_PAIR_WORK) -> Dictionary:
	var days = a.get("duration_days")
	if not number(days, PREVIEW_MIN_DAYS, PREVIEW_MAX_DAYS):
		return {"ok": false, "code": "preview_duration_out_of_range",
			"error": "该预演未执行：时长须为 0.001–365.25 天（最多 1 年）。场景时间 t 用年，预演时长用天。较长的请求不会自动缩短，可以改为预演 30 天或另选范围内的时长。",
			"parameter": "duration_days", "minimum_days": PREVIEW_MIN_DAYS,
			"maximum_days": PREVIEW_MAX_DAYS, "time_unit": "day"}
	var live = app.sim
	var selector := a.duplicate()
	selector.erase("duration_days")
	selector.erase("reference_name")
	var id := 0 if selector.is_empty() else solar_index(live.bodies, selector)
	if id < 0: return fail("请用唯一name、uid或id指定预演目标")
	var target: Dictionary = live.bodies[id]
	var ref_id := -1
	if a.has("reference_name"):
		ref_id = solar_index(live.bodies, {"name": a.reference_name})
		if ref_id < 0 or ref_id == id: return fail("参考天体须存在且与目标不同")
	var ref_uid := int(live.bodies[ref_id].uid) if ref_id >= 0 else -1
	var snapshot: Dictionary = live.snapshot()
	snapshot.history = []
	var copy := Simulation.new()
	copy.restore(snapshot)
	var from: float = copy.time
	var duration := float(days) / DAYS_PER_YEAR
	var start_uid: int = int(target.uid)
	var last_event: int = int(copy.events.back().event_id) if not copy.events.is_empty() else 0
	# Modest synchronous budget: return an explicitly PARTIAL preview on hard cases.
	# Checking after each increment keeps the GUI responsive on ordinary systems.
	var deadline := Time.get_ticks_msec() + 350
	var reason := ""
	var visits := 0
	var steps_left := PREVIEW_SUBSTEPS
	var pairs_left := pair_budget
	var tolerance := maxf(1e-13, duration * 1e-11)
	while duration - (copy.time - from) > tolerance:
		if steps_left <= 0 or pairs_left <= 0:
			reason = "达到实际数值子步或天体对计算预算；本次预演提前结束"
			break
		if Time.get_ticks_msec() >= deadline:
			reason = "本次预演达到计算时间预算；只报告实际算到的区间"
			break
		var old_time: float = copy.time
		var left := duration - (old_time - from)
		copy.orbit_work_limit = mini(Simulation.LIMIT_STEPS, steps_left)
		copy.orbit_pair_limit = pairs_left
		copy.step(minf(left, 0.002))
		visits += 1
		steps_left -= copy.last_orbit_work
		pairs_left -= copy.last_orbit_pairs
		if not copy.step_issue.is_empty() or copy.time <= old_time:
			reason = copy.step_issue if not copy.step_issue.is_empty() else "积分没有继续推进"
			break
	var elapsed := maxf(0.0, copy.time - from)
	var complete: bool = reason.is_empty() and absf(duration - elapsed) <= tolerance
	var idx := solar_index(copy.bodies, {"uid": start_uid})
	var ri := solar_index(copy.bodies, {"uid": ref_uid}) if ref_uid >= 0 else -1
	var new_events: Array = copy.events.filter(func(ev): return int(ev.event_id) > last_event)
	var result := {"ok": true, "complete": complete, "requested_days": float(days), "calculated_days": elapsed * DAYS_PER_YEAR, "time_unit": "day", "scene_start_year": from,
		"uid": start_uid, "name": target.name, "start": detail(target, id), "end": detail(copy.bodies[idx], idx) if idx >= 0 else null,
		"target_survives": idx >= 0, "events": new_events, "integration_chunks": visits, "orbital_substeps": PREVIEW_SUBSTEPS - steps_left, "orbital_pair_work": pair_budget - pairs_left, "pair_work_budget": pair_budget, "stop_reason": reason,
		"note": "当前状态的独立副本；局限于实算时段、软化牛顿引力及近似的合并、碎裂和黑洞捕获，不证明长期稳定。"}
	if ref_uid >= 0:
		result.reference_name = live.bodies[ref_id].name
		result.initial_distance_au = Simulation.distance64(target.p, live.bodies[ref_id].p)
		result.final_distance_au = Simulation.distance64(copy.bodies[idx].p, copy.bodies[ri].p) if idx >= 0 and ri >= 0 else null
	return result

func dispatch(n: String, a: Dictionary, tx: Dictionary) -> Dictionary:
	var sim = app.sim
	match n:
		"create_experiment":
			if not a.mode is String or not a.mode in Simulation.MODES or (app.solar_only and a.mode != "orbit"):
				return fail("实验类型不支持")
			stage(tx, n)
			app.create_experiment(a.mode)
			return {"ok": true, "mode": sim.mode, "objects": sim.bodies.size() if sim.mode != "rigid" else app.lab.rigids.size()}
		"set_time_scale":
			if not number(a.scale, 0.1, 4.0):
				return fail("速度范围为 0.1–4")
			if sim.time_scale != float(a.scale):
				stage(tx, n)
				sim.time_scale = a.scale
				Engine.time_scale = a.scale
			return {"ok": true, "scale": sim.time_scale}
		"set_paused":
			if not a.paused is bool:
				return fail("paused 必须是布尔值")
			if sim.paused != a.paused:
				stage(tx, n)
				sim.paused = a.paused
				app.lab.freeze_rigids(sim.paused)
			return {"ok": true, "paused": sim.paused}
		"set_gravity":
			if not number(a.value, 0.0, 30.0) or not sim.mode in ["rigid", "double_pendulum"]:
				return fail("仅刚体/双摆支持重力，范围 0–30 m/s²")
			if sim.gravity != float(a.value):
				stage(tx, n)
				sim.gravity = a.value
				app.lab.apply_gravity()
				app.lab.capture_rigids()
				sim.rebaseline()
			return {"ok": true, "gravity": sim.gravity}
		"configure_system":
			var bounds = {"sigma": [0.1, 30.0], "rho": [1.0, 60.0], "beta": [0.1, 8.0], "g_constant": [0.01, 100.0]}
			if not a.property is String or not bounds.has(a.property):
				return fail("系统参数不存在")
			if (a.property == "g_constant" and not sim.mode in ["orbit", "three_body"]) or (a.property != "g_constant" and sim.mode != "lorenz"):
				return fail("该参数不适用于当前实验")
			if not number(a.value, bounds[a.property][0], bounds[a.property][1]):
				return fail("系统参数超出范围")
			if sim.get(a.property) != float(a.value):
				stage(tx, n)
				sim.set(a.property, float(a.value))
				sim.rebaseline()
			return {"ok": true, "property": a.property, "value": a.value}
		"apply_scene_edits":
			return apply_scene_edits(a,tx)
		"focus_pair":
			return app.focus_solar_pair(a)
		"get_collision_timeline":
			return app.collision_timeline(a)
		"list_objects":
			var objects: Array = []
			for i in sim.bodies.size(): objects.append(detail(sim.bodies[i], i))
			return {"ok": true, "objects": objects}
		"remove_object":
			return solar_remove(a, tx)
		"spawn_object":
			if app.solar_only: return solar_spawn(a, tx)
			if not sim.mode in ["orbit", "three_body", "rigid"]:
				return fail("当前实验不能添加物体")
			if not vector_ok(a.position, 100.0) or not vector_ok(a.velocity, 100.0) or not number(a.mass, 1e-9, 100.0):
				return fail("位置/速度需为有限三元数组且绝对值≤100，质量需在 1e-9–100")
			var kind = a.get("shape", "sphere")
			if not kind is String or not kind in ["sphere", "box"]:
				return fail("形状仅支持 sphere / box")
			if sim.mode != "rigid" and kind != "sphere":
				return fail("天体是球状显示的点质量模型；box仅适用于刚体")
			var r = a.get("radius", 0.25 if sim.mode == "rigid" else 0.08)
			if not number(r, 0.02, 2.0):
				return fail("半径需在 0.02–2")
			if sim.mode == "rigid":
				if app.lab.rigids.size() >= 128 or a.mass < 0.01 or a.position[1] < r:
					return fail("刚体上限128，质量≥0.01，且物体中心不能低于地板")
				stage(tx, n)
				app.lab.add_rigid(a.position, a.velocity, a.mass, r, kind)
				app.lab.capture_rigids()
			else:
				if sim.bodies.size() >= 64:
					return fail("天体数量上限64")
				if overlaps_celestial(sim.bodies, a.position):
					return fail("新天体距离现有天体过近")
				stage(tx, n)
				sim.bodies.append(Simulation.body("天体 %d" % sim.bodies.size(), a.mass, a.position, a.velocity, r))
			sim.rebaseline()
			app.lab.rebuild_visuals()
			return {"ok": true, "id": app.lab.rigids.size() - 1 if sim.mode == "rigid" else sim.bodies.size() - 1}
		"modify_property":
			if app.solar_only: return solar_edit(a, tx)
			var count: int = app.lab.rigids.size() if sim.mode == "rigid" else sim.bodies.size()
			if not sim.mode in ["rigid", "orbit", "three_body"] or not number(a.id, 0.0, count - 1) or float(a.id) != floor(float(a.id)):
				return fail("物体编号无效")
			if not a.property is String or not a.property in ["mass", "position", "velocity", "friction", "bounce"]:
				return fail("属性不在白名单")
			var id: int = int(a.id)
			if a.property in ["position", "velocity"]:
				if not vector_ok(a.value, 100.0):
					return fail("需要有限的三元向量，绝对值≤100")
				if a.property == "position":
					if sim.mode == "rigid" and float(a.value[1]) + 1e-6 < rigid_vertical_extent(app.lab.rigids[id]):
						return fail("新位置会让刚体穿过地面")
					if sim.mode != "rigid" and overlaps_celestial(sim.bodies, a.value, id):
						return fail("新位置距离其他天体过近")
			elif a.property == "mass":
				if not number(a.value, 0.01 if sim.mode == "rigid" else 1e-9, 100.0):
					return fail("质量超出范围")
			else:
				if sim.mode != "rigid" or not number(a.value, 0.0, 1.0):
					return fail("摩擦/弹性仅适用于刚体，范围0–1")
			if sim.mode == "rigid":
				if rigid_property_changes(app.lab.rigids[id], a.property, a.value):
					stage(tx, n)
					app.lab.modify_rigid(id, a.property, a.value)
					app.lab.capture_rigids()
					sim.rebaseline()
			else:
				var field = {"mass": "m", "position": "p", "velocity": "v"}[a.property]
				if sim.bodies[id][field] != a.value:
					stage(tx, n)
					sim.bodies[id][field] = a.value.duplicate() if a.value is Array else float(a.value)
					sim.rebaseline()
					app.lab.update_visuals()
			return {"ok": true, "id": id, "property": a.property, "value": a.value}
		"get_scene_state":
			app.lab.capture_rigids()
			var out: Dictionary = sim.snapshot()
			out.erase("history")
			var info := {"ok": true, "state": out, "selected_object": app.selected_id, "scene_time_unit": scene_time_unit(sim.mode)}
			if app.solar_only and app.selected_id >= 0 and app.selected_id < sim.bodies.size():
				info["selected_target"] = {"uid":sim.bodies[app.selected_id].uid,"name":sim.bodies[app.selected_id].name}
			return info
		"set_quality":
			if not a.level is String or not a.level in ["eco", "high", "ultra"]:
				return fail("画质仅支持 eco / high / ultra")
			app.lab.set_quality(a.level)
			return {"ok": true, "quality": app.lab.quality, "driver": RenderingServer.get_current_rendering_driver_name()}
		"focus_object":
			if app.solar_only:
				var i := solar_index(sim.bodies, a)
				if i < 0 or not app.lab.focus_body(i): return fail("聚焦目标未找到；请用唯一name、uid或id")
				return {"ok": true, "focused_object": i, "name": sim.bodies[i].name, "uid": sim.bodies[i].get("uid", -1)}
			if not number(a.id, 0, sim.bodies.size() - 1) or float(a.id) != floor(float(a.id)) or not app.lab.focus_body(int(a.id)):
				return fail("仅天体支持聚焦，编号必须有效")
			return {"ok": true, "focused_object": int(a.id), "name": sim.bodies[int(a.id)].name}
		"show_chart":
			if not a.metric is String or not a.metric in ["energy", "speed", "distance"]:
				return fail("图表指标无效")
			app.show_live_chart(a.metric)
			return {"ok": true, "metric": a.metric, "display": "唯一底部聊天框内的实时回复"}
		"get_experiment_data":
			app.lab.capture_rigids()
			var data: Dictionary = sim.statistics()
			data["time_unit"] = scene_time_unit(sim.mode)
			return {"ok": true, "data": data}
		"compare_experiments":
			if not sim.mode in ["orbit", "three_body", "lorenz", "double_pendulum"] or not number(a.duration, 0.01, 10.0) or not number(a.perturbation, 1e-8, 0.01):
				return fail("支持数值实验；时长0.01–10，扰动1e-8–0.01")
			return compare_numeric_system(sim, float(a.duration), float(a.perturbation))
		"generate_report":
			return app.write_report()
	return fail("未实现工具")

# Compare at native rigid-body precision. Reapplying an unchanged parameter must
# neither wake a sleeping body nor erase measured history via rebaseline().
static func scene_time_unit(mode: String) -> String:
	return {"orbit": "year", "three_body": "reduced_time", "lorenz": "dimensionless_time"}.get(mode, "second")

static func rigid_property_changes(body: RigidBody3D, prop: String, value) -> bool:
	match prop:
		"position": return body.position != Simulation.vector(value)
		"velocity":
			var v: Vector3 = body.get_meta("paused_velocity", body.linear_velocity) if body.freeze else body.linear_velocity
			return v != Simulation.vector(value)
		"mass": return body.mass != Vector3(float(value), 0, 0).x
		"friction": return body.physics_material_override.friction != Vector3(float(value), 0, 0).x
		"bounce": return body.physics_material_override.bounce != Vector3(float(value), 0, 0).x
	return false

static func overlaps_celestial(bodies: Array, position: Array, excluded: int = -1) -> bool:
	for i in bodies.size():
		if i != excluded and Simulation.distance64(bodies[i].p, position) < MIN_CELESTIAL_SEPARATION:
			return true
	return false

static func rigid_vertical_extent(body: RigidBody3D) -> float:
	var radius: float = body.get_meta("radius")
	if body.get_meta("shape") != "box":
		return radius
	# 等边箱的竖直半高是局部三个半边在世界竖直方向投影的绝对值之和。
	var basis: Basis = body.transform.basis
	return radius * (absf(basis.x.y) + absf(basis.y.y) + absf(basis.z.y))

static func incomplete_orbit_comparison(message: String, first, second, start: float, requested: float, used: int, budget: int) -> Dictionary:
	var first_elapsed := maxf(0.0, first.time - start)
	var second_elapsed := maxf(0.0, second.time - start)
	var common_elapsed := minf(first_elapsed, second_elapsed)
	# Report integration coverage, not aligned trajectories; the chat shows only error text.
	var explanation := "%s\n两份副本共同实算 %.8f / %.8f 年，未输出对照曲线。" % [message, common_elapsed, requested]
	return {"ok": false, "complete": false, "error": explanation, "requested_duration": requested,
		"calculated_duration": common_elapsed, "first_calculated_duration": first_elapsed,
		"second_calculated_duration": second_elapsed, "time_unit": "yr", "orbital_pair_work": used, "pair_work_budget": budget}

static func compare_numeric_system(sim, duration: float, perturbation: float, pair_budget: int = COMPARISON_PAIR_BUDGET) -> Dictionary:
	var steps: int = int(ceil(duration / 0.002))
	var n: int = sim.bodies.size()
	if sim.mode in ["orbit", "three_body"]:
		if n == 0:
			return fail("对照至少需要一个天体")
		if sim.mode == "three_body" and 2 * steps * n * (n - 1) > COMPARISON_PAIR_BUDGET:
			return fail("对照计算量过大，请缩短时长或减少天体数量")
	var state: Dictionary = sim.snapshot()
	state.history = []
	var first = Simulation.new()
	var second = Simulation.new()
	first.restore(state)
	second.restore(state)
	var distance_unit: String
	var perturbation_unit: String
	match sim.mode:
		"lorenz":
			second.chaos[0][0] += perturbation
			distance_unit = "无量纲"
			perturbation_unit = "无量纲 x"
		"double_pendulum":
			second.pendulum[0][0] += perturbation
			distance_unit = "m"
			perturbation_unit = "rad"
		_:
			second.bodies[-1].p[0] += perturbation
			distance_unit = "AU" if sim.mode == "orbit" else "约化长度"
			perturbation_unit = distance_unit
	var initial: float = comparison_distance(first, second)
	var peak: float = initial
	var peak_time: float = 0.0
	var difference: float = initial
	var timeline: Array = [{"elapsed": 0.0, "distance": initial}]
	var intervals: int = mini(steps, COMPARISON_INTERVALS)
	var next_mark: int = 1
	var watch_uid = first.bodies[-1].get("uid") if sim.mode == "orbit" else null
	var limit_ms := Time.get_ticks_msec() + 4000
	var orbit_pairs_left := pair_budget
	var start_time: float = state.time
	for index in range(1, steps + 1):
		if Time.get_ticks_msec() >= limit_ms:
			var message := "对照计算超出实际时间预算，现场未改动；请缩短时长"
			if sim.mode == "orbit":
				return incomplete_orbit_comparison(message, first, second, start_time, duration, pair_budget - orbit_pairs_left, pair_budget)
			return fail(message)
		if sim.mode == "orbit":
			for replica in [first, second]:
				replica.orbit_pair_limit = orbit_pairs_left
				replica.step(duration / steps)
				orbit_pairs_left -= replica.last_orbit_pairs
				if not replica.step_issue.is_empty():
					var message: String = "对照未算完请求时段，现场未改动：" + replica.step_issue
					return incomplete_orbit_comparison(message, first, second, start_time, duration, pair_budget - orbit_pairs_left, pair_budget)
		else:
			first.step(duration / steps)
			second.step(duration / steps)
		if sim.mode == "orbit":
			var i := solar_index(first.bodies, {"uid": watch_uid})
			var j := solar_index(second.bodies, {"uid": watch_uid})
			if mini(i, j) < 0:
				return incomplete_orbit_comparison("对照目标在积分中被并合/捕获，不再存在两条可比轨迹；现场未改动", first, second, start_time, duration, pair_budget - orbit_pairs_left, pair_budget)
			difference = Simulation.distance64(first.bodies[i].p, second.bodies[j].p)
		else:
			difference = comparison_distance(first, second)
		if not is_finite(difference):
			return fail("对照积分出现非有限结果，当前场景未改变")
		var requested_elapsed: float = duration * index / steps
		var elapsed: float = first.time - float(state.time)
		var tolerance := maxf(1e-10, requested_elapsed * 1e-9)
		if absf(elapsed - requested_elapsed) > tolerance or absf(elapsed - (second.time - float(state.time))) > tolerance:
			var message := "副本未到达同一实算时刻，不返回不可比的轨迹；现场未改动"
			if sim.mode == "orbit":
				return incomplete_orbit_comparison(message, first, second, start_time, duration, pair_budget - orbit_pairs_left, pair_budget)
			return fail(message)
		if difference > peak:
			peak = difference
			peak_time = elapsed
		if index == roundi(float(next_mark * steps) / intervals):
			timeline.append({"elapsed": elapsed, "distance": difference})
			next_mark += 1
	var result := {
		"ok": true, "complete": true, "duration": duration, "calculated_duration": first.time - start_time, "start_time": sim.time, "integration_steps": steps,
		"time_unit": {"orbit": "yr", "three_body": "约化时间", "double_pendulum": "s"}.get(sim.mode, "无量纲"),
		"initial_perturbation": perturbation, "perturbation_unit": perturbation_unit,
		"initial_position_difference": initial, "final_position_difference": difference,
		"peak_position_difference": peak, "peak_elapsed": peak_time,
		"distance_unit": distance_unit, "units": sim.units(), "timeline": timeline,
		"method": "从当前状态复制两个独立系统，扰动最后天体 x / Lorenz 第一组 x / 双摆第一组第一角；比较同一目标或摆端，峰值取对齐的采样时刻（不含内部自适应子步之间的峰），不改现场。"
	}
	if sim.mode == "orbit":
		result.orbital_pair_work = pair_budget - orbit_pairs_left
		result.pair_work_budget = pair_budget
	return result

static func comparison_distance(first, second) -> float:
	match first.mode:
		"lorenz": return Simulation.distance64(first.chaos[0], second.chaos[0])
		"double_pendulum": return Simulation.distance64(first.pendulum_coordinates(0), second.pendulum_coordinates(0))
		_: return Simulation.distance64(first.bodies[-1].p, second.bodies[-1].p)

static func definitions(solar_only: bool = true) -> Array:
	var mode_schema = {"type": "string", "enum": ["orbit"] if solar_only else Simulation.MODES}
	var vec = {"type": "array", "items": {"type": "number"}, "minItems": 3, "maxItems": 3}
	var tools := [
		definition("create_experiment", "重置并创建实验，会替换当前场景。orbit包含太阳、地球、火星、木星、土星；three_body是8字三体；rigid为SI刚体；其余为双轨迹混沌。", {"mode": mode_schema}, ["mode"]),
		definition("spawn_object", "仅天体/刚体。位置速度单位由当前实验决定；天体不计算接触碰撞，radius仅显示。", {"position": vec, "velocity": vec, "mass": {"type": "number"}, "radius": {"type": "number"}, "shape": {"type": "string", "enum": ["sphere", "box"]}}, ["position", "velocity", "mass"]),
		definition("modify_property", "以从0开始的物体编号修改质量/位置/速度；刚体还支持摩擦和弹性。修改后重设能量比较基线。", {"id": {"type": "integer"}, "property": {"type": "string", "enum": ["mass", "position", "velocity", "friction", "bounce"]}, "value": {"anyOf": [{"type": "number"}, vec]}}, ["id", "property", "value"]),
		definition("set_gravity", "仅刚体和双摆；0–30 m/s²。", {"value": {"type": "number"}}, ["value"]),
		definition("configure_system", "Lorenz的sigma/rho/beta或天体g_constant。", {"property": {"type": "string", "enum": ["sigma", "rho", "beta", "g_constant"]}, "value": {"type": "number"}}, ["property", "value"]),
		definition("set_time_scale", "调整实际时间流速0.1–4。", {"scale": {"type": "number"}}, ["scale"]),
		definition("set_paused", "暂停或继续实际物理。", {"paused": {"type": "boolean"}}, ["paused"]),
		definition("get_scene_state", "读取当前真实对象和参数。", {}, []),
		definition("get_experiment_data", "读取实测统计和最近30次样本。Lorenz没有机械能定义。", {}, []),
		definition("compare_experiments", "复制当前数值系统作独立对照积分，返回带单位的分离时间序列、峰值和末态差；不会改变当前场景。", {"duration": {"type": "number"}, "perturbation": {"type": "number"}}, ["duration", "perturbation"]),
		definition("generate_report", "把当前实测数据和模型局限写成中文Markdown报告和CSV，返回实际文件路径；不臆造结果。", {}, [])
		,definition("set_quality", "切换GPU画质档位：eco节能，high高画质，ultra超高；均使用Forward+。", {"level": {"type": "string", "enum": ["eco", "high", "ultra"]}}, ["level"])
		,definition("focus_object", "近距离观察天体表面，相机持续跟随该物体，不改变物理状态。", {"id": {"type": "integer"}}, ["id"])
		,definition("show_chart", "仅在底部聊天回复中显示实时图表，不创建其他界面；Lorenz的energy指标显示x(t)。", {"metric": {"type": "string", "enum": ["energy", "speed", "distance"]}}, ["metric"])
	]

	if not solar_only: return tools
	var selectors := {"id": {"type": "integer"}, "uid": {"type": "integer"}, "name": {"type": "string"}}
	var descriptions := {
		"create_experiment": "恢复太阳、八大行星和月球预设，会替换当前场景。",
		"spawn_object": "创建会参与相互引力的命名星体。position=AU，velocity=AU/年，mass=太阳质量。用户说“在某天体附近”请提供 relative_to（精确名称），坐标和速度作为相对它在执行瞬间的偏移；不指定参照时均为绝对值。物理半径radius_km，radius仅为夸张显示尺寸。黑洞质量决定物理半径。省略质量及半径使用所选类型的预设值。",
		"modify_property": "指定name、稳定uid或列表当前id三者之一。mass为太阳质量，position为AU，velocity为AU/年，radius_km为千米，physical_radius为AU，volume_km3为绝对体积，volume_factor为体积倍率。尺寸变化默认保持密度；明确要求质量不变才指定constant_mass。黑洞半径仅由质量决定。",
		"focus_object": "指定name、稳定uid或当前id三选一，镜头聚焦并跟随该天体，不改变轨道。",
		"configure_system": "设置仿真牛顿引力常量 g_constant。",
		"get_experiment_data": "读取太阳系实测统计及最近30次采样。",
		"show_chart": "在底栏聊天回复中显示实际采样。"
	}
	var solar_tools: Array = []
	for item in tools:
		var fn: Dictionary = item.function
		if fn.name == "set_gravity": continue
		if descriptions.has(fn.name): fn.description = descriptions[fn.name]
		if fn.name == "modify_property":
			fn.parameters.properties.merge(selectors)
			fn.parameters.properties.property.enum = ["mass", "position", "velocity"] + SIZE_PROPERTIES
			fn.parameters.properties.mass_policy = {"type": "string", "enum": ["constant_density", "constant_mass"]}
			fn.parameters.required = ["property", "value"]
		if fn.name == "spawn_object":
			fn.parameters.properties.shape.enum = ["sphere"]
			fn.parameters.properties.merge({"relative_to":{"type":"string","description":"当下参照天体名；position 与 velocity 均为相对此天体的偏移"}, "kind": {"type": "string", "enum": KINDS}, "name": {"type": "string"}, "radius_km": {"type": "number"}})
			fn.parameters.required = ["position", "velocity"]
		if fn.name == "focus_object":
			fn.parameters.properties = selectors.duplicate(true)
			fn.parameters.required = []
		if fn.name == "configure_system": fn.parameters.properties.property.enum = ["g_constant"]
		solar_tools.append(item)
	var edit_item := {"type":"object","properties":{"tool":{"type":"string","enum":BATCH_EDIT_NAMES},"arguments":{"type":"object"}},"required":["tool","arguments"],"additionalProperties":false}
	solar_tools.append(definition("apply_scene_edits","将 1–8 个天体编辑直接作为一组应用到当前现场，支持一次撤销；任何一步无效则全部不改。每一步 tool、arguments 与对应单项工具相同。", {"edits":{"type":"array","minItems":1,"maxItems":8,"items":edit_item}},["edits"]))
	solar_tools.append(definition("focus_pair","让两颗当前天体同框或跟随第一颗并瞄准第二颗。只变镜头。first/second 填精确名称，或从天体清单得到的编号（字符串）。",{"first":{"type":"string"},"second":{"type":"string"},"mode":{"type":"string","enum":["frame","aim"]}},["first","second"]))
	solar_tools.append(definition("get_collision_timeline","读取实际碰撞、因果链和测量值。event_id 指定单一事件；省略返回最近事件。不能通过模型跳进历史快照。",{"event_id":{"type":"integer","minimum":0}},[]))
	solar_tools.append(definition("list_objects", "列出所有实际天体，包括稳定uid、当前id、名称、物理质量、体积、半径和速度；不会改变场景。", {}, []))
	solar_tools.append(definition("remove_object", "删除指定的仿真天体（可撤销）；name、uid、id三选一，不涉及磁盘文件。", selectors, []))
	return solar_tools

static func definition(n: String, desc: String, properties: Dictionary, required: Array) -> Dictionary:
	return {"type": "function", "function": {"name": n, "description": desc, "parameters": {"type": "object", "properties": properties, "required": required, "additionalProperties": false}}}
