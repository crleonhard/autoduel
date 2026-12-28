extends RefCounted
## Moves all vehicles together and resolves collisions and damage.
## Preview and resolution both use this. No random rolls.

const Sim := preload("res://scripts/simulation/movement_simulator.gd")
const Calculator := preload("res://scripts/vehicles/vehicle_calculator.gd")
const Weapons := preload("res://scripts/simulation/weapon_system.gd")
const TUNING_PATH := "res://data/tuning/damage.json"
const WEAPON_TUNING_PATH := "res://data/tuning/weapons.json"
const ZONES := ["front", "rear", "left", "right"]
const WALL := 100.0 # thickness of the arena edge
const FIELD_PATH := "res://data/tuning/battlefield.json"


## Weapons fire only when weapons_live is set, so a preview never reveals rolls.
static func new_world(arena: float, seed: int = 1) -> Dictionary:
	var world := {"tuning": JSON.parse_string(FileAccess.get_file_as_string(TUNING_PATH)),
		"vehicles": {}, "obstacles": [], "contacts": {}, "projectiles": [],
		"destructibles": {}, "smoke": [],
		"weapon_tuning": JSON.parse_string(FileAccess.get_file_as_string(WEAPON_TUNING_PATH)),
		"weapons_live": false, "seed": seed, "step": 0}
	add_rect(world, -WALL, -WALL, arena + 2.0 * WALL, WALL)
	add_rect(world, -WALL, arena, arena + 2.0 * WALL, WALL)
	add_rect(world, -WALL, 0.0, WALL, arena)
	add_rect(world, arena, 0.0, WALL, arena)
	return world


## Obstacles are convex polygons. x and y are the south-west corner.
static func add_rect(world: Dictionary, x: float, y: float, w: float, h: float) -> void:
	world["obstacles"].append(PackedVector2Array([Vector2(x, y), Vector2(x + w, y), Vector2(x + w, y + h), Vector2(x, y + h)]))


static func field() -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(FIELD_PATH))


## Adds the walls and destructible objects of a battlefield record.
static func load_field(world: Dictionary, record: Dictionary) -> void:
	for r in record["walls"]:
		add_rect(world, r[0], r[1], r[2], r[3])
	for object in record["objects"]:
		var r: Array = object["rect"]
		add_destructible(world, record["object_types"][object["type"]], r[0], r[1], r[2], r[3])


static func add_destructible(world: Dictionary, type: Dictionary, x: float, y: float, w: float, h: float) -> void:
	add_rect(world, x, y, w, h)
	world["destructibles"][world["obstacles"].size() - 1] = {"name": type["name"], "integrity": float(type["integrity"]),
		"max": float(type["integrity"]), "shape": world["obstacles"][-1]}


## Why a vehicle may not start here, or "" when the spot is legal. zone is
## [x, y, width, height]; the clearance keeps room to start moving.
static func deployment_error(world: Dictionary, id: String, pos: Vector2, heading: float, zone: Array, clearance: float) -> String:
	var vehicle: Dictionary = world["vehicles"][id]
	var area := Rect2(zone[0], zone[1], zone[2], zone[3])
	for corner in _shape(vehicle, pos, heading):
		if not area.has_point(corner):
			return "Outside your deployment zone"
	var footprint := _shape(vehicle, pos, heading, clearance)
	for shape in world["obstacles"]:
		if not _overlap(footprint, shape).is_empty():
			return "Too close to an obstacle"
	for other in world["vehicles"]:
		if other == id:
			continue
		var v: Dictionary = world["vehicles"][other]
		var at := Vector2(v["state"]["x"], v["state"]["y"])
		if not _overlap(footprint, _shape(v, at, v["state"]["heading"])).is_empty():
			return "Too close to another vehicle"
	return ""


## Places a vehicle at rest.
static func deploy(world: Dictionary, id: String, pos: Vector2, heading: float) -> void:
	world["vehicles"][id]["state"] = Sim.initial_state(pos.x, pos.y, heading)


