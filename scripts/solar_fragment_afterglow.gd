extends Node3D
## Optical afterimage from genuine solved fragment ejecta; no body or force is created.
const S = preload("res://scripts/simulation.gd")
const MATERIAL = preload("res://shaders/solar_fragment_afterglow.gdshader")
const LIFE_SEC := 2.35
const MAX_ACTIVE := 7
var started := 0
var shader: ShaderMaterial
var lab
var physical_size := 0.0
var samples := 0

static func show_event(owner_lab, event: Dictionary, now: int) -> void:
	if event.get("type") != "fragment": return
	var parts: Array = event.get("fragment_details",[])
	if parts.size() < 2: return
	var ink = new()
	if ink._prepare(owner_lab,event,parts,now):
		var active := []
		for child in owner_lab.get_children():
			if child.get_script() == ink.get_script() and not child.is_queued_for_deletion(): active.append(child)
		while active.size() >= MAX_ACTIVE:
			var oldest: Node3D = active.pop_front()
			oldest.hide()
			oldest.queue_free()
		owner_lab.add_child(ink)
		ink.present_at(now)
	else: ink.free()

func _prepare(owner_lab, event: Dictionary, parts: Array, now: int) -> bool:
	lab = owner_lab
	started = now
	var center := S.vector(event.contact_position)
	var com := S.vector(event.position)
	var volume := 0.0
	var mass := 0.0
	var bulk := Vector3.ZERO
	for p: Dictionary in parts:
		volume += pow(maxf(0.0,float(p.radius_au)),3.0)
		mass += maxf(0.0,float(p.mass_solar))
		bulk += maxf(0.0,float(p.mass_solar))*S.vector(p.velocity_au_yr)
	if volume<=0.0 or mass<=0.0: return false
	physical_size = pow(volume,1.0/3.0)*lab.WORLD_PER_AU
	bulk /= mass
	var max_speed := 0.0
	var max_offset := 0.0
	for p: Dictionary in parts:
		max_speed = maxf(max_speed,(S.vector(p.velocity_au_yr)-bulk).length())
		max_offset = maxf(max_offset,(S.vector(p.position_au)-com).length())
	if max_speed<=0.0: return false
	name = "FragmentAfterglow_" + str(event.event_id)
	position = center * lab.WORLD_PER_AU
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	var quad := QuadMesh.new()
	quad.size = Vector2(2.0,2.0)
	mm.mesh = quad
	var budget := 368 if lab.quality=="eco" else 984
	var rng := RandomNumberGenerator.new()
	rng.seed = int(event.event_id)*31081 + 19
	mm.instance_count = budget
	var fixed_count := int(budget / parts.size())
	var index := 0
	for j in parts.size():
		var p: Dictionary = parts[j]
		var n := fixed_count if j < parts.size()-1 else budget-index
		var exact := (S.vector(p.velocity_au_yr)-bulk)/max_speed
		var at_birth := ((S.vector(p.position_au)-com)/maxf(1e-20,max_offset)).limit_length()
		var forward := exact.normalized() if exact.length()>1e-6 else at_birth.normalized()
		if forward.length_squared()<0.5: forward=Vector3.RIGHT
		var side := forward.cross(Vector3.UP if absf(forward.y)<0.94 else Vector3.RIGHT).normalized()
		var up := forward.cross(side).normalized()
		var mass_share := clampf(float(p.mass_solar)*parts.size()/mass,0.1,2.0)
		for i in n:
			# Sample a small velocity/size spread around the measured family; no
			# independent radial fireworks or copied planetary meshes.
			var phase := rng.randf()*TAU
			var scatter := 0.36*pow(rng.randf(),1.25)
			var wing := side*cos(phase)+up*sin(phase)
			var v := exact*lerpf(0.20,1.30,pow(rng.randf(),1.58)) + wing*scatter
			var amp := clampf(0.38+0.26*mass_share+rng.randf_range(-0.20,0.25),0.03,0.97)
			var bx := (at_birth*0.72 + wing*rng.randf_range(0.002,0.035))
			var by := -bx.normalized().cross(Vector3.UP if absf(bx.normalized().y)<0.97 else Vector3.RIGHT).normalized()
			var bz := bx.normalized().cross(by)
			mm.set_instance_transform(index,Transform3D(Basis(bx,by,bz),Vector3.ZERO))
			mm.set_instance_custom_data(index,Color(v.x,v.y,v.z,amp))
			index += 1
	samples = index
	mm.custom_aabb = AABB(-Vector3.ONE*64.0,Vector3.ONE*128.0)
	var cluster := MultiMeshInstance3D.new()
	cluster.name = "VelocityDrivenDust"
	cluster.multimesh = mm
	cluster.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	shader = ShaderMaterial.new()
	shader.shader = MATERIAL
	shader.render_priority = 3
	cluster.material_override = shader
	add_child(cluster)
	return true

func _process(_delta: float) -> void:
	present_at(Time.get_ticks_usec())

func present_at(now: int) -> void:
	# Wall-time persistence is an optical memory because a single simulation
	# tick can outlive the physical shock; measured trajectories stay separate.
	var phase := maxf(0.0,float(now-started)/float(1000000*LIFE_SEC))
	if phase>=1.0:
		hide()
		queue_free()
		return
	var camera: Camera3D = lab.camera
	var depth := -camera.to_local(global_position).z
	if depth<=camera.near or depth>=camera.far:
		hide()
		return
	show()
	var vp: float = lab.get_viewport().get_visible_rect().size.y
	var meters_per_pixel := 2.0*depth*tan(deg_to_rad(camera.fov*0.5))/maxf(1.0,vp)
	var spread_px := clampf(physical_size*6.1/meters_per_pixel,46.0,160.0)
	shader.set_shader_parameter("meter_per_pixel",meters_per_pixel)
	shader.set_shader_parameter("spread",meters_per_pixel*spread_px)
	shader.set_shader_parameter("phase",phase)
