extends Node3D
## Illustrated main-belt population, NOT solver bodies, a small-body catalog, or an
## ephemeris. Distances/clock are AU/year; drawable sizes are deliberately enlarged.
## JPL: https://ssd.jpl.nasa.gov/diagrams/mb_hist.html (gaps in a, not in r).
##
## CPU perturbation layer (P0-3): the GPU Kepler base is exact while no massive
## perturber is present. When a black hole, or any non-Sun body of >= 0.01 solar
## masses, is in the scene, every rock is additionally integrated on the CPU as a
## massless test particle (Velocity Verlet, Sun + perturbers only; no rock-rock
## gravity, planets below the mass threshold are ignored) and the difference from
## its Kepler position is applied as a per-instance transform offset. Rocks that
## enter a black hole's Schwarzschild radius are captured and hidden. When the
## last perturber leaves, exact Kepler positions are restored. This is a visual
## response layer, not N-body membership: rocks never gain solver mass, collisions,
## UI target IDs or save data.
const RockShader = preload("res://shaders/main_belt_rock.gdshader")
const WORLD_PER_AU := 5.0
const SAMPLE_COUNT := 696
const GROUP_SIZES := [9, 15, 72, 96, 240, 264]
const SEED := 14593703
# Simplification aperture, documented: only bodies this massive (or any black
# hole) perturb the rocks. Jupiter (0.001 solar masses) is below the line, so
# real Kirkwood-type structure from the giant planets is NOT reproduced.
const CPU_MIN_PERTURBER_MASS := 0.01
const CPU_SUBSTEP_YR := 0.002
const CPU_MAX_CHUNKS_PER_SYNC := 250
const CPU_MAX_SUBSTEPS_PER_ROCK := 50
const CPU_SOFTENING_AU := 0.0001
const CPU_G := TAU * TAU
const RS_AU_PER_SOLAR := 1.97413e-8

var _samples: Array[Dictionary] = []
var _material: ShaderMaterial
var _last_time: float = -INF
var render_origin_au: Array = [0.0,0.0,0.0]
var _sun_origin_delta: Array = [0.0,0.0,0.0] # World units, still scalar doubles.
var survey_active := false
var _sun_index := 0
var _absent_instance := -1
var _absent_revision := -1
var _batches: Array = []       # MultiMesh per GROUP_SIZES, in sample order.
var _batch_start: Array = []   # First global sample index of each batch.
var _cpu_active := false
var _cpu_time := 0.0           # Integrated clock; the shader follows this while active.
var _cpu_p := PackedFloat64Array()  # Heliocentric AU, 3 per rock.
var _cpu_v := PackedFloat64Array()  # AU/yr, 3 per rock.
var _cpu_a := PackedFloat64Array()  # AU/yr^2, cached acceleration, 3 per rock.
var _cpu_captured := PackedByteArray()  # 1 = swallowed by a black hole, hidden.

func _sun(sim) -> Dictionary:
	if sim == null or sim.mode != "orbit" or not is_equal_approx(float(sim.g_constant), TAU * TAU):
		return {}
	# Usually UID 0 is first; scanning is only needed after reorder/deletion.
	if _sun_index < 0 and _absent_instance == sim.get_instance_id() and _absent_revision == int(sim.topology_revision): return {}
	if _sun_index < 0 or _sun_index >= sim.bodies.size() or int(sim.bodies[_sun_index].get("uid", -1)) != 0:
		_sun_index = -1
		for i in sim.bodies.size():
			if int(sim.bodies[i].get("uid", -1)) == 0:
				_sun_index = i
				break
	if _sun_index < 0:
		_absent_instance = sim.get_instance_id()
		_absent_revision = int(sim.topology_revision)
		return {}
	var b: Dictionary = sim.bodies[_sun_index]
	if str(b.get("kind","")) != "star" or str(b.get("name","")) != "太阳" or not is_equal_approx(float(b.m), 1.0):
		return {}
	return b

