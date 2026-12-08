extends Node2D
## Render-only ruler for deliberately relocated planets. Screen symbols never represent surfaces.
const S = preload("res://scripts/simulation.gd")
const AU_KM := 149597870.7
var lab
var edited := -1
var pair := Vector2i(-1,-1)
var slots := Vector2i(-1,-1)
var chart_fraction := 1.0
var gap_km := INF
var caption := ""
var detail := ""
var names := ""
var points := PackedVector2Array()
var last_event := 0
var notice_until := 0
var contact_position := Vector3.ZERO
var status := ""
var font := SystemFont.new()

func _ready() -> void:
	z_index = 9
	font.font_names = PackedStringArray(["PingFang SC", "Microsoft YaHei", "Noto Sans CJK SC", "Arial"])

func clear() -> void:
	edited = -1
	pair = Vector2i(-1,-1)
	slots = Vector2i(-1,-1)
	notice_until = 0
	chart_fraction = 1.0
	caption = ""
	status = ""
	points.clear()
	hide()

func watch(uid: int) -> void:
	if edited != uid or notice_until > 0: clear()
	edited = uid
	last_event = 0 if lab.sim.events.is_empty() else int(lab.sim.events.back().event_id)
	refresh()

func refresh() -> void:
	if edited < 0 or lab.sim == null: return
	if lab.sim.mode != "orbit":
		clear()
		return
	if notice_until > 0:
		if Time.get_ticks_msec() >= notice_until: clear()
		return
	# Only two original, relocated planetary solids; never hijack lunar/stellar/capture cues.
	if pair.y >= 0 and not lab.sim.events.is_empty() and int(lab.sim.events.back().event_id) > last_event:
		for event: Dictionary in lab.sim.events:
			if int(event.event_id) <= last_event: continue
			if (event.survivor_uid == pair.x and event.removed_uid == pair.y) or (event.survivor_uid == pair.y and event.removed_uid == pair.x):
				status = "confirmed"
				caption = names + (" · 已碰撞碎裂" if event.type == "fragment" else " · 已碰撞合并")
				detail = "物理求解已确认接触"
				contact_position = S.vector(event.contact_position)*lab.WORLD_PER_AU
				notice_until = Time.get_ticks_msec() + 3000
				slots = Vector2i(-1,-1)
				chart_fraction = 1.0
				return
		last_event = int(lab.sim.events.back().event_id)
	var i := -1
	for k in lab.sim.bodies.size():
		if int(lab.sim.bodies[k].uid) == edited: i = k; break
	if i < 0 or lab.sim.bodies[i].get("kind") != "planet" or float(lab.sim.bodies[i].get("physical_radius",0.0)) <= 0.0:
		clear()
		return
	var a: Dictionary = lab.sim.bodies[i]
	var score := INF
	var other := -1
	var d := INF
	var surfaces := 0.0
	for k in lab.sim.bodies.size():
		var b: Dictionary = lab.sim.bodies[k]
		if i == k or b.get("kind") != "planet" or float(b.get("physical_radius",0.0)) <= 0.0: continue
		var sum_r := float(a.physical_radius) + float(b.physical_radius)
		if sum_r <= 0.0: continue
		var sep := S.distance64(a.p,b.p)
		# Enter before the old enlarged meshes spend their separation budget.
		var band := maxf(64.0*sum_r,minf(0.22,4.0*lab.OVERVIEW_PLANET_MAG*sum_r))
		var rank := sep/band
		if rank < score: score = rank; other = k; d = sep; surfaces = sum_r
	if other < 0 or score >= 1.0:
		slots = Vector2i(-1,-1)
		pair = Vector2i(-1,-1)
		chart_fraction = 1.0
		status = ""
		hide()
		return
	var b: Dictionary = lab.sim.bodies[other]
	slots = Vector2i(i,other)
	pair = Vector2i(edited,int(b.uid))
	names = "%s / %s" % [a.name,b.name]
	chart_fraction = smoothstep(0.22,1.0,score)
	gap_km = (d-surfaces)*AU_KM
	status = "overlap" if gap_km <= 0.0 else "separate"
	caption = names + (" · 表面已接触" if gap_km <= 0.0 else (" · 表面间距 %s km" % String.num(gap_km,0)))
	if lab.sim.collision_mode != "merge": detail = "碰撞已关闭"
	elif lab.sim.paused:
		detail = "暂停摆位 · 继续后结算" if gap_km <= 0.0 else "暂停摆位 · 不扫过拖动路径"
	else: detail = "三维表面间距 · 尚未碰撞" if gap_km > 0.0 else "等待求解下一步"

func draw_radius(id: int, physical: float, wanted: float) -> float:
	if slots.x != id and slots.y != id: return wanted
	return lerpf(physical,wanted,chart_fraction)

func _process(_dt: float) -> void:
	refresh()
	points.clear()
	if status.is_empty() or lab == null or lab.camera == null: hide(); return
	var subjects: Array = [contact_position] if notice_until > 0 else [S.vector(lab.sim.bodies[slots.x].p)*lab.WORLD_PER_AU, S.vector(lab.sim.bodies[slots.y].p)*lab.WORLD_PER_AU]
	for center: Vector3 in subjects:
		if lab.camera.is_position_behind(center): hide(); return
		points.append(lab.camera.unproject_position(center))
	var bounds := get_viewport_rect()
	if not bounds.has_point(points[0]) and not bounds.has_point(points[-1]): hide(); return
	show()
	queue_redraw()

func _draw() -> void:
	if points.is_empty(): return
	var tone := Color("ffd290") if status != "separate" else Color("96dfdf")
	var shadow := Color(0.012,0.021,0.042,0.90)
	var mid := (points[0]+points[-1])*0.5
	if points.size() == 2 and points[0].distance_to(points[1]) > 16.0:
		draw_dashed_line(points[0],points[1],Color(tone,0.55),1.0,5.0,true)
	for p in points:
		draw_arc(p,6,PI*0.13,PI*0.86,16,tone,1.5,true)
		draw_arc(p,6,PI*1.13,PI*1.86,16,tone,1.5,true)
	var w := maxf(font.get_string_size(caption,HORIZONTAL_ALIGNMENT_LEFT,-1,15).x,font.get_string_size(detail,HORIZONTAL_ALIGNMENT_LEFT,-1,13).x)
	var bounds := get_viewport_rect().size
	var pos := Vector2(clampf(mid.x+25,8,maxf(8,bounds.x-w-10)),clampf(mid.y-27,24,maxf(24,bounds.y-55)))
	draw_line(mid, pos+Vector2(0,4),Color(tone,0.6),1.0,true)
	draw_string_outline(font,pos,caption,HORIZONTAL_ALIGNMENT_LEFT,-1,15,4,shadow)
	draw_string(font,pos,caption,HORIZONTAL_ALIGNMENT_LEFT,-1,15,tone)
	draw_string_outline(font,pos+Vector2(0,19),detail,HORIZONTAL_ALIGNMENT_LEFT,-1,13,4,shadow)
	draw_string(font,pos+Vector2(0,19),detail,HORIZONTAL_ALIGNMENT_LEFT,-1,13,Color("d1d6df"))
