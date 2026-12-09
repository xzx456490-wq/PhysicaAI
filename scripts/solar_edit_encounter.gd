extends Node2D
## Read-only proximity measurement for the bottom chat bar. No viewport overlay,
## speculative motion, changes to the mesh transform, or feedback into the solver.
const S = preload("res://scripts/simulation.gd")
const AU_KM := 149597870.7
const NO_PAIR := Vector2i(-1,-1)
const PERIOD_MS := 120
var lab
var edited := -1
var pair := NO_PAIR          # Stable UIDs of the subjects.
var slots := NO_PAIR         # Their current indices in the solver.
var gap_km := INF            # Signed clearance to the *solver* threshold.
var caption := ""
var detail := ""
var status := ""
var ghost_wanted := false    # Drawn discs overlap on screen while the pair is
	# physically separate: the lab draws true-scale rings + the real gap line
	# so "not touching" is visible, not just written in this caption.
var last_event := 0
var notice_until := 0
var _sample_after := 0

func _forget_pair() -> void:
	pair = NO_PAIR
	slots = NO_PAIR
	gap_km = INF
	caption = ""
	detail = ""
	status = ""
	ghost_wanted = false

func clear() -> void:
	_forget_pair()
	edited = -1
	notice_until = 0
	_sample_after = 0
	last_event = _latest_event()

func _latest_event() -> int:
	return 0 if lab == null or lab.sim == null or lab.sim.events.is_empty() else int(lab.sim.events.back().event_id)

func watch(uid: int) -> void:
	lab.note_position_edit(uid)
	edited = uid
	notice_until = 0
	last_event = _latest_event()
	refresh(true)

# Read solver events even if the original subjects have already been removed.
# Historical records present at scene rebuild/undo are NOT a new live collision.
func _notice_new_events(now: int) -> bool:
	var latest := _latest_event()
	if latest <= last_event: return false
	last_event = latest
	var e: Dictionary = lab.sim.events.back()
	var left := str(e.get("survivor",""))
	var right := str(e.get("removed",""))
	if e.get("type") == "surface_transit": right = str(e.get("source_name","黑洞"))
	if left.is_empty() or right.is_empty(): return false
	var result: String
	if e.get("cause") == "tidal_disruption":
		left = str(e.get("source_name","黑洞"))
		result = "潮汐撕裂，未计为吞入"
	elif e.get("type") == "surface_transit":
		result = ("已接触恒星外层" if e.get("target_kind")=="star" else "已接触天体表面")+" · 未吞入"
	else:
		result = {"fragment":"已碰撞碎裂","merge":"已碰撞合并","capture":"已碰到黑球，确认吞入"}.get(e.get("type"),"")
	if result.is_empty(): return false
	_forget_pair()
	status = "confirmed"
	caption = "%s / %s · %s" % [left,right,result]
	detail = "根据现场物理事件 #%d" % latest
	notice_until = now + 3000
	return true

func _discs(bodies: Array) -> Dictionary:
	var discs := {}
	if not is_instance_valid(lab.camera) or not lab.camera.is_inside_tree(): return discs
	var c: Camera3D = lab.camera
	var bounds := c.get_viewport().get_visible_rect()
	for i in mini(bodies.size(),lab.bodies_visual.size()):
		var center: Vector3 = lab.orbit_world(bodies[i].p)
		if c.is_position_behind(center): continue
		var xy := c.unproject_position(center)
		var radius: float = lab.visual_radius(i)
		if radius <= 0.0: continue
		var px := xy.distance_to(c.unproject_position(center+c.global_basis.x*radius))
		# The luminous frame is not an event horizon. It only makes this pair
		# a useful measurement candidate; do not claim the disc pixels touched.
		var envelope := px * (2.45 if bodies[i].get("kind") == "black_hole" else 1.0)
		if not bounds.grow(envelope).has_point(xy): continue
		discs[i] = Vector4(xy.x,xy.y,px,envelope)
	return discs

