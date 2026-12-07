extends SceneTree
const Chart = preload("res://scripts/chart.gd")
const Simulation = preload("res://scripts/simulation.gd")
var failures := 0

func check(ok: bool, label: String) -> void:
	print(("PASS " if ok else "FAIL ") + label)
	if not ok: failures += 1

func distinct_ticks(axis: Dictionary) -> bool:
	var prior := INF
	for label in axis.labels:
		var v: float = label.to_float()
		if "nan" in label.to_lower() or "inf" in label.to_lower() or not is_finite(v) or not v < prior: return false
		prior = v
	return axis.labels.size() == 4

func _init() -> void:
	var sim = Simulation.new()
	sim.reset("orbit")
	for i in 10:
		sim.sample()
		sim.step(0.01)
	var data := Chart.measured_series(sim.history, "distance")
	var axis := Chart.axis_for(data.low, data.high)
	check(distinct_ticks(axis) and data.high > data.low, "real orbital samples: %s" % [axis.labels])
	var tiny: float = 1e-300 * 5e-24
	check(tiny > 0.0 and tiny < 1e-307, "test fixture is actually subnormal")
	for bounds in [[-0.007000000000003, -0.007], [0.0, 0.0], [5.0, 5.0], [-1e-16, 1e-16], [1e24, 1.000000000001e24], [-tiny, tiny], [tiny, tiny]]:
		var ticks := Chart.axis_for(bounds[0], bounds[1])
		check(distinct_ticks(ticks), "distinct ticks: %s ×10^%d" % [ticks.labels, ticks.exponent])
	var d := Chart.measured_series([{"time": 0.0, "speed": -2}, {"time": 0.2}, {"time": 0.3, "speed": null}, {"time": 0.4, "speed": NAN}, {"speed": 0}, {"time": 0.5, "speed": -1}], "speed")
	check(d.count == 2 and d.low == -2 and d.high == -1 and d.segments.size() == 2, "no default zero or invented bridge across missing samples")
	check(Chart.axis_titles("lorenz", "signal")[0].begins_with("x(t)") and Chart.axis_titles("orbit", "distance")[0].ends_with("AU"), "measured physical units")
	quit(1 if failures else 0)
