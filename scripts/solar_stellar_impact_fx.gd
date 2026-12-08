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
var transit := false
var solid_transit := false
var source_name := ""
var target_name := ""
var event_id := -1
var status := ""
var phase := 0.0

class Note extends Node2D:
	const HIT_SIZE := 15
	const NAME_SIZE := 13
	const LINE_GAP := 8.0
	var pin := Vector2.ZERO
	var elbow := Vector2.ZERO
	var leader_end := Vector2.ZERO
	var hit_box := Rect2()
	var name_box := Rect2()
	var hit_line := ""
	var target_name := ""
	var caption := ""
	var opacity := 1.0
	var resolved_pin := false
	var unresolved := false
	var phase := 0.0
	var face: Font

	func arrange(view: Rect2, projected: Vector2, center: Vector2, radius: float) -> void:
		pin = projected
		# Match the existing small margins and reserve room for the bottom chat.
		var safe := view.grow(-16.0)
		safe.size.y -= minf(76.0,safe.size.y*0.22)
		var hit_h := ceilf(face.get_height(HIT_SIZE))
		var name_h := ceilf(face.get_height(NAME_SIZE))
		var hit_w := ceilf(face.get_string_size(hit_line,HORIZONTAL_ALIGNMENT_LEFT,-1,HIT_SIZE).x)
		var name_w := ceilf(face.get_string_size(target_name,HORIZONTAL_ALIGNMENT_LEFT,-1,NAME_SIZE).x)
		var extent := Vector2(maxf(hit_w,name_w),hit_h+LINE_GAP+name_h).min(safe.size)
		# Only the status text uses an edge-proximate layout reference for an
		# off-screen contact. The true projected position is never clamped.
		var edge := projected.clamp(safe.position,safe.end)
		var reference := projected if resolved_pin else edge
		var preferred := (edge-center).normalized() if resolved_pin else (safe.get_center()-edge).normalized()
		var best := Rect2(safe.position,extent)
		var best_score := INF
		for dir in [Vector2.RIGHT,Vector2.LEFT,Vector2.UP,Vector2.DOWN,
				Vector2(1,-1),Vector2(-1,-1),Vector2(1,1),Vector2(-1,1)]:
			var axis: Vector2 = dir
			var along := axis.normalized()
			var centered := edge-extent*0.5
			var corners := [centered+axis*(extent*0.5+Vector2(32,27))]
			if resolved_pin and radius > 13.0:
				# Consider the nearest clear sky outside the photosphere too.
				# Keep the shorter in-disc option for very tight close-ups.
				var half_width := (extent*0.5).dot(along.abs())
				var reach := radius+12.0+half_width-(edge-center).dot(along)
				if reach > 0.0 and reach < 240.0: corners.append(centered+along*reach)
			for candidate: Vector2 in corners:
				var box := Rect2(candidate.clamp(safe.position,safe.end-extent),extent)
				var near_pin := reference.clamp(box.position,box.end)
				var near_disc := center.clamp(box.position,box.end)
				var clearance := reference.distance_to(near_pin)
				# Prefer the side of the strike, off the bright disc, without making
				# the line arbitrarily long. At a viewport edge choose another side.
				var score := clearance+maxf(0.0,22.0-clearance)*8.0+maxf(0.0,clearance-155.0)*3.0
				score += minf(200.0,maxf(0.0,radius+7.0-center.distance_to(near_disc)))*1.55
				score += candidate.distance_to(box.position)*0.25-along.dot(preferred)*15.0
				if score < best_score:
					best_score = score
					best = box
		hit_box = Rect2(best.position,Vector2(minf(hit_w,best.size.x),hit_h))
		name_box = Rect2(best.position+Vector2(0,hit_h+LINE_GAP),Vector2(minf(name_w,best.size.x),name_h))
		# End the path before the text outline. Pick a side nearest the actual
		# point so the leader never runs through either line of the caption.
		var padded := best.grow(8.0)
		var end := projected.clamp(padded.position,padded.end)
		leader_end = end
		var step := (projected-end)*0.5
		elbow = end+(Vector2(clampf(step.x,-12,12),0) if end.x != projected.x else Vector2(0,clampf(step.y,-12,12)))

	func _draw() -> void:
		if opacity < 0.01 or face == null or not hit_box.has_area(): return
		var tint := Color(1.0,0.79,0.45,opacity)
		var dark := Color(0.035,0.018,0.014,0.88*opacity)
		if resolved_pin:
			for width: float in [3.0,1.0]:
				var ink := dark if width > 1.0 else tint
				draw_line(pin,elbow,ink,width,true)
				draw_line(elbow,leader_end,ink,width,true)
			if unresolved:
				# Screen-space punctuation, not a scaled physical plasma cloud.
				var r := 6.0+7.0*(1.0-exp(-phase*8.0))
				for k in 2:
					var angle := k*PI-0.36
					draw_arc(pin,r,angle,angle+0.82,12,dark,3.0,true)
					draw_arc(pin,r,angle,angle+0.82,12,tint,1.1,true)
			draw_circle(pin,1.8,tint)
		_draw_caption(hit_line,hit_box,HIT_SIZE,Color(1.0,0.89,0.68,opacity),dark)
		_draw_caption(target_name,name_box,NAME_SIZE,Color(0.87,0.86,0.81,opacity),dark)

	func _draw_caption(value: String, box: Rect2, size: int, fill: Color, outline: Color) -> void:
		var baseline := box.position+Vector2(0,face.get_ascent(size))
		draw_string_outline(face,baseline,value,HORIZONTAL_ALIGNMENT_LEFT,box.size.x,size,4,outline)
		draw_string(face,baseline,value,HORIZONTAL_ALIGNMENT_LEFT,box.size.x,size,fill)

