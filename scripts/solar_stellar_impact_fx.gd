extends Node3D
## Event-driven photometric illustration, NOT a radiation, fluid, or ejecta solver.
## The collision normal is mapped onto the *drawn* photosphere. This illustration
## is not fed back into physics, and no impact is inferred from overlapping meshes.
const Contact = preload("res://shaders/solar_stellar_contact.gdshader")
const DURATION := 3.8
const MAX_LIVE := 6
var lab
var uid := -1
var normal := Vector3.FORWARD
var tangent := Vector3.RIGHT
var strength := 0.0
var born := 0
var materials: Array[ShaderMaterial] = []
var annotation: Note
var caption := ""
var event_id := -1
var status := ""
var phase := 0.0

class Note extends Node2D:
	var pin := Vector2.ZERO
	var elbow := Vector2.ZERO
	var text_origin := Vector2.ZERO
	var caption := ""
	var opacity := 1.0
	var unresolved := false
	var phase := 0.0
	var face: Font
	func _draw() -> void:
		if opacity < 0.01 or face == null: return
		var tint := Color(1.0,0.79,0.45,opacity)
		var dark := Color(0.035,0.018,0.014,0.88*opacity)
		draw_line(pin,elbow,dark,3.0,true)
		draw_line(pin,elbow,tint,1.0,true)
		if unresolved:
			# Screen-space event punctuation (not a scaled physical plasma cloud).
			var r := 6.0 + 7.0*(1.0-exp(-phase*8.0))
			for k in 2:
				var angle := k * PI - 0.36
				draw_arc(pin,r,angle,angle+0.82,12,dark,3.0,true)
				draw_arc(pin,r,angle,angle+0.82,12,tint,1.1,true)
		draw_circle(pin,1.8,tint)
		draw_string_outline(face,text_origin,caption,HORIZONTAL_ALIGNMENT_LEFT,-1,15,4,dark)
		draw_string(face,text_origin,caption,HORIZONTAL_ALIGNMENT_LEFT,-1,15,Color(1.0,0.89,0.68,opacity))

static func accepts(scene, e: Dictionary) -> bool:
	if e.get("type") != "merge" or int(e.get("event_id",0)) <= 0: return false
	var survivor := int(e.get("survivor_uid",-1))
	for b in scene.sim.bodies:
		if int(b.get("uid",-2)) == survivor: return b.get("kind") == "star"
	return false

func start(scene, e: Dictionary, clock: int) -> void:
	lab = scene
	uid = int(e.survivor_uid)
	event_id = int(e.event_id)
	name = "StellarContact_%d" % event_id
	born = clock
	normal = _vector(e.get("contact_normal",[])).normalized()
	if normal.length_squared() < 0.5:
		normal = -_vector(e.get("impact_direction",[])).normalized()
	if normal.length_squared() < 0.5: normal = Vector3.UP
	var approach := _vector(e.get("impact_direction",[])).normalized()
	tangent = (approach - normal * normal.dot(approach)).normalized()
	if tangent.length_squared() < 0.5:
		tangent = normal.cross(Vector3.UP if absf(normal.y) < 0.88 else Vector3.RIGHT).normalized()
	var ratio := clampf(float(e.get("coupled_energy",0.0)) / maxf(1e-30,float(e.get("binding_estimate",0.0))),0.0,2.0)
	# Monotone compressed range, not a physical luminosity or plume-size prediction.
	strength = clampf(log(1.0+ratio*1e6)/log(2e6+1.0),0.0,1.0)
	caption = "%s 撞入 %s" % [str(e.get("removed","天体")).left(16),str(e.get("survivor","恒星")).left(16)]
	var peers: Array = []
	for item in lab.get_children():
		if item != self and item.get_script() == get_script() and not item.is_queued_for_deletion():
			peers.append(item)
			item.annotation.hide() # Keep older physical afterglows, but only one caption.
	if peers.size() >= MAX_LIVE: peers[0].hide(); peers[0].queue_free()
	var binormal := normal.cross(tangent).normalized()
	_add_material("PhotosphericWave",_cap(binormal),false)
	_add_material("HeatedFilaments",_ribbons(binormal,event_id),true)
	annotation = Note.new()
	annotation.name = "ContactLocator"
	var font := SystemFont.new()
	font.font_names = PackedStringArray(["PingFang SC","Microsoft YaHei","Noto Sans CJK SC","Arial"])
	annotation.face = font
	annotation.z_index = 2
	add_child(annotation)
	present_at(clock)

static func _vector(a: Array) -> Vector3:
	return Vector3(a[0],a[1],a[2]) if a.size() == 3 else Vector3.ZERO

func _add_material(label: String, mesh: ArrayMesh, plume: bool) -> void:
	var n := MeshInstance3D.new()
	n.name = label
	n.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	n.mesh = mesh
	var m := ShaderMaterial.new()
	m.shader = Contact
	m.render_priority = 6 if plume else 5
	m.set_shader_parameter("plume",plume)
	m.set_shader_parameter("strength",strength)
	n.material_override = m
	materials.append(m)
	add_child(n)

func _cap(binormal: Vector3) -> ArrayMesh:
	var s := SurfaceTool.new()
	s.begin(Mesh.PRIMITIVE_TRIANGLES)
	var reach := lerpf(0.32,0.73,strength)
	var n := 16
	for y in n+1:
		for x in n+1:
			var uv := Vector2(x,y)/float(n)
			var p := uv*2.0-Vector2.ONE
			var d := (normal + reach*(tangent*p.x*1.20 + binormal*p.y)).normalized()
			s.set_uv(uv)
			s.set_uv2(Vector2.ZERO)
			s.add_vertex(d*1.012)
	for y in n:
		for x in n:
			var a := y*(n+1)+x
			for j in [a,a+n+1,a+1,a+1,a+n+1,a+n+2]: s.add_index(j)
	return s.commit()