## Seeded random legal spot in a zone. Keeps the current spot if none is found.
static func deploy_random(world: Dictionary, id: String, heading: float, zone: Array, clearance: float) -> void:
	var random := RandomNumberGenerator.new()
	random.seed = hash([world["seed"], id, "deploy"])
	for attempt in 200:
		var pos := Vector2(random.randf_range(zone[0], zone[0] + zone[2]), random.randf_range(zone[1], zone[1] + zone[3]))
		if deployment_error(world, id, pos, heading, zone, clearance) == "":
			deploy(world, id, pos, heading)
			return


static func add_vehicle(world: Dictionary, id: String, design: Dictionary, catalog: Dictionary, x: float, y: float, heading: float) -> Dictionary:
	var stats := Calculator.calculate(design, catalog)
	var size: Dictionary = catalog["chassis"][design["chassis_id"]]["dimensions"]
	var items: Array = []
	for group in ["weapons", "equipment"]:
		for item in design.get(group, []):
			var record: Dictionary = catalog[group][item["catalog_id"]]
			items.append({"instance_id": item["instance_id"], "catalog_id": item["catalog_id"], "group": group,
				"location": item["mount_location"], "ammo": int(record.get("ammo_capacity", record.get("effect", {}).get("uses", 0)))})
			if record.get("effect", {}).get("type") == "smoke":
				items[-1]["smoke"] = record["effect"]
			if group == "weapons":
				items[-1]["weapon"] = record
	var zone_damage := {}
	for zone in ZONES:
		zone_damage[zone] = 0.0
	var vehicle := {"state": Sim.initial_state(x, y, heading), "p": Sim.params(stats),
		"mass": stats["weight"], "length": size["length"], "width": size["width"],
		"max_structure": stats["structure"], "structure": stats["structure"],
		"armor": stats["armor"].duplicate(), "zone_damage": zone_damage, "items": items}
	world["vehicles"][id] = vehicle
	return vehicle


static func apply_damage(vehicle: Dictionary, zone: String, amount: float) -> void:
	var absorbed: float = minf(vehicle["armor"].get(zone, 0.0), amount)
	vehicle["armor"][zone] = vehicle["armor"].get(zone, 0.0) - absorbed
	var through: float = minf(amount - absorbed, vehicle["structure"])
	vehicle["structure"] -= through
	vehicle["zone_damage"][zone] += through


## Weapon damage is reduced by the zone's current armor (addendum A1).
static func apply_weapon_hit(vehicle: Dictionary, zone: String, damage: float, penetration: float) -> float:
	var armor: float = vehicle["armor"].get(zone, 0.0)
	var amount: float = maxf(1.0, roundf(damage * penetration / (penetration + armor)))
	apply_damage(vehicle, zone, amount)
	return amount


## Component state is derived from accumulated damage, never stored.
static func status(vehicle: Dictionary, tuning: Dictionary) -> Dictionary:
	var c: Dictionary = tuning["components"]
	var damage: Dictionary = vehicle["zone_damage"]
	var full: float = vehicle["max_structure"]
	var engine := _level(damage["front"], full, c["engine"])
	var tires := _level(maxf(damage["left"], damage["right"]), full, c["tires"])
	var items := {}
	var armed := false
	for item in vehicle["items"]:
		var level := "ok"
		if item["catalog_id"] == "equipment_targeting_computer":
			if vehicle["structure"] * 100.0 < full * tuning["targeting_computer_fails_below"]:
				level = "destroyed"
		elif item["location"] == "front" and item["group"] == "weapons":
			level = _level(damage["front"], full, c["front_weapon"])
		elif item["location"] in ZONES:
			# Front equipment and everything on the back or sides.
			level = _level(damage[item["location"]], full, c["rear_item"])
		elif item["location"] == "turret":
			# A turret is exposed to every side, so all structure damage counts.
			level = _level(full - vehicle["structure"], full, c["turret_weapon"])
		items[item["instance_id"]] = level
		if item["group"] == "weapons" and level != "destroyed" and item["ammo"] > 0:
			armed = true
	var destroyed: bool = vehicle["structure"] <= 0.0
	var disabled: bool = destroyed or engine == "destroyed"
	return {"engine": engine, "tires": tires, "items": items, "destroyed": destroyed,
		"disabled": disabled, "eliminated": destroyed or (disabled and not armed)}


static func _level(damage: float, full: float, percent: Array) -> String:
	if damage * 100.0 >= full * percent[1]:
		return "destroyed"
	return "damaged" if damage * 100.0 >= full * percent[0] else "ok"


