extends RefCounted
## Plans one round of ordinary orders. It never changes the world it is given,
## never sees the other side's orders, and tries every move in the real simulator.

const Sim := preload("res://scripts/simulation/movement_simulator.gd")
const Battle := preload("res://scripts/simulation/battle_simulator.gd")
const Weapons := preload("res://scripts/simulation/weapon_system.gd")
const TUNING_PATH := "res://data/tuning/ai.json"
const SAMPLE_STEPS := 5

var profile: Dictionary
var last_seen := {}
var quiet := 0 # rounds in a row without firing
var last_ammo := -1
var counted_step := -1
var aggressive_profile: Dictionary
var levels: Dictionary


func _init(name: String = "aggressive", level: String = "hard") -> void:
	var tuning: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(TUNING_PATH))
	aggressive_profile = tuning[name]
	levels = tuning["levels"]
	set_level(level)


## Difficulty changes only how this driver chooses; the rules are the same for
## both cars. What a level does not set comes from the profile.
func set_level(level: String) -> void:
	profile = aggressive_profile.duplicate()
	profile.merge(levels[level], true)


## Returns two segment orders, each with the same weapon orders.
func plan(world: Dictionary, id: String) -> Array:
	_count_quiet(world, id)
	var belief := _belief(world, id)
	var moves := _moves()
	var first: Array = []
	for move in moves:
		first.append(_try(belief, id, [move], {"score": 0.0, "world": belief, "best": {}}))
	first.sort_custom(func(a, b): return a["score"] > b["score"])
	var best: Dictionary = {}
	for start in first.slice(0, int(profile["beam_width"])):
		for move in moves:
			var candidate := _try(belief, id, start["orders"] + [move], start)
			if best.is_empty() or candidate["score"] > best["score"]:
				best = candidate
	var weapons := _weapon_orders(belief, id, best["orders"])
	var smoke := _smoke_orders(belief, id)
	return _drive(best["orders"], belief, id).map(func(o):
		var order: Dictionary = o.duplicate()
		order["weapons"] = weapons
		order["smoke"] = smoke
		return order)


const THROTTLES := ["reverse", "brake", "coast", "maintain", "accelerate"]


## An easier driver means to make the same moves but judges them poorly: each
## throttle and steering intensity comes out too strong or too weak. The battle's
## seed decides, so a battle can be repeated.
func _drive(orders: Array, world: Dictionary, id: String) -> Array:
	if profile["error_margin"] <= 0.0:
		return orders
	var random := RandomNumberGenerator.new()
	random.seed = hash([world["seed"], world["step"], id, "error"])
	var driven: Array = []
	var speed: float = world["vehicles"][id]["state"]["speed"]
	for o in orders:
		if not driven.is_empty():
			# The next segment starts at whatever speed this driving leaves.
			var after := _try(world, id, driven, {"score": 0.0, "world": world, "best": {}})
			speed = after["world"]["vehicles"][id]["state"]["speed"]
		var order: Dictionary = o.duplicate()
		# A drift takes the neighboring setting, up or down with equal odds. Past
		# either end of the sequence there is none, so the intended one stands.
		var to: int = THROTTLES.find(order["throttle"])
		if random.randf() < profile["drift_chance"]:
			to += 1 if random.randf() < 0.5 else -1
		# A stopped car that means to move off still does: a drift that would
		# hold it there leaves it moving off as gently as it can.
		var gentle: bool = is_zero_approx(speed) and order["throttle"] in ["accelerate", "reverse"] \
				and to >= 0 and to < THROTTLES.size() and THROTTLES[to] != order["throttle"]
		if gentle:
			order["throttle_intensity"] = 0.33
		elif to >= 0 and to < THROTTLES.size() and THROTTLES[to] != order["throttle"]:
			order["throttle"] = THROTTLES[to]
		elif order["throttle"] != "maintain" and order["throttle"] != "coast":
			order["throttle_intensity"] = _miss(order.get("throttle_intensity", 1.0), random)
		var drift: bool = random.randf() < profile["drift_chance"]
		if order["steering"] == "straight":
			if drift:
				order["steering"] = "left" if random.randf() < 0.5 else "right"
				order["steering_intensity"] = 0.33
		elif drift and order["steering_intensity"] <= 0.34 and random.randf() < 0.5:
			order["steering"] = "straight"
			order["steering_intensity"] = 0.0
		else:
			order["steering_intensity"] = _miss(order["steering_intensity"], random)
		driven.append(order)
	return driven


