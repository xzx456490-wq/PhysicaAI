extends RefCounted
## 计算层：位置和速度采用 64 位标量数组，Vector3 只用于渲染。
## 天体单位 AU / 年 / 太阳质量；刚体 SI；混沌系统采用约化单位。

const MODES = ["orbit", "three_body", "rigid", "lorenz", "double_pendulum"]
var mode: String = "orbit"
var time: float = 0.0
var gravity: float = 9.81
var g_constant: float = 4.0 * PI * PI
var softening: float = 0.0001
var sigma: float = 10.0
var rho: float = 28.0
var beta: float = 8.0 / 3.0
var bodies: Array = []
var chaos: Array = []
var pendulum: Array = []
var initial_energy: float = 0.0
var baseline_energy: float = 0.0
var baseline_time: float = 0.0
var history: Array = []
var samples: int = 0
var rigid_state: Array = []
var paused: bool = false
var time_scale: float = 1.0

func reset(which: String = "orbit") -> void:
	mode = which
	time = 0.0
	gravity = 9.81
	g_constant = 4.0 * PI * PI
	sigma = 10.0
	rho = 28.0
	beta = 8.0 / 3.0
	bodies.clear()
	history.clear()
	rigid_state.clear()
	samples = 0
	chaos = [[0.1, 0.0, 0.0], [0.10001, 0.0, 0.0]]
	pendulum = [[2.0, 1.7, 0.0, 0.0], [2.00001, 1.7, 0.0, 0.0]]
	if mode == "orbit":
		bodies = [body("太阳", 1.0, [0.0, 0.0, 0.0], [0.0, 0.0, 0.0], 0.24), body("地球", 3.003e-6, [1.0, 0.0, 0.0], [0.0, 0.0, 2.0 * PI], 0.085), body("火星", 3.227e-7, [1.524, 0.0, 0.0], [0.0, 0.0, 2.0 * PI / sqrt(1.524)], 0.06)]
		bodies.append(body("木星", 9.5458e-4, [-5.203, 0.0, 0.0], [0.0, 0.0, -2.0 * PI / sqrt(5.203)], 0.34))
		bodies.append(body("土星", 2.858e-4, [0.0, 0.0, 9.537], [2.0 * PI / sqrt(9.537), 0.0, 0.0], 0.29))
		# 去除初始质心平移；太阳不被固定，所有天体相互作用。
		var momentum = [0.0, 0.0, 0.0]
		var total_mass: float = 0.0
		for b in bodies:
			total_mass += b.m
			for k in 3:
				momentum[k] += b.m * b.v[k]
		# 所有速度统一减去质心速度，保留预设的日心相对圆轨道速度。
		for b in bodies:
			for k in 3:
				b.v[k] -= momentum[k] / total_mass
	elif mode == "three_body":
		g_constant = 1.0
		bodies = [body("天体 A", 1.0, [-0.97000436, 0.0, 0.24308753], [0.466203685, 0.0, 0.43236573], 0.09), body("天体 B", 1.0, [0.97000436, 0.0, -0.24308753], [0.466203685, 0.0, 0.43236573], 0.09), body("天体 C", 1.0, [0.0, 0.0, 0.0], [-0.93240737, 0.0, -0.86473146], 0.09)]
	initial_energy = energy()
	baseline_energy = initial_energy
	baseline_time = 0.0

static func body(label: String, mass: float, p: Array, v: Array, radius: float = 0.1) -> Dictionary:
	return {"name": label, "m": mass, "p": p.duplicate(), "v": v.duplicate(), "radius": radius}

func accelerations() -> Array:
	var result: Array = []
	for _b in bodies:
		result.append([0.0, 0.0, 0.0])
	for i in bodies.size():
		for j in range(i + 1, bodies.size()):
			var d = [bodies[j].p[0] - bodies[i].p[0], bodies[j].p[1] - bodies[i].p[1], bodies[j].p[2] - bodies[i].p[2]]
			var r2: float = d[0] * d[0] + d[1] * d[1] + d[2] * d[2] + softening * softening
			var factor: float = g_constant / (r2 * sqrt(r2))
			for k in 3:
				result[i][k] += factor * bodies[j].m * d[k]
				result[j][k] -= factor * bodies[i].m * d[k]
	return result

