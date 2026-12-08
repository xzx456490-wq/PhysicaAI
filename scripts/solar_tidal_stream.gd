extends Node3D
## Short optical sample layer between two actual tidal mass parcels.
## It owns no particles with mass, no luminosity model and no trajectory.
const S = preload("res://scripts/simulation.gd")
const LAYER = preload("res://shaders/solar_tidal_stream.gdshader")
const DURATION_US := 2700000
const MAX_LIVE := 5
var lab
var started := 0
var uids := Vector2i(-1,-1)
var shader: ShaderMaterial
var grain_mesh: MultiMesh

static func show_event(owner_lab, event: Dictionary, now: int) -> void:
	if event.get("type")!="fragment" or event.get("cause")!="tidal_disruption": return
	var members: Array = event.get("fragment_uids",[])
	if members.size()!=2 or int(members[0])==int(members[1]): return
	var id := int(event.event_id)
	var label := "TidalDebrisStream_%d" % id
	if owner_lab.has_node(label): return
	var count := 0
	for child in owner_lab.get_children():
		if not str(child.name).begins_with("TidalDebrisStream_") or child.is_queued_for_deletion(): continue
		count += 1
		if count==MAX_LIVE:
			child.hide()
			child.queue_free()
	var fx = new()
	fx.name=label
	fx.lab=owner_lab
	fx.started=now
	fx.uids=Vector2i(int(members[0]),int(members[1]))
	owner_lab.add_child(fx)
	fx._build(id,owner_lab.quality=="eco")
	fx.present_at(now)

func _build(id: int, eco: bool) -> void:
	grain_mesh=MultiMesh.new()
	grain_mesh.transform_format=MultiMesh.TRANSFORM_3D
	grain_mesh.use_custom_data=true
	var q := QuadMesh.new()
	q.size=Vector2.ONE*2.0
	grain_mesh.mesh=q
	grain_mesh.instance_count=250 if eco else 680
	var rng := RandomNumberGenerator.new()
	rng.seed=id*82391+410
	for i in grain_mesh.instance_count:
		var x := rng.randf()
		# A soft, asymmetrical density profile along the resolved parcel axis.
		if i%5==0: x=lerpf(x,0.28,0.57)
		var phi := rng.randf()*TAU
		var transverse := pow(rng.randf(),2.2)
		grain_mesh.set_instance_transform(i,Transform3D.IDENTITY)
		grain_mesh.set_instance_custom_data(i,Color(x,0.5+0.5*cos(phi)*transverse,0.5+0.5*sin(phi)*transverse,rng.randf()))
	var node := MultiMeshInstance3D.new()
	node.multimesh=grain_mesh
	node.name="ResolvedAxisGrains"
	node.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	shader=ShaderMaterial.new()
	shader.shader=LAYER
	shader.render_priority=3
	node.material_override=shader
	add_child(node)

func _process(_delta: float) -> void:
	present_at(Time.get_ticks_usec())

func present_at(now: int) -> void:
	if now-started>=DURATION_US:
		hide()
		queue_free()
		return
	if lab.sim==null or lab.camera==null: hide(); return
	var a := Vector3.ZERO
	var b := Vector3.ZERO
	var hits := 0
	for body: Dictionary in lab.sim.bodies:
		var uid:=int(body.get("uid",-1))
		if uid==uids.x:
			a=S.vector(body.p)*lab.WORLD_PER_AU
			hits+=1
		elif uid==uids.y:
			b=S.vector(body.p)*lab.WORLD_PER_AU
			hits+=1
	# If either parcel has actually crossed the horizon or merged, the old
	# two-anchor filament must not continue to imply both still exist.
	if hits!=2 or a.distance_squared_to(b)<1e-20: hide(); return
	var camera: Camera3D=lab.camera
	var center: Vector3=(a+b)*0.5
	var depth := -camera.to_local(center).z
	if depth<=camera.near or depth>=camera.far: hide(); return
	var vp := camera.get_viewport().get_visible_rect().size.y
	var units_px := 2.0*depth*tan(deg_to_rad(camera.fov*0.5))/maxf(1.0,vp)
	if units_px<=1e-12: hide(); return
	var axis := a.direction_to(b)
	var side := axis.cross(Vector3.UP if absf(axis.y)<0.96 else Vector3.RIGHT).normalized()
	var span := clampf(a.distance_to(b)*0.5, units_px*54.0,units_px*188.0)
	var band := units_px*11.0
	var bound := 1.6*span+band
	global_position=center
	grain_mesh.custom_aabb=AABB(-Vector3.ONE*bound,Vector3.ONE*(2.0*bound))
	shader.set_shader_parameter("px",units_px)
	shader.set_shader_parameter("span",span)
	shader.set_shader_parameter("band",band)
	shader.set_shader_parameter("axis_world",axis)
	shader.set_shader_parameter("side_world",side)
	shader.set_shader_parameter("lift_world",axis.cross(side).normalized())
	shader.set_shader_parameter("phase",clampf(float(now-started)/float(DURATION_US),0.0,1.0))
	show()
