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
func A(v: Vector3) -> Array: return [v.x, v.y, v.z]
func move(label: String, xyz: Array, batch := false):
	var op := {"name":label,"property":"position","value":xyz}
	return app.run_tool("apply_scene_edits",{"edits":[{"tool":"modify_property","arguments":op}]},false) if batch else app.run_tool("modify_property",op,false)
func freeze_view(p: Vector3, dist: float) -> void:
	lab.release_view(); lab.skip_flight()
	lab.target=p; lab.distance=dist; lab.azimuth=0.0; lab.elevation=0.08
	lab.update_camera()
func fresh():
	app.create_experiment("orbit"); app.local_command("/暂停"); lab.selected_id=-1
func peri_sun() -> void:
	fresh()
	var sun: Dictionary=app.sim.bodies[slot("太阳")]
	var at: Vector3=S.vector(sun.p)
	var added: Dictionary=app.run_tool("spawn_object",{"kind":"black_hole","name":"尺度黑洞","mass":10.0,"relative_to":"太阳","position":[0.045,0.0,0.0],"velocity":[0.0,0.0,0.0]},false)
	ck(added.ok,"place real 10-solar-mass hole near Sun through sandbox API")
	if not added.ok: return
	freeze_view((at+Vector3.RIGHT*0.014) * lab.WORLD_PER_AU,0.68)
	var rs := []
	var px := []
	var gaps := []
	var h: Dictionary=app.sim.bodies[slot("尺度黑洞")]
	var fixed_radius:float=sun.physical_radius
	var fixed_mass:float=sun.m
	for j in 3:
		var d:float=[0.045,0.008,0.045][j]
		var r: Dictionary=move("尺度黑洞",A(at+Vector3.RIGHT*d),j==1)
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
			ck(app.encounter_hint.is_visible_in_tree() and "太阳" in txt and "尺度黑洞" in txt and "视界" in txt and "尚未吞入" in txt and absf(lab.edit_encounter.gap_km-gaps[-1])<3.0,"visible readout names real center–horizon gap inside tide zone without calling it capture",txt)
		if not baseline and j==0:
			var mark:MeshInstance3D=lab.object_root.get_node_or_null("PointTracer_%s" % h.uid)
			ck(mark!=null and mark.is_visible_in_tree() and mark.global_position.distance_to(S.vector(h.p)*lab.WORLD_PER_AU)<1e-6 and mark.get_instance_shader_parameter("horizon_world")>0,"unresolved hole has a separate marker at its actual position, not a bigger horizon")
			if mark!=null and not shots.is_empty():
				# Compare this exact ROI with/without the locator; avoid assuming an existing
				# mesh with a shader really produced a pixel on the GPU.
				var xy:Vector2=lab.camera.unproject_position(mark.global_position)
				await RenderingServer.frame_post_draw
				var with_mark:Image=app.viewport3d.get_texture().get_image()
				lab.set_process(false); mark.hide()
				for q in 2: await RenderingServer.frame_post_draw
				var without:Image=app.viewport3d.get_texture().get_image()
				var changed:=0
				for y in range(maxi(0,int(xy.y)-7),mini(without.get_height(),int(xy.y)+8)):
					for x in range(maxi(0,int(xy.x)-7),mini(without.get_width(),int(xy.x)+8)):
						var old:=without.get_pixel(x,y); var new_color:=with_mark.get_pixel(x,y)
						if new_color.r-old.r>0.22 and new_color.r>new_color.b+0.03: changed+=1
				ck(changed>=5,"pixel differencing confirms real warm position marker in native frame",{"changed_warm_pixels":changed,"projected_xy":str(xy)})
				mark.show(); lab.set_process(true)
		if not shots.is_empty(): await save_frame(["sun-blackhole-far","sun-blackhole-near","sun-blackhole-back"][j])
	ck(not gaps.is_empty() and float(gaps.min())>1e6 and app.sim.events.is_empty() and fixed_mass==sun.m and fixed_radius==sun.physical_radius,"editing did not alter gravity/surface/capture or fake impact",gaps)
	var evidence={"actual_mesh_r_world":rs,"disc_diam_px":px,"capture_gap_km":gaps,"camera":str(lab.camera.global_position)}
	var stable:bool=float(rs.max())/float(rs.min()) < 1.0001
	ck(not stable if baseline else stable, "M5 symptom reproduced: fixed-eye Sun shrinks and regrows" if baseline else "fixed-eye Sun does not shrink or regrow near a hole",evidence)

	if not baseline:
		# Retreat beyond the proximity band, change selection/zoom, then issue an
		# actual physical resize. A latched camera policy cannot swallow user edits.
		move("尺度黑洞", A(at+Vector3.RIGHT*2.0)); lab.update_visuals(); lab.update_camera()
		ck(is_equal_approx(radius("太阳"),rs[0]),"receding all the way to 2 AU does not remagnify Sun")
		var size_result: Dictionary=app.run_tool("modify_property",{"name":"太阳","property":"volume_factor","value":0.125,"mass_policy":"constant_mass"},false)
		lab.update_visuals(); lab.update_camera()
		ck(size_result.ok and is_equal_approx(radius("太阳"),rs[0]*0.5) and app.sim.bodies[slot("太阳")].m==fixed_mass,"an explicit physical resize still halves the rendered solar radius")
		app.local_command("/撤销"); lab.update_visuals(); lab.update_camera()
		ck(is_equal_approx(radius("太阳"),rs[0]),"undo restores real solar size, not its old chart exaggeration")
		# Move back close for credible Float32 camera resolution and inspect the
		# actual black-hole subject by name, even when its horizon is subpixel in overview.
		move("尺度黑洞", A(at+Vector3.RIGHT*0.045))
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
	freeze_view(Vector3.RIGHT*0.035,0.62); lab.selected_id=-1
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
	var invariant:bool=samples.all(func(s): return is_equal_approx(s[0],hi_a) and is_equal_approx(s[1],hi_b))
	ck(invariant and sim.snapshot()==snap, label+" zoom changes optics, not solid radii or physical model",samples)