func sync(sim) -> void:
	var sun := _sun(sim)
	visible = not sun.is_empty()
	if not visible:
		_deactivate_cpu()
		return
	if _samples.is_empty(): _build()
	var pos: Array = sun.p
	for k in 3: _sun_origin_delta[k] = (float(pos[k])-float(render_origin_au[k]))*WORLD_PER_AU
	position = Vector3(_sun_origin_delta[0],_sun_origin_delta[1],_sun_origin_delta[2])
	var t := float(sim.time)
	var perts := _perturbers(sim, sun)
	if perts.is_empty():
		_deactivate_cpu()
	else:
		if not _cpu_active:
			_activate_cpu(sim, sun, perts, t)
			_apply_cpu_offsets()
		elif t!=_cpu_time:
			# With a stationary simulation clock neither a position nor capture
			# changed; don't submit 696 identical MultiMesh transforms per draw.
			_advance_cpu(sim, sun, perts, t)
			_apply_cpu_offsets()
	# The shader's Kepler clock follows the integrated clock while the CPU
	# layer is active, so the base position and the offset always share one
	# time; otherwise it follows the simulation clock as before. If the clock
	# jumps further than the per-sync cap, the belt lags behind sim.time and
	# catches up over following frames instead of hitching the frame.
	var display_time := _cpu_time if _cpu_active else t
	if _last_time != display_time:
		_last_time = display_time
		# One update per changed clock; all Kepler propagation happens on GPU.
		_material.set_shader_parameter("years", _last_time)

## Survey contrast only. Deliberately never change positions or mesh radii when
## switching views. Freely approaching a representative rock restores its own
## surface shading continuously through the shader's pixel-footprint filter.
func set_survey_active(active: bool) -> void:
	if survey_active == active: return
	survey_active = active
	if _material != null: _material.set_shader_parameter("survey_contrast",active)

func sample_elements(index: int) -> Dictionary:
	if index < 0 or index >= _samples.size(): return {}
	var s := _samples[index]
	return {"a": s.a, "e": s.e, "i": s.i, "phase": s.phase, "radius_world": s.r}

# Heliocentric AU position of one catalog rock on its unperturbed Kepler orbit.
func _kepler_au(s: Dictionary, years: float) -> Array:
	var a: float = s.a
	var e: float = s.e
	var mean_a := wrapf(float(s.phase) + TAU * years / (a * sqrt(a)), -PI, PI)
	var eccentric := mean_a
	for iteration in 3:
		eccentric -= (eccentric - e*sin(eccentric) - mean_a)/(1.0-e*cos(eccentric))
	var x := a*(cos(eccentric)-e)
	var z := a*sqrt(1.0-e*e)*sin(eccentric)
	var plane: Basis = s.plane
	return [x*float(plane.x.x)+z*float(plane.z.x),
		x*float(plane.x.y)+z*float(plane.z.y),
		x*float(plane.x.z)+z*float(plane.z.z)]

func sample_world(index: int, years: float) -> Vector3:
	if index < 0 or index >= _samples.size(): return position
	if _cpu_active and is_equal_approx(years, _cpu_time):
		# Integrated position at the CPU clock (sampled only once the layer
		# has caught up to the requested time; otherwise Kepler below).
		var i3 := index*3
		return Vector3(float(_sun_origin_delta[0])+float(_cpu_p[i3])*WORLD_PER_AU,
			float(_sun_origin_delta[1])+float(_cpu_p[i3+1])*WORLD_PER_AU,
			float(_sun_origin_delta[2])+float(_cpu_p[i3+2])*WORLD_PER_AU)
	var k := _kepler_au(_samples[index], years)
	return Vector3(float(_sun_origin_delta[0])+float(k[0])*WORLD_PER_AU,
		float(_sun_origin_delta[1])+float(k[1])*WORLD_PER_AU,
		float(_sun_origin_delta[2])+float(k[2])*WORLD_PER_AU)

# --- CPU perturbation layer -------------------------------------------------
# Bodies massive enough to bend rock orbits. The Sun is the Kepler center and
# is never a perturber. Black holes always qualify, whatever their mass.
func _perturbers(sim, sun: Dictionary) -> Array:
	var out := []
	var sun_uid := int(sun.get("uid", -1))
	for b in sim.bodies:
		if int(b.get("uid", -1)) == sun_uid: continue
		var kind := str(b.get("kind", ""))
		if kind == "black_hole" or float(b.get("m", 0.0)) >= CPU_MIN_PERTURBER_MASS:
			out.append(b)
	return out