func step(dt: float) -> void:
	# 固定上界子步长；不受绘制帧率影响。
	var count: int = maxi(1, int(ceil(dt / 0.002)))
	var h: float = dt / count
	for _i in count:
		if mode in ["orbit", "three_body"]:
			verlet(h)
		elif mode == "lorenz":
			for j in chaos.size():
				chaos[j] = rk4(chaos[j], h, lorenz_derivative)
		elif mode == "double_pendulum":
			for j in pendulum.size():
				pendulum[j] = rk4(pendulum[j], h, pendulum_derivative)
		time += h

func verlet(h: float) -> void:
	var a = accelerations()
	for i in bodies.size():
		for k in 3:
			bodies[i].p[k] += bodies[i].v[k] * h + 0.5 * a[i][k] * h * h
	var a_next = accelerations()
	for i in bodies.size():
		for k in 3:
			bodies[i].v[k] += 0.5 * (a[i][k] + a_next[i][k]) * h

func lorenz_derivative(s: Array) -> Array:
	return [sigma * (s[1] - s[0]), s[0] * (rho - s[2]) - s[1], s[0] * s[1] - beta * s[2]]

func pendulum_derivative(s: Array) -> Array:
	# 等长等质量双摆，长度 1 m，质量各 1 kg；角度从竖直向下起算。
	var a: float = s[0]
	var b: float = s[1]
	var u: float = s[2]
	var v: float = s[3]
	var d: float = a - b
	var den: float = 3.0 - cos(2.0 * d)
	return [u, v, (-3.0 * gravity * sin(a) - gravity * sin(a - 2.0 * b) - 2.0 * sin(d) * (v * v + u * u * cos(d))) / den, 2.0 * sin(d) * (2.0 * u * u + 2.0 * gravity * cos(a) + v * v * cos(d)) / den]

static func rk4(s: Array, h: float, derivative: Callable) -> Array:
	var a: Array = derivative.call(s)
	var b: Array = derivative.call(add_scaled(s, a, h * 0.5))
	var c: Array = derivative.call(add_scaled(s, b, h * 0.5))
	var d: Array = derivative.call(add_scaled(s, c, h))
	var out: Array = []
	for k in s.size():
		out.append(s[k] + h / 6.0 * (a[k] + 2.0 * b[k] + 2.0 * c[k] + d[k]))
	return out

static func add_scaled(a: Array, b: Array, f: float) -> Array:
	var out: Array = []
	for k in a.size():
		out.append(a[k] + f * b[k])
	return out

func energy() -> float:
	var total: float = 0.0
	if mode in ["orbit", "three_body"]:
		for i in bodies.size():
			var b: Dictionary = bodies[i]
			for k in 3:
				total += 0.5 * b.m * b.v[k] * b.v[k]
			for j in range(i + 1, bodies.size()):
				var r2: float = softening * softening
				for k in 3:
					r2 += pow(b.p[k] - bodies[j].p[k], 2)
				total -= g_constant * b.m * bodies[j].m / sqrt(r2)
	elif mode == "double_pendulum":
		var s: Array = pendulum[0]
		total = s[2] * s[2] + 0.5 * s[3] * s[3] + s[2] * s[3] * cos(s[0] - s[1]) - gravity * (2.0 * cos(s[0]) + cos(s[1]))
	elif mode == "rigid":
		for b in rigid_state:
			total += 0.5 * b.mass * pow(b.speed, 2) + b.mass * gravity * b.position[1] + b.get("rotational_energy", 0.0)
	return total

func separation() -> float:
	if mode == "rigid" and rigid_state.size() > 1:
		return distance64(rigid_state[0].position, rigid_state[1].position)
	if mode == "lorenz":
		var v: float = 0.0
		for k in 3:
			v += pow(chaos[0][k] - chaos[1][k], 2)
		return sqrt(v)
	if mode == "double_pendulum":
		return distance64(pendulum_coordinates(0), pendulum_coordinates(1))
	if bodies.size() > 1:
		return distance64(bodies[0].p, bodies[1].p)
	return 0.0

