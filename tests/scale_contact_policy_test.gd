extends SceneTree
## Real mesh acceptance. Compare actual MeshInstance world transforms, not the scale policy's answer.
## Optional: PHYSICA_CONTACT_SCALE_SHOTS=<absolute directory>, native Forward+; PHYSICA_SCALE_BASELINE=1
## records the inverse (known-bad) result strictly for historical reproduction.
const S = preload("res://scripts/simulation.gd")
const KM := 149597870.7
var app
var lab
var errors := 0
var shots := OS.get_environment("PHYSICA_CONTACT_SCALE_SHOTS")
var baseline := OS.get_environment("PHYSICA_SCALE_BASELINE") == "1"
func _initialize(): run.call_deferred()
func ck(ok: bool, label: String, extra = null) -> void:
	print(("PASS " if ok else "FAIL ") + label + (" " + JSON.stringify(extra) if extra != null else ""))
	if not ok: errors += 1
func slot(label: String) -> int:
	for i in app.sim.bodies.size():
		if app.sim.bodies[i].name == label: return i
	return -1
func radius(label: String) -> float:
	var n: MeshInstance3D = lab.bodies_visual[slot(label)]
	# This node is its photosphere, planet surface, or central BH shadow; not the artistic corona/disk.
	return (n.mesh as SphereMesh).radius * n.global_basis.x.length()
func save_frame(tag: String) -> void:
	if shots.is_empty(): return
	await RenderingServer.frame_post_draw
	var a := Engine.get_frames_drawn()
	for _i in 2: await RenderingServer.frame_post_draw
	var image: Image = root.get_texture().get_image()
	ck(image != null and not image.is_empty() and image.save_png(shots.path_join(tag + ".png")) == OK and Engine.get_frames_drawn() > a, "completed native window draw: " + tag)
# Independent frame conversion: these helpers never call Lab.orbit_{world,model}.
# Read the origin only; reconstruct each absolute component in scalar float64.
func origin() -> Array:
	return lab.get("render_origin_au") if "render_origin_au" in lab else [0.0,0.0,0.0]
func absolute_au(point: Vector3) -> Array:
	var o := origin()
	return [float(o[0])+float(point.x)/lab.WORLD_PER_AU,float(o[1])+float(point.y)/lab.WORLD_PER_AU,float(o[2])+float(point.z)/lab.WORLD_PER_AU]
func local_point(p: Array) -> Vector3:
	var o := origin()
	return Vector3((float(p[0])-float(o[0]))*lab.WORLD_PER_AU,
		(float(p[1])-float(o[1]))*lab.WORLD_PER_AU,(float(p[2])-float(o[2]))*lab.WORLD_PER_AU)
func distance(a: Array, b: Array) -> float:
	var x := float(a[0])-float(b[0])
	var y := float(a[1])-float(b[1])
	var z := float(a[2])-float(b[2])
	return sqrt(x*x+y*y+z*z)
func offset(p: Array, u: Array, delta: float) -> Array:
	return [float(p[0])+float(u[0])*delta,float(p[1])+float(u[1])*delta,float(p[2])+float(u[2])*delta]
func unit_from(a: Array, b: Array) -> Array:
	var length := distance(a,b)
	return [(float(a[0])-float(b[0]))/length,(float(a[1])-float(b[1]))/length,(float(a[2])-float(b[2]))/length]
func dot64(d: Array, axis: Vector3) -> float:
	return float(d[0])*float(axis.x)+float(d[1])*float(axis.y)+float(d[2])*float(axis.z)
func pinhole(absolute_point: Array, eye: Array, camera: Camera3D) -> Vector2:
	# An independent analytical perspective projection of the physical point.
	# Camera pose/basis and viewport are the only shared inputs, not scene nodes.
	var d := offset(absolute_point,eye,-1.0)
	var basis := camera.global_basis
	var size := camera.get_viewport().get_visible_rect().size
	var focal := float(size.y)/(2.0*tan(deg_to_rad(camera.fov)*0.5))
	var z := -dot64(d,basis.z)
	return (size*0.5)+Vector2(focal*dot64(d,basis.x)/z,-focal*dot64(d,basis.y)/z)