func _ribbons(binormal: Vector3, seed_value: int) -> ArrayMesh:
	var s := SurfaceTool.new()
	s.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = 24859 + seed_value*17
	var n := 18
	# Narrow luminous material rises at contact then curves down toward the surface.
	# No material in this optical layer acquires simulated mass or a free trajectory.
	for i in 11:
		var a := rng.randf_range(-2.5,2.5)
		var strand := (tangent*cos(a)+binormal*sin(a)).normalized()
		var side := normal.cross(strand).normalized()
		var reach := rng.randf_range(0.12,0.65)*(0.6+strength*0.45)
		var height := rng.randf_range(0.15,0.56)*(0.55+strength*0.56)
		var width := rng.randf_range(0.008,0.027)
		for j in n+1:
			var u := float(j)/n
			var h := pow(maxf(0.0,sin(PI*u)),0.72)*height
			var winding := sin(u*5.3+a)*sin(u*PI)*0.065
			for k in 2:
				var w := (k*2.0-1.0)*width*sin((u*0.86+0.07)*PI)
				var p := (normal+strand*reach*(u-0.14)+side*(w+winding)).normalized()
				s.set_uv(Vector2(u,float(k)))
				s.set_uv2(Vector2(h,float(i)/11.0))
				s.add_vertex(p*1.015)
		for j in n:
			var v := i*(n+1)*2+j*2
			for idx in [v,v+2,v+1,v+1,v+2,v+3]: s.add_index(idx)
	var result := s.commit()
	# Shader animates height normal to the surface; avoid culling its tip at the limb.
	result.custom_aabb = AABB(Vector3.ONE*-1.7,Vector3.ONE*3.4)
	return result

# All running event nodes delete themselves after a short monotonic wall interval.
# Supplying an explicit sample clock here also makes screenshot comparisons repeatable.
func _process(_delta: float) -> void: present_at(Time.get_ticks_usec())

func present_at(clock: int) -> void:
	var age := maxf(0.0,float(clock-born)*0.000001)
	if age >= DURATION or not is_instance_valid(lab) or lab.sim == null:
		hide(); queue_free(); return
	var index := -1
	for i in lab.sim.bodies.size():
		if int(lab.sim.bodies[i].get("uid",-1)) == uid:
			index=i
			break
	if index < 0 or index >= lab.bodies_visual.size() or lab.sim.bodies[index].get("kind") != "star":
		hide(); queue_free(); return
	var host: Node3D = lab.bodies_visual[index]
	var radius: float = lab.visual_radius(index)
	if radius <= 0.0 or not is_instance_valid(host): hide(); return
	show()
	position = host.position
	scale = Vector3.ONE * radius
	phase = age/DURATION
	for mat in materials: mat.set_shader_parameter("phase",phase)
	if not is_instance_valid(annotation) or not annotation.visible: return
	var cam: Camera3D = lab.camera
	var size_px := cam.get_viewport().get_visible_rect().size
	if size_px.x < 30.0 or size_px.y < 30.0: return
	var spot := global_position + normal*radius*1.012
	var behind := cam.is_position_behind(spot)
	var pt := cam.unproject_position(spot)
	if behind:
		var local := cam.to_local(spot)
		var direction := Vector2(local.x,-local.y).normalized()
		if direction == Vector2.ZERO: direction=Vector2.UP
		pt = size_px*0.5 + direction*size_px.length()
	var clamp_rect := Rect2(12.0,16.0,maxf(1.0,size_px.x-24),maxf(1.0,size_px.y-96))
	var outside := behind or not Rect2(Vector2.ZERO,size_px).has_point(pt)
	var hidden_by_star := (cam.global_position-spot).dot(normal) < 0.0
	status = "画外" if outside else ("背面" if hidden_by_star else "")
	annotation.caption = caption+(" · "+status if not status.is_empty() else "")
	annotation.pin = pt.clamp(clamp_rect.position,clamp_rect.end)
	var width := minf(annotation.face.get_string_size(annotation.caption,HORIZONTAL_ALIGNMENT_LEFT,-1,15).x,size_px.x-28.0)
	var center_px := cam.unproject_position(global_position)
	var screen_radius := center_px.distance_to(cam.unproject_position(global_position + cam.global_basis.x*radius))
	annotation.unresolved = screen_radius < 13.0 or not status.is_empty()
	annotation.phase = phase
	# Keep the caption legible against black sky rather than over the bright photosphere.
	var right_edge := maxf(annotation.pin.x,center_px.x+screen_radius) if not outside else annotation.pin.x
	var left_edge := minf(annotation.pin.x,center_px.x-screen_radius) if not outside else annotation.pin.x
	if right_edge-annotation.pin.x > 130.0: right_edge = annotation.pin.x
	if annotation.pin.x-left_edge > 130.0: left_edge = annotation.pin.x
	var left := (annotation.pin.x < center_px.x and left_edge-18.0-width > 12.0) or right_edge+18.0+width > size_px.x-12
	var text_x := left_edge-18.0-width if left else right_edge+18.0
	var base_y := clampf(annotation.pin.y-17.0,25.0,clamp_rect.end.y)
	annotation.text_origin = Vector2(clampf(text_x,12.0,maxf(12.0,size_px.x-12.0-width)),base_y)
	annotation.elbow = annotation.text_origin + Vector2(width if left else 0.0,2.0)
	annotation.opacity = 1.0-smoothstep(0.68,1.0,phase)
	annotation.queue_redraw()
