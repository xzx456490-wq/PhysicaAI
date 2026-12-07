extends RefCounted
## 计算层：位置和速度采用 64 位标量数组，Vector3 只用于渲染。
## 天体单位 AU / 年 / 太阳质量；刚体 SI；混沌系统采用约化单位。

const SolarCatalog = preload("res://scripts/solar_catalog.gd")
const KINDS = ["star", "planet", "moon", "black_hole", "asteroid", "body", "custom"]
const LIMIT_STEPS = 256
const EVENT_LIMIT = 64
const RS_AU_PER_SOLAR = 1.97413e-8 # 2GM_sun/c², AU
var events: Array = []
var collision_mode: String = "merge"
var step_issue: String = ""
var last_orbit_work: int = 0
var orbit_work_limit: int = LIMIT_STEPS
var topology_revision: int = 0
var _next_uid: int = 0
var _next_event: int = 1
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
	topology_revision += 1
	step_issue = ""
	collision_mode = "merge"
	events = []
	_next_event = 1
	_next_uid = 0
	softening = 1e-9 if mode == "orbit" else 0.0001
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
		bodies = SolarCatalog.bodies()
		_migrate_bodies()
	elif mode == "three_body":
		g_constant = 1.0
		bodies = [body("天体 A", 1.0, [-0.97000436, 0.0, 0.24308753], [0.466203685, 0.0, 0.43236573], 0.09), body("天体 B", 1.0, [0.97000436, 0.0, -0.24308753], [0.466203685, 0.0, 0.43236573], 0.09), body("天体 C", 1.0, [0.0, 0.0, 0.0], [-0.93240737, 0.0, -0.86473146], 0.09)]
	initial_energy = energy()
	baseline_energy = initial_energy
	baseline_time = 0.0

static func body(label: String, mass: float, p: Array, v: Array, radius: float = 0.1) -> Dictionary:
	return {"name": label, "m": mass, "p": p.duplicate(), "v": v.duplicate(), "radius": radius}

static func schwarzschild_radius_au(mass_solar: float) -> float:
	return RS_AU_PER_SOLAR * mass_solar

func allocate_uid() -> int:
	var value := _next_uid
	_next_uid += 1
	return value

func _migrate_bodies() -> void:
	var catalog := {}
	for seed_body in SolarCatalog.bodies():
		catalog[seed_body.name] = seed_body
	for b in bodies:
		if b.has("uid"):
			_next_uid = maxi(_next_uid, int(b.uid) + 1)
	for b in bodies:
		if not b.has("uid"):
			b.uid = allocate_uid()
		else:
			b.uid = int(b.uid)
		var reference: Dictionary = catalog.get(b.name, {})
		if not b.has("kind"):
			b.kind = reference.get("kind", "planet")
		if not b.has("physical_radius"):
			# A legacy draw radius has no physical interpretation. Unknown objects stay point-like.
			b.physical_radius = reference.get("physical_radius", 0.0)
		if b.kind == "black_hole":
			b.physical_radius = schwarzschild_radius_au(b.m)

static func _bh(b: Dictionary) -> bool:
	return b.get("kind", "") == "black_hole"

static func _contact(a: Dictionary, b: Dictionary) -> float:
	var x := _bh(a)
	var y := _bh(b)
	if x or y:
		# Capture of the partner's CENTER, not its exaggerated visual mesh or Roche radius.
		return (schwarzschild_radius_au(a.m) if x else 0.0) + (schwarzschild_radius_au(b.m) if y else 0.0)
	return float(a.get("physical_radius", 0.0)) + float(b.get("physical_radius", 0.0))

