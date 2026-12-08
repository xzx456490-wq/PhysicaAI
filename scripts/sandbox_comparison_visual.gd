extends Node3D
## The drawn centerlines come exclusively from numeric integration samples.
const NODE_NAME := "SandboxOrbitComparison"
const COLORS := [Color(0.24, 0.83, 1.0, 0.90), Color(1.0, 0.66, 0.31, 0.99)]
const StrokeShader = preload("res://shaders/sandbox_comparison_path.gdshader")

static func clear(lab: Node3D) -> void:
	var old := lab.get_node_or_null(NODE_NAME)
	if old != null:
		lab.remove_child(old)
		old.queue_free()

static func show_paths(lab, draft: Dictionary) -> bool:
	clear(lab)
	var origin = draft.get("origin", [0.0, 0.0, 0.0])
	if not origin is Array or origin.size() != 3: return false
	var anchor: Vector3 = Vector3(origin[0], origin[1], origin[2]) * lab.WORLD_PER_AU
	var node := Node3D.new()
	node.name = NODE_NAME
	node.position = anchor
	lab.add_child(node)
	var samples: Array = []
	for branch in [0, 1]:
		var values = draft.get("before_path" if branch == 0 else "after_path", [])
		if not values is Array or values.size() > 1500: continue
		var points: Array = []
		for point in values:
			if not point is Array or point.size() != 3: continue
			var p: Vector3 = Vector3(point[0], point[1], point[2]) * lab.WORLD_PER_AU
			if not p.is_finite() or p.length() > 1.0e6: continue
			if points.is_empty() or points[-1].distance_squared_to(p) > 1.0e-18: points.append(p)
		if points.size() < 2: continue
		samples.append_array(points)
		var lines: Array = []
		if branch == 0:
			# The blue dash is a subset of the same measured centerline.
			for i in range(1, points.size()):
				lines.append([points[i-1].lerp(points[i],0.09),points[i-1].lerp(points[i],0.78)])
		else:
			lines.append(points)
		var colors: Array = []
		colors.resize(lines.size())
		colors.fill(COLORS[branch])
		var stroke := MeshInstance3D.new()
		stroke.name = "BeforeIntegrated" if branch == 0 else "AfterIntegrated"
		stroke.mesh = lab.ribbon_mesh(lines, colors)
		stroke.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var material := ShaderMaterial.new()
		material.shader = StrokeShader
		material.set_shader_parameter("ink", COLORS[branch])
		material.set_shader_parameter("half_width_px", 2.0 if branch == 0 else 2.6)
		material.render_priority = branch
		stroke.material_override = material
		node.add_child(stroke)
	if node.get_child_count() == 0:
		clear(lab)
		return false
	_frame(lab,anchor,samples)
	return true

static func _frame(lab, anchor:Vector3, samples:Array) -> void:
	lab.overview()
	lab.skip_flight()
	lab.overview_composed = false
	lab.azimuth = 0.36
	lab.elevation = 0.98
	var ray := Vector3(sin(lab.azimuth)*cos(lab.elevation),sin(lab.elevation),cos(lab.azimuth)*cos(lab.elevation))
	var horizontal := Vector3.UP.cross(ray).normalized()
	var vertical := ray.cross(horizontal).normalized()
	var basis := Basis(horizontal,vertical,ray)
	var inv := basis.transposed()
	var limits := AABB(inv*samples[0],Vector3.ZERO)
	for sample: Vector3 in samples: limits = limits.expand(inv*sample)
	var center := limits.get_center()
	var size: Vector2 = lab.get_viewport().get_visible_rect().size
	var aspect := clampf(size.x / maxf(1.0, size.y), 0.25, 2.8)
	var aperture := tan(deg_to_rad(lab.camera.fov*0.5))
	# Fit measured points in the upper usable band; leave room for the existing
	# bottom chat when the summary is open rather than adding a panel.
	var distance := 0.004
	for sample:Vector3 in samples:
		var q := inv*sample - center
		distance = maxf(distance, q.z + maxf(absf(q.x)/(aperture*aspect*0.78), absf(q.y)/(aperture*0.43)))
	lab.distance = clampf(distance*1.09,0.005,2.0e6)
	lab.target = anchor + basis*center - vertical*lab.distance*aperture*0.34
	lab.update_camera()
