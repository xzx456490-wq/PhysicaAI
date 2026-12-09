extends SceneTree
const ReferencePoints = preload("res://tests/solar_reference_points.gd")
## Measure the real transformed meshes, not the renderer's safety calculation.
const S = preload("res://scripts/simulation.gd")
const WORLD_PER_AU := 5.0
var app
var failures := 0

func _initialize() -> void: call_deferred("run")

func ck(label: String, ok: bool, details = null) -> void:
	if not ok: failures += 1
	print(("PASS " if ok else "FAIL ") + label + (" " + JSON.stringify(details) if details != null else ""))

func body_id(label: String) -> int:
	for i in app.sim.bodies.size():
		if app.sim.bodies[i].name == label: return i
	return -1

# Include the planet's opaque surface, cloud and atmosphere spheres. The Sun's
# additive corona billboard is light, not a solid surface.
func shell(node: Node3D, center: Vector3) -> float:
	var r := 0.0
	if node is MeshInstance3D and node.mesh is SphereMesh:
		r = node.global_position.distance_to(center) + node.mesh.radius * maxf(node.global_basis.x.length(),maxf(node.global_basis.y.length(),node.global_basis.z.length()))
	for child in node.get_children():
		if child is Node3D: r = maxf(r,shell(child,center))
	return r

func measure() -> Dictionary:
	var min_gap := INF
	var closest := ""
	var max_drift := 0.0
	var sun: Node3D = app.lab.bodies_visual[body_id("太阳")]
	var rs := shell(sun,sun.global_position)
	for label in ["水星","金星","地球","月球","火星","木星","土星","天王星","海王星"]:
		var i := body_id(label)
		var n: Node3D = app.lab.bodies_visual[i]
		var d := n.global_position.distance_to(sun.global_position)
		var gap := d-rs-shell(n,n.global_position)
		if gap < min_gap: min_gap = gap; closest = label
		max_drift = maxf(max_drift, ReferencePoints.world_center_error(app.lab,n.global_position,app.sim.bodies[i].p))
	max_drift = maxf(max_drift, ReferencePoints.world_center_error(app.lab,sun.global_position,app.sim.bodies[body_id("太阳")].p))
	return {"gap_world":min_gap,"closest":closest,"sun_radius":rs,"position_drift":max_drift}

# Project along the centre-to-centre screen direction; for this distant
# overview the projected world-radius bound is accurate to well below a pixel.
func projected_gap(a: Node3D, b: Node3D) -> float:
	var c: Camera3D = app.lab.camera
	var ca := c.unproject_position(a.global_position)
	var cb := c.unproject_position(b.global_position)
	var ra := shell(a,a.global_position)
	var rb := shell(b,b.global_position)
	var rr := c.global_basis.x.normalized()
	var ua := ca.distance_to(c.unproject_position(a.global_position+rr*ra))
	var ub := cb.distance_to(c.unproject_position(b.global_position+rr*rb))
	return ca.distance_to(cb)-ua-ub

