extends RefCounted
## 计算层：位置和速度采用 64 位标量数组，Vector3 只用于渲染。
## 天体单位 AU / 年 / 太阳质量；刚体 SI；混沌系统采用约化单位。

const CollisionTimeline = preload("res://scripts/solar_collision_timeline.gd")
# Session-only contact snapshots. Forecast clones do not retain these large states.
var capture_collision_frames := false
var collision_frames: Array = []
const SolarCatalog = preload("res://scripts/solar_catalog.gd")
const KINDS = ["star", "planet", "moon", "black_hole", "asteroid", "body", "custom"]
const LIMIT_STEPS = 256
const EVENT_LIMIT = 64
const RS_AU_PER_SOLAR = 1.97413e-8 # 2GM_sun/c², AU
var events: Array = []
# Non-terminal material contacts: at most one cue per entry, independent of draw radius.
var _surface_transits := {}
# Desktop viewport owns ordinary disc contacts; numerical experiments stay
# camera-independent. Runtime presentation policy is not part of saved physics.
var display_contact_mode:bool=false
var collision_mode: String = "merge"
var step_issue: String = ""
var last_orbit_work: int = 0
var orbit_work_limit: int = LIMIT_STEPS
var last_orbit_pairs: int = 0
var orbit_pair_limit: int = 9223372036854775807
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
	collision_frames.clear()
	_surface_transits.clear()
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

## Proportionally scaled two-impact fixture. Nothing is fired or scripted after initialization.
func impact_demo_state() -> Dictionary:
	# Save through a temporary instance so calling this does not touch the live sandbox.
	var demo = get_script().new()
	demo.reset("orbit")
	demo.time_scale = 0.1
	demo.paused = false
	demo.bodies.clear()
	var scale := 20.0
	var speed_scale := 1.0/sqrt(scale)
	# C starts downrange on the A+B barycentric trajectory; no event is scheduled.
	var fixture := [
		["撞击目标", 3e-6, [-0.004,0.0,0.0], [5.0,0.0,0.0], 0.001],
		["撞入行星", 1e-6, [0.004,0.00065,0.0], [-2.0,0.0,0.0], 0.001],
		["下游行星", 6e-7, [0.0075,0.0001625,0.0], [0.1,0.0,0.0], 0.0005],
	]
	for n in fixture.size():
		var seed: Array = fixture[n]
		var b := body(seed[0], seed[1], seed[2], seed[3], 1.1 * seed[4] * scale)
		b.merge({"uid":n, "kind":"planet", "physical_radius":seed[4] * scale})
		for k in 3:
			b.p[k] *= scale
			b.v[k] *= speed_scale
		demo.bodies.append(b)
	demo.initial_energy = demo.energy()
	demo.rebaseline()
	return demo.snapshot()

# A comparison experiment, not a scripted collision: one compact point probe begins at rest
# relative to the hole; the other starts with tangential near-circular speed.
func black_hole_demo_state() -> Dictionary:
	var demo = get_script().new()
	demo.reset("orbit")
	var mass := 10.0
	var outer := 1.5
	var seeds := [
		["演示黑洞", "black_hole", mass, [0.0,0.0,0.0], [0.0,0.0,0.0], schwarzschild_radius_au(mass), 0.14],
		["直落质点", "body", 3.00349e-6, [1.0,0.0,0.0], [0.0,0.0,0.0], 0.0, 0.085],
		["绕行行星", "planet", 3.00349e-6, [0.0,0.0,outer], [sqrt(demo.g_constant*mass/outer),0.0,0.0], 6371.0084/149597870.7, 0.085]]
	demo.bodies.clear()
	for seed in seeds:
		var b := body(seed[0],seed[2],seed[3],seed[4],seed[6])
		b.merge({"uid":demo.allocate_uid(),"kind":seed[1],"physical_radius":seed[5]})
		demo.bodies.append(b)
	demo.rebaseline()
	demo.initial_energy = demo.baseline_energy
	return demo.snapshot()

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
		for key in ["last_impact_id", "impact_generation"]:
			if b.has(key): b[key] = int(b[key])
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