func anchor_error_world(node: Node3D, expected: Array) -> float:
	return distance(absolute_au(node.global_position),expected)*lab.WORLD_PER_AU
func move(label: String, xyz: Array, batch := false):
	var op := {"name":label,"property":"position","value":xyz}
	return app.run_tool("apply_scene_edits",{"edits":[{"tool":"modify_property","arguments":op}]},false) if batch else app.run_tool("modify_property",op,false)
func freeze_view(p: Array, dist: float) -> void:
	lab.release_view(); lab.skip_flight()
	lab.target=local_point(p); lab.distance=dist; lab.azimuth=0.0; lab.elevation=0.08
	lab.update_camera()
func fresh():
	app.create_experiment("orbit"); app.local_command("/暂停"); lab.selected_id=-1
func peri_sun() -> void:
	fresh()
	var sun: Dictionary=app.sim.bodies[slot("太阳")]
	var at: Array=sun.p.duplicate()
	var added: Dictionary=app.run_tool("spawn_object",{"kind":"black_hole","name":"尺度黑洞","mass":10.0,"relative_to":"太阳","position":[0.09,0.0,0.0],"velocity":[0.0,0.0,0.0]},false)
	ck(added.ok,"place real 10-solar-mass hole near Sun through sandbox API")
	if not added.ok: return
	freeze_view(offset(at,[1.0,0.0,0.0],0.014),0.68)
	var rs := []
	var px := []
	var gaps := []
	var h: Dictionary=app.sim.bodies[slot("尺度黑洞")]
	var fixed_radius:float=sun.physical_radius
	var fixed_mass:float=sun.m
	for j in 3:
		var d:float=[0.09,0.07,0.09][j]
		var r: Dictionary=move("尺度黑洞",offset(at,[1.0,0.0,0.0],d),j==1)
		ck(r.ok,"live direct "+("batch" if j==1 else "position")+" relocation "+str(j),null if r.ok else r)
		lab.update_visuals(); lab.update_camera()
		var world_r:=radius("太阳")
		var p:Vector3=lab.bodies_visual[slot("太阳")].global_position
		var lateral:Vector3=lab.camera.global_basis.x*world_r
		var width:float=lab.camera.unproject_position(p+lateral).distance_to(lab.camera.unproject_position(p-lateral))
		rs.append(world_r); px.append(width)
		h=app.sim.bodies[slot("尺度黑洞")]
		gaps.append((S.distance64(sun.p,h.p)-S._contact(sun,h))*KM)
		if not baseline and j==1:
			lab.edit_encounter.refresh(true); app.refresh_encounter_hint()
			var txt:String=app.encounter_hint.text
			# 0.07 AU sits just outside the 0.0607 AU black-ball capture
			# boundary (ball 0.056 + Sun radius): close enough to overlap
			# discs, far enough that the swept edit must NOT capture the Sun
			# (a manual move inside the ball would, correctly, swallow it
			# at the crossing).
			ck(app.encounter_hint.is_visible_in_tree() and "太阳" in txt and "尺度黑洞" in txt and "黑球" in txt and "未吞入" in txt and "碰到黑球即吞噬" in txt and "确认吞入" not in txt and "已跨入视界" not in txt and absf(lab.edit_encounter.gap_km-gaps[-1])<3.0,"visible readout names real center–black-ball gap close to the hole without calling it capture",txt)
		if not baseline and j==0:
			var node: MeshInstance3D = lab.bodies_visual[slot("尺度黑洞")]
			var real_projection := pinhole(h.p,absolute_au(lab.camera.global_position),lab.camera)
			var rendered: Vector2 = lab.camera.unproject_position(node.global_position)
			var error_world := anchor_error_world(node,h.p)
			ck(node.visible and is_equal_approx(radius("尺度黑洞"),lab.visual_radius(slot("尺度黑洞")))
				and error_world<1e-6 and rendered.distance_to(real_projection)<0.05,
				"visible black hole stays anchored at its real world center, not at the Sun's silhouette",
				{"world_error":error_world,"pinhole_error_px":rendered.distance_to(real_projection),"origin_au":origin()})
		if not shots.is_empty(): await save_frame(["sun-blackhole-far","sun-blackhole-near","sun-blackhole-back"][j])
	ck(not gaps.is_empty() and float(gaps.min())>1e6 and app.sim.events.is_empty() and fixed_mass==sun.m and fixed_radius==sun.physical_radius,"editing did not alter gravity/surface/capture or fake impact",gaps)
	var evidence={"actual_mesh_r_world":rs,"disc_diam_px":px,"capture_gap_km":gaps,"camera":str(lab.camera.global_position)}
	var stable:bool=float(rs.max())/float(rs.min()) < 1.0001
	ck(not stable if baseline else stable, "M5 symptom reproduced: fixed-eye Sun shrinks and regrows" if baseline else "fixed-eye Sun does not shrink or regrow near a hole",evidence)

	if not baseline:
		# Retreat beyond the proximity band, change selection/zoom, then issue an
		# actual physical resize. A latched camera policy cannot swallow user edits.
		move("尺度黑洞", offset(at,[1.0,0.0,0.0],2.0)); lab.update_visuals(); lab.update_camera()
		ck(is_equal_approx(radius("太阳"),rs[0]),"receding all the way to 2 AU keeps the Sun's existing view radius")
		var size_result: Dictionary=app.run_tool("modify_property",{"name":"太阳","property":"volume_factor","value":0.125,"mass_policy":"constant_mass"},false)
		lab.update_visuals(); lab.update_camera()
		ck(size_result.ok and is_equal_approx(radius("太阳"),rs[0]*0.5) and app.sim.bodies[slot("太阳")].m==fixed_mass,"an explicit physical resize still halves the rendered solar radius")
		app.local_command("/撤销"); lab.update_visuals(); lab.update_camera()
		ck(is_equal_approx(radius("太阳"),rs[0]),"undo restores the same view's original solar size")
		# Move back close for credible Float32 camera resolution and inspect the
		# actual black-hole subject by name, even when its horizon is subpixel in overview.
		move("尺度黑洞", offset(at,[1.0,0.0,0.0],0.09))
		app.submit_chat("/聚焦 尺度黑洞"); app.submit_chat("/跳过"); lab.update_camera()
		var node:MeshInstance3D=lab.bodies_visual[slot("尺度黑洞")]
		var eye:Camera3D=lab.camera
		var depth:float=-eye.to_local(node.global_position).z
		var scr:float=eye.unproject_position(node.global_position).distance_to(eye.unproject_position(node.global_position+eye.global_basis.x*radius("尺度黑洞")))
		ck(lab.focus_id==slot("尺度黑洞") and depth>eye.near+radius("尺度黑洞") and scr>12.0,"command can resolve physically scaled BH outside near-clip plane",{"pixel_radius":scr,"depth":depth,"near":eye.near})
		if not shots.is_empty(): await save_frame("metric-hole-focus")