static func outcome(world: Dictionary) -> Dictionary:
	var alive: Array = world["vehicles"].keys().filter(
		func(id): return not status(world["vehicles"][id], world["tuning"])["eliminated"])
	if alive.size() > 1 and world["step"] >= world["tuning"]["round_limit"] * world["weapon_tuning"]["round_steps"]:
		return _by_structure(world, alive)
	return {"over": alive.size() <= 1, "winner": alive[0] if alive.size() == 1 else ""}


## At the round limit the higher percentage of structure wins; equal is a draw.
static func _by_structure(world: Dictionary, alive: Array) -> Dictionary:
	var best := -1.0
	var winner := ""
	for id in alive:
		var car: Dictionary = world["vehicles"][id]
		var share: float = car["structure"] / float(car["max_structure"])
		if is_equal_approx(share, best):
			winner = ""
		elif share > best:
			best = share
			winner = id
	return {"over": true, "winner": winner, "timed_out": true}


## Advances the world by one step. orders maps vehicle id to its order.
## Returns the impacts, shots, blasts and component losses that happened.
static func step(world: Dictionary, orders: Dictionary) -> Array:
	var tuning: Dictionary = world["tuning"]
	var vehicles: Dictionary = world["vehicles"]
	var ids: Array = vehicles.keys()
	ids.sort()
	var bodies := {}
	var before := {}
	var fastest := 0.0
	for id in ids:
		var v: Dictionary = vehicles[id]
		var state: Dictionary = v["state"]
		var condition := status(v, tuning)
		before[id] = condition
		var next: Dictionary = state.duplicate()
		if condition["destroyed"]:
			next["speed"] = 0.0
		else:
			var p: Dictionary = v["p"].duplicate()
			var order: Dictionary = orders.get(id, {}).duplicate()
			if condition["engine"] == "damaged":
				p["accel"] *= tuning["engine_damaged_accel"]
			elif condition["engine"] == "destroyed" and order.get("throttle") in ["accelerate", "reverse"]:
				order["throttle"] = "coast"
			if condition["tires"] != "ok":
				p["grip_total"] *= tuning["tires_%s_traction" % condition["tires"]]
			next = Sim.step(state, order, p)
		var velocity: Vector2 = Vector2.from_angle(next["travel"]) * next["speed"]
		fastest = maxf(fastest, velocity.length())
		bodies[id] = {"pos": Vector2(state["x"], state["y"]), "heading": state["heading"],
			"from": state["heading"], "turn": wrapf(next["heading"] - state["heading"], -PI, PI),
			"velocity": velocity, "next": next, "hit": false, "fixed": condition["destroyed"]}

	# Only things within reach this step are tested for contact.
	var pairs: Array = []
	var walls: Array = []
	for i in ids.size():
		var id: String = ids[i]
		var reach := _reach(vehicles[id], bodies[id])
		for j in range(i + 1, ids.size()):
			if bodies[id]["pos"].distance_to(bodies[ids[j]]["pos"]) <= reach + _reach(vehicles[ids[j]], bodies[ids[j]]):
				pairs.append([id, ids[j]])
		for n in world["obstacles"].size():
			var shape: PackedVector2Array = world["obstacles"][n]
			if shape.is_empty():
				continue
			var box := Rect2(shape[0], Vector2.ZERO)
			for point in shape:
				box = box.expand(point)
			if box.grow(reach).has_point(bodies[id]["pos"]):
				walls.append([id, n])

	# Small substeps so that fast vehicles cannot pass through each other.
	var count: int = 1 if pairs.is_empty() and walls.is_empty() else maxi(1, ceili(fastest * Sim.DT * 2.0))
	var impacts: Array = []
	for k in range(1, count + 1):
		for id in ids:
			var body: Dictionary = bodies[id]
			body["pos"] += body["velocity"] * Sim.DT / count
			body["heading"] = body["from"] + body["turn"] * k / count
		for pass_number in 4:
			var touched := false
			for pair in pairs:
				touched = _resolve(world, bodies, pair[0], pair[1], -1, impacts) or touched
			for wall in walls:
				touched = _resolve(world, bodies, wall[0], "", wall[1], impacts) or touched
			if not touched:
				break

	for id in ids:
		var body: Dictionary = bodies[id]
		var next: Dictionary = body["next"]
		if body["hit"]:
			next["x"] = body["pos"].x
			next["y"] = body["pos"].y
			next["heading"] = wrapf(body["heading"], -PI, PI)
			var velocity: Vector2 = body["velocity"]
			var forward := velocity.dot(Vector2.from_angle(next["heading"])) >= 0.0
			next["speed"] = velocity.length() if forward else -velocity.length()
			if velocity.length() < 0.01:
				next["speed"] = 0.0
				next["travel"] = next["heading"]
			else:
				next["travel"] = wrapf(velocity.angle() + (0.0 if forward else PI), -PI, PI)
		vehicles[id]["state"] = next
	_release_contacts(world)
	_aim_turrets(world)
	if world["weapons_live"]:
		_run_weapons(world, orders, impacts)
	_report_losses(world, before, impacts)
	world["step"] += 1
	return impacts