# Flat heliocentric perturber state for one sync: positions relative to the
# Sun, masses, and Schwarzschild radii (0 for non-holes).
func _flat_perturbers(sim, sun: Dictionary, perts: Array) -> Dictionary:
	var pq := PackedFloat64Array()
	var pm := PackedFloat64Array()
	var prs := PackedFloat64Array()
	var sun_p: Array = sun.p
	for b in perts:
		pq.append(float(b.p[0])-float(sun_p[0]))
		pq.append(float(b.p[1])-float(sun_p[1]))
		pq.append(float(b.p[2])-float(sun_p[2]))
		pm.append(float(b.get("m", 0.0)))
		prs.append(RS_AU_PER_SOLAR*float(b.get("m", 0.0)) if str(b.get("kind", "")) == "black_hole" else 0.0)
	return {"q": pq, "m": pm, "rs": prs}

func _cpu_accel(px: float, py: float, pz: float, sun_m: float, pq: PackedFloat64Array, pm: PackedFloat64Array) -> Vector3:
	var r2 := px*px+py*py+pz*pz + CPU_SOFTENING_AU*CPU_SOFTENING_AU
	var s := -CPU_G*sun_m/(r2*sqrt(r2))
	var ax := s*px
	var ay := s*py
	var az := s*pz
	for j in pm.size():
		var dx := px-pq[j*3]
		var dy := py-pq[j*3+1]
		var dz := pz-pq[j*3+2]
		var d2 := dx*dx+dy*dy+dz*dz + CPU_SOFTENING_AU*CPU_SOFTENING_AU
		var w := -CPU_G*pm[j]/(d2*sqrt(d2))
		ax += w*dx
		ay += w*dy
		az += w*dz
	return Vector3(ax, ay, az)

func _activate_cpu(sim, sun: Dictionary, perts: Array, t: float) -> void:
	_cpu_p.resize(SAMPLE_COUNT*3)
	_cpu_v.resize(SAMPLE_COUNT*3)
	_cpu_a.resize(SAMPLE_COUNT*3)
	_cpu_captured.resize(SAMPLE_COUNT)
	_cpu_captured.fill(0)
	var flat := _flat_perturbers(sim, sun, perts)
	var pq: PackedFloat64Array = flat.q
	var pm: PackedFloat64Array = flat.m
	var sun_m := float(sun.m)
	var h := 0.0001
	for i in SAMPLE_COUNT:
		var s := _samples[i]
		var p0 := _kepler_au(s, t)
		var p_plus := _kepler_au(s, t+h)
		var p_minus := _kepler_au(s, t-h)
		var i3 := i*3
		for k in 3:
			_cpu_p[i3+k] = float(p0[k])
			_cpu_v[i3+k] = (float(p_plus[k])-float(p_minus[k]))/(2.0*h)
		var acc := _cpu_accel(float(p0[0]), float(p0[1]), float(p0[2]), sun_m, pq, pm)
		_cpu_a[i3] = acc.x
		_cpu_a[i3+1] = acc.y
		_cpu_a[i3+2] = acc.z
	_cpu_time = t
	_cpu_active = true

func _advance_cpu(sim, sun: Dictionary, perts: Array, target_time: float) -> void:
	if target_time < _cpu_time - 1e-9:
		# The clock jumped backwards (scrub/load/undo): restart from Kepler.
		_activate_cpu(sim, sun, perts, target_time)
		return
	var flat := _flat_perturbers(sim, sun, perts)
	var pq: PackedFloat64Array = flat.q
	var pm: PackedFloat64Array = flat.m
	var prs: PackedFloat64Array = flat.rs
	var sun_m := float(sun.m)
	var chunks := 0
	while _cpu_time < target_time - 1e-12 and chunks < CPU_MAX_CHUNKS_PER_SYNC:
		var h := minf(CPU_SUBSTEP_YR, target_time - _cpu_time)
		_cpu_verlet_chunk(h, sun_m, pq, pm, prs)
		_cpu_time += h
		chunks += 1