func natural(kind: String, label: String, separation: float, stop: float) -> void:
	# Inject only initial conditions, exactly as loading a saved sandbox; there is no
	# watch/edit callback, selected target, mocked nearest-pair, or pre-recorded motion.
	fresh()
	var sim=app.sim
	var a: Dictionary=S.body("自然甲",1.0 if kind!="planet" else 3e-6,[0.,0.,0.],[0.,0.,0.],0.10)
	var b: Dictionary=S.body("自然乙",3e-6,[separation,0.,0.],[-3.0,0.,0.],0.06)
	var ar := (695700.0 if kind=="star" else 6371.0) / KM
	a.merge({"uid":sim.allocate_uid(),"kind":kind,"physical_radius":ar})
	b.merge({"uid":sim.allocate_uid(),"kind":"planet","physical_radius":3500.0/KM})
	sim.bodies=[a,b]; sim.rebaseline(); lab.setup(); lab.update_visuals()
	freeze_view([0.007,0.0,0.0],0.62); lab.selected_id=-1
	var initial_d := S.distance64(a.p,b.p)
	var trace:Array=[]
	var reached := false
	app.local_command("/继续")
	for j in 1200:
		var d:=S.distance64(a.p,b.p)
		if j%8==0 or d<=stop:
			lab.update_camera()
			trace.append([d,radius("自然甲"),radius("自然乙")])
		if d<=stop: reached=true; break
		app._physics_process(0.000002/app.SOLAR_YEARS_PER_SECOND)
		if not sim.events.is_empty() or sim.paused: break
	ck(reached and initial_d>stop and sim.events.is_empty() and a.m==(1.0 if kind=="star" else 3e-6) and a.physical_radius==ar,"unselected "+label+" natural approach is physically integrated without an edit or contact",{"initial_au":initial_d,"end_au":S.distance64(a.p,b.p),"frames_sampled":trace.size()})
	if not reached or trace.is_empty(): return
	# From start well within encounter range; test the transformed opaque geometry
	# itself, not a potentially misleading shader halo or ruler.
	var lo_a:=INF
	var hi_a:=0.0
	var lo_b:=INF
	var hi_b:=0.0
	for row in trace:
		lo_a=minf(lo_a,row[1]); hi_a=maxf(hi_a,row[1]); lo_b=minf(lo_b,row[2]); hi_b=maxf(hi_b,row[2])
	var metric={"r_a":[lo_a,hi_a],"r_b":[lo_b,hi_b],"distance_range":[S.distance64(a.p,b.p),initial_d]}
	ck(hi_a <= lo_a*1.0001 and hi_b <= lo_b*1.0001, label+" both solid radii remain constant during integration",metric)
	app.local_command("/暂停")
	var snap:Dictionary=sim.snapshot()
	var samples := []
	# The projection should change under zoom; the authoring-scale of either nearby body should not.
	for scale in [0.60,2.1]:
		lab.solar_zoom(scale); lab.skip_flight(); lab.update_camera()
		samples.append([radius("自然甲"),radius("自然乙")])
	ck(sim.snapshot()==snap and samples.all(func(s):return s[0]>0.0 and s[1]>0.0),
		label+" explicit camera zoom leaves model and solver data untouched",samples)
