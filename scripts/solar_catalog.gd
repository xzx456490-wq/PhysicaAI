extends RefCounted
## New scenes: frozen NASA/JPL J2000 TDB body-center states. Saved scenes keep their own states.
## Positions AU, velocities AU/year, masses solar; XZ is the ecliptic.
const AU_KM = 149597870.7
const SOLAR_MASS_1E24_KG = 1988410.0
const MOON_MASS = 4902.800118 / 132712440041.27942
# name, mass (10^24 kg), mean radius (km), display radius,
# a, e, i, mean longitude, longitude of perihelion, ascending node (JPL Table 1).
const PLANETS = [
	["地球", 5.97217, 6371.0084, 0.085, 1.00000261, 0.01671123, -0.00001531, 100.46457166, 102.93768193, 0.0],
	["火星", 0.641691, 3389.5, 0.060, 1.52371034, 0.09339410, 1.84969142, -4.55343205, -23.94362959, 49.55953891],
	["木星", 1898.125, 69911.0, 0.340, 5.20288700, 0.04838624, 1.30439695, 34.39644051, 14.72847983, 100.47390909],
	["土星", 568.317, 58232.0, 0.290, 9.53667594, 0.05386179, 2.48599187, 49.95424423, 92.59887831, 113.66242448],
	["水星", 0.330103, 2439.4, 0.050, 0.38709927, 0.20563593, 7.00497902, 252.25032350, 77.45779628, 48.33076593],
	["金星", 4.86731, 6051.8, 0.083, 0.72333566, 0.00677672, 3.39467605, 181.97909950, 131.60246718, 76.67984255],
	["天王星", 86.8099, 25362.0, 0.175, 19.18916464, 0.04725744, 0.77263783, 313.23810451, 170.95427630, 74.01692503],
	["海王星", 102.4092, 24622.0, 0.166, 30.06992276, 0.00859048, 1.77004347, -55.12002969, 44.96476227, 131.78422574],
]

static func _body(id: int, label: String, mass: float, km: float, visual: float, kind: String, state: Array) -> Dictionary:
	return {"uid": id, "name": label, "m": mass, "physical_radius": km / AU_KM,
		"radius": visual, "kind": kind, "p": state[0], "v": state[1]}

static func _state(a: float, e: float, i_deg: float, omega_deg: float,
		node_deg: float, mean_deg: float, total_mass: float) -> Array:
	var inc := deg_to_rad(i_deg)
	var omega := deg_to_rad(omega_deg)
	var node := deg_to_rad(node_deg)
	var mean_anomaly := wrapf(deg_to_rad(mean_deg), -PI, PI)
	var ecc_anomaly := mean_anomaly
	for _iteration in 10:
		ecc_anomaly -= (ecc_anomaly - e * sin(ecc_anomaly) - mean_anomaly) / (1.0 - e * cos(ecc_anomaly))
	var c := cos(ecc_anomaly)
	var s := sin(ecc_anomaly)
	var b := sqrt(1.0 - e * e)
	var speed := TAU * sqrt(total_mass / a) / (1.0 - e * c)
	# Rotate the periapsis and transverse unit vectors into ecliptic (X,Y,Z),
	# mapped into display (X,Z,Y). Keep double scalars; render Vector3 is float32.
	var u := [cos(node)*cos(omega) - sin(node)*sin(omega)*cos(inc), sin(omega)*sin(inc),
		sin(node)*cos(omega) + cos(node)*sin(omega)*cos(inc)]
	var w := [-cos(node)*sin(omega) - sin(node)*cos(omega)*cos(inc), cos(omega)*sin(inc),
		-sin(node)*sin(omega) + cos(node)*cos(omega)*cos(inc)]
	var p := [0.0, 0.0, 0.0]
	var v := [0.0, 0.0, 0.0]
	for k in 3:
		p[k] = a * ((c-e)*u[k] + b*s*w[k])
		v[k] = speed * (-s*u[k] + b*c*w[k])
	return [p, v]

