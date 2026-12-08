extends Node3D
## Illustrated main-belt population, NOT solver bodies, a small-body catalog, or an
## ephemeris. Distances/clock are AU/year; drawable sizes are deliberately enlarged.
## JPL: https://ssd.jpl.nasa.gov/diagrams/mb_hist.html (gaps in a, not in r).
const RockShader = preload("res://shaders/main_belt_rock.gdshader")
const WORLD_PER_AU := 5.0
const SAMPLE_COUNT := 696
const GROUP_SIZES := [9, 15, 72, 96, 240, 264]
const SEED := 14593703

var _samples: Array[Dictionary] = []
var _material: ShaderMaterial
var _last_time: float = -INF
var render_origin_au: Array = [0.0,0.0,0.0]
var _sun_origin_delta: Array = [0.0,0.0,0.0] # World units, still scalar doubles.
var survey_active := false
var _sun_index := 0
var _absent_instance := -1
var _absent_revision := -1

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
	if not visible: return
	if _samples.is_empty(): _build()
	var pos: Array = sun.p
	for k in 3: _sun_origin_delta[k] = (float(pos[k])-float(render_origin_au[k]))*WORLD_PER_AU
	position = Vector3(_sun_origin_delta[0],_sun_origin_delta[1],_sun_origin_delta[2])
	if _last_time != float(sim.time):
		_last_time = float(sim.time)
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

func sample_world(index: int, years: float) -> Vector3:
	if index < 0 or index >= _samples.size(): return position
	var s := _samples[index]
	var a: float = s.a
	var e: float = s.e
	var mean_a := wrapf(float(s.phase) + TAU * years / (a * sqrt(a)), -PI, PI)
	var eccentric := mean_a
	for iteration in 3:
		eccentric -= (eccentric - e*sin(eccentric) - mean_a)/(1.0-e*cos(eccentric))
	var x := a*WORLD_PER_AU*(cos(eccentric)-e)
	var z := a*WORLD_PER_AU*sqrt(1.0-e*e)*sin(eccentric)
	var plane: Basis = s.plane
	return Vector3(float(_sun_origin_delta[0])+x*float(plane.x.x)+z*float(plane.z.x),
		float(_sun_origin_delta[1])+x*float(plane.x.y)+z*float(plane.z.y),
		float(_sun_origin_delta[2])+x*float(plane.x.z)+z*float(plane.z.z))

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