# The picture rule the user settled on (2026-12-09): a body is swallowed when it
# touches the black ball drawn on screen, not when its centre crosses the
# Schwarzschild radius. The ball is the author's draw radius in world units,
# capped at HOLE_PORTRAIT_LIMIT, in the same units the renderer draws it:
# mesh radius = body.radius * 2.0, WORLD_PER_AU = 5.0. The accretion disk is
# a separate, much larger quad and is NOT part of the ball. The solver reads
# only this body-dict value, never live render state.
# A zero-radius tidal parcel is a point: it is captured when its centre
# reaches the ball surface. A tiny hole still swallows a whole star on
# contact; that is the rule as decided, not an exception.
static func black_ball_radius_au(b: Dictionary) -> float:
	if not _bh(b):
		return 0.0
	var draw: float = clampf(float(b.get("radius", 0.0)), 0.0001, 10.0)
	return minf(draw * 2.0, 0.40) / 5.0

static func _contact(a: Dictionary, b: Dictionary) -> float:
	var x := _bh(a)
	var y := _bh(b)
	if x or y:
		# Black-ball surface contact: the hole's drawn ball plus the partner's
		# true physical radius (0 for a tidal parcel, so its centre must
		# reach the ball). This replaces centre-crosses-Rs capture.
		var ball := (black_ball_radius_au(a) if x else 0.0) + (black_ball_radius_au(b) if y else 0.0)
		var matter := (0.0 if x else float(a.get("physical_radius", 0.0))) + (0.0 if y else float(b.get("physical_radius", 0.0)))
		return ball + matter
	return float(a.get("physical_radius", 0.0)) + float(b.get("physical_radius", 0.0))

# Newtonian single-passage estimate for a self-gravitating extended target;
# no material constants, partial disruption, delay, relativity or accretion prescription.
# This is NEVER a capture radius. A point parcel has no resolved interior to disrupt.
static func tidal_radius_au(a: Dictionary, b: Dictionary) -> float:
	if _bh(a) == _bh(b): return 0.0
	var hole: Dictionary = a if _bh(a) else b
	var body_: Dictionary = b if _bh(a) else a
	var r := float(body_.get("physical_radius", 0.0))
	if r <= 0.0: return 0.0
	return r * pow(float(hole.m), 1.0/3.0) / pow(float(body_.m), 1.0/3.0)

# Rs is the true horizon (kept for reporting), Rt disrupts a self-gravitating
# body, Rbody+Rs marks actual first surface contact. Under the black-ball rule
# (2026-12-09) the envelope sphere always lies inside the capture sphere, so
# a live pair never records a surface transit any more; this function only
# validates events recorded by older versions. Gas drag/accretion is not solved.
static func material_surface_au(a: Dictionary, b: Dictionary) -> float:
	if _bh(a)==_bh(b): return 0.0
	var hole:Dictionary = a if _bh(a) else b
	var target:Dictionary = b if _bh(a) else a
	var radius:=float(target.get("physical_radius",0.0))
	return radius+schwarzschild_radius_au(hole.m) if radius>0.0 else 0.0

static func _transit_key(a: Dictionary, b: Dictionary) -> String:
	return "%d:%d" % [mini(int(a.uid),int(b.uid)), maxi(int(a.uid),int(b.uid))]

# No live caller under the black-ball rule (2026-12-09): a pair reaching the
# envelope is already captured by the ball. Kept so saves recorded by older
# versions still restore, validate and describe their surface transits.
func _surface_transit(i:int,j:int,event_time:float) -> void:
	var a:Dictionary=bodies[i]; var b:Dictionary=bodies[j]
	var hole:Dictionary=a if _bh(a) else b
	var target:Dictionary=b if _bh(a) else a
	var before:=snapshot() if capture_collision_frames else {}
	if capture_collision_frames: before.time=event_time
	var delta:=CollisionTimeline.delta(hole.p,target.p)
	var normal:=_bisector(delta,[1.,0.,0.])
	var contact:=add_scaled(target.p,normal,float(target.physical_radius))
	_surface_transits[_transit_key(a,b)]=[int(target.uid),int(hole.uid)]
	var e:={"event_id":_next_event,"type":"surface_transit",
		"cause":"stellar_envelope_contact" if target.kind=="star" else "material_surface_contact","time":event_time,
		"source_uid":hole.uid,"hole_uid":hole.uid,"source_name":hole.name,"source_mass_solar":hole.m,
		"target_uid":target.uid,"target_kind":target.kind,"survivor_uid":target.uid,"survivor":target.name,
		"removed_uid":-1,"removed":"","mass_after":target.m,"target_radius_au":target.physical_radius,
		"separation_au":sqrt(_dot(delta,delta)),"horizon_au":schwarzschild_radius_au(hole.m),
		"position":target.p.duplicate(),"contact_position":contact,"contact_normal":normal}
	if target.kind=="star": e.star_uid=int(target.uid)
	_remember_event(e,before,event_time,false)