func _merge(i: int, j: int, event_time: float) -> void:
	var a: Dictionary = bodies[i]
	var b: Dictionary = bodies[j]
	var capture := _bh(a) or _bh(b)
	if (_bh(b) and not _bh(a)) or (_bh(a) == _bh(b) and b.m > a.m):
		a = bodies[j]
		b = bodies[i]
		j = i
	var combined: float = a.m + b.m
	var speed := distance64(a.v, b.v)
	var impact_energy: float = 0.5 * a.m * (b.m / combined) * speed * speed
	var r_before: float = a.get("physical_radius", 0.0)
	var total_radius := pow(pow(r_before, 3) + pow(float(b.get("physical_radius", 0.0)), 3), 1.0/3.0)
	# Uniform-sphere gravitational binding energy of a volume-equivalent remnant.
	# Not a fitted disruption law. Material strength, heat, radiation & detailed ejecta are not solved.
	var binding := 0.6 * g_constant * combined * combined / maxf(total_radius, 1e-30)
	var disrupted := not capture and total_radius > 0.0 and impact_energy > 2.0 * binding
	var original_size := bodies.size()
	var relative: Array = []
	for k in 3:
		relative.append(b.v[k] - a.v[k])
		a.p[k] += (b.p[k] - a.p[k]) * (b.m / combined)
		a.v[k] += (b.v[k] - a.v[k]) * (b.m / combined)
	var center: Array = a.p.duplicate()
	a.m = combined
	if capture:
		a.physical_radius = schwarzschild_radius_au(combined)
	else:
		a.physical_radius = total_radius
		if r_before > 0.0:
			a.radius = clampf(a.radius * (total_radius/r_before), 1e-4, 10.0)
	var record := {"event_id": _next_event, "type": "capture" if capture else ("fragment" if disrupted else "merge"), "time": event_time,
		"survivor_uid": a.get("uid", -1), "removed_uid": b.get("uid", -1), "survivor": a.name, "removed": b.name,
		"mass_after": combined, "position": center, "impact_energy": impact_energy, "impact_speed": speed,
		"binding_estimate": binding}
	bodies.remove_at(j)
	if disrupted:
		record["fragment_uids"] = _disperse(a, combined, total_radius, impact_energy, binding, relative, original_size < 64)
	events.append(record)
	_next_event += 1
	if events.size() > EVENT_LIMIT:
		events.pop_front()
	topology_revision += 1

# Deterministic, bounded debris model. Translating a mass-weighted zero-mean pattern
# conserves total momentum and center of mass. Only 30% of energy above threshold
# becomes resolved ejecta motion. The rest is not modeled as gas, heat, or light yield.
func _disperse(parent: Dictionary, mass: float, radius_au: float, energy_in: float, binding: float, relative: Array, allow_three: bool) -> Array:
	var weights: Array = [0.5, 0.3, 0.2] if allow_three else [0.6, 0.4]
	var norm := distance64(relative, [0.0, 0.0, 0.0])
	var unit := [relative[0]/norm, relative[1]/norm, relative[2]/norm]
	var tangent := [-unit[2], 0.0, unit[0]] if absf(unit[1]) < 0.9 else [0.0, unit[2], -unit[1]]
	var tangent_norm := distance64(tangent,[0.0, 0.0, 0.0])
	for k in 3: tangent[k] /= tangent_norm
	var directions: Array = []
	var mean := [0.0, 0.0, 0.0]
	for n in weights.size():
		var angle := TAU * n / float(weights.size())
		var direction := []
		for k in 3:
			direction.append(unit[k] * cos(angle) + tangent[k] * sin(angle))
			mean[k] += weights[n] * direction[k]
		directions.append(direction)
	var inertia := 0.0
	for n in weights.size():
		for k in 3:
			directions[n][k] -= mean[k]
			inertia += weights[n] * directions[n][k] * directions[n][k]
	var kick := sqrt(0.6 * (energy_in - 2.0 * binding) / (mass * inertia))
	var center: Array = parent.p.duplicate()
	var drift: Array = parent.v.duplicate()
	var draw: float = parent.radius
	var ids := []
	for n in weights.size():
		var piece: Dictionary = parent if n == 0 else parent.duplicate(true)
		if n > 0:
			piece.uid = allocate_uid()
			piece.name = ("碎片#" + str(piece.uid))
			bodies.append(piece)
		ids.append(piece.uid)
		piece.kind = "asteroid"
		piece.m = mass * weights[n]
		piece.physical_radius = radius_au * pow(weights[n], 1.0/3.0)
		piece.radius = clampf(draw * pow(weights[n], 1.0/3.0), 1e-4, 10.0)
		for k in 3:
			piece.p[k] = center[k] + directions[n][k] * radius_au * 1.15
			piece.v[k] = drift[k] + directions[n][k] * kick
	return ids

