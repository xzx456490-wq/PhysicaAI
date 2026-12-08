extends Node2D
## Map annotation only. The small open cross is the satellite's exact projected
## centre. The detached card illustrates the Moon, not its live phase or size.
## In particular its thumbnail is never at the real body's centre or used to pick it.
const PAPER := Color("#e6eef2")
const INK := Color("#101b28")
const MUTED := Color("#a5bed1")
const EM_SIZE := 16
const SUB_SIZE := 11
const BADGE_HEIGHT := 58.0
const MOON_DIAMETER := 44.0
const BADGE_PADDING := 7.0
var lab
var anchor_px := Vector2.ZERO
var caption_rect := Rect2()
var thumbnail_rect := Rect2()
var caption := ""
var sub_caption := ""
var blocker := ""
var _font := SystemFont.new()
var _background := StyleBoxFlat.new()
var _thumbnail := ColorRect.new()
var _moon_material := ShaderMaterial.new()

func _ready() -> void:
	lab = get_parent()
	_font.font_names = PackedStringArray(["PingFang SC", "Microsoft YaHei", "Noto Sans CJK SC", "Arial"])
	_background.bg_color = Color("#101b29ee")
	_background.border_color = Color("#6f879fb0")
	_background.set_border_width_all(1)
	_background.set_corner_radius_all(10)
	_background.anti_aliasing = true
	_thumbnail.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_thumbnail.name = "MoonBadgeThumbnail"
	_moon_material.shader = preload("res://shaders/solar_moon_badge.gdshader")
	_moon_material.set_shader_parameter("moon_albedo", preload("res://assets/textures/moon_badge_lroc.jpg"))
	_thumbnail.material = _moon_material
	_thumbnail.z_index = 1
	add_child(_thumbnail)
	z_index = 8
	# Read the just-updated camera/body transforms; never drive them.
	process_priority = 20
	hide()

func _process(_delta: float) -> void:
	refresh()

func refresh() -> void:
	var old_anchor := anchor_px
	var old_subcaption := sub_caption
	var old_rect := caption_rect
	var was_visible := visible
	visible = _measure()
	if visible and (not was_visible or anchor_px.distance_squared_to(old_anchor) > 0.0001 or sub_caption != old_subcaption or caption_rect != old_rect):
		_thumbnail.position = thumbnail_rect.position
		_thumbnail.size = thumbnail_rect.size
		_moon_material.set_shader_parameter("tint_alpha",0.58 if not blocker.is_empty() else 1.0)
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
	# Once the actual disk is reasonably legible, leave it unobstructed.
	# A textured sphere behind a render-enlarged limb is not in fact resolved.
	if moon.visible and moon.transparency < 0.45 and radius_px > 3.5 and _occluder(ids.y, world, false).is_empty(): return false
	anchor_px = px
	blocker = _occluder(ids.y, world, true)
	caption = "月球"
	sub_caption = "示意 · 点看地月" if blocker.is_empty() else "被%s遮挡 · 示意" % blocker.left(8)
	var text_width := maxf(_font.get_string_size(caption,HORIZONTAL_ALIGNMENT_LEFT,-1,EM_SIZE).x,
		_font.get_string_size(sub_caption,HORIZONTAL_ALIGNMENT_LEFT,-1,SUB_SIZE).x)
	var width := ceilf(text_width + MOON_DIAMETER + 3.0*BADGE_PADDING)
	var right := vp.end.x - px.x >= width + 32.0
	var rect_x := px.x + 29.0 if right else px.x - 29.0 - width
	var rect_y := px.y - BADGE_HEIGHT - 12.0 if px.y - vp.position.y > BADGE_HEIGHT + 20.0 else px.y + 12.0
	caption_rect = Rect2(Vector2(rect_x,rect_y),Vector2(width,BADGE_HEIGHT))
	thumbnail_rect = Rect2(caption_rect.position + Vector2(BADGE_PADDING,BADGE_PADDING),Vector2.ONE*MOON_DIAMETER)
	return true

# Unlike the artwork's vastly inflated visible shells, occultation here uses
# physical angular radii. A partially visible crescent is NOT full occultation.
func _occluder(moon_id: int, world: Vector3, physical: bool) -> String:
	var eye: Vector3 = lab.camera.global_position
	var sight := world-eye
	var depth := sight.length()
	var rm: float = float(lab.sim.bodies[moon_id].get("physical_radius",0.0))*lab.WORLD_PER_AU if physical else lab.visual_radius(moon_id)
	if depth <= rm: return ""
	var a_moon := asin(clampf(rm/depth,0.0,1.0))
	var nearest := INF
	var found := ""
	for j in mini(lab.sim.bodies.size(),lab.bodies_visual.size()):
		if j == moon_id or lab.bodies_visual[j].has_meta("powder_uid"): continue
		var offset: Vector3 = lab.bodies_visual[j].global_position-eye
		var d := offset.length()
		var r: float = float(lab.sim.bodies[j].get("physical_radius",0.0))*lab.WORLD_PER_AU if physical else lab.visual_radius(j)
		if r <= 0.0 or d <= r or d+r >= depth-rm or d >= nearest: continue
		if offset.angle_to(sight) + a_moon <= asin(clampf(r/d,0.0,1.0)):
			nearest = d
			found = str(lab.sim.bodies[j].name)
	return found

# Only the offset badge activates framing. A click on an unresolved planet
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
	draw_style_box(_background,caption_rect)
	var text_x := thumbnail_rect.end.x + BADGE_PADDING
	draw_string(_font,Vector2(text_x,caption_rect.position.y+12.0+_font.get_ascent(EM_SIZE)),caption,HORIZONTAL_ALIGNMENT_LEFT,-1,EM_SIZE,PAPER)
	draw_string(_font,Vector2(text_x,caption_rect.position.y+33.0+_font.get_ascent(SUB_SIZE)),sub_caption,HORIZONTAL_ALIGNMENT_LEFT,-1,SUB_SIZE,MUTED)