# Two Lagrangian mass parcels sample opposite sides of the progenitor along
# the tidal gradient. Their initial velocity is inherited, not a guessed wind;
# subsequent stretching, binding and actual horizon crossings are integrated.
func _disrupt(i: int, j: int, event_time: float) -> void:
	if bodies.size() >= 64:
		_halt("潮汐解体需要两个质量团，但现场已达到 64 个天体的上限；已暂停且未吞并，请移除一个无关天体后继续。")
		return
	var hole: Dictionary = bodies[i] if _bh(bodies[i]) else bodies[j]
	var index := j if _bh(bodies[i]) else i
	var old: Dictionary = bodies[index]
	var before := snapshot() if capture_collision_frames else {}
	if capture_collision_frames: before.time = event_time
	var delta := CollisionTimeline.delta(old.p,hole.p)
	var dist := sqrt(_dot(delta,delta))
	var axis := _bisector(delta,[1.0,0.0,0.0])
	# Do not extrapolate remote sides beyond the hole for deliberately oversized user bodies.
	var offset := minf(0.8 * float(old.physical_radius),0.4 * dist)
	if old.m < 2e-300:
		_halt("潮汐质量团低于可保存的质量精度；已暂停，原天体未被移除。")
		return
	for k in 3:
		if absf(axis[k])>0.0: offset = minf(offset,(1e9-absf(old.p[k]))/absf(axis[k]))
	if offset <= 0.0 or old.p == add_scaled(old.p,axis,offset):
		_halt("潮汐质量团的初始间距低于当前位置精度；已暂停，原天体未被移除。")
		return
	var parent_id := int(old.get("last_impact_id",0))
	var generation := int(old.get("impact_generation",0)) + 1 if parent_id > 0 else 0
	var ids := []
	var details := []
	for side in [-1.0,1.0]:
		var pos: Array = old.p.duplicate()
		for k in 3: pos[k] += side * offset * axis[k]
		var id := allocate_uid()
		var piece := body("潮汐碎流#%d"%id,0.5*float(old.m),pos,old.v,clampf(float(old.radius)*pow(0.5,1.0/3.0),1e-4,10.0))
		# A parcel represents disrupted material, not another intact little
		# planet of normal density. Its physical extent is unresolved, and it
		# still exerts gravity; as a point (physical_radius 0) it is captured
		# when its centre reaches the black ball.
		piece.merge({"uid":id,"kind":"asteroid","physical_radius":0.0,"last_impact_id":_next_event,"impact_generation":generation})
		if ids.is_empty(): bodies[index]=piece
		else: bodies.append(piece)
		ids.append(id)
		details.append({"uid":id,"mass_solar":piece.m,"radius_au":0.0,"velocity_au_yr":piece.v.duplicate(),"position_au":pos})
	var record := {"event_id":_next_event,"type":"fragment","cause":"tidal_disruption","time":event_time,
		"source_uid":hole.uid,"source_name":hole.name,"source_mass_solar":hole.m,
		"tidal_radius_au":tidal_radius_au(hole,old),"horizon_au":schwarzschild_radius_au(hole.m),
		"separation_au":dist,"progenitor_radius_au":old.physical_radius,
		"survivor_uid":ids[0],"removed_uid":old.uid,"survivor":bodies[index].name,"removed":old.name,
		"mass_after":old.m,"position":old.p.duplicate(),"contact_position":old.p.duplicate(),
		"contact_normal":axis,"fragment_uids":ids,"fragment_details":details,
		"parent_event_ids":[parent_id] if parent_id>0 else [],"generation":generation}
	_remember_event(record,before,event_time)

