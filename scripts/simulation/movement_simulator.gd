extends RefCounted
## Authoritative movement. Preview and resolution both use this. No random rolls.
## Coordinates: +x east, +y north, heading 0 east, counterclockwise positive.

const DT := 0.1
const STEPS_PER_SEGMENT := 30
const TUNING_PATH := "res://data/tuning/movement.json"


static func params(stats: Dictionary, traction_terrain: float = 1.0) -> Dictionary:
	var t: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(TUNING_PATH))
	var factor: float = clampf(t["reference_weight"] / stats["weight"], t["weight_factor_min"], t["weight_factor_max"])
	t["max_speed"] = stats["max_speed"] * t["speed_scale"]
	t["accel"] = stats["acceleration"] * t["speed_scale"] * factor
	t["handling"] = stats["handling"] / t["handling_reference"]
	t["grip_total"] = t["grip"] * stats["traction"] * traction_terrain
	return t


static func initial_state(x: float, y: float, heading: float) -> Dictionary:
	# speed is negative when reversing; travel is heading plus any slip.
	return {"x": x, "y": y, "heading": heading, "travel": heading, "speed": 0.0,
		"skid": "none", "spin_steps": 0, "spin_rate": 0.0}


## Returns the start state plus one state per step. orders holds one per segment.
static func simulate(start: Dictionary, orders: Array, p: Dictionary) -> Array[Dictionary]:
	var states: Array[Dictionary] = [start.duplicate()]
	for order in orders:
		for i in STEPS_PER_SEGMENT:
			states.append(step(states[-1], order, p))
	return states


static func step(state: Dictionary, order: Dictionary, p: Dictionary) -> Dictionary:
	var s := state.duplicate()
	var spinning: bool = s["spin_steps"] > 0
	var throttle: String = "coast" if spinning else order.get("throttle", "maintain")
	var intensity: float = order.get("throttle_intensity", 1.0)
	var grip: float = p["grip_total"]
	var v: float = s["speed"]
	var target := v
	match throttle:
		"accelerate":
			var limit: float = 0.0 if v < 0.0 else p["max_speed"]
			target = minf(limit, v + p["accel"] * intensity * DT)
		"brake":
			target = move_toward(v, 0.0, p["brake"] * intensity * DT)
		"coast":
			target = move_toward(v, 0.0, p["coast"] * DT)
		"reverse":
			if v <= 0.0:
				target = maxf(-p["reverse_max"], v - p["accel"] * p["reverse_accel_factor"] * intensity * DT)
			else:
				target = move_toward(v, 0.0, p["coast"] * DT)
	var a_long: float = clampf((target - v) / DT, -grip, grip)
	v += a_long * DT

	var rate := 0.0
	if spinning:
		rate = s["spin_rate"]
		s["spin_steps"] -= 1
	else:
		var side: float = {"left": 1.0, "right": -1.0}.get(order.get("steering", "straight"), 0.0)
		var speed_factor: float = minf(absf(v) / p["steer_full_speed"], 1.0) * (1.0 - p["steer_falloff"] * absf(v) / p["max_speed"])
		rate = side * deg_to_rad(p["turn_rate_deg"]) * order.get("steering_intensity", 1.0) * p["handling"] * speed_factor * signf(v)
		if s["skid"] == "severe":
			rate *= p["severe_steer_factor"]

	var ratio: float = sqrt(pow(v * rate, 2) + pow(a_long, 2)) / grip
	s["heading"] = wrapf(s["heading"] + rate * DT, -PI, PI)

	# Travel direction follows the body only as fast as the remaining grip allows.
	var slip: float = wrapf(s["heading"] - s["travel"], -PI, PI)
	if absf(v) < 0.5:
		s["travel"] = s["heading"]
	else:
		var follow: float = sqrt(maxf(grip * grip - a_long * a_long, 0.0)) / absf(v) * DT
		s["travel"] = wrapf(s["travel"] + clampf(slip, -follow, follow), -PI, PI)
	slip = absf(wrapf(s["heading"] - s["travel"], -PI, PI))
	if slip > 0.01:
		v = move_toward(v, 0.0, p["slide_drag"] * sin(minf(slip, PI / 2.0)) * DT)

	if spinning:
		s["skid"] = "spinout"
	elif ratio > p["skid_severe_max"]:
		s["skid"] = "spinout"
		s["spin_steps"] = int(p["spinout_steps"])
		s["spin_rate"] = rate
	elif ratio > p["skid_moderate_max"]:
		s["skid"] = "severe"
	elif ratio > p["skid_minor_max"]:
		s["skid"] = "moderate"
	elif ratio > 1.0 or slip > 0.09:
		s["skid"] = "minor"
	else:
		s["skid"] = "none"

	s["speed"] = v
	s["x"] += cos(s["travel"]) * v * DT
	s["y"] += sin(s["travel"]) * v * DT
	return s