## Adds one event for each component destroyed during this step.
static func _report_losses(world: Dictionary, before: Dictionary, events: Array) -> void:
	for id in before:
		var vehicle: Dictionary = world["vehicles"][id]
		var was: Dictionary = before[id]
		var now := status(vehicle, world["tuning"])
		var lost: Array = []
		for part in ["engine", "tires"]:
			if now[part] == "destroyed" and was[part] != "destroyed":
				lost.append({"name": part, "location": ""})
		for item in vehicle["items"]:
			var key: String = item["instance_id"]
			if now["items"][key] == "destroyed" and was["items"][key] != "destroyed":
				var catalog_id: String = item["catalog_id"]
				var name: String = item["weapon"]["name"] if item.has("weapon") else catalog_id.substr(catalog_id.find("_") + 1).replace("_", " ")
				lost.append({"name": name, "location": item["location"]})
		for part in lost:
			events.append({"kind": "component_destroyed", "vehicle": id, "damage": 0,
				"name": part["name"], "location": part["location"]})


## Runs in previews too, so they show where a turret will point.
static func _aim_turrets(world: Dictionary) -> void:
	if not world["vehicles"].values().any(Weapons.has_turret):
		return
	var statuses := {}
	for id in world["vehicles"]:
		statuses[id] = status(world["vehicles"][id], world["tuning"])
	Weapons.aim_turrets(world, statuses)


## Rockets already in flight move first; new shots share one status snapshot.
static func _run_weapons(world: Dictionary, orders: Dictionary, events: Array) -> void:
	_run_smoke(world, orders, events)
	var hits := Weapons.advance(world, events)
	var statuses := {}
	for id in world["vehicles"]:
		statuses[id] = status(world["vehicles"][id], world["tuning"])
	hits.append_array(Weapons.fire(world, orders, statuses, events))
	for hit in hits:
		var dealt := apply_weapon_hit(world["vehicles"][hit["vehicle"]], hit["zone"], hit["damage"], hit["penetration"])
		events.append({"kind": "damage", "vehicle": hit["vehicle"], "zone": hit["zone"], "damage": dealt})


## Clears old clouds, then drops any smoke ordered for this round on its first
## step. The cloud stays where it was dropped, just off the mounting side.
static func _run_smoke(world: Dictionary, orders: Dictionary, events: Array) -> void:
	var step_number: int = world["step"]
	world["smoke"] = world["smoke"].filter(func(cloud): return cloud["until"] > step_number)
	var round_steps := int(world["weapon_tuning"]["round_steps"])
	if step_number % round_steps != 0:
		return
	var ids: Array = world["vehicles"].keys()
	ids.sort()
	for id in ids:
		var vehicle: Dictionary = world["vehicles"][id]
		var condition := status(vehicle, world["tuning"])
		var wanted: Dictionary = orders.get(id, {}).get("smoke", {})
		for item in vehicle["items"]:
			if not item.has("smoke") or not wanted.get(item["instance_id"], false) or item["ammo"] <= 0:
				continue
			if condition["destroyed"] or condition["items"][item["instance_id"]] == "destroyed":
				continue
			item["ammo"] -= 1
			var mount: float = vehicle["state"]["heading"] + Weapons.MOUNT_ANGLE.get(item["location"], PI)
			var pos: Vector2 = Weapons.position(vehicle["state"]) + Vector2.from_angle(mount) * vehicle["length"] / 2.0
			world["smoke"].append({"owner": id, "pos": pos, "radius": float(item["smoke"]["radius"]),
				"until": step_number + int(item["smoke"]["duration_rounds"]) * round_steps})
			events.append({"kind": "smoke", "vehicle": id, "damage": 0})