static func _dot(a: Array, b: Array) -> float:
	return a[0]*b[0] + a[1]*b[1] + a[2]*b[2]

static func _bisector(v: Array, fallback: Array) -> Array:
	var n := sqrt(_dot(v, v))
	return [v[0]/n, v[1]/n, v[2]/n] if n > 0.0 else fallback.duplicate()

# Only the display observer may request this rule. Always resolve by stable
# UID, never old array position, because a prior touch can remove a body.
func settle_display_pair(a_uid:int,b_uid:int)->Dictionary:
	if mode!="orbit" or collision_mode!="merge" or a_uid==b_uid:return {}
	var a:=-1
	var b:=-1
	for i in bodies.size():
		if int(bodies[i].uid)==a_uid:a=i
		elif int(bodies[i].uid)==b_uid:b=i
	if a<0 or b<0 or _bh(bodies[a]) or _bh(bodies[b]):return {}
	_merge(a,b,time,"display_disc_contact")
	return events.back()

# Creating/resizing a black hole while paused has no integration chord.
# Resolve only current 3D black-ball contact. Re-scan on each capture so
# the merged ball can grow; at most n-1 real captures (no fragments).
func settle_black_ball_edits(uids:Array)->Array:
	var settled:Array=[]
	if mode!="orbit" or collision_mode!="merge" or uids.is_empty():return settled
	var affected:Dictionary={}
	for id in uids:affected[int(id)]=true
	for _scan in bodies.size():
		var found:=false
		for i in bodies.size():
			for j in range(i+1,bodies.size()):
				var x:Dictionary=bodies[i];var y:Dictionary=bodies[j]
				if not (affected.has(int(x.uid)) or affected.has(int(y.uid))):continue
				if not (_bh(x) or _bh(y)):continue
				if distance64(x.p,y.p)>_contact(x,y):continue
				_merge(i,j,time)
				var e:Dictionary=events.back()
				settled.append(e)
				affected[int(e.survivor_uid)]=true
				found=true
				break
			if found:break
		if not found:break
	return settled

func _merge(i: int, j: int, event_time: float, cause:String="") -> void:
	var a: Dictionary = bodies[i]
	var b: Dictionary = bodies[j]
	var capture := _bh(a) or _bh(b)
	if (_bh(b) and not _bh(a)) or (_bh(a) == _bh(b) and b.m > a.m):
		a = bodies[j]
		b = bodies[i]
		j = i
	var contact_before := snapshot() if capture_collision_frames else {}
	if capture_collision_frames: contact_before.time = event_time
	var measurement := CollisionTimeline.before_contact(bodies,a,b,g_constant,softening)
	var combined: float = a.m + b.m
	var mass_ratio: float = b.m / combined
	var relative := []
	var displacement := []
	var center := []
	var drift := []
	var parent_ids: Array = []
	var generation := 0
	for source in [a, b]:
		var parent_id = source.get("last_impact_id")
		if parent_id is int or parent_id is float:
			if is_finite(float(parent_id)) and parent_id > 0 and parent_id < _next_event and not int(parent_id) in parent_ids:
				parent_ids.append(int(parent_id))
				var depth = source.get("impact_generation", 0)
				if (depth is int or depth is float) and is_finite(float(depth)):
					generation = maxi(generation, int(clampf(float(depth), 0.0, float(parent_id) - 1.0)) + 1)
	parent_ids.sort()
	for k in 3:
		relative.append(b.v[k] - a.v[k])
		displacement.append(b.p[k] - a.p[k])
		center.append(a.p[k] + displacement[k] * mass_ratio)
		drift.append(a.v[k] + relative[k] * mass_ratio)
	var speed := sqrt(_dot(relative, relative))
	var direction := _bisector(relative, [0.0,0.0,0.0])
	var normal := _bisector(displacement, [-direction[0], -direction[1], -direction[2]])
	var incidence := clampf(-_dot(direction, normal), 0.0, 1.0)
	var impact_energy: float = 0.5 * a.m * mass_ratio * speed * speed
	var r_before: float = a.get("physical_radius", 0.0)
	var total_radius := pow(pow(r_before, 3) + pow(float(b.get("physical_radius", 0.0)), 3), 1.0/3.0)
	# An explicitly simplified material-free estimate: near-tangent impacts couple less
	# energy than head-on impacts. The true shock/material threshold is not modeled.
	var binding := 0.6 * g_constant * combined * combined / maxf(total_radius, 1e-30)
	var coupled := impact_energy * (0.15 + 0.85 * incidence)
	var contact_position: Array = []
	for k in 3:
		contact_position.append(a.p[k] + normal[k] * (black_ball_radius_au(a) if capture else r_before))
	var new_draw: float = a.radius
	if capture:
		# Match the mass-edit path: horizon and its depicted size grow with mass.
		# The display clamp is never fed back into _contact or the Newtonian force.
		new_draw = clampf(float(a.radius) * (combined / float(a.m)), 1e-4, 10.0)
	elif r_before > 0.0:
		new_draw = clampf(float(a.radius) * (total_radius/r_before), 1e-4, 10.0)
	# Perfectly inelastic contact: one gravitating remnant at the barycentre.
	# The energy estimates above are timeline diagnostics, not breakup triggers.
	a.p = center
	a.v = drift
	a.m = combined
	a.physical_radius = schwarzschild_radius_au(combined) if capture else total_radius
	a.radius = new_draw
	a.last_impact_id = _next_event
	a.impact_generation = generation
	var record := {"event_id": _next_event, "type": "capture" if capture else "merge",
		"time": event_time, "survivor_uid": a.get("uid", -1), "removed_uid": b.get("uid", -1), "survivor": a.name, "removed": b.name,
		"mass_after": combined, "position": center.duplicate(), "contact_position": contact_position, "impact_energy": impact_energy, "impact_speed": speed,
		"binding_estimate": binding, "coupled_energy": coupled, "incidence": incidence, "projectile_mass_fraction": mass_ratio,
		"impact_direction": direction, "contact_normal": normal, "parent_event_ids": parent_ids, "generation": generation}
	if not cause.is_empty():record["cause"]=cause
	bodies.remove_at(j)
	record["measurement"] = CollisionTimeline.after_contact(measurement,bodies,a,g_constant,softening)
	_remember_event(record,contact_before,event_time)

