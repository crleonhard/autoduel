extends RefCounted
## Decides which weapons fire and where rockets go. Returns hits; the battle
## simulator applies the damage. Rolls depend only on seed, step and weapon.
## Smoke across the line of fire lowers the hit chance but does not block it.

const DT := 0.1
const MOUNT_ANGLE := {"front": 0.0, "rear": PI, "left": PI / 2.0, "right": -PI / 2.0}


static func velocity(state: Dictionary) -> Vector2:
	return Vector2.from_angle(state["travel"]) * state["speed"]


static func position(state: Dictionary) -> Vector2:
	return Vector2(state["x"], state["y"])


## The side of the rectangle that a line from the center toward dir crosses.
static func side_facing(vehicle: Dictionary, dir: Vector2) -> String:
	var local: Vector2 = dir.rotated(-vehicle["state"]["heading"])
	var x: float = local.x / vehicle["length"]
	var y: float = local.y / vehicle["width"]
	if absf(x) >= absf(y):
		return "front" if x > 0.0 else "rear"
	return "left" if y > 0.0 else "right"


static func clear_line(world: Dictionary, from: Vector2, to: Vector2) -> bool:
	for shape in world["obstacles"]:
		for i in shape.size():
			if Geometry2D.segment_intersects_segment(from, to, shape[i], shape[(i + 1) % shape.size()]) != null:
				return false
	return true


static func through_smoke(world: Dictionary, from: Vector2, to: Vector2) -> bool:
	for cloud in world["smoke"]:
		if cloud["until"] > world["step"] and Geometry2D.get_closest_point_to_segment(cloud["pos"], from, to).distance_to(cloud["pos"]) <= cloud["radius"]:
			return true
	return false


## Takes integrity from a destructible obstacle. A destroyed one keeps its slot
## with an empty shape, so obstacle numbers never change.
static func damage_obstacle(world: Dictionary, n: int, amount: float, events: Array) -> void:
	if not world["destructibles"].has(n) or amount <= 0.0:
		return
	var object: Dictionary = world["destructibles"][n]
	if object["integrity"] <= 0.0:
		return
	object["integrity"] = maxf(object["integrity"] - amount, 0.0)
	if object["integrity"] <= 0.0:
		world["obstacles"][n] = PackedVector2Array()
		events.append({"kind": "obstacle_destroyed", "vehicle": "", "damage": 0, "name": object["name"]})


static func has_turret(vehicle: Dictionary) -> bool:
	return vehicle["items"].any(func(item): return item["location"] == "turret")


## Turns each working turret toward the nearest enemy it can see, at a limited
## rate. The angle is relative to the car, so turning the car carries the turret.
static func aim_turrets(world: Dictionary, statuses: Dictionary) -> void:
	var t: Dictionary = world["weapon_tuning"]
	var limit: float = deg_to_rad(t["turret_rotation_deg_per_round"]) / t["round_steps"]
	for id in world["vehicles"]:
		var vehicle: Dictionary = world["vehicles"][id]
		if statuses[id]["destroyed"] or not vehicle["items"].any(
				func(item): return item["location"] == "turret" and statuses[id]["items"][item["instance_id"]] != "destroyed"):
			continue
		var from := position(vehicle["state"])
		var aim := Vector2.ZERO
		var nearest := INF
		for other in world["vehicles"]:
			if other == id or statuses[other]["destroyed"]:
				continue
			var to := position(world["vehicles"][other]["state"])
			if from.distance_to(to) < nearest and clear_line(world, from, to):
				nearest = from.distance_to(to)
				aim = to - from
		if nearest < INF:
			var current: float = vehicle["state"].get("turret", 0.0)
			var off: float = wrapf(aim.angle() - vehicle["state"]["heading"] - current, -PI, PI)
			vehicle["state"]["turret"] = wrapf(current + clampf(off, -limit, limit), -PI, PI)


static func in_arc_and_range(world: Dictionary, shooter: Dictionary, target: Dictionary, item: Dictionary) -> bool:
	var turret: bool = item["location"] == "turret"
	if not turret and not MOUNT_ANGLE.has(item["location"]):
		return false
	var from := position(shooter["state"])
	var to := position(target["state"])
	if from.distance_to(to) > item["weapon"]["range"]:
		return false
	# A turret fires only once it is lined up; a fixed mount covers its arc.
	var mount: float = shooter["state"]["heading"] + (shooter["state"].get("turret", 0.0) if turret else MOUNT_ANGLE[item["location"]])
	var off: float = absf(wrapf((to - from).angle() - mount, -PI, PI))
	var half_angle: float = world["weapon_tuning"]["turret_aim_tolerance_deg" if turret else "arc_half_angle_deg"]
	return off <= deg_to_rad(half_angle) + 0.001 and clear_line(world, from, to)