func _cpu_verlet_chunk(h: float, sun_m: float, pq: PackedFloat64Array, pm: PackedFloat64Array, prs: PackedFloat64Array) -> void:
	for i in SAMPLE_COUNT:
		if _cpu_captured[i] == 1: continue
		var i3 := i*3
		var px := _cpu_p[i3]
		var py := _cpu_p[i3+1]
		var pz := _cpu_p[i3+2]
		var vx := _cpu_v[i3]
		var vy := _cpu_v[i3+1]
		var vz := _cpu_v[i3+2]
		var ax := _cpu_a[i3]
		var ay := _cpu_a[i3+1]
		var az := _cpu_a[i3+2]
		# Closest-approach substeps: a rock plunging toward a perturber must
		# not cross the encounter in one 0.002 yr stride. The step is 2% of
		# the distance-to-nearest-mass over the rock's speed, capped so one
		# deep encounter cannot stall the frame.
		var dmin := sqrt(px*px+py*py+pz*pz)
		for j in pm.size():
			var dx := px-pq[j*3]
			var dy := py-pq[j*3+1]
			var dz := pz-pq[j*3+2]
			dmin = minf(dmin, sqrt(dx*dx+dy*dy+dz*dz))
		var speed := sqrt(vx*vx+vy*vy+vz*vz)
		var h_rock := clampf(0.02*dmin/maxf(speed, 1e-6), 0.0001, h)
		var n := mini(int(ceil(h/h_rock)), CPU_MAX_SUBSTEPS_PER_ROCK)
		var hh := h/float(n)
		var captured := false
		for s in n:
			vx += ax*hh*0.5
			vy += ay*hh*0.5
			vz += az*hh*0.5
			px += vx*hh
			py += vy*hh
			pz += vz*hh
			var acc := _cpu_accel(px, py, pz, sun_m, pq, pm)
			ax = acc.x
			ay = acc.y
			az = acc.z
			vx += ax*hh*0.5
			vy += ay*hh*0.5
			vz += az*hh*0.5
			for j in pm.size():
				if prs[j] <= 0.0: continue
				var cdx := px-pq[j*3]
				var cdy := py-pq[j*3+1]
				var cdz := pz-pq[j*3+2]
				if cdx*cdx+cdy*cdy+cdz*cdz < prs[j]*prs[j]:
					captured = true
					break
			if captured: break
			if not (is_finite(px) and is_finite(py) and is_finite(pz) and is_finite(vx) and is_finite(vy) and is_finite(vz)):
				# Numerically unresolved close approach: swallow the rock
				# rather than let a NaN poison the batch.
				captured = true
				break
		_cpu_p[i3] = px
		_cpu_p[i3+1] = py
		_cpu_p[i3+2] = pz
		_cpu_v[i3] = vx
		_cpu_v[i3+1] = vy
		_cpu_v[i3+2] = vz
		_cpu_a[i3] = ax
		_cpu_a[i3+1] = ay
		_cpu_a[i3+2] = az
		if captured:
			_cpu_captured[i] = 1

func _batch_of(index: int) -> Array:
	for g in _batches.size():
		if index >= int(_batch_start[g]) and index < int(_batch_start[g]) + GROUP_SIZES[g]:
			return [_batches[g], index - int(_batch_start[g])]
	return []

func _apply_cpu_offsets() -> void:
	for i in SAMPLE_COUNT:
		var pair := _batch_of(i)
		if pair.is_empty(): continue
		var batch: MultiMesh = pair[0]
		var inst: int = pair[1]
		if _cpu_captured[i] == 1:
			batch.set_instance_transform(inst, Transform3D(Basis().scaled(Vector3.ONE*0.001), Vector3.ZERO))
			continue
		var k := _kepler_au(_samples[i], _cpu_time)
		var i3 := i*3
		var off := Vector3(
			(float(_cpu_p[i3])-float(k[0]))*WORLD_PER_AU,
			(float(_cpu_p[i3+1])-float(k[1]))*WORLD_PER_AU,
			(float(_cpu_p[i3+2])-float(k[2]))*WORLD_PER_AU)
		batch.set_instance_transform(inst, Transform3D(_samples[i].plane, off))