static func _legacy_approximate_bodies() -> Array:
	var result := [_body(0, "太阳", 1.0, 695700.0, 0.24, "star", [[0.0,0.0,0.0],[0.0,0.0,0.0]])]
	for row in PLANETS:
		var mass: float = row[1] / SOLAR_MASS_1E24_KG
		var orbit_mass: float = mass + (MOON_MASS if row[0] == "地球" else 0.0)
		var state := _state(row[4], row[5], row[6], row[8]-row[9], row[9], row[7]-row[8], 1.0+orbit_mass)
		result.append(_body(result.size(), row[0], mass, row[2], row[3], "planet", state))
	# JPL's Earth entry represents the Earth–Moon barycenter. Split both state
	# vectors, preserving that barycenter exactly rather than pinning either body.
	var earth: Dictionary = result[1]
	var em_mass: float = earth.m + MOON_MASS
	var relative := _state(384400.0 / AU_KM, 0.0554, 5.16, 318.15, 125.08, 135.27, em_mass)
	var moon := _body(9, "月球", MOON_MASS, 1737.4, 0.030, "moon", [earth.p.duplicate(), earth.v.duplicate()])
	for k in 3:
		earth.p[k] -= relative[0][k] * MOON_MASS / em_mass
		earth.v[k] -= relative[1][k] * MOON_MASS / em_mass
		moon.p[k] += relative[0][k] * earth.m / em_mass
		moon.v[k] += relative[1][k] * earth.m / em_mass
	result.append(moon)
	return _center_ten(result)

static func _center_ten(result: Array) -> Array:
	var mass_sum := 0.0
	var moment := [0.0, 0.0, 0.0]
	var momentum := [0.0, 0.0, 0.0]
	for body in result:
		mass_sum += body.m
		for k in 3:
			moment[k] += body.m * body.p[k]
			momentum[k] += body.m * body.v[k]
	for body in result:
		for k in 3:
			body.p[k] -= moment[k] / mass_sum
			body.v[k] -= momentum[k] / mass_sum
	return result

# The release excludes docs/*: include only the checked, short, derived numeric
# resource at runtime. Each row stores UID, NAIF ID, JPL X,Y,Z,VX,VY,VZ.
const SEED_FILE := "res://assets/ephemeris/j2000_ssb_seed.tres"
const SEED_SHA256 := "be1897b46b8a8af068484c4f371fbd44b372e6589c3d88aabfba8956bdf01d49"
const SCIENCE_SHA256 := "37522d927126964b7f3eb34fc16874ecddca370dbdad2773b9cdb3889e2440cc"
const BODY_IDS := [10,399,499,599,699,199,299,799,899,301]
static var _warned_fallback := false

static func _decode_seed(payload: String) -> Array:
	if payload.sha256_text() != SEED_SHA256:
		return []
	var lines := payload.split("\n")
	if lines.size()!=11 or lines[0]!=SCIENCE_SHA256:
		return []
	var states := []
	for i in 10:
		var row := lines[i+1].split(",")
		if row.size()!=8 or row[0]!=str(i) or row[1]!=str(BODY_IDS[i]):
			return []
		var num := []
		for j in range(2,8):
			if not row[j].is_valid_float(): return []
			var value := row[j].to_float()
			if not is_finite(value): return []
			num.append(value)
		# Existing lab & camera define the ecliptic as XZ. One axis swap
		# on BOTH vectors, AU/day -> AU/Julian-year exactly once.
		states.append([[num[0],num[2],num[1]],[num[3]*365.25,num[5]*365.25,num[4]*365.25]])
	return states

static func bodies() -> Array:
	var states := []
	if ResourceLoader.exists(SEED_FILE):
		var packed := ResourceLoader.load(SEED_FILE) as Resource
		if packed != null and typeof(packed.get_meta("jpl_vectors","")) == TYPE_STRING:
			states = _decode_seed(packed.get_meta("jpl_vectors",""))
	if states.is_empty():
		# Missing or locally damaged pack: preserve a runnable sandbox but
		# explicitly identify the fallback. Never accept a partial hybrid.
		if not _warned_fallback:
			push_warning("JPL 初值缺失或校验失败；使用旧版近似 J2000 轨道，不是 Horizons 状态。")
			_warned_fallback = true
		return _legacy_approximate_bodies()
	var result := [_body(0,"太阳",1.0,695700.0,0.24,"star",states[0])]
	for row in PLANETS:
		var uid := result.size()
		result.append(_body(uid,row[0],row[1]/SOLAR_MASS_1E24_KG,row[2],row[3],"planet",states[uid]))
	result.append(_body(9,"月球",MOON_MASS,1737.4,0.030,"moon",states[9]))
	# Same translation and boost for all 10, including the Sun. Keeps all
	# relative states; the live origin is the modeled COM, not the exact SSB.
	return _center_ten(result)