static func accepts(scene, e: Dictionary) -> bool:
	var surface: bool = e.get("type") == "surface_transit" and e.get("cause") in ["stellar_envelope_contact","material_surface_contact"]
	if e.get("type") != "merge" and not surface: return false
	if int(e.get("event_id",0)) <= 0: return false
	var survivor := int(e.get("survivor_uid",-1))
	for b in scene.sim.bodies:
		if int(b.get("uid",-2)) == survivor: return (surface and b.get("kind") == e.get("target_kind")) or b.get("kind") == "star"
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
	transit = e.get("type") == "surface_transit"
	solid_transit = transit and e.get("target_kind") != "star"
	source_name = str(e.get("source_name","黑洞") if transit else e.get("removed","天体")).left(16)
	target_name = str(e.get("survivor","恒星")).left(16)
	caption = ("%s 进入 %s 外层（未吞入）" if transit else "%s 撞入 %s") % [source_name,target_name]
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
	if index < 0 or index >= lab.bodies_visual.size() or (not solid_transit and lab.sim.bodies[index].get("kind") != "star"):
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
	var view := cam.get_viewport().get_visible_rect()
	if view.size.x < 96.0 or view.size.y < 112.0: return
	var spot := global_position+normal*radius*1.012
	var behind := cam.is_position_behind(spot)
	var pt := cam.unproject_position(spot)
	if behind:
		var local := cam.to_local(spot)
		var direction := Vector2(local.x,-local.y).normalized()
		if direction == Vector2.ZERO: direction = Vector2.UP
		pt = view.get_center()+direction*view.size.length()
	var outside := behind or not view.has_point(pt)
	var hidden_by_star := (cam.global_position-spot).dot(normal) < 0.0
	status = "画外" if outside else ("背面" if hidden_by_star else "")
	var suffix := "" if status.is_empty() else (" · "+status)
	annotation.caption = caption+suffix
	annotation.hit_line = ("%s 进入星体外层 · 未吞入%s" if transit else "%s 撞入%s") % [source_name,suffix]
	annotation.target_name = target_name
	annotation.resolved_pin = status.is_empty()
	# The real impact coordinate supplies the leader's first point. On the
	# far side or off-screen only the status remains, never a fake spot.
	var center_px := cam.unproject_position(global_position) if not cam.is_position_behind(global_position) else pt
	var screen_radius := center_px.distance_to(cam.unproject_position(global_position+cam.global_basis.x*radius)) if not outside else 0.0
	annotation.unresolved = screen_radius < 13.0
	annotation.phase = phase
	annotation.opacity = 1.0-smoothstep(0.68,1.0,phase)
	annotation.arrange(view,pt,center_px,screen_radius)
	annotation.queue_redraw()