func natural_flyby_from_chart() -> void:
	fresh()
	var sim=app.sim
	var a: Dictionary=S.body("甲星",2e-8,[0.,0.,0.],[0.,0.,0.],0.06)
	var b: Dictionary=S.body("乙星",3e-8,[-0.27,0.0,0.003],[2.0,0.,0.],0.07)
	a.merge({"uid":sim.allocate_uid(),"kind":"planet","physical_radius":2800.0/KM})
	b.merge({"uid":sim.allocate_uid(),"kind":"planet","physical_radius":3100.0/KM})
	sim.bodies=[a,b]; sim.rebaseline(); lab.setup(); lab.update_visuals()
	freeze_view(Vector3.ZERO,0.8); lab.selected_id=-1
	var ar:float=a.physical_radius*lab.WORLD_PER_AU
	var br:float=b.physical_radius*lab.WORLD_PER_AU
	var prior_a:=radius("甲星")
	var prior_b:=radius("乙星")
	ck(prior_a>ar*2 and prior_b>br*2, "unselected natural flyby starts outside the band with unmodified chart geometry")
	var switch_gap:=-1.0
	var switch_sep:=-1.0
	var physical_surfaces_km:=-1.0
	var min_sep:=INF
	var stayed_metric:=true
	var switched:=false
	var retreat:=false
	app.local_command("/继续")
	for t in 330:
		app._physics_process(0.001/app.SOLAR_YEARS_PER_SECOND); lab.update_camera()
		if sim.paused or not sim.events.is_empty(): break
		var d:=S.distance64(a.p,b.p)
		min_sep=minf(min_sep,d)
		var x:=radius("甲星"); var y:=radius("乙星")
		if not switched and is_equal_approx(x,ar) and is_equal_approx(y,br):
			switched=true; switch_gap=d*lab.WORLD_PER_AU-prior_a-prior_b
			switch_sep=d; physical_surfaces_km=(d-a.physical_radius-b.physical_radius)*KM
		if switched:
			stayed_metric=stayed_metric and is_equal_approx(x,ar) and is_equal_approx(y,br)
			if b.p[0]>0.27: retreat=true; break
		prior_a=x; prior_b=y
	ck(switched and switch_gap>0.05 and physical_surfaces_km>500000.0,"first metric frame is well before even old artistic shells would touch",{"old_mesh_clearance_world":switch_gap,"physical_surface_gap_km":physical_surfaces_km,"separation_au":switch_sep})
	ck(retreat and min_sep<switch_sep*0.1 and stayed_metric and sim.events.is_empty() and sim.step_issue.is_empty(),"same real flyby closes, misses, and leaves the entire band with no rebound/contact",{"closest_au":min_sep,"final_au":S.distance64(a.p,b.p)})