func _projection(discs: Dictionary, i: int, j: int) -> int:
	if not (discs.has(i) and discs.has(j)): return 0
	var a: Vector4 = discs[i]
	var b: Vector4 = discs[j]
	# No default pair from two subpixel symbols that never formed visible discs.
	if maxf(a.w,b.w) < 1.5: return 0
	var sep := Vector2(a.x-b.x,a.y-b.y).length()
	if sep <= a.z+b.z: return 2
	return 1 if sep <= a.w+b.w else 0

# Display-contact rule (user decision 2026-12-09, "画面即判定"): for the
# edited pair only, drawn discs touching on screen counts as contact while
# the true gap is inside near_band. Returns the partner index, or -1.
# Black-hole pairs are excluded: they follow the black-ball rule. Read-only:
# the caller settles the merge; this only measures. `discs` is injectable so
# the guardrail logic is testable without a live camera; pass {} to measure
# from the real viewport.
func display_contact_partner(edited_index: int, discs: Dictionary = {}) -> int:
	if lab == null or lab.sim == null or lab.sim.mode != "orbit" or not lab.solar_navigation:
		return -1
	var bodies: Array = lab.sim.bodies
	if edited_index < 0 or edited_index >= bodies.size():
		return -1
	var edited_body: Dictionary = bodies[edited_index]
	if S._bh(edited_body):
		return -1
	if discs.is_empty():
		discs = _discs(bodies)
	if not discs.has(edited_index):
		return -1
	var best := -1
	var best_sep := INF
	for j in bodies.size():
		if j == edited_index:
			continue
		var other: Dictionary = bodies[j]
		if S._bh(other):
			continue
		if _projection(discs, edited_index, j) != 2:
			continue
		var sep := S.distance64(edited_body.p, other.p)
		var threshold := S._contact(edited_body, other)
		if threshold <= 0.0:
			continue
		var tide := S.tidal_radius_au(edited_body, other)
		var extent := maxf(threshold, maxf(tide, float(edited_body.get("physical_radius", 0.0)) + float(other.get("physical_radius", 0.0))))
		# Same 24x near_band the ruler uses for an edited pair: a dragged
		# planet passing in front of the Sun's disc at orbital distance stays
		# far outside it, so the Sun is never swallowed by a passing disc.
		var near_band := maxf(1e-15, extent * 24.0)
		if sep > near_band:
			continue
		if sep < best_sep:
			best_sep = sep
			best = j
	return best

