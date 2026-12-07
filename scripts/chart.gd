extends Control
var sim
var metric: String = "signal"
var line_color: Color = Color("66ded9")

static func short_number(value: float) -> String:
	if abs(value) >= 0.001 and abs(value) < 10000.0 or value == 0.0:
		return "%.4f" % value
	var parts = String.num_scientific(value).split("e")
	return ("%.3f" % parts[0].to_float()) + ("e" + parts[1] if parts.size() > 1 else "")

func _draw() -> void:
	var font = get_theme_default_font()
	var area = Rect2(74, 28, maxf(10.0, size.x - 94), maxf(10.0, size.y - 60))
	draw_rect(Rect2(Vector2.ZERO, size), Color("0c1422"))
	if sim == null or sim.history.size() < 2:
		draw_string(font, Vector2(80, 60), "运行实验以采集真实数据", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color("7e91ac"))
		return
	var rows: Array = sim.history.slice(maxi(0, sim.history.size() - 600))
	var lo: float = INF
	var hi: float = -INF
	for row in rows:
		lo = minf(lo, float(row.get(metric, 0.0)))
		hi = maxf(hi, float(row.get(metric, 0.0)))
	var pad: float = maxf((hi - lo) * 0.15, maxf(abs(hi) * 1e-7, 1e-10))
	lo -= pad
	hi += pad
	for i in 4:
		var y: float = area.position.y + area.size.y * i / 3.0
		draw_line(Vector2(area.position.x, y), Vector2(area.end.x, y), Color("213047"))
		draw_string(font, Vector2(4, y + 4), short_number(lerpf(hi, lo, i / 3.0)), HORIZONTAL_ALIGNMENT_LEFT, 70, 11, Color("8194b0"))
	var points = PackedVector2Array()
	var start: float = rows[0].time
	var span: float = maxf(rows[-1].time - start, 1e-10)
	for row in rows:
		points.append(Vector2(area.position.x + (row.time - start) / span * area.size.x, area.end.y - (float(row.get(metric, 0.0)) - lo) / (hi - lo) * area.size.y))
	draw_polyline(points, line_color, 1.8, true)
	draw_string(font, Vector2(area.position.x, size.y - 9), "t = %.3f" % start, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color("8194b0"))
	draw_string(font, Vector2(area.end.x - 140, size.y - 9), "%.3f   ·   %d 样本" % [rows[-1].time, sim.samples], HORIZONTAL_ALIGNMENT_RIGHT, 140, 11, Color("8194b0"))
