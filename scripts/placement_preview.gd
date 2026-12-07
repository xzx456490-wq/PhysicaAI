extends RefCounted
## Disposable N-body placement forecast. Coordinates are Float64 arrays (AU);
## rendering may use target-relative samples so shared heliocentric drift stays out of the way.
const Simulation = preload("res://scripts/simulation.gd")
const Catalog = preload("res://scripts/solar_catalog.gd")
const MOON_RADIUS_KM := 1737.4
const DRAW_RADIUS := 0.035 # Same display size as ToolRouter's moon preset.
const DAYS_PER_YEAR := 365.25
const PAIR_BUDGET := 125000
const SUBSTEP_BUDGET := 2500
const MAX_SECONDS_MS := 350

static func _fail(message: String) -> Dictionary:
	return {"ok": false, "error": message}

static func _find(bodies: Array, uid: int) -> Dictionary:
	for body in bodies:
		if int(body.get("uid", -1)) == uid: return body
	return {}

static func _relative(a: Array, b: Array) -> Array:
	return [float(a[0]) - float(b[0]), float(a[1]) - float(b[1]), float(a[2]) - float(b[2])]

static func _vector_valid(v: Array, limit: float) -> bool:
	for component in v:
		if not is_finite(float(component)) or absf(float(component)) > limit: return false
	return true

static func _name_valid(label: String) -> bool:
	if label.is_empty() or label != label.strip_edges() or label.length() > 48: return false
	for n in label.length():
		if label.unicode_at(n) < 32 or label.unicode_at(n) == 127: return false
	return true

static func _gap(target: Dictionary, moon: Dictionary) -> float:
	return Simulation.distance64(target.p, moon.p) - float(target.physical_radius) - float(moon.physical_radius)