func _deactivate_cpu() -> void:
	if not _cpu_active or _samples.is_empty(): return
	for i in SAMPLE_COUNT:
		var pair := _batch_of(i)
		if pair.is_empty(): continue
		var batch: MultiMesh = pair[0]
		batch.set_instance_transform(int(pair[1]), Transform3D(_samples[i].plane, Vector3.ZERO))
	_cpu_captured.fill(0)
	_cpu_active = false

func view_pose(sim, mode: String = "oblique") -> Dictionary:
	sync(sim)
	if not visible: return {}
	match mode:
		"close":
			var center := sample_world(0, float(sim.time))
			# Show a sunlit limb and the terminator instead of the unlit backside.
			var dir := (position-center).normalized()
			return {"target":center, "distance":0.62, "azimuth":atan2(dir.x, dir.z)+0.72, "elevation":0.29}
		"top": return {"target":position, "distance":42.0, "azimuth":0.16, "elevation":1.48}
		_:
			# Oblique view surveys a swath of the belt, not a second near-identical
			# top-down overview. A few near rocks resolve against the far sunlit arc.
			return {"target":position+Vector3(8.0,0,4.0), "distance":18.0, "azimuth":0.90, "elevation":0.265}

func _semimajor(rng: RandomNumberGenerator) -> float:
	# Qualitative occupancy only: not a fit to JPL's histogram. A resonance
	# depletes mean orbital size, NOT a permanently empty circular lane.
	while true:
		var a := rng.randf_range(2.08, 3.32)
		var weight := 0.27 + 0.61*exp(-pow((a-2.38)/0.21, 2)) + 0.40*exp(-pow((a-2.69)/0.16, 2)) + 0.54*exp(-pow((a-3.06)/0.18, 2))
		for ratio_width in [Vector2(3.0,0.023),Vector2(2.5,0.020),Vector2(7.0/3.0,0.012),Vector2(2.0,0.035)]:
			var gap := 5.2029 / pow(float(ratio_width.x), 2.0/3.0)
			var d := absf(a-gap)/float(ratio_width.y)
			if d < 2.0: weight *= 1.0 - 0.96*exp(-d*d)
		if rng.randf() <= weight: return a
	return 2.6

func _build() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	_material = ShaderMaterial.new()
	_material.shader = RockShader
	_material.set_shader_parameter("survey_contrast", survey_active)
	for group in GROUP_SIZES.size():
		var batch := MultiMesh.new()
		batch.transform_format = MultiMesh.TRANSFORM_3D
		batch.use_custom_data = true
		batch.mesh = _rock_mesh(group)
		batch.instance_count = GROUP_SIZES[group]
		batch.custom_aabb = AABB(Vector3(-22,-8,-22), Vector3(44,16,44))
		var start := _samples.size()
		for instance in batch.instance_count:
			var a := _semimajor(rng)
			var e := 0.018 + pow(rng.randf(),1.7)*0.22
			var inc := deg_to_rad(1.0 + pow(rng.randf(), 1.85)*20.0)
			var node := rng.randf()*TAU
			var peri := rng.randf()*TAU
			var phase := rng.randf()*TAU
			var x := Vector3(cos(node)*cos(peri)-sin(node)*sin(peri)*cos(inc), sin(peri)*sin(inc), sin(node)*cos(peri)+cos(node)*sin(peri)*cos(inc))
			var z := Vector3(-cos(node)*sin(peri)-sin(node)*cos(peri)*cos(inc), cos(peri)*sin(inc), -sin(node)*sin(peri)+cos(node)*cos(peri)*cos(inc))
			var plane := Basis(x, z.cross(x), z)
			# Stable illustrative radii. No camera-dependent change of size.
			var r := rng.randf_range(0.070,0.111) if group < 2 else (rng.randf_range(0.041,0.072) if group < 4 else rng.randf_range(0.024,0.047))
			if group == 0 and instance == 0: r = 0.125
			_samples.append({"a":a,"e":e,"i":inc,"phase":phase,"r":r,"plane":plane})
			batch.set_instance_transform(instance,Transform3D(plane, Vector3.ZERO))
			batch.set_instance_custom_data(instance, Color(a,e,phase,r))
		_batches.append(batch)
		_batch_start.append(start)
		var node := MultiMeshInstance3D.new()
		node.name = "RockBatch%d" % group
		node.multimesh = batch
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.material_override = _material
		add_child(node)