func _remember_event(record: Dictionary, contact_before: Dictionary, event_time: float, changed := true) -> void:
	events.append(record)
	_next_event += 1
	if events.size() > EVENT_LIMIT:
		events.pop_front()
	if capture_collision_frames:
		var contact_after := snapshot()
		contact_after.time = event_time
		collision_frames.append({"id":record.event_id,"before":contact_before,"after":contact_after,"softening":softening})
		if collision_frames.size() > CollisionTimeline.FRAME_LIMIT: collision_frames.pop_front()
	if changed:
		topology_revision += 1
		for key in _surface_transits.keys():
			if int(record.removed_uid) in _surface_transits[key]: _surface_transits.erase(key)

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

# --- Swept manual edits: a relocation must not bypass collision. ---
# The integrator's chord check (in _step_orbit) already resolves crossings
# that happen while time advances. A manual position edit is an instantaneous
# relocation, not integrated motion, so it never passes through that check:
# dragging Mercury across Earth used to overwrite p and lose the crossing.
# These two functions route an edit through the SAME thresholds the
# integrator uses (material or opaque black-ball contact), so an edit cannot do
# what the physics would forbid.
# Paused vs running: the settlement is identical in both cases and invents no
# energy. The body is moved to the crossing point, its velocity is left
# untouched, and the settlement conserves mass and momentum from the bodies'
# current velocities. Time never advances for an edit. A paused placement
# therefore collides at once instead of being parked overlapping until resume.
# Idea borrowed from REBOUND (hannorein/rebound, GPL-3.0,
# https://github.com/hannorein/rebound): every relocation is checked against
# the existing contact test, and a crossing is resolved with the same
# merge/capture routines as integrated motion. Only the idea is borrowed;
# the implementation below is original and follows this file's conventions.
func sweep_move(index: int, from_p: Array, to_p: Array) -> Dictionary:
	if collision_mode!="merge":return {}
	var self_b: Dictionary = bodies[index]
	var earliest := 1.0
	var hit := {}
	for j in bodies.size():
		if j == index: continue
		var other: Dictionary = bodies[j]
		if display_contact_mode and not (_bh(self_b) or _bh(other)):continue
		var r := _contact(self_b,other)
		var kind := "merge"
		if r <= 0.0: continue
		# Segment-sphere in the relative frame: rel(t) = s + t*u with
		# s = other - from, u = from - to. Same algebra as the integrator's
		# chord check in _step_orbit.
		var s := CollisionTimeline.delta(other.p, from_p)
		var u := CollisionTimeline.delta(from_p, to_p)
		var aa := _dot(u, u)
		if aa <= 0.0: continue
		var bb := _dot(s, u)
		var cc := _dot(s, s) - r * r
		if cc <= 0.0:
			# Already inside the threshold sphere at the start: settle now.
			if 0.0 < earliest:
				earliest = 0.0
				hit = {"other": j, "fraction": 0.0, "kind": kind}
			continue
		if bb >= 0.0: continue # Moving away; the segment cannot enter.
		var disc := bb * bb - aa * cc
		if disc < 0.0: continue
		var frac := cc / (-bb + sqrt(disc))
		if frac >= 0.0 and (frac < earliest or (frac == earliest and hit.is_empty())):
			earliest = frac
			hit = {"other": j, "fraction": frac, "kind": kind}
	return hit

