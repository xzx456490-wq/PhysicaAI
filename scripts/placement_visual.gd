extends Node3D
## Render-only prospective path. Live center is an anchor, never a change to
## the solver; samples are subtracted as Float64 scalars before using Vector3.
const NODE_NAME := "DraftRelativeTrajectory"
const MAX_SAMPLES := 768
const GUIDE := Color(0.12, 0.82, 0.98)
const COLLISION := Color(1.0, 0.38, 0.25)

var target_uid := -1

static func clear(lab: Node3D) -> void:
	var old := lab.get_node_or_null(NODE_NAME)
	if old != null:
		lab.remove_child(old)
		old.queue_free()

static func _target_index(lab, uid: int) -> int:
	if uid < 0 or lab.sim == null or lab.sim.mode != "orbit":
		return -1
	for i in mini(lab.sim.bodies.size(), lab.bodies_visual.size()):
		if int(lab.sim.bodies[i].get("uid", -1)) == uid:
			return i
	return -1

static func _offset(sample, reference, units: float) -> Vector3:
	if not sample is Array or not reference is Array or sample.size() != 3 or reference.size() != 3:
		return Vector3.INF
	var values := [0.0, 0.0, 0.0]
	for k in 3:
		if (not sample[k] is float and not sample[k] is int) or (not reference[k] is float and not reference[k] is int):
			return Vector3.INF
		values[k] = (float(sample[k]) - float(reference[k])) * units
	return Vector3(values[0], values[1], values[2])

static func show_preview(lab, preview: Dictionary) -> bool:
	clear(lab)
	var uid := int(preview.get("target_uid", -1))
	var body_index := _target_index(lab, uid)
	var positions = preview.get("path", [])
	var reference = preview.get("ref_path", [])
	if body_index < 0 or not positions is Array or not reference is Array:
		return false
	if reference.size() != positions.size() or positions.size() < 2 or positions.size() > MAX_SAMPLES:
		return false
	var points := PackedVector3Array()
	var extent: float = 0.0
	var length: float = 0.0
	for i in positions.size():
		var ax := _offset(positions[i], reference[i], lab.WORLD_PER_AU)
		if not ax.is_finite() or ax.length() > 1.0e6:
			return false
		if not points.is_empty():
			var step := ax.distance_to(points[-1])
			if step <= 1.0e-10:
				continue
			length += step
		points.append(ax)
		extent = maxf(extent, ax.length())
	if points.size() < 2 or length <= 1.0e-9:
		return false
	var node: Node3D = load("res://scripts/placement_visual.gd").new()
	node.name = NODE_NAME
	node.target_uid = uid
	node.position = lab.bodies_visual[body_index].position
	lab.add_child(node)
	# Last sampled center and solver contact are different quantities. Never
	# label the last sampled point as the physical surface contact.
	var impact_point := Vector3.INF
	if preview.get("target_hit", false) == true:
		impact_point = _offset(preview.get("relative_impact_position", []), [0.0, 0.0, 0.0], lab.WORLD_PER_AU)
	node._draw_points(points, length, extent, impact_point)
	# Focus and fit in one native camera operation. Center stays on the selected
	# body, so rotating/zooming/escaping follows the original lab behavior.
	var fx: Vector3 = points[0]
	if fx.length_squared() < 1.0e-14: fx = points[-1]
	if lab.focus_body(body_index):
		var viewport: Vector2 = lab.get_viewport().get_visible_rect().size
		var aspect := clampf(viewport.x / maxf(viewport.y, 1.0), 0.35, 2.5)
		var angular_radius := tan(deg_to_rad(lab.camera.fov * 0.5)) * minf(1.0, aspect)
		lab.distance = maxf(lab.focus_radius * 3.0, extent * 1.38 / maxf(0.15, angular_radius))
		var side := Vector2(-fx.z, fx.x)
		if side.length_squared() > 1.0e-14:
			var heading := atan2(side.x, side.y)
			if absf(wrapf(heading - lab.azimuth, -PI, PI)) > PI * 0.5:
				heading += PI
			lab.azimuth = heading
		lab.elevation = 0.34
		lab.skip_flight() # Snap to a scale-consistent, composed forecast immediately.
		lab.update_camera()
	return true

func _process(_dt: float) -> void:
	var lab := get_parent()
	var i := _target_index(lab, target_uid)
	if i < 0:
		visible = false
		return
	position = lab.bodies_visual[i].position
	visible = true

static func _material(color: Color) -> StandardMaterial3D:
	var res := StandardMaterial3D.new()
	res.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	res.albedo_color = color
	res.cull_mode = BaseMaterial3D.CULL_DISABLED
	return res

func _draw_points(points: PackedVector3Array, length: float, extent: float, impact_point: Vector3) -> void:
	var guide := ImmediateMesh.new()
	guide.surface_begin(Mesh.PRIMITIVE_TRIANGLES, _material(GUIDE))
	var spacing := length / 24.0
	var thickness := maxf(8.0e-8, extent * 0.0031)
	var along := 0.0
	for i in range(1, points.size()):
		var a := points[i - 1]
		var b := points[i]
		var d := a.distance_to(b)
		var start_cell := int(floor(along / spacing))
		var stop_cell := int(floor((along + d) / spacing))
		for cell in range(start_cell, stop_cell + 1):
			var start := maxf(cell * spacing, along)
			var end := minf((cell + 0.62) * spacing, along + d)
			if end > start:
				_tube(guide, a.lerp(b, (start - along) / d), a.lerp(b, (end - along) / d), thickness)
		along += d
	guide.surface_end()
	var segments := MeshInstance3D.new()
	segments.name = "DottedRelativePath"
	segments.mesh = guide
	segments.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(segments)
	_marker("DraftStart", points[0], thickness * 3.1, GUIDE)
	_marker("DraftEnd", points[-1], thickness * 2.5, GUIDE.lightened(0.42))
	if impact_point.is_finite():
		_marker("DraftContact", impact_point, thickness * 3.1, COLLISION)

static func _tube(mesh: ImmediateMesh, a: Vector3, b: Vector3, w: float) -> void:
	var tangent := (b - a).normalized()
	var side := tangent.cross(Vector3.UP)
	if side.length_squared() < 0.01: side = tangent.cross(Vector3.RIGHT)
	side = side.normalized() * w
	var up := tangent.cross(side).normalized() * w
	for offset in [side, up]:
		mesh.surface_add_vertex(a + offset)
		mesh.surface_add_vertex(b + offset)
		mesh.surface_add_vertex(b - offset)
		mesh.surface_add_vertex(a + offset)
		mesh.surface_add_vertex(b - offset)
		mesh.surface_add_vertex(a - offset)

func _marker(label: String, at: Vector3, radius: float, color: Color) -> void:
	var ball := SphereMesh.new()
	ball.radius = radius
	ball.height = radius * 2.0
	ball.radial_segments = 10
	ball.rings = 5
	ball.material = _material(color)
	var marker := MeshInstance3D.new()
	marker.name = label
	marker.mesh = ball
	marker.position = at
	marker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(marker)