func projection() -> void:
	fresh()
	var e:=slot("火星")
	var v:=slot("金星")
	var venus:Dictionary=app.sim.bodies[v]
	var center:Vector3=S.vector(venus.p)
	freeze_view(center*lab.WORLD_PER_AU,0.021)
	# The view ray, not only the plane's projected XY. Deliberately ~59,000 km of vacuum.
	var ray:Vector3=(lab.camera.global_position-center*lab.WORLD_PER_AU).normalized()
	var rr:float=app.sim.bodies[e].physical_radius+venus.physical_radius
	var xyz:=center+ray*(59000.0/KM+rr)
	var snap:Dictionary=app.sim.snapshot()
	var revision:int=app.undo_stack.size()
	var ok:Dictionary=move("火星",A(xyz),true)
	lab.update_visuals(); lab.update_camera()
	var look:Camera3D=lab.camera
	var a:Vector3=lab.bodies_visual[e].global_position
	var b:Vector3=lab.bodies_visual[v].global_position
	var px:=look.unproject_position(a).distance_to(look.unproject_position(b))
	var gap:float=(S.distance64(app.sim.bodies[e].p,app.sim.bodies[v].p)-rr)*KM
	ck(ok.ok and px<0.30 and absf(gap-59000.0)<25.0 and app.sim.events.is_empty(),"different arbitrary planets align on the same pixel with about 59,000 km of vacuum",{"pixels":px,"three_d_surface_gap_km":gap})
	# No preview or confirm: the router changes the live world in one undo operation.
	ck(app.undo_stack.size()==mini(revision+1,app.UNDO_LIMIT) and app.undo_stack.back().action=="apply_scene_edits" and a.distance_to(S.vector(app.sim.bodies[e].p)*lab.WORLD_PER_AU)<1e-6,"live batch took effect immediately with no displaced visual anchor")
	lab.edit_encounter.refresh(true); app.refresh_encounter_hint()
	var txt:String=app.encounter_hint.text
	ck(app.encounter_hint.is_visible_in_tree() and "火星" in txt and "金星" in txt and "表面间距" in txt and "仅投影重合" in txt and "未碰撞" in txt and absf(lab.edit_encounter.gap_km-gap)<1.0,"actual in-chat line explains same-pixel conjunction and physical gap",txt)
	if not shots.is_empty(): await save_frame("aligned-but-59000km-apart")
	app.local_command("/撤销")
	ck(app.sim.snapshot()==snap,"one undo restores the actual model, not just its label")
	ok=move("火星",A(center+ray*rr*0.86))
	var bvel:Array=app.sim.bodies[v].v.duplicate()
	app.run_tool("modify_property",{"name":"火星","property":"velocity","value":bvel},false)
	app.local_command("/继续"); app._physics_process(0.0000001)
	var event:Dictionary={} if app.sim.events.is_empty() else app.sim.events[-1]
	ck(ok.ok and event.get("type","") == "merge" and not event.has("fragment_uids") and "火星" in [event.get("survivor"),event.get("removed")] and "金星" in [event.get("survivor"),event.get("removed")],"same actual planets genuinely contact after resume; solver not the image triggers it",event.get("type"))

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
		await projection()
	quit(1 if errors else 0)