static func build(sim, target_uid: int, mode: String, body_name: String, duration_days: float = 3.0) -> Dictionary:
	if sim == null or sim.mode != "orbit": return _fail("只支持太阳系场景。")
	if sim.collision_mode != "merge": return _fail("当前忽略接触；请先启用碰撞，再生成近身放置预演。")
	if not mode in ["impact", "flyby", "orbit"]: return _fail("方案须为撞击、掠过或近圆轨道。")
	if not is_finite(duration_days) or duration_days < 0.01 or duration_days > 30.0:
		return _fail("预演时长须在 0.01–30 模拟天之间。")
	if not _name_valid(body_name): return _fail("候选名称须为 1–48 个字符，不含控制符或首尾空格。")
	if sim.bodies.size() >= 64: return _fail("当前桌面沙盒最多 64 个天体。")
	var target := _find(sim.bodies, target_uid)
	if target.is_empty(): return _fail("目标天体已经不存在，请重新选择。")
	var target_radius := float(target.get("physical_radius", 0.0))
	if target.get("kind") == "black_hole" or target_radius <= 0.0 or not is_finite(target_radius):
		return _fail("这版近身放置只支持有物理球面半径的普通天体。")
	for existing in sim.bodies:
		if str(existing.name).nocasecmp_to(body_name) == 0:
			return _fail("同名天体已存在，请换一个名称。")

	var moon_radius := MOON_RADIUS_KM / Catalog.AU_KM
	var contact := target_radius + moon_radius
	var gm := float(sim.g_constant) * (float(target.m) + Catalog.MOON_MASS)
	if not is_finite(gm) or gm <= 0.0: return _fail("场景引力或目标质量无效。")
	# Model-controlled deterministic placement: out of the ecliptic first,
	# try four rotations to avoid creating inside another existing body.
	var p: Array = []
	var v: Array = []
	for axis in [[0.0, 1.0, 0.0], [0.0, -1.0, 0.0], [1.0, 0.0, 0.0], [-1.0, 0.0, 0.0]]:
		var tangent := [0.0, 0.0, 1.0]
		var distance := contact * (8.0 if mode == "orbit" else 12.0)
		var offset := contact * 5.0 if mode == "flyby" else 0.0
		var nominal_speed := sqrt(gm / sqrt(distance * distance + offset * offset))
		var inward := -nominal_speed * (3.0 if mode == "flyby" else 1.6) if mode != "orbit" else 0.0
		var sideways := nominal_speed if mode == "orbit" else 0.0
		var candidate_p: Array = []
		var candidate_v: Array = []
		for k in 3:
			candidate_p.append(float(target.p[k]) + float(axis[k]) * distance + float(tangent[k]) * offset)
			candidate_v.append(float(target.v[k]) + float(axis[k]) * inward + float(tangent[k]) * sideways)
		if not _vector_valid(candidate_p, 1e5) or not _vector_valid(candidate_v, 1e4): continue
		var intersects := false
		for existing in sim.bodies:
			var threshold := float(existing.physical_radius) + (0.0 if existing.kind == "black_hole" else moon_radius)
			if Simulation.distance64(candidate_p, existing.p) <= maxf(threshold, 1e-12):
				intersects = true
				break
		if intersects: continue
		p = candidate_p
		v = candidate_v
		break
	if p.is_empty(): return _fail("初始放置点与现有天体重叠或超出数值边界，未生成预演。")

	var args := {"kind":"moon", "name":body_name, "mass":Catalog.MOON_MASS,
		"radius":DRAW_RADIUS, "radius_km":MOON_RADIUS_KM, "position":p, "velocity":v}
	var snapshot: Dictionary = sim.snapshot()
	snapshot.history = []
	var copy := Simulation.new()
	copy.restore(snapshot)
	copy.softening = sim.softening
	var candidate_uid := copy.allocate_uid()
	var inserted := Simulation.body(body_name, Catalog.MOON_MASS, p, v, DRAW_RADIUS)
	inserted.merge({"kind":"moon", "physical_radius":moon_radius, "uid":candidate_uid}, true)
	copy.bodies.append(inserted)
	var start: float = copy.time
	var origin: Array = target.p.duplicate()
	var path: Array = [p.duplicate()]
	var reference: Array = [origin.duplicate()]
	var relative: Array = [_relative(p, origin)]
	var path_times: Array = [0.0]
	var latest_event := int(copy.events.back().event_id) if not copy.events.is_empty() else 0
	var events: Array = []
	var hit := {}
	var contact_event := {}
	var reference_event := {}
	var stop_reason := ""
	var sampled_min_gap := _gap(target, inserted)

	var step_left := SUBSTEP_BUDGET
	var pair_left := PAIR_BUDGET
	var deadline := Time.get_ticks_msec() + MAX_SECONDS_MS
	var end: float = start + duration_days / DAYS_PER_YEAR
	var short_chunk := maxf(1e-8, minf(0.008, duration_days / 100.0)) / DAYS_PER_YEAR
	var long_chunk := maxf(short_chunk, duration_days / (DAYS_PER_YEAR * 144.0))
	while end - copy.time > 1e-11:
		if not hit.is_empty() or not contact_event.is_empty() or not reference_event.is_empty(): break
		if step_left <= 0 or pair_left <= 0 or Time.get_ticks_msec() >= deadline:
			stop_reason = "达到预演预算；未达到请求时长。"
			break
		copy.orbit_work_limit = mini(Simulation.LIMIT_STEPS, step_left)
		copy.orbit_pair_limit = pair_left
		var before: float = copy.time
		copy.step(minf(end - before, short_chunk if (before - start) * DAYS_PER_YEAR < 0.45 else long_chunk))
		step_left -= copy.last_orbit_work
		pair_left -= copy.last_orbit_pairs
		for event in copy.events:
			if int(event.event_id) <= latest_event: continue
			latest_event = int(event.event_id)
			events.append(event.duplicate(true))
			var survivor := int(event.survivor_uid)
			var removed := int(event.removed_uid)
			var touches_candidate := survivor == candidate_uid or removed == candidate_uid
			var touches_target := survivor == target_uid or removed == target_uid
			if touches_candidate and touches_target and contact_event.is_empty() and reference_event.is_empty(): hit = event
			if touches_candidate and contact_event.is_empty(): contact_event = event
			if touches_target and reference_event.is_empty(): reference_event = event
		if hit.is_empty() and contact_event.is_empty() and reference_event.is_empty():
			var body_sample := _find(copy.bodies, candidate_uid)
			var target_sample := _find(copy.bodies, target_uid)
			# If event history overran the ring, fail closed rather than call this a miss.
			if body_sample.is_empty() or target_sample.is_empty():
				stop_reason = "候选或目标不再存在，且无可确认的完整接触记录。"
				break
			if copy.time > before:
				path.append(body_sample.p.duplicate())
				reference.append(target_sample.p.duplicate())
				relative.append(_relative(body_sample.p, target_sample.p))
				path_times.append((copy.time - start) * DAYS_PER_YEAR)
				sampled_min_gap = minf(sampled_min_gap, _gap(target_sample, body_sample))
		if not copy.step_issue.is_empty() or copy.time <= before:
			stop_reason = copy.step_issue if not copy.step_issue.is_empty() else "预演的仿真时间未推进。"
			break

	var elapsed := maxf(0.0, (copy.time - start) * DAYS_PER_YEAR)
	var complete := end - copy.time <= 1e-11 and stop_reason.is_empty()
	var pos: Array = []
	var relative_contact: Array = []
	var impact_time := -1.0
	var summary: String
	if not hit.is_empty():
		impact_time = (float(hit.time) - start) * DAYS_PER_YEAR
		pos = hit.get("contact_position", []).duplicate()
		if pos.size() == 3:
			# Solver records contact = survivor center + normal * survivor radius.
			var normal: Array = hit.contact_normal
			var sign_right := 1.0 if int(hit.survivor_uid) == target_uid else -1.0
			var final_candidate: Array = []
			var final_target: Array = []
			for k in 3:
				var direction := float(normal[k]) * sign_right
				relative_contact.append(direction * target_radius)
				final_candidate.append(float(pos[k]) + direction * moon_radius)
				final_target.append(float(pos[k]) - direction * target_radius)
			path.append(final_candidate)
			reference.append(final_target)
			relative.append(_relative(final_candidate, final_target))
			path_times.append(impact_time)
		elapsed = impact_time
		sampled_min_gap = 0.0
		summary = "与%s发生实算接触：放置后 %.3f 模拟天（约 %.2f 小时）。预演到此结束。" % [target.name, impact_time, impact_time * 24.0]
	elif not contact_event.is_empty() or not reference_event.is_empty():
		var first := contact_event if not contact_event.is_empty() else reference_event
		elapsed = (float(first.time) - start) * DAYS_PER_YEAR
		summary = "到 %.3f 模拟天时，候选或目标与其他天体接触；未观察到候选与目标直接相撞，预演到此结束。" % elapsed
	elif complete:
		summary = "实算 %.3f 模拟天，期间没有撞到%s；采样最小表面间距 %.0f km（非连续最小值，不能据此证明长期稳定）。" % [elapsed, target.name, sampled_min_gap * Catalog.AU_KM]
	else:
		summary = "仅实算 %.3f 模拟天，期间未检测到与%s接触。%s" % [elapsed, target.name, stop_reason]

	return {"ok":true, "mode":mode, "name":body_name, "target_uid":target_uid, "target_name":target.name,
		"spawn_args":args, "candidate_uid":candidate_uid, "origin":origin, "target_radius_au":target_radius,
		"path":path, "ref_path":reference, "relative_path":relative, "path_times_days":path_times,
		"requested_days":duration_days, "elapsed_days":elapsed, "days":elapsed, "complete":complete,
		"target_hit":not hit.is_empty(), "impact_position":pos, "relative_impact_position":relative_contact,
		"impact_time_days":impact_time, "impact":hit.duplicate(true), "events":events,
		"sampled_min_gap_km": sampled_min_gap * Catalog.AU_KM, "stop_reason":stop_reason, "summary":summary}