func run() -> void:
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	app.run_tool("set_paused", {"paused":true}, false)
	var lab = app.lab
	var si := body_id("太阳")
	var ei := body_id("地球")
	var mi := body_id("水星")
	if mini(si, mini(ei,mi)) < 0:
		ck("default solar bodies available",false)
		quit(1)
		return
	var sun: Dictionary = app.sim.bodies[si]
	var earth: Dictionary = app.sim.bodies[ei]
	var e_au := S.distance64(earth.p,sun.p)
	var m_au := S.distance64(app.sim.bodies[mi].p,sun.p)
	ck("default physical Earth and Mercury outside Sun",e_au>0.98 and e_au<1.02 and m_au>0.30 and m_au<0.48 and app.sim.events.is_empty(),{"earth_au":e_au,"mercury_au":m_au,"sun_physical_au":sun.physical_radius})
	var frozen: Dictionary = app.sim.snapshot()
	lab.overview()
	lab.skip_flight()
	var m := measure()
	ck("overview transformed meshes clear photosphere",m.gap_world>0.0 and m.position_drift<1e-5,m)
	var projected := {}
	for label in ["水星","金星","地球","火星"]:
		projected[label] = projected_gap(lab.bodies_visual[si],lab.bodies_visual[body_id(label)])
	ck("initial overview has separate inner-planet and solar silhouettes",projected.values().all(func(gap): return gap > 0.0),projected)
	# Exercise the same ray-based hit test as a viewport click.
	var pick_projection_ok := true
	var picked := {}
	for label in ["水星","金星","地球","火星"]:
		var i := body_id(label)
		lab.pick(lab.camera.unproject_position(lab.bodies_visual[i].global_position))
		picked[label] = lab.selected_id
		pick_projection_ok = pick_projection_ok and lab.selected_id == i
	ck("unobscured inner planets can be selected at their centres",pick_projection_ok,picked)
	# Zooming into the nominal overview used to retain the giant star.
	for mult in [0.12,0.50,1.25]:
		lab.solar_zoom(mult)
	m = measure()
	ck("solar wheel zoom preserves mesh clearance",m.gap_world>0 and m.position_drift<1e-5,m)
	lab.focus_body(ei)
	lab.skip_flight()
	m = measure()
	ck("Earth focus fits separate actual meshes",lab.focus_id == ei and m.gap_world>0 and m.position_drift<1e-5,m)
	lab.focus_body(si)
	lab.skip_flight()
	m = measure()
	ck("Sun focus preserves physical centres",lab.focus_id == si and m.gap_world>0 and m.position_drift<1e-5,m)
	lab.overview()
	lab.skip_flight()
	# Point camera deliberately along the Sun/Earth line: aligned silhouettes
	# are allowed (ordinary occultation); they don't imply a 3-D collision.
	var c: Camera3D = lab.camera
	var s: Vector3 = lab.bodies_visual[si].global_position
	var e: Vector3 = lab.bodies_visual[ei].global_position
	c.global_position = s-(e-s).normalized()*12.0
	c.look_at(s,Vector3.UP)
	var aligned := c.unproject_position(e).distance_to(c.unproject_position(s)) < 0.1
	ck("true visual conjunction is allowed without relocation or collision",aligned and s.distance_to(e)>4.9 and s.distance_to(c.global_position)<e.distance_to(c.global_position) and app.sim.events.is_empty(),{"alignment_px":c.unproject_position(e).distance_to(c.unproject_position(s))})
	lab.update_camera()
	ck("camera changes leave full paused model untouched",app.sim.snapshot()==frozen)
	# Separate solver clone: bring Earth's centre just inside the *physical*
	# sum of radii, not the magnified graphical sphere. Keep velocity equal.
	var probe = S.new()
	probe.restore(frozen.duplicate(true))
	var se: Dictionary = probe.bodies[si]
	var ee: Dictionary = probe.bodies[ei]
	var contact: float = float(se.physical_radius)+float(ee.physical_radius)
	ee.p = se.p.duplicate()
	ee.p[0] += 0.99 * contact
	ee.v = se.v.duplicate()
	probe.step(1e-8)
	var real_merge := false
	for event in probe.events:
		if event.get("removed","")== "地球" and event.get("type","")=="merge": real_merge=true
	ck("intentional physical Earth/Sun contact still merges",real_merge and probe.step_issue.is_empty() and app.sim.snapshot()==frozen,{"contact_au":contact,"recorded_events":probe.events.size()})
	# Stage additional real orbital phases, including both sides of Mercury's
	# orbit. An initial-state-only radius clamp would fail near perihelion.
	var min_mercury_dist := INF
	var min_mesh_gap := INF
	var min_sun_radius := INF
	var max_sun_radius := 0.0
	var min_projected := INF
	var max_projected := 0.0
	# Zoom the fixed overview into the inner system so a wobble is measurable
	# in pixels. Never reframe the camera when Mercury moves.
	lab.solar_zoom(0.04)
	lab.skip_flight()
	for i in 32:
		app.sim.step(3.0 / 365.25)
		lab.update_visuals()
		lab.update_camera()
		min_mercury_dist = minf(min_mercury_dist,S.distance64(app.sim.bodies[si].p,app.sim.bodies[mi].p))
		var sample := measure()
		min_mesh_gap = minf(min_mesh_gap,float(sample.gap_world))
		min_sun_radius = minf(min_sun_radius,float(sample.sun_radius))
		max_sun_radius = maxf(max_sun_radius,float(sample.sun_radius))
		var center: Vector3 = lab.bodies_visual[si].global_position
		var offset := c.global_basis.x.normalized()*float(sample.sun_radius)
		var diameter := c.unproject_position(center-offset).distance_to(c.unproject_position(center+offset))
		min_projected = minf(min_projected,diameter)
		max_projected = maxf(max_projected,diameter)
	ck("Mercury perihelion stays clear over 96 simulated days",min_mercury_dist < 0.32 and min_mesh_gap > 0 and app.sim.events.is_empty() and app.sim.step_issue.is_empty(),{"min_mercury_au": min_mercury_dist, "min_mesh_gap":min_mesh_gap})
	ck("steady solar mesh over a complete Mercury orbit",max_sun_radius-min_sun_radius < 1e-6,{"min_radius":min_sun_radius,"max_radius":max_sun_radius})
	ck("fixed overview has no solar disc pulsing in projection",min_projected>1.0 and max_projected/min_projected<1.003,{"min_px":min_projected,"max_px":max_projected})
	var resized: Dictionary = app.run_tool("modify_property",{"name":"太阳","property":"volume_factor","value":0.125},false)
	lab.update_visuals()
	ck("a real change to solar radius still halves the displayed disc",resized.get("ok",false) and absf(float(measure().sun_radius)/max_sun_radius-0.5)<0.00001)
	quit(1 if failures else 0)
