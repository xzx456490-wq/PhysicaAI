extends Node2D
## Map annotation only. The small open cross is the satellite's exact projected
## centre. The offset text is a caption, never a second body or a drag handle.
const PAPER := Color("#e6eef2")
const INK := Color("#101b28")
const MUTED := Color("#a5bed1")
const EM_SIZE := 15
var lab
var anchor_px := Vector2.ZERO
var caption_rect := Rect2()
var caption := ""
var blocker := ""
var _font := SystemFont.new()

func _ready() -> void:
	lab = get_parent()
	_font.font_names = PackedStringArray(["PingFang SC", "Microsoft YaHei", "Noto Sans CJK SC", "Arial"])
	z_index = 8
	# Read the just-updated camera/body transforms; never drive them.
	process_priority = 20
	hide()

func _process(_delta: float) -> void:
	refresh()

func refresh() -> void:
	var old_anchor := anchor_px
	var old_caption := caption
	var old_rect := caption_rect
	var was_visible := visible
	visible = _measure()
	if visible and (not was_visible or anchor_px.distance_squared_to(old_anchor) > 0.0001 or caption != old_caption or caption_rect != old_rect):
		queue_redraw()

func _measure() -> bool:
	if lab == null or lab.sim == null or lab.sim.mode != "orbit" or lab.camera == null: return false
	if lab.focus_id >= 0 or lab.earth_moon_composed or not lab.pair_mode.is_empty(): return false
	var ids: Vector2i = lab._earth_moon_ids()
	if mini(ids.x, ids.y) < 0 or maxi(ids.x, ids.y) >= lab.bodies_visual.size(): return false
	var moon: MeshInstance3D = lab.bodies_visual[ids.y]
	var camera: Camera3D = lab.camera
	var world := moon.global_position
	var z := -camera.to_local(world).z
	if z <= camera.near or z >= camera.far: return false
	var vp := get_viewport_rect()
	var px := camera.unproject_position(world)
	if not vp.grow(-3.0).has_point(px): return false
	var radius_px := px.distance_to(camera.unproject_position(world + camera.global_basis.x * lab.visual_radius(ids.y)))
	# Once the real moon is actually resolvable, let its textured sphere speak.
	if moon.visible and moon.transparency < 0.45 and radius_px > 2.0: return false
	anchor_px = px
	blocker = _physical_occluder(ids.y, world)
	caption = "月球 · 定位" if blocker.is_empty() else "月球 · 被%s遮挡" % blocker.left(8)
	var text_size := _font.get_string_size(caption,HORIZONTAL_ALIGNMENT_LEFT,-1,EM_SIZE)
	var right := vp.end.x - px.x >= text_size.x + 38.0
	var rect_x := px.x + 26.0 if right else px.x - 26.0 - text_size.x - 8.0
	var rect_y := px.y - text_size.y - 13.0 if px.y > text_size.y + 22.0 else px.y + 13.0
	caption_rect = Rect2(Vector2(rect_x,rect_y),text_size + Vector2(8,4))
	return true

# Unlike the artwork's vastly inflated visible shells, occultation here uses
# physical angular radii. A partially visible crescent is NOT full occultation.
func _physical_occluder(moon_id: int, world: Vector3) -> String:
	var eye: Vector3 = lab.camera.global_position
	var sight := world-eye
	var depth := sight.length()
	var rm: float = float(lab.sim.bodies[moon_id].get("physical_radius",0.0))*lab.WORLD_PER_AU
	if depth <= rm: return ""
	var a_moon := asin(clampf(rm/depth,0.0,1.0))
	var nearest := INF
	var found := ""
	for j in mini(lab.sim.bodies.size(),lab.bodies_visual.size()):
		if j == moon_id or lab.bodies_visual[j].has_meta("powder_uid"): continue
		var offset: Vector3 = lab.bodies_visual[j].global_position-eye
		var d := offset.length()
		var r: float = float(lab.sim.bodies[j].get("physical_radius",0.0))*lab.WORLD_PER_AU
		if r <= 0.0 or d <= r or d+r >= depth-rm or d >= nearest: continue
		if offset.angle_to(sight) + a_moon <= asin(clampf(r/d,0.0,1.0)):
			nearest = d
			found = str(lab.sim.bodies[j].name)
	return found

# Only the offset caption activates framing. A click on an unresolved planet
# must keep selecting Earth; modifier drags and ordinary orbit input pass through.
func activate(screen: Vector2) -> bool:
	refresh()
	if not visible or not caption_rect.grow(3.0).has_point(screen): return false
	return lab.earth_moon_view()

func _draw() -> void:
	if not visible: return
	var right := caption_rect.get_center().x > anchor_px.x
	var left_edge := caption_rect.position.x if right else caption_rect.end.x
	var tip := Vector2(left_edge,caption_rect.get_center().y)
	var elbow := tip - Vector2(7.0 if right else -7.0,0.0)
	var start := anchor_px + anchor_px.direction_to(elbow)*3.8
	var coords := PackedVector2Array([start,elbow,tip])
	draw_polyline(coords,INK,3.1,true)
	draw_polyline(coords,MUTED,1.2,true)
	# Small open anchor rather than an opaque lunar disk or halo.
	for d: Vector2 in [Vector2.LEFT,Vector2.RIGHT,Vector2.UP,Vector2.DOWN]:
		draw_line(anchor_px+2.1*d, anchor_px+4.4*d, INK,2.7,true)
		draw_line(anchor_px+2.1*d, anchor_px+4.4*d, PAPER,1.1,true)
	var origin := caption_rect.position + Vector2(4,2+_font.get_ascent(EM_SIZE))
	draw_string_outline(_font,origin,caption,HORIZONTAL_ALIGNMENT_LEFT,-1,EM_SIZE,4,INK)
	draw_string(_font,origin,caption,HORIZONTAL_ALIGNMENT_LEFT,-1,EM_SIZE,PAPER)