static func hit_chance(world: Dictionary, shooter: Dictionary, target: Dictionary, item: Dictionary, shooter_status: Dictionary) -> float:
	var t: Dictionary = world["weapon_tuning"]
	var weapon: Dictionary = item["weapon"]
	var chance: float = weapon["base_accuracy"]
	var fraction: float = position(shooter["state"]).distance_to(position(target["state"])) / weapon["range"]
	if fraction <= t["close_fraction"]:
		chance += t["close_bonus"]
	elif fraction > t["long_fraction"]:
		chance -= t["long_penalty"]
	var speed: float = absf(target["state"]["speed"])
	if speed < t["slow_target_below"]:
		chance += t["slow_target_bonus"]
	elif speed > t["fast_target_above"]:
		chance -= t["fast_target_penalty"]
	if target["state"]["skid"] in ["moderate", "severe", "spinout"]:
		chance -= t["target_skid_penalty"]
	chance -= t["own_skid_penalty"].get(shooter["state"]["skid"], 0.0)
	for other in shooter["items"]:
		if other["catalog_id"] == "equipment_targeting_computer" and shooter_status["items"][other["instance_id"]] == "ok":
			chance += t["targeting_computer_bonus"]
	if shooter_status["items"][item["instance_id"]] == "damaged":
		chance -= world["tuning"]["weapon_damaged_accuracy_penalty"]
	if through_smoke(world, position(shooter["state"]), position(target["state"])):
		chance -= t["smoke_penalty"]
	# A handicap takes the same share off every shot, likely or not.
	return clampf(chance, t["hit_min"], t["hit_max"]) * (1.0 - shooter.get("accuracy_penalty", 0.0))


## Point where a projectile of the given speed meets a target holding its velocity.
static func lead(from: Vector2, to: Vector2, motion: Vector2, speed: float) -> Vector2:
	var offset := to - from
	var a: float = motion.length_squared() - speed * speed
	var b: float = 2.0 * offset.dot(motion)
	var c: float = offset.length_squared()
	var time: float = (-b - sqrt(maxf(b * b - 4.0 * a * c, 0.0))) / (2.0 * a)
	return to + motion * time


## Identical weapons on the same facing are linked and fire as one gun.
static func link_key(item: Dictionary) -> String:
	return "%s@%s" % [item["catalog_id"], item["location"]]


## Instance ids of a car's weapons, the one that gets first claim on the round's
## shot first, linked weapons together. A gun the driver ranked (through any of
## its weapons) comes first, in that order; the rest follow by damage x accuracy
## of all their weapons, equal ones as mounted.
static func firing_order(items: Array, ranked: Array = []) -> Array:
	var guns := {}
	for i in items.size():
		if items[i]["group"] != "weapons":
			continue
		var key := link_key(items[i])
		if not guns.has(key):
			guns[key] = {"value": 0.0, "first": i, "rank": ranked.size(), "ids": []}
		var gun: Dictionary = guns[key]
		gun["ids"].append(items[i]["instance_id"])
		gun["value"] += items[i]["weapon"]["damage"] * items[i]["weapon"]["base_accuracy"]
		var rank := ranked.find(items[i]["instance_id"])
		if rank >= 0:
			gun["rank"] = mini(gun["rank"], rank)
	var queue: Array = guns.values().map(func(g): return [g["rank"], -g["value"], g["first"], g["ids"]])
	queue.sort()
	var order: Array = []
	for entry in queue:
		order.append_array(entry[3])
	return order


## Fires every ready weapon against the same snapshot, one gun (a weapon, or a
## linked set) a car each round. statuses holds the component state of each vehicle; events receives
## one record per attack.
static func fire(world: Dictionary, orders: Dictionary, statuses: Dictionary, events: Array) -> Array:
	var t: Dictionary = world["weapon_tuning"]
	var ids: Array = world["vehicles"].keys()
	ids.sort()
	var hits: Array = []
	for id in ids:
		var shooter: Dictionary = world["vehicles"][id]
		if statuses[id]["destroyed"]:
			continue
		var held: Dictionary = orders.get(id, {}).get("weapons", {})
		# A car fires one gun a round: the first with a shot takes it, and keeps
		# it for all of its attacks.
		var round_index: int = int(world["step"]) / int(t["round_steps"])
		for instance_id in firing_order(shooter["items"], orders.get(id, {}).get("priority", [])):
			var item: Dictionary = shooter["items"].filter(func(i): return i["instance_id"] == instance_id)[0]
			if shooter.get("gun_round", -1) == round_index and shooter["gun"] != link_key(item):
				continue
			if item["ammo"] <= 0 or held.get(item["instance_id"]) == "hold":
				continue
			if statuses[id]["items"][item["instance_id"]] == "destroyed":
				continue
			var window: int = int(world["step"]) * int(item["weapon"]["attacks_per_round"]) / int(t["round_steps"])
			if item.get("window", -1) == window:
				continue
			var target_id := ""
			var nearest := INF
			for other in ids:
				if other == id or statuses[other]["destroyed"]:
					continue
				var distance := position(shooter["state"]).distance_to(position(world["vehicles"][other]["state"]))
				if distance < nearest and in_arc_and_range(world, shooter, world["vehicles"][other], item):
					nearest = distance
					target_id = other
			if target_id == "":
				continue
			var target: Dictionary = world["vehicles"][target_id]
			item["window"] = window
			shooter["gun_round"] = round_index
			shooter["gun"] = link_key(item)
			item["ammo"] -= 1
			var chance := hit_chance(world, shooter, target, item, statuses[id])
			var random := RandomNumberGenerator.new()
			random.seed = hash([world["seed"], world["step"], id, item["instance_id"]])
			var from := position(shooter["state"])
			var weapon: Dictionary = item["weapon"]
			var event := {"kind": "shot", "vehicle": id, "target": target_id, "weapon": weapon["name"], "chance": chance}
			if weapon["class"] == "explosive_projectile":
				var aim := lead(from, position(target["state"]), velocity(target["state"]), t["rocket_speed"])
				var error: float = random.randf_range(-1.0, 1.0) * deg_to_rad(t["rocket_scatter_deg"]) * (1.0 - chance)
				world["projectiles"].append({"owner": id, "pos": from, "direction": (aim - from).normalized().rotated(error),
					"remaining": minf(from.distance_to(aim), weapon["range"]),
					"damage": weapon["damage"], "penetration": weapon["penetration"]})
			else:
				event["hit"] = random.randf() < chance
				if event["hit"]:
					hits.append({"vehicle": target_id, "zone": side_facing(target, from - position(target["state"])),
						"damage": weapon["damage"], "penetration": weapon["penetration"]})
			events.append(event)
	return hits