func _halt(reason: String) -> void:
	step_issue = reason
	paused = true

func _valid_orbit_state() -> bool:
	if not is_finite(g_constant) or g_constant <= 0.0 or not is_finite(time):
		return false
	for b in bodies:
		var radius_au: float = b.get("physical_radius", 0.0)
		if not is_finite(b.m) or b.m <= 0.0 or b.m > 1e15 or not is_finite(radius_au) or radius_au < 0.0:
			return false
		for k in 3:
			if not is_finite(b.p[k]) or not is_finite(b.v[k]) or absf(b.p[k]) > 1e9 or absf(b.v[k]) > 1e9:
				return false
	return true

# One pair scan simultaneously chooses the local step and checks for contact.
# Capping by both r/v and sqrt(r³/GM) resolves fast fly-bys, not just circular orbits.
func _orbital_slice(remaining: float, near_pairs: Array) -> float:
	var h := minf(remaining, 0.002)
	for i in bodies.size():
		var a: Dictionary = bodies[i]
		for j in range(i + 1, bodies.size()):
			var b: Dictionary = bodies[j]
			var dx: float = b.p[0] - a.p[0]
			var dy: float = b.p[1] - a.p[1]
			var dz: float = b.p[2] - a.p[2]
			var r2 := dx * dx + dy * dy + dz * dz
			if collision_mode == "merge":
				var contact := _contact(a, b)
				if contact > 0.0 and r2 <= contact * contact:
					_merge(i, j, time)
					return -1.0 # Rescan: topology changed at the current time.
				if contact > 0.0 and r2 < 4.0 * (contact * contact + softening * softening):
					near_pairs.append(Vector2i(i, j))
			var eff2 := r2 + softening * softening
			var local_period := sqrt(eff2 * sqrt(eff2) / (g_constant * (a.m + b.m)))
			h = minf(h, 0.055 * local_period)
			var vx: float = b.v[0] - a.v[0]
			var vy: float = b.v[1] - a.v[1]
			var vz: float = b.v[2] - a.v[2]
			var vv := vx * vx + vy * vy + vz * vz
			if vv > 0.0:
				h = minf(h, 0.12 * sqrt(eff2 / vv))
	return h

