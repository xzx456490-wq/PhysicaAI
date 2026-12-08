extends Control
var sim
var metric: String = "signal"
var line_color: Color = Color("66ded9")

static func short_number(value: float) -> String:
	if abs(value) >= 0.001 and abs(value) < 10000.0 or value == 0.0:
		return "%.4f" % value
	var parts = String.num_scientific(value).split("e")
	return ("%.3f" % parts[0].to_float()) + ("e" + parts[1] if parts.size() > 1 else "")

# Keep bounds in 64-bit scalars; Vector2 is only used for final pixel coordinates.
static func axis_for(low: float, high: float) -> Dictionary:
	var magnitude := maxf(absf(low), absf(high))
	var span := high - low
	var pad := maxf(span * 0.15, magnitude * 2e-15)
	if span == 0.0:
		pad = magnitude * 0.02 if magnitude > 0.0 else 1.0
	# Keep axis math (not the measured values) representable for subnormal inputs.
	pad = maxf(pad, 1e-300 * 1e-23)
	var lo := low - pad
	var hi := high + pad
	var exponent := 0
	if magnitude != 0.0 and (magnitude < 0.01 or magnitude >= 10000.0):
		exponent = clampi(floori(log(magnitude) / log(10.0)), -308, 308)
	var scale := pow(10.0, exponent)
	var gap := (hi - lo) / (3.0 * scale)
	var decimals := clampi(ceili(-log(gap) / log(10.0)) + 1, 0, 16)
	var fmt := "%." + str(decimals) + "f"
	var labels := PackedStringArray()
	for i in 4:
		var v := lerpf(hi, lo, i / 3.0) / scale
		# Suppress minus signs on numbers rounding to zero.
		labels.append(fmt % (0.0 if absf(v) < 0.5 * pow(10.0, -decimals) else v))
	return {"lo": lo, "hi": hi, "labels": labels, "exponent": exponent}

static func real_number(v: Variant) -> bool:
	return (typeof(v) == TYPE_FLOAT or typeof(v) == TYPE_INT) and is_finite(float(v))

static func measured_series(history: Array, key: String) -> Dictionary:
	var segments: Array = []
	var segment: Array = []
	var low := INF
	var high := -INF
	var count := 0
	for i in range(maxi(0, history.size() - 600), history.size()):
		var r = history[i]
		if not r is Dictionary or not real_number(r.get("time")) or not real_number(r.get(key)):
			if not segment.is_empty():
				segments.append(segment)
				segment = []
			continue
		segment.append(r)
		low = minf(low, r[key])
		high = maxf(high, r[key])
		count += 1
	if not segment.is_empty():
		segments.append(segment)
	return {"segments": segments, "count": count, "low": low, "high": high}

static func axis_titles(mode: String, key: String) -> PackedStringArray:
	var signal_title := "机械能 / J"
	var speed_title := "最大速度 / m/s"
	var dist_title := "距离 / m"
	var time_title := "时间 / s"
	match mode:
		"orbit":
			signal_title = "机械能 / M☉·AU²/yr²"
			speed_title = "最大速度 / AU/yr"
			dist_title = "前两天体间距 / AU"
			time_title = "时间 / yr"
		"three_body":
			signal_title = "机械能 / 约化单位"
			speed_title = "最大速度 / 约化单位"
			dist_title = "天体 0–1 距离 / 约化单位"
			time_title = "时间 / 约化单位"
		"lorenz":
			signal_title = "x(t) / 无量纲"
			speed_title = "状态变化率 / 方程时间"
			dist_title = "双轨迹分离 / 无量纲"
			time_title = "时间 / 方程时间"
		"double_pendulum":
			dist_title = "两摆端分离 / m"
		"rigid":
			dist_title = "刚体 0–1 距离 / m"
	return PackedStringArray([{"speed": speed_title, "distance": dist_title}.get(key, signal_title), time_title])

func _draw() -> void:
	var font := get_theme_default_font()
	var muted := Color("a2b4ca")
	draw_rect(Rect2(Vector2.ZERO, size), Color("0c1422"))
	if sim == null:
		return
	var data := measured_series(sim.history, metric)
	var titles := axis_titles(sim.mode, metric)
	var title := titles[0]
	if sim.mode == "orbit" and metric == "distance" and sim.bodies.size() < 2:
		draw_string(font, Vector2(14, 20), title, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, line_color)
		draw_string(font, Vector2(14, 62), "不适用：当前少于两个天体", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, muted)
		return
	if data.count < 2:
		draw_string(font, Vector2(14, 20), title, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, line_color)
		draw_string(font, Vector2(14, 62), "等待真实数据  ·  已采集 %d 个有效样本" % data.count, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, muted)
		return
	var axis := axis_for(data.low, data.high)
	if axis.exponent != 0:
		title += "  ·  刻度 ×10^%d" % axis.exponent
	draw_string(font, Vector2(14, 20), title, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, line_color)
	draw_string(font, Vector2(14, 20), "当前窗口 %d 个实测样本" % data.count, HORIZONTAL_ALIGNMENT_RIGHT, size.x - 28, 12, muted)
	var margin := 50.0
	for label in axis.labels:
		margin = maxf(margin, font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x + 22.0)
	var area := Rect2(margin, 34, maxf(10, size.x - margin - 28), maxf(10, size.y - 68))
	for i in 4:
		var y := area.position.y + area.size.y * i / 3.0
		draw_line(Vector2(area.position.x, y), Vector2(area.end.x, y), Color("283750"))
		draw_string(font, Vector2(4, y + 4), axis.labels[i], HORIZONTAL_ALIGNMENT_RIGHT, margin - 14, 12, muted)
	var segments: Array = data.segments
	var start: float = segments.front().front().time
	var end: float = segments.back().back().time
	for segment in segments:
		var points := PackedVector2Array()
		for row in segment:
			var x := (float(row.time) - start) / (end - start) if end > start else 0.5
			var y := (float(row[metric]) - float(axis.lo)) / (float(axis.hi) - float(axis.lo))
			points.append(Vector2(area.position.x + x * area.size.x, area.end.y - y * area.size.y))
		if points.size() > 1:
			draw_polyline(points, line_color, 1.8, true)
		else:
			draw_circle(points[0], 2.0, line_color)
	draw_string(font, Vector2(area.position.x, size.y - 8), "%.3f" % start, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, muted)
	draw_string(font, Vector2(area.position.x, size.y - 8), titles[1], HORIZONTAL_ALIGNMENT_CENTER, area.size.x, 12, muted)
	draw_string(font, Vector2(area.position.x, size.y - 8), "%.3f" % end, HORIZONTAL_ALIGNMENT_RIGHT, area.size.x, 12, muted)
