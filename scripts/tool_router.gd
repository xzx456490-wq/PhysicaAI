extends RefCounted
## 所有 UI / LLM 的修改走同一白名单。验证先于任何变更。
const Simulation = preload("res://scripts/simulation.gd")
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
	var schemas: Array = definitions()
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
	var result: Dictionary = dispatch(tool_name, a)
	audit.append({"tool": tool_name, "arguments": a.duplicate(true), "ok": result.get("ok", false), "simulation_time": app.sim.time})
	if audit.size() > 200:
		audit.pop_front()
	return result

func dispatch(n: String, a: Dictionary) -> Dictionary:
	var sim = app.sim
	match n:
		"create_experiment":
			if not a.mode is String or not a.mode in Simulation.MODES:
				return fail("实验类型不支持")
			app.create_experiment(a.mode)
			return {"ok": true, "mode": sim.mode, "objects": sim.bodies.size() if sim.mode != "rigid" else app.lab.rigids.size()}
		"set_time_scale":
			if not number(a.scale, 0.1, 4.0):
				return fail("速度范围为 0.1–4")
			sim.time_scale = a.scale
			Engine.time_scale = a.scale
			return {"ok": true, "scale": sim.time_scale}
		"set_paused":
			if not a.paused is bool:
				return fail("paused 必须是布尔值")
			sim.paused = a.paused
			app.lab.freeze_rigids(sim.paused)
			return {"ok": true, "paused": sim.paused}
		"set_gravity":
			if not number(a.value, 0.0, 30.0) or not sim.mode in ["rigid", "double_pendulum"]:
				return fail("仅刚体/双摆支持重力，范围 0–30 m/s²")
			sim.gravity = a.value
			app.lab.apply_gravity()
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
				app.lab.add_rigid(a.position, a.velocity, a.mass, r, kind)
				app.lab.capture_rigids()
			else:
				if sim.bodies.size() >= 64:
					return fail("天体数量上限64")
				for b in sim.bodies:
					if Simulation.vector(b.p).distance_to(Simulation.vector(a.position)) < 0.02:
						return fail("新天体距离现有天体过近")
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
			elif a.property == "mass":
				if not number(a.value, 0.01 if sim.mode == "rigid" else 1e-9, 100.0):
					return fail("质量超出范围")
			else:
				if sim.mode != "rigid" or not number(a.value, 0.0, 1.0):
					return fail("摩擦/弹性仅适用于刚体，范围0–1")
			if sim.mode == "rigid":
				app.lab.modify_rigid(id, a.property, a.value)
				app.lab.capture_rigids()
			else:
				var field = {"mass": "m", "position": "p", "velocity": "v"}[a.property]
				sim.bodies[id][field] = a.value.duplicate() if a.value is Array else float(a.value)
			sim.rebaseline()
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
			var first = Simulation.new()
			var second = Simulation.new()
			first.restore(sim.snapshot())
			second.restore(sim.snapshot())
			if sim.mode == "lorenz":
				second.chaos[0][0] += a.perturbation
			elif sim.mode == "double_pendulum":
				second.pendulum[0][0] += a.perturbation
			else:
				second.bodies[-1].p[0] += a.perturbation
			var steps: int = int(ceil(float(a.duration) / 0.002))
			for _i in steps:
				first.step(a.duration / steps)
				second.step(a.duration / steps)
			var difference: float
			if sim.mode == "lorenz":
				difference = Simulation.distance64(first.chaos[0], second.chaos[0])
			elif sim.mode == "double_pendulum":
				difference = Simulation.distance64(first.pendulum_coordinates(0), second.pendulum_coordinates(0))
			else:
				difference = Simulation.distance64(first.bodies[-1].p, second.bodies[-1].p)
			return {"ok": true, "duration": a.duration, "initial_perturbation": a.perturbation, "final_position_difference": difference, "units": sim.units(), "method": "从当前状态复制两个独立系统，扰动最后天体x / Lorenz x / 双摆第一角，再同步数值积分；当前场景保持原状态"}
		"generate_report":
			return app.write_report()
	return fail("未实现工具")

static func definitions() -> Array:
	var mode_schema = {"type": "string", "enum": Simulation.MODES}
	var vec = {"type": "array", "items": {"type": "number"}, "minItems": 3, "maxItems": 3}
	return [
		definition("create_experiment", "重置并创建实验，会替换当前场景。orbit是太阳地球火星；three_body是8字三体；rigid为SI刚体；其余为双轨迹混沌。", {"mode": mode_schema}, ["mode"]),
		definition("spawn_object", "仅天体/刚体。位置速度单位由当前实验决定；天体不计算接触碰撞，radius仅显示。", {"position": vec, "velocity": vec, "mass": {"type": "number"}, "radius": {"type": "number"}, "shape": {"type": "string", "enum": ["sphere", "box"]}}, ["position", "velocity", "mass"]),
		definition("modify_property", "以从0开始的物体编号修改质量/位置/速度；刚体还支持摩擦和弹性。修改后重设能量比较基线。", {"id": {"type": "integer"}, "property": {"type": "string", "enum": ["mass", "position", "velocity", "friction", "bounce"]}, "value": {"anyOf": [{"type": "number"}, vec]}}, ["id", "property", "value"]),
		definition("set_gravity", "仅刚体和双摆；0–30 m/s²。", {"value": {"type": "number"}}, ["value"]),
		definition("configure_system", "Lorenz的sigma/rho/beta或天体g_constant。", {"property": {"type": "string", "enum": ["sigma", "rho", "beta", "g_constant"]}, "value": {"type": "number"}}, ["property", "value"]),
		definition("set_time_scale", "调整实际时间流速0.1–4。", {"scale": {"type": "number"}}, ["scale"]),
		definition("set_paused", "暂停或继续实际物理。", {"paused": {"type": "boolean"}}, ["paused"]),
		definition("get_scene_state", "读取当前真实对象和参数。", {}, []),
		definition("get_experiment_data", "读取实测统计和最近30次样本。Lorenz没有机械能定义。", {}, []),
		definition("compare_experiments", "复制当前数值系统作独立对照积分，计算末态位置差；不会改变当前场景。", {"duration": {"type": "number"}, "perturbation": {"type": "number"}}, ["duration", "perturbation"]),
		definition("generate_report", "把当前实测数据和模型局限写成中文Markdown报告和CSV，返回实际文件路径；不臆造结果。", {}, [])
		,definition("set_quality", "切换GPU画质档位：eco节能，high高画质，ultra超高；均使用Forward+。", {"level": {"type": "string", "enum": ["eco", "high", "ultra"]}}, ["level"])
		,definition("focus_object", "近距离观察天体表面，相机持续跟随该物体，不改变物理状态。", {"id": {"type": "integer"}}, ["id"])
		,definition("show_chart", "仅在底部聊天回复中显示实时图表，不创建其他界面；Lorenz的energy指标显示x(t)。", {"metric": {"type": "string", "enum": ["energy", "speed", "distance"]}}, ["metric"])
	]

static func definition(n: String, desc: String, properties: Dictionary, required: Array) -> Dictionary:
	return {"type": "function", "function": {"name": n, "description": desc, "parameters": {"type": "object", "properties": properties, "required": required, "additionalProperties": false}}}