## Farthest any part of the vehicle can get from where it starts the step.
static func _reach(vehicle: Dictionary, body: Dictionary) -> float:
	return body["velocity"].length() * Sim.DT + (vehicle["length"] + vehicle["width"]) / 2.0 + 2.0


## Separates two touching bodies and applies damage on a new contact.
## b is empty when the other body is obstacle number n.
static func _resolve(world: Dictionary, bodies: Dictionary, a: String, b: String, n: int, impacts: Array) -> bool:
	var va: Dictionary = world["vehicles"][a]
	var body_a: Dictionary = bodies[a]
	var shape_a := _shape(va, body_a["pos"], body_a["heading"])
	var shape_b: PackedVector2Array
	var vb: Dictionary = {}
	var body_b: Dictionary = {}
	if b == "":
		shape_b = world["obstacles"][n]
	else:
		vb = world["vehicles"][b]
		body_b = bodies[b]
		shape_b = _shape(vb, body_b["pos"], body_b["heading"])
	var overlap := _overlap(shape_a, shape_b)
	if overlap.is_empty():
		return false

	var normal: Vector2 = overlap["normal"] # from b toward a
	var a_moves: bool = not body_a["fixed"]
	var b_moves: bool = b != "" and not body_b["fixed"]
	if not a_moves and not b_moves:
		return false
	var velocity_b: Vector2 = body_b["velocity"] if b != "" else Vector2.ZERO
	var closing: float = -(body_a["velocity"] - velocity_b).dot(normal)

	var key: String = "%s|%s" % [a, b if b != "" else "#%d" % n]
	if not world["contacts"].has(key):
		world["contacts"][key] = [a, b, n]
		if closing >= world["tuning"]["min_impact_speed"]:
			_damage(world, a, va if a_moves else {}, b, vb if b_moves else {}, body_a, body_b, shape_a, shape_b, normal, closing, impacts)
			if b == "" and a_moves:
				Weapons.damage_obstacle(world, n, roundf(va["mass"] * closing * closing / world["tuning"]["impact_divisor"]), impacts)

	# Separate, then remove the closing speed and keep the sliding speed.
	var push: Vector2 = normal * (overlap["depth"] + 0.001)
	var share_a := 1.0 if not b_moves else 0.0
	if a_moves and b_moves:
		share_a = vb["mass"] / (va["mass"] + vb["mass"])
	body_a["pos"] += push * share_a
	body_a["hit"] = true
	if b != "":
		body_b["pos"] -= push * (1.0 - share_a)
		body_b["hit"] = true
	if closing > 0.0:
		body_a["velocity"] += normal * closing * share_a
		if b != "":
			body_b["velocity"] -= normal * closing * (1.0 - share_a)
	return true


## va or vb is empty when that side cannot be damaged (obstacle or wreck).
static func _damage(world: Dictionary, a: String, va: Dictionary, b: String, vb: Dictionary, body_a: Dictionary, body_b: Dictionary, shape_a: PackedVector2Array, shape_b: PackedVector2Array, normal: Vector2, closing: float, impacts: Array) -> void:
	var both: bool = not va.is_empty() and not vb.is_empty()
	var mass: float = va["mass"] if not va.is_empty() else vb["mass"]
	if both:
		mass = va["mass"] * vb["mass"] / (va["mass"] + vb["mass"])
	var energy: float = mass * closing * closing / world["tuning"]["impact_divisor"]
	var point := _contact_point(shape_a, shape_b)
	var sides := [[a, va, body_a, -normal, vb], [b, vb, body_b, normal, va]]
	for side in sides:
		var vehicle: Dictionary = side[1]
		if vehicle.is_empty():
			continue
		var other: Dictionary = side[4]
		var share: float = other["mass"] / (vehicle["mass"] + other["mass"]) if both else 1.0
		var toward: Vector2 = side[3]
		var at: Vector2 = point if point.is_finite() else side[2]["pos"] + toward * 100.0
		var zone := _zone(vehicle, side[2], at, toward)
		var amount := roundf(energy * share)
		apply_damage(vehicle, zone, amount)
		impacts.append({"kind": "impact", "vehicle": side[0], "zone": zone, "damage": amount, "closing": closing})


