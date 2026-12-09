extends Node2D
## Optional visualization of measured relative velocity, not an orbit forecast.
const KMS_PER_AU_YEAR := 149597870.7 / (365.25 * 86400.0)
const MS2_PER_AU_YEAR2 := 149597870700.0 / (365.25 * 86400.0 * 365.25 * 86400.0)
const INK := Color(0.48,0.93,1.0,1.0)
const EDGE := Color(0.04,0.12,0.21,0.98)
var pair := PackedInt64Array([-1,-1]) # Save validation permits UIDs beyond signed int32.
var speed_kms := 0.0
var summary := ""
var reason := ""
var center_px := Vector2.ZERO
var start_px := Vector2.ZERO
var end_px := Vector2.ZERO

func _ready() -> void:
	z_index = 5
	hide()

func clear() -> void:
	pair = PackedInt64Array([-1,-1])
	speed_kms = 0.0
	summary = ""
	reason = ""
	hide()

static func scalar(value: float, places: int = 3) -> String:
	if value != 0.0 and (absf(value) < pow(10.0,-places) or absf(value) >= 1.0e7):
		return String.num_scientific(value)
	return String.num(value,places)

static func differential_third_body(sim, subject: int, reference: int) -> Dictionary:
	# Sum ONLY other bodies, with the same softened law and units as the
	# live solver. This is one instantaneous observable, never integrated.
	var acc := [0.0,0.0,0.0]
	var t: Array = sim.bodies[subject].p
	var r: Array = sim.bodies[reference].p
	for i in sim.bodies.size():
		if i in [subject,reference]: continue
		var b: Dictionary = sim.bodies[i]
		var d := [0.0,0.0,0.0]
		var c := [0.0,0.0,0.0]
		var ds: float = sim.softening*sim.softening
		var cs := ds
		for k in 3:
			d[k] = float(b.p[k])-float(t[k])
			c[k] = float(b.p[k])-float(r[k])
			ds += d[k]*d[k]
			cs += c[k]*c[k]
		if minf(ds,cs)<=0.0: return {"magnitude":NAN,"components":[]}
		var gm: float = sim.g_constant*b.m
		var target_factor := gm/(ds*sqrt(ds))
		var reference_factor := gm/(cs*sqrt(cs))
		for k in 3:
			acc[k] += d[k]*target_factor-c[k]*reference_factor
	for k in 3: acc[k] *= MS2_PER_AU_YEAR2
	var size := sqrt(acc[0]*acc[0]+acc[1]*acc[1]+acc[2]*acc[2])
	return {"components":acc,"magnitude":size}

func refresh(lab) -> void:
	hide()
	if pair[0] < 0: return
	if lab.sim == null or lab.sim.mode != "orbit" or not is_instance_valid(lab.camera):
		clear()
		return
	var subject: int = lab._body_index_by_uid(pair[0])
	var reference: int = lab._body_index_by_uid(pair[1])
	if mini(subject,reference)<0:
		clear() # A deleted/captured UID never silently retargets its former slot.
		return
	var a: Dictionary = lab.sim.bodies[subject]
	var b: Dictionary = lab.sim.bodies[reference]
	var dv := [0.0,0.0,0.0]
	var peak := 0.0
	for k in 3:
		# Subtract the actual 64-bit physical arrays first, never two render vectors.
		dv[k] = float(a.v[k])-float(b.v[k])
		peak = maxf(peak,absf(dv[k]))
	speed_kms = 0.0
	reason = ""
	if peak<=0.0 or not is_finite(peak):
		reason = "相对速度为零" if peak==0.0 else "当前速度不可测"
	else:
		var x: float = dv[0]/peak
		var y: float = dv[1]/peak
		var z: float = dv[2]/peak
		var unit_length := sqrt(x*x+y*y+z*z)
		speed_kms = KMS_PER_AU_YEAR*peak*unit_length
		_project(lab,subject,Vector3(x/unit_length,y/unit_length,z/unit_length))
	summary = "%s 相对 %s：%s km/s" % [a.name,b.name,scalar(speed_kms)]
	if not reason.is_empty(): summary += " · " + reason

func _project(lab, slot: int, direction: Vector3) -> void:
	var camera: Camera3D = lab.camera
	var center: Vector3 = lab.bodies_visual[slot].global_position
	var depth := -camera.to_local(center).z
	var bounds := camera.get_viewport().get_visible_rect().grow(-14.0)
	if depth<=camera.near or depth>=camera.far or not lab.bodies_visual[slot].visible:
		reason = "目标不在可见画面"
		return
	center_px = camera.unproject_position(center)
	if not bounds.has_point(center_px):
		reason = "目标不在可见画面"
		return
	var radius: float = lab.visual_radius(slot)
	if lab.placement_cue._occludes(lab,slot,camera.global_position,center,radius):
		reason = "目标被遮挡"
		return
	# Sample the tangent in the real projection; a vector aimed directly
	# toward or away from the observer has no legitimate transverse arrow.
	var screen := camera.unproject_position(center+direction*(depth*0.045))-center_px
	if not screen.is_finite() or screen.length()<0.055:
		reason = "速度几乎沿视线"
		return
	var line := screen.normalized()
	var edge := INF
	for k in 2:
		if absf(line[k])>1e-6:
			edge = minf(edge,((bounds.end[k] if line[k]>0.0 else bounds.position[k])-center_px[k])/line[k])
	if edge<22.0:
		reason = "目标靠近画面边缘"
		return
	var limb := camera.unproject_position(center+camera.global_basis.x*radius).distance_to(center_px)
	var offset := minf(edge-19.0,clampf(limb+7.0,11.0,66.0))
	start_px = center_px+line*offset
	end_px = center_px+line*minf(edge,offset+57.0)
	show()
	queue_redraw()

func _draw() -> void:
	if not visible: return
	var along := start_px.direction_to(end_px)
	var across := Vector2(-along.y,along.x)
	draw_circle(center_px,3.7,EDGE)
	draw_circle(center_px,2.2,INK)
	draw_line(start_px,end_px,EDGE,6.0,true)
	draw_line(start_px,end_px,INK,2.2,true)
	draw_colored_polygon(PackedVector2Array([end_px+along*2.0,end_px-along*14.0+across*7.4,end_px-along*14.0-across*7.4]),EDGE)
	draw_colored_polygon(PackedVector2Array([end_px,end_px-along*10.0+across*4.5,end_px-along*10.0-across*4.5]),INK)