## Flies every rocket for one step and returns the hits from any that explode.
static func advance(world: Dictionary, events: Array) -> Array:
	var t: Dictionary = world["weapon_tuning"]
	var ids: Array = world["vehicles"].keys()
	ids.sort()
	var hits: Array = []
	var flying: Array = []
	for rocket in world["projectiles"]:
		var travel: float = minf(t["rocket_speed"] * DT, rocket["remaining"])
		var samples: int = maxi(1, ceili(travel))
		var exploded := false
		for i in samples:
			var previous: Vector2 = rocket["pos"]
			rocket["pos"] += rocket["direction"] * travel / samples
			var direct := ""
			for id in ids:
				if id != rocket["owner"] and _distance(world["vehicles"][id], rocket["pos"]) <= 0.0:
					direct = id
					break
			var wall := -1
			for n in world["obstacles"].size():
				if Geometry2D.is_point_in_polygon(rocket["pos"], world["obstacles"][n]):
					wall = n
					break
			if direct != "" or wall >= 0:
				_explode(world, rocket, previous if wall >= 0 else rocket["pos"], direct, hits, events, wall)
				exploded = true
				break
		rocket["remaining"] -= travel
		if not exploded:
			if rocket["remaining"] <= 0.001:
				_explode(world, rocket, rocket["pos"], "", hits, events)
			else:
				flying.append(rocket)
	world["projectiles"] = flying
	return hits


static func _explode(world: Dictionary, rocket: Dictionary, at: Vector2, direct: String, hits: Array, events: Array, struck: int = -1) -> void:
	events.append({"kind": "blast", "vehicle": rocket["owner"], "position": at, "direct": direct})
	var ids: Array = world["vehicles"].keys()
	ids.sort()
	for id in ids:
		var vehicle: Dictionary = world["vehicles"][id]
		var share := 1.0
		if id != direct:
			share = 1.0 - _distance(vehicle, at) / world["weapon_tuning"]["blast_radius"]
			if share <= 0.0 or not clear_line(world, at, position(vehicle["state"])):
				continue
		hits.append({"vehicle": id, "zone": side_facing(vehicle, at - position(vehicle["state"])),
			"damage": rocket["damage"] * share, "penetration": rocket["penetration"]})
	# Obstacles last, so one that breaks still shields this blast.
	for n in world["destructibles"]:
		var shape: PackedVector2Array = world["obstacles"][n]
		if shape.is_empty():
			continue
		var distance := 0.0 if n == struck or Geometry2D.is_point_in_polygon(at, shape) else INF
		for i in shape.size():
			distance = minf(distance, Geometry2D.get_closest_point_to_segment(at, shape[i], shape[(i + 1) % shape.size()]).distance_to(at))
		if n == struck:
			distance = 0.0
		var part: float = 1.0 - distance / world["weapon_tuning"]["blast_radius"]
		if part > 0.0:
			damage_obstacle(world, n, roundf(rocket["damage"] * part), events)


## Distance from a point to the vehicle's rectangle; zero inside it.
static func _distance(vehicle: Dictionary, point: Vector2) -> float:
	var local: Vector2 = (point - position(vehicle["state"])).rotated(-vehicle["state"]["heading"])
	var outside := Vector2(maxf(absf(local.x) - vehicle["length"] / 2.0, 0.0), maxf(absf(local.y) - vehicle["width"] / 2.0, 0.0))
	return outside.length()