# Move body `index` along from_p -> to_p and settle a crossed encounter at
# the crossing point with the same routines the integrator calls. Returns the
# hit dictionary from sweep_move ({} when nothing was crossed), so callers can
# report the event. Never advances time or changes velocities.
func apply_swept_edit(index: int, from_p: Array, to_p: Array) -> Dictionary:
	var hit := sweep_move(index, from_p, to_p)
	if hit.is_empty():
		bodies[index].p = to_p.duplicate()
		return hit
	var f := float(hit.fraction)
	var at: Array = []
	for k in 3:
		at.append(lerpf(float(from_p[k]), float(to_p[k]), f))
	bodies[index].p = at
	var other := int(hit.other)
	_merge(index,other,time)
	return hit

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
			if collision_mode == "merge" and (not display_contact_mode or _bh(a) or _bh(b)):
				var contact := _contact(a, b)
				if contact > 0.0 and r2 <= contact * contact:
					_merge(i, j, time)
					return -1.0 # Rescan: topology changed at the current time.
				var boundary := contact
				if boundary > 0.0 and r2 < 4.0 * (boundary * boundary + softening * softening):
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

# Only the interactive clock may voluntarily advance less than a requested
# display tick. Quantitative experiments and API budgets use step() unchanged.
func step_live(dt:float) -> void:
	if mode=="orbit": _step_orbit(dt,true)
	else: step(dt)

# Very small time steps during infall are legitimate, not a terminal error.
# Only relax the interactive frame budget if the timestep-determining pair is
# a real disrupted parcel and its black hole (or a sibling) near that source.
func _tidal_pair_sets_step() -> bool:
	var by_uid:={}
	for b in bodies: by_uid[int(b.uid)]=b
	var parent:={}
	for e in events:
		if e.get("cause")!="tidal_disruption" or not by_uid.has(int(e.source_uid)): continue
		var hole:Dictionary=by_uid[int(e.source_uid)]
		if not _bh(hole): continue
		for id in e.fragment_uids:
			if by_uid.has(int(id)) and distance64(by_uid[int(id)].p,hole.p)<=8.0*float(e.tidal_radius_au):
				parent[int(id)]=int(hole.uid)
	if parent.is_empty(): return false
	var fastest:=INF
	var driven:=false
	for i in bodies.size():
		var a:Dictionary=bodies[i]
		for j in range(i+1,bodies.size()):
			var b:Dictionary=bodies[j]
			var dr:=CollisionTimeline.delta(a.p,b.p); var dv:=CollisionTimeline.delta(a.v,b.v)
			var eff2:=_dot(dr,dr)+softening*softening
			var h:=0.055*sqrt(eff2*sqrt(eff2)/(g_constant*(float(a.m)+float(b.m))))
			var vv:=_dot(dv,dv)
			if vv>0.: h=minf(h,0.12*sqrt(eff2/vv))
			if h<fastest:
				fastest=h
				var pa:=int(parent.get(int(a.uid),-1)); var pb:=int(parent.get(int(b.uid),-1))
				driven=(pa==int(b.uid) or pb==int(a.uid) or (pa>=0 and pa==pb))
	return driven