static func _zone(vehicle: Dictionary, body: Dictionary, point: Vector2, toward: Vector2) -> String:
	var forward := Vector2.from_angle(body["heading"])
	var left := forward.orthogonal() * -1.0
	var offset: Vector2 = point - body["pos"]
	var x: float = offset.dot(forward) / (vehicle["length"] / 2.0)
	var y: float = offset.dot(left) / (vehicle["width"] / 2.0)
	# At a corner, use the side that faces the other body.
	if absf(x) > 0.9 and absf(y) > 0.9:
		x = toward.dot(forward)
		y = toward.dot(left)
	if absf(x) >= absf(y) - 0.001:
		return "front" if x > 0.0 else "rear"
	return "left" if y > 0.0 else "right"


static func _shape(vehicle: Dictionary, pos: Vector2, heading: float, grow: float = 0.0) -> PackedVector2Array:
	var forward: Vector2 = Vector2.from_angle(heading) * (vehicle["length"] / 2.0 + grow)
	var side: Vector2 = Vector2.from_angle(heading + PI / 2.0) * (vehicle["width"] / 2.0 + grow)
	return PackedVector2Array([pos + forward + side, pos - forward + side, pos - forward - side, pos + forward - side])


## Separating axis test. Returns the shortest push that moves a out of b.
static func _overlap(a: PackedVector2Array, b: PackedVector2Array) -> Dictionary:
	var best := INF
	var normal := Vector2.ZERO
	for shape in [a, b]:
		for i in shape.size():
			var axis: Vector2 = (shape[(i + 1) % shape.size()] - shape[i]).orthogonal().normalized()
			var range_a := _project(a, axis)
			var range_b := _project(b, axis)
			var forward := range_b.y - range_a.x
			var backward := range_a.y - range_b.x
			if forward <= 0.0 or backward <= 0.0:
				return {}
			if minf(forward, backward) < best:
				best = minf(forward, backward)
				normal = axis if forward < backward else -axis
	return {"depth": best, "normal": normal}


static func _project(shape: PackedVector2Array, axis: Vector2) -> Vector2:
	var low := INF
	var high := -INF
	for point in shape:
		low = minf(low, point.dot(axis))
		high = maxf(high, point.dot(axis))
	return Vector2(low, high)


## Average of the corners of each shape that lie in the other; INF if none.
static func _contact_point(a: PackedVector2Array, b: PackedVector2Array) -> Vector2:
	var total := Vector2.ZERO
	var found := 0
	for pair in [[a, b], [b, a]]:
		for point in pair[0]:
			if _inside(point, pair[1]):
				total += point
				found += 1
	return total / found if found > 0 else Vector2.INF


static func _inside(point: Vector2, shape: PackedVector2Array) -> bool:
	var positive := false
	var negative := false
	for i in shape.size():
		var edge: Vector2 = shape[(i + 1) % shape.size()] - shape[i]
		var distance: float = edge.normalized().cross(point - shape[i])
		positive = positive or distance > 0.01
		negative = negative or distance < -0.01
	return not (positive and negative)


static func _release_contacts(world: Dictionary) -> void:
	var gap: float = world["tuning"]["rearm_separation"]
	for key in world["contacts"].keys():
		var c: Array = world["contacts"][key]
		var va: Dictionary = world["vehicles"][c[0]]
		var shape := _shape(va, Vector2(va["state"]["x"], va["state"]["y"]), va["state"]["heading"], gap)
		var other: PackedVector2Array
		if c[1] == "":
			other = world["obstacles"][c[2]]
		else:
			var vb: Dictionary = world["vehicles"][c[1]]
			other = _shape(vb, Vector2(vb["state"]["x"], vb["state"]["y"]), vb["state"]["heading"])
		if _overlap(shape, other).is_empty():
			world["contacts"].erase(key)