func _step_orbit(dt: float) -> void:
	last_orbit_work = 0
	if not _valid_orbit_state() or not is_finite(dt) or dt < 0.0:
		_halt("数值状态或步长无效；已暂停，请撤销或调整参数。")
		return
	step_issue = ""
	var remaining := dt
	for _step in mini(LIMIT_STEPS, orbit_work_limit):
		if remaining <= 0.0:
			return
		last_orbit_work += 1
		var near_pairs: Array = []
		var h := _orbital_slice(remaining, near_pairs)
		if h < 0.0:
			continue
		if not is_finite(h) or h <= 0.0 or time + h == time:
			_halt("近遇步长低于当前时间精度；已暂停。可撤销、调低倍率或移开天体。")
			return
		# A bounded-size checkpoint lets a failed update return to the last finite state.
		var old_p: Array = []
		var old_v: Array = []
		for b in bodies:
			old_p.append(b.p.duplicate())
			old_v.append(b.v.duplicate())
		verlet(h)
		if not _valid_orbit_state():
			for i in bodies.size():
				bodies[i].p = old_p[i]
				bodies[i].v = old_v[i]
			_halt("数值超出可解析范围；已回到上一有效子步并暂停。")
			return
		# Relative drift chord vs. physical contact sphere, catching grazing crossings whose
		# endpoints are both outside. Choose the first crossing, then resume the remaining time.
		var earliest := 1.0
		var pair_i := -1
		var pair_j := -1
		for pair in near_pairs:
			var i: int = pair.x
			var j: int = pair.y
			var r := _contact(bodies[i], bodies[j])
			if r <= 0.0: continue
			var aa := 0.0
			var bb := 0.0
			var cc := -r*r
			for k in 3:
				var start: float = old_p[j][k] - old_p[i][k]
				var shift: float = (bodies[j].p[k] - bodies[i].p[k]) - start
				aa += shift * shift
				bb += start * shift
				cc += start * start
			if aa <= 0.0 or bb >= 0.0: continue
			var disc := bb*bb - aa*cc
			if disc < 0.0: continue
			var frac := cc / (-bb + sqrt(disc))
			if frac >= 0.0 and frac <= earliest:
				earliest = frac
				pair_i = i
				pair_j = j
		if pair_i >= 0:
			for i in bodies.size():
				for k in 3:
					bodies[i].p[k] = lerpf(old_p[i][k], bodies[i].p[k], earliest)
					bodies[i].v[k] = lerpf(old_v[i][k], bodies[i].v[k], earliest)
			h *= earliest
			_merge(pair_i, pair_j, time + h)
		time += h
		remaining -= h
	if remaining > 0.0:
		_halt("近遇或请求时间跨度超过子步预算；保留已实际计算的时间并暂停，请降低时间倍率或调整初态。")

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
	if mode == "orbit":
		_step_orbit(dt)
		return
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
	return {"events": events.duplicate(true), "collision_mode": collision_mode, "next_uid": _next_uid, "next_event": _next_event, "step_issue": step_issue, "schema": 1, "mode": mode, "time": time, "gravity": gravity, "g_constant": g_constant, "sigma": sigma, "rho": rho, "beta": beta, "bodies": bodies.duplicate(true), "chaos": chaos.duplicate(true), "pendulum": pendulum.duplicate(true), "initial_energy": initial_energy, "baseline_energy": baseline_energy, "baseline_time": baseline_time, "rigid_state": rigid_state.duplicate(true), "history": history.duplicate(true), "samples": samples, "paused": paused, "time_scale": time_scale}

func restore(data: Dictionary) -> void:
	mode = data.mode
	time = data.time
	gravity = data.gravity
	g_constant = data.g_constant
	sigma = data.sigma
	rho = data.rho
	beta = data.beta
	bodies = data.bodies.duplicate(true)
	topology_revision += 1
	softening = 1e-9 if mode == "orbit" else 0.0001
	events = data.get("events", []).duplicate(true)
	collision_mode = data.get("collision_mode", "merge")
	step_issue = data.get("step_issue", "")
	_next_uid = int(data.get("next_uid", 0))
	_next_event = int(data.get("next_event", 1))
	if mode == "orbit":
		_migrate_bodies()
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
	return {"mode": mode, "time": time, "collision_mode": collision_mode, "last_events": events.slice(maxi(0, events.size()-10)), "step_issue": step_issue, "units": units(), "energy": energy() if mode != "lorenz" else null, "energy_baseline": baseline_energy if mode != "lorenz" else null, "baseline_time": baseline_time, "relative_energy_change": (energy() - baseline_energy) / maxf(abs(baseline_energy), 1e-12) if mode != "lorenz" else null, "max_speed": max_speed(), "distance": separation(), "retained_samples": history.size(), "total_samples": samples, "last_samples": history.slice(maxi(0, history.size() - 30)), "note": "洛伦兹系统耗散，无机械能定义；刚体能量含平动/转动/重力势能，接触耗散与求解误差均可能改变能量。"}

func units() -> String:
	if mode == "orbit":
		return "AU · yr · M☉；能量 M☉·AU²/yr²；显示半径夸大"
	if mode == "three_body":
		return "约化单位：当前 G=" + str(g_constant) + "；显示半径仅示意"
	if mode == "lorenz":
		return "无量纲 Lorenz；时间为方程时间"
	return "m · s · kg；能量 J"
