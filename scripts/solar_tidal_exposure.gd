extends Node2D
## Short temporal exposure if a tidal split AND a linked horizon capture occur
## between the same two presentations. Marks record positions, not live bodies,
## forecast paths, fluid trajectories, or an extra simulation step.
const LIFE_US := 2450000
var lab
var born := 0
var split_id := -1
var hole_uid := -1
var origin_au: Array
var endpoints := {}
var releases := {}
var label_text := ""
var source_name := ""
var pins: Array[Vector2] = []
var face: Font

static func on_capture(scene, hit: Dictionary, first_new: int, now: int) -> void:
	if hit.get("type") != "capture": return
	var parcel: int = int(hit.get("removed_uid",-1))
	var hole: int = int(hit.get("survivor_uid",-1))
	for split: Dictionary in scene.sim.events:
		var id := int(split.get("event_id",-1))
		if id >= int(hit.event_id): continue
		if split.get("cause")!="tidal_disruption" or int(split.get("source_uid",-2))!=hole: continue
		if not parcel in split.get("fragment_uids",[]) or not id in hit.get("parent_event_ids",[]): continue
		if not hit.get("contact_position") is Array or hit.contact_position.size()!=3: continue
		var tag: String = "TidalCaptureExposure_%d" % id
		var mark=scene.get_node_or_null(tag)
		if mark!=null:
			# A later physics tick can capture the second real sibling before
			# the next draw. Update the live annotation, never restart its clock.
			if mark.is_queued_for_deletion() or now-mark.born>=LIFE_US or mark.hole_uid!=hole: return
		else:
			# first_new describes a physics update, NOT a rendered frame. A
			# tidal wave still alive from a prior update is valid provenance;
			# a saved/reloaded log cannot create this live transient.
			if id < first_new:
				var fresh=scene.get_node_or_null("TidalDebrisStream_%d"%id)
				if fresh==null or fresh.is_queued_for_deletion() or now-fresh.started>=LIFE_US: return
			mark=new()
			mark.name=tag
			mark.lab=scene
			mark.born=now
			mark.split_id=id
			mark.hole_uid=hole
			mark.origin_au=split.position.duplicate()
			mark.source_name=str(split.removed).left(16)
			for d: Dictionary in split.get("fragment_details",[]):
				mark.releases[int(d.uid)]=d.position_au.duplicate()
			var font:=SystemFont.new()
			font.font_names=PackedStringArray(["PingFang SC","Microsoft YaHei","Noto Sans CJK SC","Arial"])
			mark.face=font
			var active: Array=scene.find_children("TidalCaptureExposure_*","Node2D",false,false)
			if active.size()>=4: active[0].hide(); active[0].queue_free()
			scene.add_child(mark)
			mark.z_index=1
		mark.endpoints[parcel]=hit.contact_position.duplicate()
		mark.present_at(now)
		return

func _process(_delta: float) -> void: present_at(Time.get_ticks_usec())

func present_at(now: int) -> void:
	if now-born>=LIFE_US or not is_instance_valid(lab) or lab.sim==null:
		hide(); queue_free(); return
	var cam: Camera3D=lab.camera
	pins.clear()
	var depth_hidden:=true
	var area:=cam.get_viewport().get_visible_rect().grow(12)
	var release: Vector3=lab.orbit_world(origin_au)
	if not cam.is_position_behind(release):
		for uid: int in endpoints:
			if not releases.has(uid): continue
			var a: Vector3=lab.orbit_world(releases[uid])
			var b: Vector3=lab.orbit_world(endpoints[uid])
			if cam.is_position_behind(a) or cam.is_position_behind(b): continue
			var pa:=cam.unproject_position(a)
			var pb:=cam.unproject_position(b)
			if not area.has_point(pa) or not area.has_point(pb): continue
			# A bright foreground star/planet must still hide this temporal
			# annotation. The actual black hole is its anchor, not an occluder.
			if _covered(cam,a) or _covered(cam,b): continue
			pins.append(pa); pins.append(pb)
			depth_hidden=false
	visible=not depth_hidden
	label_text="%s潮汐撕裂 · %d/%d 团已捕获" % [source_name,endpoints.size(),releases.size()]
	modulate.a=1.0-smoothstep(0.52,1.0,float(now-born)/float(LIFE_US))
	queue_redraw()

func _covered(cam: Camera3D, world: Vector3) -> bool:
	var ray:=world-cam.global_position
	var d:=ray.length()
	if d<=0.0: return true
	ray/=d
	for i in mini(lab.bodies_visual.size(),lab.sim.bodies.size()):
		if int(lab.sim.bodies[i].uid)==hole_uid or not lab.bodies_visual[i].is_visible_in_tree(): continue
		if lab.bodies_visual[i].has_meta("tidal_parcel_uid"): continue
		var q: Vector3=lab.bodies_visual[i].global_position-cam.global_position
		var r: float=lab.visual_radius(i)
		var t:=q.dot(ray)
		if t<=0.0 or t-r>=d: continue
		var h:=r*r-(q-ray*t).length_squared()
		if h>0.0 and t-sqrt(h)<d: return true
	return false

func _draw() -> void:
	if pins.is_empty() or face==null: return
	var gold:=Color(1.0,0.74,0.39,0.88)
	var cream:=Color(1.0,0.93,0.83)
	var dark:=Color(0.09,0.035,0.02,0.8)
	var center:=Vector2.ZERO
	for i in range(0,pins.size(),2):
		var from:=pins[i]
		var to:=pins[i+1]
		center+=to
		var delta:=to-from
		# No pseudo-trajectory: two detached flare streaks at the measured
		# endpoints. When subpixel, only one thin exposure ring is appropriate.
		if delta.length()>9.0:
			var v:=delta.normalized()
			var w:=Vector2(-v.y,v.x)
			var span:=minf(15.0,delta.length()*0.22)
			for side: float in [-1.0,1.0]:
				var tip:=from+v*span
				var tail:=from-v*2.0+w*side*2.6
				draw_line(tail,tip,dark,3.5,true)
				draw_line(tail,tip,gold,1.4,true)
			draw_circle(to,1.8,cream)
	center/=pins.size()/2.0
	for i in 2:
		var a:=i*PI+0.35
		draw_arc(center,7.0,a,a+1.4,10,dark,3.3,true)
		draw_arc(center,7.0,a,a+1.4,10,gold,1.3,true)
	var size:=14
	var width:=face.get_string_size(label_text,HORIZONTAL_ALIGNMENT_LEFT,-1,size).x
	var viewport:=get_viewport_rect()
	var pos:=Vector2(clampf(center.x+13.0,8.0,maxf(8.0,viewport.size.x-width-8.0)),
		clampf(center.y-12.0,22.0,maxf(22.0,viewport.size.y-84.0)))
	draw_string_outline(face,pos,label_text,HORIZONTAL_ALIGNMENT_LEFT,-1,size,4,dark)
	draw_string(face,pos,label_text,HORIZONTAL_ALIGNMENT_LEFT,-1,size,cream)