## Off by between half the margin and all of it. An error that would pass full
## or nothing goes the other way instead.
func _miss(intensity: float, random: RandomNumberGenerator) -> float:
	var margin: float = profile["error_margin"]
	var error := random.randf_range(0.5, 1.0) * margin * (1.0 if random.randf() < 0.5 else -1.0)
	if intensity + error > 1.0 or intensity + error <= 0.0:
		error = -error
	return snappedf(clampf(intensity + error, 0.05, 1.0), 0.01)


## Drops smoke when an armed enemy is behind, in sight and close enough, unless
## this car already has a cloud out.
func _smoke_orders(world: Dictionary, id: String) -> Dictionary:
	for cloud in world["smoke"]:
		if cloud["owner"] == id and cloud["until"] > world["step"]:
			return {}
	var me: Dictionary = world["vehicles"][id]
	var from := Weapons.position(me["state"])
	var back := Vector2.from_angle(me["state"]["heading"] + PI)
	var threatened := false
	for other in world["vehicles"]:
		if other == id:
			continue
		var to := Weapons.position(world["vehicles"][other]["state"])
		if from.distance_to(to) <= profile["smoke_range"] and absf(back.angle_to(to - from)) <= PI / 4.0 and Weapons.clear_line(world, from, to):
			threatened = true
	var orders := {}
	for item in me["items"]:
		if threatened and item.has("smoke"):
			orders[item["instance_id"]] = true
	return orders


func _count_quiet(world: Dictionary, id: String) -> void:
	# Planning a round again, after a change of difficulty, is not another round.
	if world["step"] == counted_step:
		return
	counted_step = world["step"]
	var ammo := 0
	for item in world["vehicles"][id]["items"]:
		if item["group"] == "weapons":
			ammo += item["ammo"]
	quiet = quiet + 1 if ammo == last_ammo else 0
	last_ammo = ammo


static func _moves() -> Array:
	var moves: Array = []
	for throttle in ["accelerate", "maintain", "brake", "reverse"]:
		moves.append({"throttle": throttle, "steering": "straight", "steering_intensity": 0.0})
		for side in ["left", "right"]:
			for level in [0.33, 0.67, 1.0]:
				moves.append({"throttle": throttle, "steering": side, "steering_intensity": level})
	return moves


## The world as this driver knows it. An enemy out of sight stays where it was
## last seen; its damage and remaining ammunition are never read.
func _belief(world: Dictionary, id: String) -> Dictionary:
	var belief: Dictionary = world.duplicate(true)
	belief["weapons_live"] = false
	belief["projectiles"] = []
	var eye := Weapons.position(world["vehicles"][id]["state"])
	for other in belief["vehicles"]:
		if other == id:
			continue
		var enemy: Dictionary = belief["vehicles"][other]
		if Weapons.clear_line(world, eye, Weapons.position(enemy["state"])):
			last_seen[other] = enemy["state"].duplicate()
		elif last_seen.has(other):
			enemy["state"] = last_seen[other].duplicate()
			enemy["state"]["speed"] = 0.0
		else:
			var middle: float = world["obstacles"][1][0].y / 2.0
			enemy["state"] = Sim.initial_state(middle, middle, 0.0)
		for zone in Battle.ZONES:
			enemy["armor"][zone] = profile["assumed_enemy_armor"]
			enemy["zone_damage"][zone] = 0.0
		enemy["structure"] = enemy["max_structure"]
		for item in enemy["items"]:
			if item["group"] == "weapons":
				item["ammo"] = int(item["weapon"]["ammo_capacity"])
	return belief


## Simulates the last order in the list on top of the parent's result.
func _try(belief: Dictionary, id: String, orders: Array, parent: Dictionary) -> Dictionary:
	var world: Dictionary = parent["world"].duplicate(true)
	var shots: Dictionary = parent["best"].duplicate()
	var score := 0.0
	var all_orders := {}
	for other in world["vehicles"]:
		all_orders[other] = {"throttle": "maintain"}
	all_orders[id] = orders[-1]
	for n in Sim.STEPS_PER_SEGMENT:
		for hit in Battle.step(world, all_orders):
			score += -hit["damage"] * profile["own_crash_cost"] if hit["vehicle"] == id else hit["damage"] * profile["ram_value"]
		if n % SAMPLE_STEPS == 0:
			_sample(world, id, shots)
	score += _fire_value(shots) - _fire_value(parent["best"])
	if world["vehicles"][id]["state"]["skid"] == "spinout":
		score -= profile["spinout_cost"]
	var total: float = score + (parent["score"] - parent.get("position", 0.0))
	var position := _position_score(world, id)
	return {"orders": orders, "world": world, "best": shots, "position": position, "score": total + position}


