extends Node2D
## A screen cue at the solver's projected center. Never a surface or enlarged
## celestial body. Only the active/last placement gets this cue.
const EDGE := Color(0.035,0.083,0.13,0.96)
const VISIBLE_INK := Color(0.52,0.96,1.0,0.99)
const OCCLUDED_INK := Color(1.0,0.79,0.49,0.99)
const PADDING := 11.0
var uid := -1
var at := Vector2.ZERO
var occluded := false
var bounds := Rect2()
var face: Font

func _ready() -> void:
	z_index = 7
	hide()
	var f := SystemFont.new()
	f.font_names = PackedStringArray(["PingFang SC","Microsoft YaHei","Noto Sans CJK SC","Arial"])
	face = f

func _occludes(lab, subject: int, eye: Vector3, center: Vector3, radius: float) -> bool:
	var into := center-eye
	var depth := into.length()
	var ray := into/maxf(depth,1e-12)
	for j in lab.bodies_visual.size():
		if j == subject or not lab.bodies_visual[j].visible or lab.bodies_visual[j].has_meta("tidal_parcel_uid"):
			continue
		var offset: Vector3 = lab.bodies_visual[j].global_position-eye
		var along := offset.dot(ray)
		var other: float = lab.visual_radius(j)
		var chord := other*other-offset.cross(ray).length_squared()
		if along > 0.0 and chord > 0.0 and along-sqrt(chord) < depth-radius:
			return true
	return false

func refresh(lab) -> void:
	hide()
	uid = -1
	if lab.sim == null or lab.sim.mode != "orbit" or not lab.sim.paused or lab.camera == null: return
	var active: bool = lab._is_solar_dragging()
	var identity: int = lab._alt_drag_uid if active else lab._last_placed_uid
	if identity < 0: return
	var slot: int = lab._body_index_by_uid(identity)
	if slot < 0: return
	var camera: Camera3D = lab.camera
	var center: Vector3 = lab.bodies_visual[slot].global_position
	var depth := -camera.to_local(center).z
	if depth <= camera.near or depth >= camera.far: return
	bounds = camera.get_viewport().get_visible_rect()
	at = camera.unproject_position(center)
	if not bounds.has_point(at): return # Never imply a new, shifted location.
	var actual: float = lab.visual_radius(slot)
	var pixels := at.distance_to(camera.unproject_position(center+camera.global_basis.x*actual))
	occluded = _occludes(lab,slot,camera.global_position,center,actual)
	if not active and not occluded and pixels >= 3.5: return
	uid = identity
	show()
	queue_redraw()

func _draw() -> void:
	var tint := OCCLUDED_INK if occluded else VISIBLE_INK
	var length := 4.0 if occluded else 7.2
	for x: float in [-1.0,1.0]:
		for y: float in [-1.0,1.0]:
			var corner := at+Vector2(x,y)*PADDING
			for width: float in [5.0,1.8]:
				var ink := EDGE if width>2.0 else tint
				draw_line(corner,corner-Vector2(x*length,0),ink,width,true)
				draw_line(corner,corner-Vector2(0,y*length),ink,width,true)
	if not occluded: return
	var label := "遮挡"
	var w := face.get_string_size(label,HORIZONTAL_ALIGNMENT_LEFT,-1,12).x
	var p := at+Vector2(PADDING+6.0,4.0)
	if p.x+w+6.0>bounds.end.x: p.x=at.x-PADDING-6.0-w
	p.y = clampf(p.y,bounds.position.y+16.0,bounds.end.y-8.0)
	draw_string_outline(face,p,label,HORIZONTAL_ALIGNMENT_LEFT,-1,12,4,EDGE)
	draw_string(face,p,label,HORIZONTAL_ALIGNMENT_LEFT,-1,12,tint)
