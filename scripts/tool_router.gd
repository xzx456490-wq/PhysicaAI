extends RefCounted
## 所有 UI / LLM 的修改走同一白名单。验证先于任何变更。
const Simulation = preload("res://scripts/simulation.gd")
const MIN_CELESTIAL_SEPARATION: float = 0.02
# 两套系统每个 Verlet 子步各计算两次成对引力。将同步对照工作量设上限。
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
	# Rejected argument strings are unrestricted user/model text. Don't retain them
	# in the audit (which can later be written into a report).
	audit.append({"tool": tool_name, "arguments": a.duplicate(true) if result.get("ok", false) else {}, "ok": result.get("ok", false), "simulation_time": app.sim.time})
	if audit.size() > 200:
		audit.pop_front()
	return result

func stage(tx: Dictionary, action: String) -> void:
	if not app.drag_checkpoint_already_taken():
		tx.before = app.capture_undo(action)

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
		"spawn_object":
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
			return {"ok": true, "state": out, "selected_object": app.selected_id}
		"set_quality":
			if not a.level is String or not a.level in ["eco", "high", "ultra"]:
				return fail("画质仅支持 eco / high / ultra")
			app.lab.set_quality(a.level)
			return {"ok": true, "quality": app.lab.quality, "driver": RenderingServer.get_current_rendering_driver_name()}
		"focus_object":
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
			return {"ok": true, "data": sim.statistics()}
		"compare_experiments":
			if not sim.mode in ["orbit", "three_body", "lorenz", "double_pendulum"] or not number(a.duration, 0.01, 10.0) or not number(a.perturbation, 1e-8, 0.01):
				return fail("支持数值实验；时长0.01–10，扰动1e-8–0.01")
			return compare_numeric_system(sim, float(a.duration), float(a.perturbation))
		"generate_report":
			return app.write_report()
	return fail("未实现工具")

# Compare at native rigid-body precision. Reapplying an unchanged parameter must
# neither wake a sleeping body nor erase measured history via rebaseline().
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

static func compare_numeric_system(sim, duration: float, perturbation: float) -> Dictionary:
	var steps: int = int(ceil(duration / 0.002))
	var n: int = sim.bodies.size()
	if sim.mode in ["orbit", "three_body"]:
		if n == 0:
			return fail("对照至少需要一个天体")
		if 2 * steps * n * (n - 1) > COMPARISON_PAIR_BUDGET:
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
	for index in range(1, steps + 1):
		first.step(duration / steps)
		second.step(duration / steps)
		difference = comparison_distance(first, second)
		if not is_finite(difference):
			return fail("对照积分出现非有限结果，当前场景未改变")
		var elapsed: float = duration * index / steps
		if difference > peak:
			peak = difference
			peak_time = elapsed
		if index == roundi(float(next_mark * steps) / intervals):
			timeline.append({"elapsed": elapsed, "distance": difference})
			next_mark += 1
	return {
		"ok": true, "duration": duration, "start_time": sim.time, "integration_steps": steps,
		"time_unit": {"orbit": "yr", "three_body": "约化时间", "double_pendulum": "s"}.get(sim.mode, "无量纲"),
		"initial_perturbation": perturbation, "perturbation_unit": perturbation_unit,
		"initial_position_difference": initial, "final_position_difference": difference,
		"peak_position_difference": peak, "peak_elapsed": peak_time,
		"distance_unit": distance_unit, "units": sim.units(), "timeline": timeline,
		"method": "从当前状态复制两个独立系统，扰动最后天体 x / Lorenz 第一组 x / 双摆第一组第一角；比较末天体、第一组状态或摆端，峰值逐子步检查，不改现场。"
	}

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
	var descriptions := {
		"create_experiment": "重置太阳系场景：太阳、地球、火星、木星、土星；会替换当前场景。",
		"spawn_object": "添加天体；位置、速度、质量用天体仿真单位，半径用于显示。",
		"modify_property": "按从0开始的天体编号修改质量、位置或速度。",
		"configure_system": "设置牛顿引力常量 g_constant。",
		"get_experiment_data": "读取太阳系实测统计及最近30次采样。",
		"show_chart": "在底栏聊天回复中显示实际采样。"
	}
	var solar_tools: Array = []
	for item in tools:
		var fn: Dictionary = item.function
		if fn.name == "set_gravity": continue
		if descriptions.has(fn.name): fn.description = descriptions[fn.name]
		if fn.name == "modify_property": fn.parameters.properties.property.enum = ["mass", "position", "velocity"]
		if fn.name == "spawn_object": fn.parameters.properties.shape.enum = ["sphere"]
		if fn.name == "configure_system": fn.parameters.properties.property.enum = ["g_constant"]
		solar_tools.append(item)
	return solar_tools

static func definition(n: String, desc: String, properties: Dictionary, required: Array) -> Dictionary:
	return {"type": "function", "function": {"name": n, "description": desc, "parameters": {"type": "object", "properties": properties, "required": required, "additionalProperties": false}}}