func _step_orbit(dt: float, live_tick := false) -> void:
	var start_time:=time
	last_orbit_work = 0
	last_orbit_pairs = 0
	if not _valid_orbit_state() or not is_finite(dt) or dt < 0.0:
		_halt("数值状态或步长无效；已暂停，请撤销或调整参数。")
		return
	step_issue = ""
	var remaining := dt
	for _step in mini(LIMIT_STEPS, orbit_work_limit):
		if remaining <= 0.0:
			return
		var n := bodies.size()
		var count := maxi(1, (n * (n - 1)) >> 1)
		if last_orbit_pairs + count > orbit_pair_limit:
			_halt("预演天体对预算耗尽；保留已实际计算的时间。")
			return
		last_orbit_pairs += count
		last_orbit_work += 1
		var near_pairs: Array = []
		var h := _orbital_slice(remaining, near_pairs)
		if h < 0.0:
			if not step_issue.is_empty(): return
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
			var r := _contact(bodies[i],bodies[j])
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
			_merge(pair_i,pair_j,time+h)
		time += h
		remaining -= h
		if not step_issue.is_empty(): return
	if remaining > 0.0:
		# No debt, fabricated elapsed time, looser tolerance, or override of
		# caller-imposed operation/pair caps. The next rendered tick continues
		# from the last integrated state. Ordinary step(dt) still fails explicitly.
		if live_tick and time>start_time and orbit_work_limit==LIMIT_STEPS and orbit_pair_limit==9223372036854775807 and _tidal_pair_sets_step(): return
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
	var state:={"events": events.duplicate(true), "collision_mode": collision_mode, "next_uid": _next_uid, "next_event": _next_event, "step_issue": step_issue, "schema": 1, "mode": mode, "time": time, "gravity": gravity, "g_constant": g_constant, "sigma": sigma, "rho": rho, "beta": beta, "bodies": bodies.duplicate(true), "chaos": chaos.duplicate(true), "pendulum": pendulum.duplicate(true), "initial_energy": initial_energy, "baseline_energy": baseline_energy, "baseline_time": baseline_time, "rigid_state": rigid_state.duplicate(true), "history": history.duplicate(true), "samples": samples, "paused": paused, "time_scale": time_scale}

	var active:=_active_transit_pairs()
	if not active.is_empty(): state["surface_transits"]=active
	return state

# Revalidate after moving/deleting/resizing a body while paused, too.
func _active_transit_pairs() -> Array:
	var active:=[]
	if _surface_transits.is_empty(): return active
	var by_uid:={}
	for b in bodies: by_uid[int(b.uid)]=b
	for pair in _surface_transits.values():
		if not by_uid.has(pair[0]) or not by_uid.has(pair[1]): continue
		var target:Dictionary=by_uid[pair[0]]; var hole:Dictionary=by_uid[pair[1]]
		var surface:=material_surface_au(target,hole)
		if surface>0.0 and distance64(target.p,hole.p)<=surface*(1.0+1e-10):
			active.append(pair.duplicate())
	return active

func restore(data: Dictionary) -> void:
	collision_frames.clear()
	_surface_transits.clear()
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
	for event in events:
		for key in ["event_id","survivor_uid","removed_uid","source_uid","target_uid","hole_uid","star_uid","generation"]:
			if event.has(key): event[key] = int(event[key])
		for key in ["parent_event_ids","fragment_uids"]:
			if event.has(key): event[key] = event[key].map(func(id): return int(id))
		for fragment in event.get("fragment_details", []):
			fragment.uid = int(fragment.uid)
	for pair in data.get("surface_transits",[]):
		var tid:=int(pair[0]); var hid:=int(pair[1])
		_surface_transits["%d:%d"%[mini(tid,hid),maxi(tid,hid)]]=[tid,hid]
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
	if not _surface_transits.is_empty():
		var active:=_active_transit_pairs()
		_surface_transits.clear()
		for pair in active:
			var tid:=int(pair[0]); var hid:=int(pair[1])
			_surface_transits["%d:%d"%[mini(tid,hid),maxi(tid,hid)]]=pair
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
