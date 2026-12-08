extends MeshInstance3D
## Screen-readable optical annotation of a just-observed physical capture.
## A short exposed streak, NOT another body, a pre-contact trajectory or a GR/gas solver.
const OpticalStream = preload("res://shaders/solar_capture_stream.gdshader")
const DURATION := 2.65
var phase := 0.0
var age := 0.0
var lab
var survivor: MeshInstance3D
var direction_world := Vector3.RIGHT
var turn := 0.7
var ink: ShaderMaterial

static func show_event(scene, event: Dictionary):
	if event.get("type") != "capture" or scene.sim == null: return null
	var id := int(event.get("event_id", -1))
	if id < 1: return null
	var uid := int(event.get("survivor_uid", -1))
	var hole: MeshInstance3D
	for i in mini(scene.sim.bodies.size(),scene.bodies_visual.size()):
		var b: Dictionary = scene.sim.bodies[i]
		if int(b.get("uid",-1)) == uid and b.get("kind") == "black_hole":
			hole = scene.bodies_visual[i]
			break
	if not is_instance_valid(hole): return null
	var tag := "CaptureInfall%d" % id
	if hole.has_node(tag): return null
	# One compact pair can coalesce even in vacuum: don't infer hot gas
	# merely from a second horizon crossing the threshold.
	var matter := false
	for frame in scene.sim.collision_frames:
		if int(frame.id) == id:
			for prior in frame.before.bodies:
				if int(prior.get("uid", -1)) == int(event.get("removed_uid",-2)):
					matter = prior.get("kind", "") != "black_hole"
					break
			break
	var cue = new()
	cue.name = tag
	cue.lab = scene
	cue.survivor = hole
	var n: Array = event.get("contact_normal", [0.0, 0.0, 0.0])
	var v: Array = event.get("impact_direction", [0.0, 0.0, 0.0])
	var normal := Vector3(n[0],n[1],n[2]).normalized()
	var approach := Vector3(v[0],v[1],v[2]).normalized()
	cue.direction_world = normal if normal.length_squared() > 0.5 else -approach
	cue.turn = 0.42 + (1.0 - clampf(float(event.get("incidence", 1.0)),0.0,1.0)) * 1.08
	var handedness := normal.cross(approach).dot(Vector3.UP)
	if handedness < -0.0001: cue.turn = -cue.turn
	var sheet := QuadMesh.new()
	sheet.size = Vector2(2.0,2.0)
	cue.mesh = sheet
	cue.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	cue.ink = ShaderMaterial.new()
	cue.ink.shader = OpticalStream
	cue.ink.render_priority = 4
	cue.ink.set_shader_parameter("matter", matter)
	cue.ink.set_shader_parameter("bend", cue.turn)
	cue.material_override = cue.ink
	# Follow the real survivor, including changes of camera and UID location;
	# a scene rebuild/undo removes the entire effect with its real parent.
	hole.add_child(cue)
	cue.add_to_group(&"live_capture_marks")
	var marks: Array[Node] = scene.get_tree().get_nodes_in_group(&"live_capture_marks")
	if marks.size() > 8:
		marks[0].hide()
		marks[0].queue_free()
	cue.set_phase(0.0)
	return cue

func _process(delta: float) -> void:
	if not is_instance_valid(survivor) or not is_instance_valid(lab):
		queue_free()
		return
	# Presentation seconds (bounded on an overloaded renderer), not simulated days.
	# Freeze on manual pause; dolly/orbit still reprojects the same live mark.
	if not lab.sim.paused: age += minf(delta,0.12)
	if age >= DURATION:
		hide()
		queue_free()
		return
	set_phase(age / DURATION)

func set_phase(fraction: float) -> void:
	phase = clampf(fraction,0.0,1.0)
	var cam: Camera3D = lab.camera
	var center := survivor.global_position
	if cam == null or cam.is_position_behind(center):
		hide()
		return
	var depth := -cam.to_local(center).z
	var px := cam.unproject_position(center)
	var spacing := cam.project_position(px+Vector2.RIGHT,depth).distance_to(cam.project_position(px,depth))
	if spacing < 1e-12: hide(); return
	var silhouette := float(survivor.get_meta("mesh_radius")) * survivor.global_basis.x.length()
	# Minimum pixel footprint applies to the transient optical cue ONLY.
	var foot := maxf(52.0*spacing, silhouette*5.7)
	var incoming := Vector2(direction_world.dot(cam.global_basis.x), direction_world.dot(cam.global_basis.y))
	if incoming.length_squared() < 1e-6: incoming = Vector2(0.0,1.0)
	ink.set_shader_parameter("approach_axis", incoming.normalized())
	ink.set_shader_parameter("shadow", clampf(silhouette/foot,0.018,0.1755))
	ink.set_shader_parameter("phase",phase)
	# Depth-tested 3-D plane: an opaque foreground planet still occludes
	# the signal, and nothing is composited over the chat UI.
	global_transform = Transform3D(cam.global_basis.orthonormalized().scaled(Vector3.ONE*foot),center)
	visible = true