func _rock_mesh(group: int) -> ArrayMesh:
	# Subdivided icosahedron; every family has a different silhouette. Low
	# occupancy groups get finer relief; small specks have 80 triangles each.
	var t := (1.0+sqrt(5.0))*0.5
	var verts := [Vector3(-1,t,0),Vector3(1,t,0),Vector3(-1,-t,0),Vector3(1,-t,0),Vector3(0,-1,t),Vector3(0,1,t),Vector3(0,-1,-t),Vector3(0,1,-t),Vector3(t,0,-1),Vector3(t,0,1),Vector3(-t,0,-1),Vector3(-t,0,1)]
	for j in verts.size(): verts[j] = (verts[j] as Vector3).normalized()
	var faces := [[0,11,5],[0,5,1],[0,1,7],[0,7,10],[0,10,11],[1,5,9],[5,11,4],[11,10,2],[10,7,6],[7,1,8],[3,9,4],[3,4,2],[3,2,6],[3,6,8],[3,8,9],[4,9,5],[2,4,11],[6,2,10],[8,6,7],[9,8,1]]
	var triangles := []
	for f in faces: triangles.append([verts[f[0]],verts[f[1]],verts[f[2]]])
	for depth in (3 if group == 0 else (2 if group < 3 else 1)):
		var refined := []
		for f in triangles:
			var ab := (Vector3(f[0])+Vector3(f[1])).normalized()
			var bc := (Vector3(f[1])+Vector3(f[2])).normalized()
			var ca := (Vector3(f[2])+Vector3(f[0])).normalized()
			refined.append_array([[f[0],ab,ca],[f[1],bc,ab],[f[2],ca,bc],[ab,bc,ca]])
		triangles = refined
	var noise := FastNoiseLite.new()
	noise.seed = SEED + 347*group
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.fractal_octaves = 2
	noise.frequency = 1.10
	var stretch := Vector3(1.20+0.06*sin(group*1.7), 0.81+0.10*sin(group*0.9), 0.91+0.13*cos(group*1.3))
	var positions: Dictionary = {}
	var normals: Dictionary = {}
	for f in triangles:
		for v:Vector3 in f:
			if positions.has(v): continue
			# Large-scale asymmetry with low-amplitude craters; relief must not
			# turn the representative asteroid into a spiky flat-shaded polyhedron.
			var radial := 0.98 + 0.33*noise.get_noise_3dv(v) + 0.035*noise.get_noise_3dv(3.6*v)
			for pit in [Vector4(-0.50,0.61,0.615,0.40),Vector4(0.78,0.47,-0.405,0.30),Vector4(-0.27,-0.91,-0.314,0.25),Vector4(0.24,0.65,0.721,0.23)]:
				var u := v.distance_to(Vector3(pit.x,pit.y,pit.z).normalized())/float(pit.w)
				if u < 1.5:
					radial += 0.019*exp(-pow((u-1.0)/0.23,2)) - 0.11*exp(-2.8*u*u)
			positions[v] = v * stretch * radial
			normals[v] = Vector3.ZERO
		var face: Vector3=(Vector3(positions[f[1]])-Vector3(positions[f[0]])).cross(Vector3(positions[f[2]])-Vector3(positions[f[0]]))
		for v:Vector3 in f: normals[v] += face
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for j in triangles.size():
		var f:Array=triangles[j]
		# Godot expects clockwise front faces. Area-weighted shared normals also
		# permit real indexed-vertex reuse across faces on every instanced rock.
		for k in [0,2,1]:
			var v:Vector3=f[k]
			st.set_normal(Vector3(normals[v]).normalized())
			st.add_vertex(positions[v])
	st.index()
	return st.commit()
