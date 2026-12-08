extends SceneTree
## Diagnostic only; no assertions that the existing Kepler approximation equals JPL.
## Compare heliocentric differences (moon geocentric), not two unrelated COM origins.
const Catalog = preload("res://scripts/solar_catalog.gd")
const FILE = "res://docs/reference/horizons_j2000/vectors.json"
const TYPE_NAME_BY_ID = ["太阳","地球","火星","木星","土星","水星","金星","天王星","海王星","月球"]

func _initialize() -> void:
	var snapshot = JSON.parse_string(FileAccess.get_file_as_string(FILE))
	if typeof(snapshot)!=TYPE_DICTIONARY or not snapshot.has("bodies"): quit(1);return
	var bodies: Array = Catalog.bodies()
	if bodies.size()!=10 or snapshot.bodies.size()!=10: quit(1);return
	var checks := 0
	for i in bodies.size():
		var r: Dictionary=snapshot.bodies[i]
		if r.catalog_uid!=i or bodies[i].uid!=i or bodies[i].name!=TYPE_NAME_BY_ID[i]: quit(1);return
		if i==0: continue
		var center:=1 if i==9 else 0
		var p_err2:=0.0;var v_err2:=0.0
		for k in 3:
			# Exact legacy convention: ecliptic X,Y,Z -> simulation X,Z,Y.
			var j: int=[0,2,1][k]
			var p_legacy: float=bodies[i].p[k]-bodies[center].p[k]
			var p_ref: float=r.p_au[j]-snapshot.bodies[center].p_au[j]
			var v_legacy: float=(bodies[i].v[k]-bodies[center].v[k])/365.25
			var v_ref: float=r.v_au_per_day[j]-snapshot.bodies[center].v_au_per_day[j]
			p_err2+=(p_legacy-p_ref)*(p_legacy-p_ref);v_err2+=(v_legacy-v_ref)*(v_legacy-v_ref)
		print("REFERENCE_DIFF ",r.target_name," relative_to=",snapshot.bodies[center].target_name,
			" position_km=",sqrt(p_err2)*149597870.7," velocity_km_s=",sqrt(v_err2)*149597870.7/86400.0)
		checks+=1
	quit(0 if checks==9 else 1)