func refresh(force := false) -> void:
	if lab == null or lab.sim == null or lab.sim.mode != "orbit" or not lab.solar_navigation:
		if not status.is_empty(): clear()
		return
	var now := Time.get_ticks_msec()
	if _notice_new_events(now) or now < notice_until: return
	if not force and now < _sample_after: return
	_sample_after = now + PERIOD_MS
	notice_until = 0
	var bodies: Array = lab.sim.bodies
	var discs := _discs(bodies)
	var best := INF
	var winner := NO_PAIR
	var best_projection := 0
	var selected_pair: Vector2i = lab.pair_uids if not lab.pair_mode.is_empty() else NO_PAIR
	for i in bodies.size():
		var a: Dictionary = bodies[i]
		for j in range(i+1,bodies.size()):
			var b: Dictionary = bodies[j]
			var uid_a := int(a.uid)
			var uid_b := int(b.uid)
			var is_edit := edited == uid_a or edited == uid_b
			var explicit_pair := (uid_a == selected_pair.x and uid_b == selected_pair.y) or (uid_b == selected_pair.x and uid_a == selected_pair.y)
			var interested: bool = is_edit or explicit_pair or lab.selected_id in [i,j] or lab.focus_id in [i,j]
			var sep := S.distance64(a.p,b.p)
			var threshold := S._contact(a,b)
			if threshold <= 0.0: continue # Two unresolved point parcels have no material/capture surface.
			var tide := S.tidal_radius_au(a,b)
			var extent := maxf(threshold,maxf(tide,float(a.get("physical_radius",0.0))+float(b.get("physical_radius",0.0))))
			var near_band := maxf(1e-15,extent*(24.0 if interested else 10.0))
			var projection := _projection(discs,i,j)
			# Don't bring back Moon tracking during the ordinary Earth–Moon
			# orbit, including the first camera flight. An explicit pair, a
			# deliberate edit or an actual close approach can show a readout.
			var normal_lunar: bool = (a.name == "地球" and b.name == "月球") or (a.name == "月球" and b.name == "地球")
			if normal_lunar and not explicit_pair and not is_edit and sep > near_band: continue
			if projection == 0 and sep > near_band and not explicit_pair: continue
			var tier := 0.0 if sep <= maxf(tide,threshold) else (1.0 if explicit_pair else (2.0 if interested else 3.0))
			var score := tier*10.0 + minf(2.0,sep/near_band)
			if projection > 0: score -= 0.15
			if (pair.x == uid_a and pair.y == uid_b) or (pair.y == uid_a and pair.x == uid_b): score -= 0.08
			if score < best:
				best = score
				winner = Vector2i(j,i) if uid_b == edited else Vector2i(i,j)
				best_projection = projection
	if winner.x < 0:
		_forget_pair()
		return
	slots = winner
	var a: Dictionary = bodies[winner.x]
	var b: Dictionary = bodies[winner.y]
	pair = Vector2i(int(a.uid),int(b.uid))
	var d := S.distance64(a.p,b.p)
	gap_km = (d-S._contact(a,b))*AU_KM
	var ha := S._bh(a)
	var hb := S._bh(b)
	var hole := ha or hb
	var label := ("双黑球间距" if ha and hb else "距黑球表面") if hole else "表面间距"
	status = "separate" if gap_km > 0.0 else "overlap"
	var clearance := _km(absf(gap_km))+" km" if gap_km != 0.0 else "0 km"
	caption = "%s / %s · %s %s" % [a.name,b.name,label,clearance if gap_km >= 0.0 else "−"+clearance]
	if lab.sim.collision_mode != "merge":
		detail = "碰撞结算已关闭"
	elif status == "overlap":
		detail = ("已碰到黑球" if hole else "已达物理阈值")+(" · 暂停摆位，继续后结算" if lab.sim.paused else " · 待求解")
	elif hole and d <= S.tidal_radius_au(a,b):
		detail = "已入潮汐区 · 碰到黑球即吞噬"
	else:
		var outcome := "未吞入" if hole else "未碰撞"
		detail = ("仅投影重合 · " if best_projection == 2 else ("亮盘是光 · " if best_projection == 1 else ""))+outcome
		if hole: detail += " · 碰到黑球即吞噬"
		if lab.sim.paused: detail += " · 暂停摆位"
	var exact_a := float(a.get("physical_radius",0.0))*float(lab.WORLD_PER_AU)
	var exact_b := float(b.get("physical_radius",0.0))*float(lab.WORLD_PER_AU)
	if (exact_a > 0.0 and exact_b > 0.0 and absf(float(lab.visual_radius(winner.x))/exact_a-1.0)<0.001
			and absf(float(lab.visual_radius(winner.y))/exact_b-1.0)<0.001):
		detail += " · 近遇实尺"
	# The drawn discs overlap on screen (projection 2) while the pair is
	# physically separate: ask the lab to draw the true-scale rings + gap
	# line. Only for the edited pair: at overview the Sun's disc overlaps
	# every planet, and ringing all of them would clutter the scene. Black-
	# hole pairs are excluded: the capture boundary is the black ball itself
	# (its clearance is written in this ruler's caption), and their overlap
	# is already handled by optical depth.
	ghost_wanted = status == "separate" and best_projection == 2 and not hole and exact_a > 0.0 and exact_b > 0.0 and (edited == pair.x or edited == pair.y)
	if ghost_wanted:
		detail += " · 真实尺寸虚影已显示"

func _km(number: float) -> String:
	# Never round a small positive clearance to “0 km”.
	if number >= 1.0: return String.num(number,0)
	if number >= 0.01: return String.num(number,2)
	return String.num_scientific(number)