## Keeps the best expected damage for each weapon in each firing window,
## counting enemy weapons against the score.
func _sample(world: Dictionary, id: String, shots: Dictionary) -> void:
	for shooter_id in world["vehicles"]:
		var shooter: Dictionary = world["vehicles"][shooter_id]
		var status := Battle.status(shooter, world["tuning"])
		for target_id in world["vehicles"]:
			if (shooter_id == id) == (target_id == id):
				continue
			var target: Dictionary = world["vehicles"][target_id]
			for item in shooter["items"]:
				if item["group"] != "weapons" or item["ammo"] <= 0 or status["items"][item["instance_id"]] == "destroyed":
					continue
				if not Weapons.in_arc_and_range(world, shooter, target, item):
					continue
				var weapon: Dictionary = item["weapon"]
				var zone := Weapons.side_facing(target, Weapons.position(shooter["state"]) - Weapons.position(target["state"]))
				var damage: float = weapon["damage"] * weapon["penetration"] / (weapon["penetration"] + target["armor"][zone])
				var value: float = damage * Weapons.hit_chance(world, shooter, target, item, status)
				if shooter_id != id:
					value *= -profile["caution"]
				var window: int = (int(world["step"]) - 1) * int(weapon["attacks_per_round"]) / int(world["weapon_tuning"]["round_steps"])
				var key := "%s %s %s %d" % [shooter_id, Weapons.link_key(item), item["instance_id"], window]
				shots[key] = value if not shots.has(key) else (maxf(shots[key], value) if value > 0.0 else minf(shots[key], value))


## Each car fires only one gun (linked weapons together) in a round, so only the
## one that does most for its owner counts. A plan covers one round.
func _fire_value(shots: Dictionary) -> float:
	var guns := {}
	for key in shots:
		# Drop the window and the weapon, leaving "car gun".
		var gun: String = key.get_slice(" ", 0) + " " + key.get_slice(" ", 1)
		guns[gun] = guns.get(gun, 0.0) + shots[key]
	var cars := {}
	for gun in guns:
		var car: String = gun.substr(0, gun.rfind(" "))
		if absf(guns[gun]) > absf(cars.get(car, 0.0)):
			cars[car] = guns[gun]
	var value := 0.0
	for car in cars:
		value += cars[car]
	return value


## How good it is to end up here: near, facing the enemy, with room ahead.
func _position_score(world: Dictionary, id: String) -> float:
	var me: Dictionary = world["vehicles"][id]
	var from := Weapons.position(me["state"])
	var score := 0.0
	var nearest := INF
	var toward := Vector2.ZERO
	for other in world["vehicles"]:
		var to := Weapons.position(world["vehicles"][other]["state"])
		if other != id and from.distance_to(to) < nearest:
			nearest = from.distance_to(to)
			toward = to - from
	if nearest < INF:
		score -= absf(nearest - profile["preferred_distance"]) * profile["distance_weight"]
		score += cos(toward.angle() - me["state"]["heading"]) * profile["facing_weight"]
		if not Weapons.clear_line(world, from, from + toward):
			score -= profile["blocked_sight_cost"]
	var motion := Weapons.velocity(me["state"])
	# A car that has not been firing is pushed to get moving, so two drivers
	# cannot sit still for the rest of a battle.
	if quiet >= int(profile["patience_rounds"]):
		score += minf(absf(me["state"]["speed"]), 30.0) * profile["restless_weight"]
	if motion.length() > 5.0 and not Weapons.clear_line(world, from, from + motion * 1.5):
		score -= profile["wall_ahead_cost"]
	return score


## Holds a weapon whose first chance to fire in this plan is a poor one.
func _weapon_orders(belief: Dictionary, id: String, orders: Array) -> Dictionary:
	var world: Dictionary = belief.duplicate(true)
	var held := {}
	var seen := {}
	var all_orders := {}
	for other in world["vehicles"]:
		all_orders[other] = {"throttle": "maintain"}
	for order in orders:
		all_orders[id] = order
		for n in Sim.STEPS_PER_SEGMENT:
			Battle.step(world, all_orders)
			var me: Dictionary = world["vehicles"][id]
			var status := Battle.status(me, world["tuning"])
			for item in me["items"]:
				if item["group"] != "weapons" or seen.has(item["instance_id"]):
					continue
				for other in world["vehicles"]:
					var target: Dictionary = world["vehicles"][other]
					if other == id or not Weapons.in_arc_and_range(world, me, target, item):
						continue
					seen[item["instance_id"]] = true
					var rocket: bool = item["weapon"]["class"] == "explosive_projectile"
					var minimum: float = profile["rocket_min_chance" if rocket else "gun_min_chance"]
					var close: bool = rocket and Weapons.position(me["state"]).distance_to(Weapons.position(target["state"])) < profile["rocket_min_distance"]
					if close or Weapons.hit_chance(world, me, target, item, status) < minimum:
						held[item["instance_id"]] = "hold"
	return held