func natural_flyby_from_chart() -> void:
	fresh()
	var sim=app.sim
	var a: Dictionary=S.body("甲星",2e-8,[0.,0.,0.],[0.,0.,0.],0.06)
	var b: Dictionary=S.body("乙星",3e-8,[-0.27,0.0,0.003],[2.0,0.,0.],0.07)
	a.merge({"uid":sim.allocate_uid(),"kind":"planet","physical_radius":2800.0/KM})
	b.merge({"uid":sim.allocate_uid(),"kind":"planet","physical_radius":3100.0/KM})
	sim.bodies=[a,b]; sim.rebaseline(); lab.setup(); lab.update_visuals()
	freeze_view([0.0,0.0,0.0],0.8); lab.selected_id=-1
	var ar:float=a.physical_radius*lab.WORLD_PER_AU
	var br:float=b.physical_radius*lab.WORLD_PER_AU
	var prior_a:=radius("甲星")
	var prior_b:=radius("乙星")
	ck(prior_a>ar*2 and prior_b>br*2, "unselected natural flyby starts outside the band with unmodified chart geometry")
	var outside:=S.new()
	outside.restore(sim.snapshot()); outside.display_contact_mode=false; outside.paused=false
	var min_sep := INF
	var stable := true
	var retreat := false
	app.local_command("/继续")
	for t in 330:
		app._physics_process(0.001/app.SOLAR_YEARS_PER_SECOND); lab.update_camera()
		if sim.paused or not sim.events.is_empty(): break
		var d := S.distance64(a.p,b.p)
		min_sep = minf(min_sep,d)
		stable = stable and is_equal_approx(radius("甲星"),prior_a) and is_equal_approx(radius("乙星"),prior_b)
		if b.p[0]>0.27:
			retreat=true
			break
	var true_gap_km: float = (min_sep-ar/lab.WORLD_PER_AU-br/lab.WORLD_PER_AU)*KM
	ck(stable and true_gap_km>100000.0,
		"natural flyby passes within overlapping artistic radii without squeezing either fixed-camera mesh",
		{"closest_au":min_sep,"physical_surface_gap_km":true_gap_km})
	var event:Dictionary={} if sim.events.is_empty() else sim.events[0]
	ck(not retreat and sim.bodies.size()==1 and event.get("cause")=="display_disc_contact" and event.get("type")=="merge" and not event.has("fragment_uids"),"the visible flyby settles at first illustrated contact while still physically separated",event.get("cause"))
	for j in 330: outside.step(.001)
	ck(outside.events.is_empty() and outside.bodies.size()==2 and outside.bodies[1].p[0]>.26,"same initial physical orbit in a stand-alone measurement passes without touching")