static func distance64(a: Array, b: Array) -> float:
	var sum: float = 0.0
	for k in a.size():
		sum += (a[k] - b[k]) * (a[k] - b[k])
	return sqrt(sum)

func pendulum_coordinates(i: int) -> Array:
	var s: Array = pendulum[i]
	return [sin(s[0]) + sin(s[1]), -cos(s[0]) - cos(s[1]), 0.0]

func pendulum_tip(i: int) -> Vector3:
	var s: Array = pendulum[i]
	return Vector3(sin(s[0]) + sin(s[1]), -cos(s[0]) - cos(s[1]), 0.0)

static func vector(a: Array) -> Vector3:
	return Vector3(a[0], a[1], a[2])

func max_speed() -> float:
	var value: float = 0.0
	if mode == "lorenz":
		for state in chaos:
			value = maxf(value, distance64(lorenz_derivative(state), [0.0, 0.0, 0.0]))
	elif mode == "double_pendulum":
		for s in pendulum:
			var tip_v = [s[2] * cos(s[0]) + s[3] * cos(s[1]), s[2] * sin(s[0]) + s[3] * sin(s[1]), 0.0]
			value = maxf(value, maxf(abs(s[2]), distance64(tip_v, [0.0, 0.0, 0.0])))
	for b in bodies:
		value = maxf(value, distance64(b.v, [0.0, 0.0, 0.0]))
	for b in rigid_state:
		value = maxf(value, b.speed)
	return value

func sample() -> Dictionary:
	var row = {"time": time, "energy": energy(), "speed": max_speed(), "distance": separation()}
	if mode == "lorenz":
		row["signal"] = chaos[0][0]
	else:
		row["signal"] = row.energy
	history.append(row)
	if history.size() > 1800:
		history.pop_front()
	samples += 1
	return row

func snapshot() -> Dictionary:
	return {"schema": 1, "mode": mode, "time": time, "gravity": gravity, "g_constant": g_constant, "sigma": sigma, "rho": rho, "beta": beta, "bodies": bodies.duplicate(true), "chaos": chaos.duplicate(true), "pendulum": pendulum.duplicate(true), "initial_energy": initial_energy, "baseline_energy": baseline_energy, "baseline_time": baseline_time, "rigid_state": rigid_state.duplicate(true), "history": history.duplicate(true), "samples": samples, "paused": paused, "time_scale": time_scale}

func restore(data: Dictionary) -> void:
	mode = data.mode
	time = data.time
	gravity = data.gravity
	g_constant = data.g_constant
	sigma = data.sigma
	rho = data.rho
	beta = data.beta
	bodies = data.bodies.duplicate(true)
	chaos = data.chaos.duplicate(true)
	pendulum = data.pendulum.duplicate(true)
	initial_energy = data.initial_energy
	baseline_energy = data.baseline_energy
	baseline_time = data.baseline_time
	rigid_state = data.rigid_state.duplicate(true)
	history = data.history.duplicate(true)
	samples = data.samples
	paused = data.paused
	time_scale = data.time_scale

func rebaseline() -> void:
	baseline_energy = energy()
	baseline_time = time
	history.clear()
	samples = 0

func statistics() -> Dictionary:
	return {"mode": mode, "time": time, "units": units(), "energy": energy() if mode != "lorenz" else null, "energy_baseline": baseline_energy if mode != "lorenz" else null, "baseline_time": baseline_time, "relative_energy_change": (energy() - baseline_energy) / maxf(abs(baseline_energy), 1e-12) if mode != "lorenz" else null, "max_speed": max_speed(), "distance": separation(), "retained_samples": history.size(), "total_samples": samples, "last_samples": history.slice(maxi(0, history.size() - 30)), "note": "洛伦兹系统耗散，无机械能定义；刚体能量含平动/转动/重力势能，接触耗散与求解误差均可能改变能量。"}

func units() -> String:
	if mode == "orbit":
		return "AU · yr · M☉；能量 M☉·AU²/yr²；显示半径夸大"
	if mode == "three_body":
		return "约化单位：当前 G=" + str(g_constant) + "；显示半径仅示意"
	if mode == "lorenz":
		return "无量纲 Lorenz；时间为方程时间"
	return "m · s · kg；能量 J"
