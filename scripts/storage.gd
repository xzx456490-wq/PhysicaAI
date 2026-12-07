extends RefCounted
const Simulation = preload("res://scripts/simulation.gd")
const Router = preload("res://scripts/tool_router.gd")

static func write_json(path: String, data: Dictionary) -> Error:
	var file = FileAccess.open(path + ".tmp", FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(JSON.stringify(data, "\t", true, true))
	file.flush()
	file.close()
	return DirAccess.rename_absolute(path + ".tmp", path)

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
		if b.has("physical_radius") and not Router.number(b.physical_radius, 0, 1e9):
			return "物理半径无效"
		# Simulator restore always derives the horizon from mass. Keeping the redundant
		# radius field backward compatible permits Godot JSON to round very small AU values.
		if b.get("kind") == "black_hole" and b.has("physical_radius"):
			var derived := Simulation.schwarzschild_radius_au(b.m)
			if absf(b.physical_radius - derived) > maxf(2e-17, 1e-8 * derived):
				return "黑洞视界半径与质量不一致"
	var saved_events = d.get("events", [])
	if not saved_events is Array or saved_events.size() > Simulation.EVENT_LIMIT:
		return "碰撞事件数量无效"
	var last_event := 0
	for e in saved_events:
		if not e is Dictionary or not e.get("type") in ["merge", "capture", "fragment"] or not Router.number(e.get("time"), 0, d.time + 1e-10) or not Router.number(e.get("mass_after"), 1e-300, 1e15):
			return "碰撞事件数据无效"
		if not Router.number(e.get("event_id"), 1, 1e12) or e.event_id != floor(e.event_id) or e.event_id <= last_event:
			return "碰撞事件序号无效"
		last_event = int(e.event_id)
		if e.has("position") and not Router.vector_ok(e.position, 1e9):
			return "碰撞位置无效"
		for key in ["impact_energy", "impact_speed", "binding_estimate"]:
			if e.has(key) and not Router.number(e[key], 0.0, 1e80):
				return "碰撞诊断无效"
		if e.get("type") == "fragment":
			if not e.get("fragment_uids") is Array or not e.fragment_uids.size() in [2, 3]:
				return "碎片清单无效"
			for id in e.fragment_uids:
				if not Router.number(id, 0, 1e12) or id != floor(id): return "碎片标识无效"
		for key in ["survivor_uid", "removed_uid"]:
			if not Router.number(e.get(key), 0, 1e12) or e[key] != floor(e[key]):
				return "碰撞事件标识无效"
		for key in ["survivor", "removed"]:
			if not e.get(key) is String or e[key].length() > 100:
				return "碰撞事件名称无效"
	if d.get("next_event", 1) <= last_event:
		return "下一事件序号错误"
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
	content += "\n## 方法与局限\n\n太阳系采用牛顿 N 体引力、极小 Plummer 软化（ε=1e-9 AU）及局部自适应 Velocity Verlet；子步长≤0.002 年，极端近遇超预算暂停。普通天体按物理球面检测接触。低速碰撞非弹性合并；相对动能超过等体积均匀球引力结合能的两倍时产生3个可继续受引力作用的残块（场景已满时2块）；超过门槛的能量仅30%转为碎片相对动能。两种处理都守恒质量和线动量，不解材料、自旋、气体、热辐射或潮汐；画面闪光不代表辐射测量。黑洞采用牛顿外场和基于史瓦西半径的中心捕获，不模拟广义相对论。合并可导致机械能跳变。夸大显示的球体不会提前触碰。三体独立实验使用 ε=0.0001 的约化单位。\n\n双摆为等长等质量无摩擦点质量模型；Lorenz和双摆采用RK4，子步长≤0.002。双轨迹初值差默认1e-5（Lorenz x / 双摆第一角，角度单位弧度）。混沌长时间轨迹不作为精确预测。\n\n刚体采用Godot 3D求解器，120Hz；包括球和立方体接触/摩擦/弹性。能量含解析惯量的转动项，接触耗散和离散求解误差均可改变能量。SI地面基准y=0。\n\n图表/CSV保留最近1800条样本；采样每0.1仿真时间，参数/对象编辑会清空样本并重设能量基线。导入存档恢复动力学状态，但不承诺重建接触缓存或逐位相同回放。\n\n本报告由软件根据实际状态生成，无大模型编造数值；未运行的验证不能由本报告推断通过。\n\n## 当前统计 JSON\n\n```json\n" + JSON.stringify(statistics, "  ") + "\n```\n\n## 最近工具执行审计\n\n```json\n" + JSON.stringify(audit.slice(maxi(0, audit.size() - 30)), "  ") + "\n```\n"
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