func projection(remote: bool) -> void:
	fresh()
	var e:=slot("火星")
	var v:=slot("金星")
	if remote:
		# Exercise the same visible geometry well beyond the old float32 range.
		# Only initial conditions change; the real scene/solver is unchanged.
		var relocated: Dictionary=move("金星",[30.0,0.003125,-0.01125])
		ck(relocated.ok,"real tool places the reference at 30 AU before recentering")
		if not relocated.ok: return
	var venus:Dictionary=app.sim.bodies[v]
	var center: Array=venus.p.duplicate()
	freeze_view(center,0.021)
	var camera:Camera3D=lab.camera
	var eye:=absolute_au(camera.global_position)
	var ray:=unit_from(eye,center)
	var rr:float=app.sim.bodies[e].physical_radius+venus.physical_radius
	var wanted_gap := 59000.0 if remote else 58999.0
	var xyz:=offset(center,ray,wanted_gap/KM+rr)
	var snap:Dictionary=app.sim.snapshot()
	var revision:int=app.undo_stack.size()
	# The shipping LineEdit follows the same text-submitted signal and router.
	var place_command:="/批量修改 "+JSON.stringify({"edits":[
		{"tool":"modify_property","arguments":{"name":"火星","property":"position","value":xyz}}]})
	app.prompt_box.text_submitted.emit(place_command)
	lab.update_visuals(); lab.update_camera()
	var group:="30 AU" if remote else "inner system"
	var event:Dictionary={} if app.sim.events.is_empty() else app.sim.events.back()
	ck(event.get("cause")=="display_disc_contact" and event.get("type")=="merge" and not event.has("fragment_uids") and app.sim.bodies.size()==snap.bodies.size()-1,group+" aligned opaque discs merge at positive gap; not reported as physical impact",event.get("cause"))
	if app.sim.collision_frames.is_empty(): ck(false,"actual event has no stored before frame");return
	var pair:Array=app.sim.collision_frames.back().before.bodies
	var from:Dictionary={};var to:Dictionary={}
	for obj in pair:
		if obj.name=="火星":from=obj
		if obj.name=="金星":to=obj
	if from.is_empty() or to.is_empty(): ck(false,"wrong interaction pair");return
	var actual_gap:float=(distance(from.p,to.p)-rr)*KM
	ck(absf(actual_gap-wanted_gap)<.01 and distance(xyz,from.p)<1e-12 and distance(center,to.p)<1e-12,group+" actual mass centres from event's pre-merge snapshot are ~59,000 km apart at surface",actual_gap)
	ck(pinhole(from.p,eye,camera).distance_to(pinhole(to.p,eye,camera))<.05,group+" independent float64 pinhole verifies same screen position before settlement")
	ck(app.undo_stack.size()==mini(revision+1,app.UNDO_LIMIT) and app.undo_stack.back().action=="apply_scene_edits",group+" one transaction for the whole live edit")
	app.prompt_box.text_submitted.emit("/继续"); app._physics_process(.0000001)
	ck(app.sim.events.size()==1 and app.sim.time>snap.time,group+" running again doesn't repeat the same first touch")
	app.prompt_box.text_submitted.emit("/撤销");app.prompt_box.text_submitted.emit("/撤销")
	ck(app.sim.snapshot()==snap,group+" undo restores the entire state exactly")

func run():
	if not shots.is_empty():
		if not shots.is_absolute_path() or DisplayServer.get_name()=="headless" or RenderingServer.get_current_rendering_method()!="forward_plus":
			push_error("Native Forward+ is required"); quit(2); return
		DirAccess.make_dir_recursive_absolute(shots)
	app=load("res://main.tscn").instantiate(); root.add_child(app); lab=app.lab
	app.set_physics_process(false)
	await process_frame
	await peri_sun()
	if not baseline:
		natural("star","star / planet",0.018,0.008)
		natural("planet","planet / planet",0.007,0.002)
		natural_flyby_from_chart()
		await projection(false)
		await projection(true)
	quit(1 if errors else 0)
