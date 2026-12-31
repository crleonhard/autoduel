extends Node2D
## Battle screen: plans a round, draws simulator output and feeds the HUD.
## Holds no movement or damage rules.

const DataManager := preload("res://scripts/data/data_manager.gd")
const Designs := preload("res://scripts/data/design_store.gd")
const Sim := preload("res://scripts/simulation/movement_simulator.gd")
const Battle := preload("res://scripts/simulation/battle_simulator.gd")
const AI := preload("res://scripts/ai/ai_controller.gd")
const Weapons := preload("res://scripts/simulation/weapon_system.gd")
const Hud := preload("res://scripts/presentation/hud.gd")
const Workshop := preload("res://scripts/presentation/workshop.gd")
const THROTTLES := ["accelerate", "maintain", "coast", "brake", "reverse"]
const STEERING := ["straight", "left", "right"]
const LEVELS := [0.33, 0.67, 1.0]
const ARENA := 1200.0
const IDS := ["player", "target"]
## What the player reads for each armor zone. Data keys stay unchanged.
const ZONE_NAMES := {"front": "front", "rear": "back", "left": "left", "right": "right"}

var data := DataManager.new()
const BUILT_IN := ["wasp", "marauder", "marauder_rocket", "marauder_turret"]

var vehicle_ids: Array = BUILT_IN.duplicate()
## Result of the last save or load, shown under the seed until the next battle.
var notice := ""
var vehicle := 1
var opponent := 0
var segment := 0
var orders: Array = []
var world: Dictionary
var preview: Dictionary
var path: Array[Dictionary] = []
var report: Array = []
var trails := {}
var show_trails := true
## Testing aid: the opponent's orders for the coming round and where they lead.
var show_plan := false
var ai_plan: Array = []
var enemy_path: Array[Dictionary] = []
var stats := {}
var weapon_orders := {}
## Weapons the player has ranked, first claim on the round's shot first.
var weapon_priority: Array = []
var smoke_orders := {}
var field := {}
var deploying := true
var spot := Vector2.ZERO
var spot_heading := 0.0
var ai_on := true
const DIFFICULTIES := ["easy", "medium", "hard"]
## Kept from battle to battle; H changes it.
var difficulty := "medium"
var driver: AI
var round_number := 1
## Drives the dice and the opponent's starting spot; new for every battle.
var battle_seed := 0
var zoom := 0.8
## Right-drag offset from the automatic view center, in world units.
var pan := Vector2.ZERO
var hud: Hud
var workshop: Workshop


func _ready() -> void:
	hud = Hud.new()
	add_child(hud)
	workshop = Workshop.new()
	workshop.closed.connect(_close_workshop)
	add_child(workshop)
	if data.load_all():
		var problems := _load_designs()
		_reset()
		if problems != "":
			notice = problems
			_refresh()
	else:
		hud.show_results("\n".join(data.errors))


## Adds the saved designs to the V / T choices, replacing any loaded before.
## Returns the files that were skipped, or "".
func _load_designs() -> String:
	var mine: String = vehicle_ids[vehicle]
	var theirs: String = vehicle_ids[opponent]
	for id in vehicle_ids:
		if not id in BUILT_IN:
			data.catalog["vehicles"].erase(id)
	var loaded := Designs.load_all(data.catalog, data.catalog["vehicles"].keys())
	data.catalog["vehicles"].merge(loaded["designs"])
	vehicle_ids = BUILT_IN + loaded["designs"].keys()
	# Keep the same cars chosen; fall back to the defaults if a file is gone.
	vehicle = vehicle_ids.find(mine) if mine in vehicle_ids else 1
	opponent = vehicle_ids.find(theirs) if theirs in vehicle_ids else 0
	return "\n".join(loaded["errors"].map(func(e): return "Skipped " + e))


func _open_workshop() -> void:
	hud.visible = false
	workshop.open(data.catalog, BUILT_IN, vehicle_ids[vehicle])


## use_id is the car to drive, or "" when the player just went back. The battle
## in progress is kept unless a car in it was changed or a new one chosen.
func _close_workshop(use_id: String) -> void:
	hud.visible = true
	var before := [data.catalog["vehicles"][vehicle_ids[vehicle]], data.catalog["vehicles"][vehicle_ids[opponent]]]
	var problems := _load_designs()
	if use_id != "":
		vehicle = vehicle_ids.find(use_id)
	var after := [data.catalog["vehicles"][vehicle_ids[vehicle]], data.catalog["vehicles"][vehicle_ids[opponent]]]
	if use_id != "" or before != after:
		_reset()
	if problems != "":
		notice = problems
	_refresh()


func _car_name(index: int) -> String:
	return data.catalog["vehicles"][vehicle_ids[index]]["name"]


## K saves a copy of your car; L rereads the folder and starts a new battle.
func _design_key(keycode: Key) -> void:
	if keycode == KEY_K:
		var copy := Designs.copy_of(data.catalog["vehicles"][vehicle_ids[vehicle]], data.catalog["vehicles"].keys())
		var problem := Designs.save(copy, data.catalog)
		if problem == "":
			data.catalog["vehicles"][copy["id"]] = copy
			vehicle_ids.append(copy["id"])
			notice = "Saved %s.json in\n%s" % [copy["id"], ProjectSettings.globalize_path(Designs.FOLDER)]
		else:
			notice = "Not saved: " + problem
	else:
		var problems := _load_designs()
		_reset()
		notice = "Saved designs loaded: %d" % (vehicle_ids.size() - BUILT_IN.size())
		if problems != "":
			notice += "\n" + problems
	_refresh()


## Takes effect at once, without restarting the battle.
func _next_difficulty() -> void:
	difficulty = _next(DIFFICULTIES, difficulty)
	driver.set_level(difficulty)
	_apply_handicap()
	ai_plan = []
	_refresh()


func _apply_handicap() -> void:
	world["vehicles"]["target"]["accuracy_penalty"] = driver.profile.get("accuracy_penalty", 0.0)


## Starts a new battle with the current vehicle choices.
func _reset() -> void:
	pan = Vector2.ZERO
	field = Battle.field()
	battle_seed = randi() % 1000000
	world = Battle.new_world(ARENA, battle_seed)
	Battle.load_field(world, field)
	Battle.add_vehicle(world, "player", data.catalog["vehicles"][vehicle_ids[vehicle]], data.catalog, 240.0, 600.0, 0.0)
	Battle.add_vehicle(world, "target", data.catalog["vehicles"][vehicle_ids[opponent]], data.catalog, 900.0, 600.0, PI)
	# The opponent is placed before the player chooses, and stays hidden.
	Battle.deploy_random(world, "target", PI, field["zones"]["target"], field["deploy_clearance"])
	deploying = true
	spot = Vector2(240.0, 600.0)
	spot_heading = 0.0
	orders = []
	for i in 2:
		orders.append({"throttle": "accelerate", "throttle_intensity": 1.0, "steering": "straight", "steering_intensity": 0.67})
	for id in IDS:
		stats[id] = {"shots": 0, "weapon": 0, "crash": 0}
	segment = 0
	weapon_orders = {}
	weapon_priority = []
	smoke_orders = {}
	report = []
	trails = {}
	driver = AI.new("aggressive", difficulty)
	_apply_handicap()
	ai_plan = []
	enemy_path = []
	round_number = 1
	notice = ""
	hud.show_results("")
	_refresh()


func _refresh() -> void:
	if deploying:
		_update_deploy_hud()
		queue_redraw()
		return
	preview = world.duplicate(true)
	path = [preview["vehicles"]["player"]["state"]]
	var impacts: Array = []
	for i in 2:
		for n in Sim.STEPS_PER_SEGMENT:
			impacts.append_array(Battle.step(preview, _orders(i)))
			path.append(preview["vehicles"]["player"]["state"])
	_update_hud(impacts)
	_update_plan()
	queue_redraw()


## Planned once per round, so what is shown is what gets resolved. The AI
## reads only the world, never the player's orders.
func _ai_plan() -> Array:
	if not ai_on:
		return []
	if ai_plan.is_empty():
		ai_plan = driver.plan(world, "target")
	return ai_plan


## Runs both cars with their real orders, so contact between them shows. As in
## the player's preview, weapons do not fire.
func _update_plan() -> void:
	enemy_path = []
	if not show_plan or Battle.outcome(world)["over"]:
		hud.show_plan("")
		return
	var plan := _ai_plan()
	var sim: Dictionary = world.duplicate(true)
	enemy_path.append(sim["vehicles"]["target"]["state"])
	for n in Sim.STEPS_PER_SEGMENT * 2:
		Battle.step(sim, _orders(n / Sim.STEPS_PER_SEGMENT, plan))
		enemy_path.append(sim["vehicles"]["target"]["state"])
		if Battle.outcome(sim)["over"]:
			break
	var lines := ["Opponent's next moves"]
	if plan.is_empty():
		lines.append("AI off: the car coasts")
	else:
		for i in 2:
			var o: Dictionary = plan[i]
			var steer: String = o["steering"]
			if steer != "straight":
				steer += " %.2f" % o["steering_intensity"]
			# The AI leaves throttle intensity unset, which means full.
			lines.append("Segment %d: %s %.2f, %s" % [i + 1, o["throttle"], o.get("throttle_intensity", 1.0), steer])
	lines.append("Speed %.0f -> %.0f" % [enemy_path[0]["speed"], enemy_path[-1]["speed"]])
	hud.show_plan("\n".join(lines))


func _with_notice(text: String) -> String:
	return text if notice == "" else text + "\n" + notice


func _deploy_error() -> String:
	return Battle.deployment_error(world, "player", spot, spot_heading, field["zones"]["player"], field["deploy_clearance"])


func _update_deploy_hud() -> void:
	Battle.deploy(world, "player", spot, spot_heading)
	hud.show_plan("")
	var car: Dictionary = world["vehicles"]["player"]
	hud.show_car(hud.you, "You: " + _car_name(vehicle), car, Battle.status(car, world["tuning"]))
	var enemy: Dictionary = world["vehicles"]["target"]
	hud.show_car(hud.enemy, "Opponent: " + _car_name(opponent), enemy, Battle.status(enemy, world["tuning"]))
	hud.header.text = _with_notice("Deployment\nSeed %d\nDifficulty: %s" % [battle_seed, difficulty.capitalize()])
	var error := _deploy_error()
	hud.orders.text = "%s\n\nClick to place   Arrows nudge\nQ / E turn   Enter start\nV your car   T opponent\nH difficulty\nB workshop   K save copy   L load designs\nMouse wheel zoom\nRight-drag pan   C center" % ("Ready to start" if error == "" else error)
	hud.show_note("The opponent's position is hidden\nuntil you start.")


func _deploy_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		spot = _world_point(event.position)
	elif event is InputEventKey:
		match event.keycode:
			KEY_LEFT: spot.x -= 10.0
			KEY_RIGHT: spot.x += 10.0
			KEY_UP: spot.y += 10.0
			KEY_DOWN: spot.y -= 10.0
			KEY_Q: spot_heading = wrapf(spot_heading + PI / 12.0, -PI, PI)
			KEY_E: spot_heading = wrapf(spot_heading - PI / 12.0, -PI, PI)
			KEY_ENTER:
				if not event.echo and _deploy_error() == "":
					deploying = false
					pan = Vector2.ZERO
			KEY_V:
				vehicle = (vehicle + 1) % vehicle_ids.size()
				_reset()
				return
			KEY_T:
				opponent = (opponent + 1) % vehicle_ids.size()
				_reset()
				return
	_refresh()


func _update_hud(impacts: Array) -> void:
	var names := {"player": "You: " + _car_name(vehicle), "target": "Opponent: %s (%s)" % [_car_name(opponent), "AI" if ai_on else "parked"]}
	for id in IDS:
		var car: Dictionary = world["vehicles"][id]
		hud.show_car(hud.you if id == "player" else hud.enemy, names[id], car, Battle.status(car, world["tuning"]))
	hud.header.text = "Round %d of %d\nSpeed %.0f -> %.0f\nSeed %d\nDifficulty: %s" % [round_number, world["tuning"]["round_limit"], path[0]["speed"], path[-1]["speed"], battle_seed, difficulty.capitalize()]
	hud.header.text = _with_notice(hud.header.text)
	var lines := []
	for i in 2:
		var o: Dictionary = orders[i]
		lines.append("%s Segment %d: %s %.2f, %s %.2f" % [">" if i == segment else "   ", i + 1, o["throttle"], o["throttle_intensity"], o["steering"], o["steering_intensity"]])
	var number := 1
	# One entry per gun, first claim first.
	var ranks: Array = []
	var links := {}
	var items: Array = world["vehicles"]["player"]["items"]
	for id in Weapons.firing_order(items, weapon_priority):
		var key: String = Weapons.link_key(items.filter(func(i): return i["instance_id"] == id)[0])
		if not key in ranks:
			ranks.append(key)
		links[key] = links.get(key, 0) + 1
	for item in world["vehicles"]["player"]["items"]:
		if item["group"] == "weapons":
			var mount: String = " (%s)" % Hud.MOUNTS[item["location"]] if Hud.MOUNTS.has(item["location"]) else ""
			lines.append("%d  %s%s: %s" % [number, item["weapon"]["name"], mount, weapon_orders.get(item["instance_id"], "fire").to_upper()])
			if links[Weapons.link_key(item)] > 1:
				lines[-1] += "  linked"
			if ranks.size() > 1:
				lines[-1] += "  (priority %d)" % (ranks.find(Weapons.link_key(item)) + 1)
			number += 1
		elif item.has("smoke"):
			lines.append("0  Smoke: %s" % ("DEPLOY" if smoke_orders.get(item["instance_id"], false) else "hold"))
	for hit in impacts:
		if hit["kind"] == "obstacle_destroyed":
			lines.append("Predicted: %s destroyed" % hit["name"].to_lower())
		if hit["kind"] == "impact" and hit["vehicle"] == "player":
			lines.append("Predicted crash: %d on the %s" % [hit["damage"], ZONE_NAMES[hit["zone"]]])
	lines.append("")
	lines.append("Tab segment   Q throttle   W intensity\nA / S / D steer   E steer intensity\n1-9 fire/hold   0 smoke   Enter commit\nShift+1-9 top priority (one gun a round)\nP last paths (%s)   F AI/parked\nI opponent plan (%s)\nV your car   T opponent   R reset\nH difficulty\nB workshop   K save copy   L load designs\nRight-drag pan   C center" % ["on" if show_trails else "off", "on" if show_plan else "off"])
	hud.orders.text = "\n".join(lines)
	hud.show_log(report)


func _unhandled_input(event: InputEvent) -> void:
	# The world is empty when the catalog failed to load.
	if workshop.visible or world.is_empty():
		return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_B:
		_open_workshop()
		return
	if path.is_empty() and not deploying:
		return
	if event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_RIGHT:
		# The map follows the pointer.
		pan += Vector2(-event.relative.x, event.relative.y) / _scale()
		queue_redraw()
		return
	if event is InputEventKey and event.pressed and event.keycode == KEY_C:
		pan = Vector2.ZERO
		queue_redraw()
		return
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			zoom = minf(zoom * 1.2, 12.0)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			zoom = maxf(zoom / 1.2, 0.4)
		queue_redraw()
	if event is InputEventKey and event.pressed and not event.echo and event.keycode in [KEY_K, KEY_L]:
		_design_key(event.keycode)
		return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_H:
		_next_difficulty()
		return
	if deploying:
		if (event is InputEventMouseButton and event.pressed) or (event is InputEventKey and event.pressed):
			_deploy_input(event)
		return
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	var o: Dictionary = orders[segment]
	var over: bool = Battle.outcome(world)["over"]
	match event.keycode:
		KEY_TAB: segment = 1 - segment
		KEY_Q: o["throttle"] = _next(THROTTLES, o["throttle"])
		KEY_W: o["throttle_intensity"] = _next(LEVELS, o["throttle_intensity"])
		KEY_E: o["steering_intensity"] = _next(LEVELS, o["steering_intensity"])
		KEY_A: o["steering"] = STEERING[1]
		KEY_S: o["steering"] = STEERING[0]
		KEY_D: o["steering"] = STEERING[2]
		KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7, KEY_8, KEY_9:
			if event.shift_pressed:
				_prioritize(event.keycode - KEY_1)
			else:
				_toggle(event.keycode - KEY_1)
		KEY_0: _toggle_smoke()
		KEY_P: show_trails = not show_trails
		KEY_I: show_plan = not show_plan
		KEY_F: ai_on = not ai_on
		KEY_ENTER:
			if over:
				_reset()
				return
			_commit()
		KEY_V:
			vehicle = (vehicle + 1) % vehicle_ids.size()
			_reset()
			return
		KEY_T:
			opponent = (opponent + 1) % vehicle_ids.size()
			_reset()
			return
		KEY_R:
			_reset()
			return
	_refresh()


## The preview knows nothing about the opponent's plan: it assumes the target
## coasts. plan holds the AI's orders only while a round is being resolved.
func _orders(half: int, plan: Array = []) -> Dictionary:
	var player: Dictionary = orders[half].duplicate()
	player["weapons"] = weapon_orders
	player["priority"] = weapon_priority
	player["smoke"] = smoke_orders
	var held := {}
	for item in world["vehicles"]["target"]["items"]:
		held[item["instance_id"]] = "hold"
	var target: Dictionary = {"throttle": "coast", "weapons": held} if plan.is_empty() else plan[half]
	return {"player": player, "target": target}


## Resolves the round with weapons firing. The preview never fires them.
func _commit() -> void:
	# The AI plans from the world alone, never from the player's orders.
	var plan := _ai_plan()
	var next: Dictionary = world.duplicate(true)
	next["weapons_live"] = true
	report = ["Round %d" % round_number]
	trails = {}
	for id in IDS:
		trails[id] = [next["vehicles"][id]["state"]]
	for n in Sim.STEPS_PER_SEGMENT * 2:
		for e in Battle.step(next, _orders(n / Sim.STEPS_PER_SEGMENT, plan)):
			_record(e)
		for id in IDS:
			trails[id].append(next["vehicles"][id]["state"])
		if Battle.outcome(next)["over"]:
			break
	next["weapons_live"] = false
	smoke_orders = {}
	world = next
	ai_plan = []
	var result := Battle.outcome(world)
	if result["over"]:
		hud.show_results(_results_text(result))
	else:
		round_number += 1


func _record(e: Dictionary) -> void:
	var who: String = "You" if e["vehicle"] == "player" else "Opponent"
	match e["kind"]:
		"shot":
			stats[e["vehicle"]]["shots"] += 1
			var result: String = "launched" if not e.has("hit") else ("hit" if e["hit"] else "missed")
			report.append("%s: %s %s (%d%%)" % [who, e["weapon"], result, roundi(e["chance"] * 100)])
		"damage":
			stats[e["vehicle"]]["weapon"] += int(e["damage"])
			report.append("%s took %d on the %s" % [who, e["damage"], ZONE_NAMES[e["zone"]]])
		"impact":
			stats[e["vehicle"]]["crash"] += int(e["damage"])
			report.append("%s crashed: %d on the %s" % [who, e["damage"], ZONE_NAMES[e["zone"]]])
		"blast":
			report.append("Rocket exploded")
		"smoke":
			report.append("%s dropped smoke" % who)
		"obstacle_destroyed":
			report.append("%s destroyed" % e["name"])
		"component_destroyed":
			var side: String = " (%s)" % Hud.MOUNTS[e["location"]] if Hud.MOUNTS.has(e["location"]) else ""
			report.append("%s %s%s destroyed" % ["Your" if e["vehicle"] == "player" else "Opponent's", e["name"].to_lower(), side])


func _toggle_smoke() -> void:
	for item in world["vehicles"]["player"]["items"]:
		if item.has("smoke") and item["ammo"] > 0:
			smoke_orders[item["instance_id"]] = not smoke_orders.get(item["instance_id"], false)


func _results_text(result: Dictionary) -> String:
	var title: String = {"player": "YOU WIN", "target": "YOU LOSE", "": "DRAW"}[result["winner"]]
	var lines := [title, "%s after %d round%s" % ["Round limit reached" if result.get("timed_out", false) else "Battle decided", round_number, "" if round_number == 1 else "s"], "Difficulty: %s" % difficulty.capitalize(), ""]
	for id in IDS:
		var car: Dictionary = world["vehicles"][id]
		lines.append("%s: structure %d%%, %d shots fired" % ["You" if id == "player" else "Opponent", roundi(100.0 * car["structure"] / car["max_structure"]), stats[id]["shots"]])
		lines.append("    damage taken: %d from weapons, %d from crashes" % [stats[id]["weapon"], stats[id]["crash"]])
	lines.append("")
	lines.append("Enter rematch    V your car    T opponent")
	return "\n".join(lines)


func _toggle(index: int) -> void:
	var weapons: Array = world["vehicles"]["player"]["items"].filter(func(item): return item["group"] == "weapons")
	if index < weapons.size():
		# Linked weapons are switched together.
		var order: String = "fire" if weapon_orders.get(weapons[index]["instance_id"]) == "hold" else "hold"
		for item in weapons:
			if Weapons.link_key(item) == Weapons.link_key(weapons[index]):
				weapon_orders[item["instance_id"]] = order


## Moves a weapon to the front of the queue; the others keep their order.
func _prioritize(index: int) -> void:
	var items: Array = world["vehicles"]["player"]["items"]
	var weapons: Array = items.filter(func(item): return item["group"] == "weapons")
	if index < weapons.size():
		weapon_priority = Weapons.firing_order(items, weapon_priority)
		var linked: Array = weapons.filter(func(item): return Weapons.link_key(item) == Weapons.link_key(weapons[index]))
		linked = linked.map(func(item): return item["instance_id"])
		weapon_priority = linked + weapon_priority.filter(func(id): return not id in linked)


func _next(list: Array, value: Variant) -> Variant:
	return list[(list.find(value) + 1) % list.size()]


func _scale() -> float:
	if not deploying:
		return zoom
	var size := get_viewport_rect().size
	# The default zoom of 0.8 shows the whole arena.
	return minf(size.x, size.y) / ARENA * zoom / 0.8 * 0.92


## What is at the middle of the screen: the arena while deploying, otherwise
## the point between the two vehicles. Panning shifts it.
func _view_center() -> Vector2:
	if deploying:
		return Vector2(ARENA, ARENA) / 2.0 + pan
	var a: Dictionary = world["vehicles"]["player"]["state"]
	var b: Dictionary = world["vehicles"]["target"]["state"]
	return Vector2((a["x"] + b["x"]) / 2.0, (a["y"] + b["y"]) / 2.0) + pan


## With _world_point, the only place where Y is flipped.
func _screen(x: float, y: float) -> Vector2:
	var middle := _view_center()
	return get_viewport_rect().size / 2.0 + Vector2(x - middle.x, middle.y - y) * _scale()


func _world_point(screen: Vector2) -> Vector2:
	var offset: Vector2 = (screen - get_viewport_rect().size / 2.0) / _scale()
	return _view_center() + Vector2(offset.x, -offset.y)


func _draw() -> void:
	if path.is_empty() and not deploying:
		return
	draw_rect(Rect2(_screen(0, ARENA), Vector2(ARENA, ARENA) * _scale()), Color.GRAY, false, 2.0)
	_draw_obstacles()
	if deploying:
		var z: Array = field["zones"]["player"]
		draw_rect(Rect2(_screen(z[0], z[1] + z[3]), Vector2(z[2], z[3]) * _scale()), Color(Color.CYAN, 0.5), false, 1.0)
		var color := Color.WHITE if _deploy_error() == "" else Color.RED
		var car: Dictionary = world["vehicles"]["player"]
		_draw_car(car, car["state"], color)
		# A marker, because the car is tiny at this distance.
		var nose := spot + Vector2.from_angle(spot_heading) * 30.0
		draw_arc(_screen(spot.x, spot.y), 8.0, 0.0, TAU, 24, color, 1.0)
		draw_line(_screen(spot.x, spot.y), _screen(nose.x, nose.y), color, 2.0)
		return
	for cloud in world["smoke"]:
		if cloud["until"] > world["step"]:
			draw_circle(_screen(cloud["pos"].x, cloud["pos"].y), cloud["radius"] * _scale(), Color(0.8, 0.8, 0.8, 0.3))
	if show_trails:
		_draw_trails()
	_draw_plan()
	var previous := "none"
	for i in range(1, path.size()):
		var a: Dictionary = path[i - 1]
		var b: Dictionary = path[i]
		draw_line(_screen(a["x"], a["y"]), _screen(b["x"], b["y"]), Color.CYAN if i <= 30 else Color.YELLOW, 2.0)
		if b["skid"] != previous and b["skid"] != "none":
			draw_string(ThemeDB.fallback_font, _screen(b["x"], b["y"]), b["skid"])
		previous = b["skid"]
	for rocket in world["projectiles"]:
		draw_circle(_screen(rocket["pos"].x, rocket["pos"].y), 4.0, Color.RED)
	_draw_car(world["vehicles"]["player"], path[0], Color.WHITE)
	_draw_car(world["vehicles"]["player"], path[30], Color.CYAN)
	_draw_car(world["vehicles"]["player"], path[-1], Color.YELLOW)
	_draw_car(world["vehicles"]["target"], world["vehicles"]["target"]["state"], Color.ORANGE_RED)
	# The coasting guess would only confuse things next to the real plan.
	if enemy_path.is_empty():
		_draw_car(preview["vehicles"]["target"], preview["vehicles"]["target"]["state"], Color(Color.ORANGE_RED, 0.4))


## Walls are gray, destructible objects brown with their remaining integrity
## once damaged. A destroyed object leaves a faint outline.
func _draw_obstacles() -> void:
	# The first four obstacles are the arena edge.
	for i in range(4, world["obstacles"].size()):
		var object: Dictionary = world["destructibles"].get(i, {})
		var shape: PackedVector2Array = object.get("shape", world["obstacles"][i])
		var points := PackedVector2Array()
		for p in shape:
			points.append(_screen(p.x, p.y))
		if object.is_empty():
			draw_colored_polygon(points, Color.DIM_GRAY)
		elif object["integrity"] <= 0.0:
			points.append(points[0])
			draw_polyline(points, Color(Color.SADDLE_BROWN, 0.4), 1.0)
		else:
			draw_colored_polygon(points, Color.SADDLE_BROWN)
			if object["integrity"] < object["max"]:
				draw_string(ThemeDB.fallback_font, points[3], "%d" % object["integrity"])


## Last round's paths: dots every 0.2 s, a faint outline where each car began
## and a ring at the 3-second mark.
func _draw_trails() -> void:
	for id in trails:
		var color := Color(Color.WHITE if id == "player" else Color.ORANGE_RED, 0.6)
		var states: Array = trails[id]
		for i in range(0, states.size(), 2):
			draw_circle(_screen(states[i]["x"], states[i]["y"]), 2.0, color)
		if states.size() > Sim.STEPS_PER_SEGMENT:
			var half: Dictionary = states[Sim.STEPS_PER_SEGMENT]
			draw_arc(_screen(half["x"], half["y"]), 5.0, 0.0, TAU, 16, color, 1.0)
		_draw_car(world["vehicles"][id], states[0], Color(color, 0.3))


## The opponent's coming move, in magenta: dots every 0.2 s, a ring and outline
## at the 3-second mark and an outline where it ends.
func _draw_plan() -> void:
	if enemy_path.is_empty():
		return
	var car: Dictionary = world["vehicles"]["target"]
	for i in range(0, enemy_path.size(), 2):
		draw_circle(_screen(enemy_path[i]["x"], enemy_path[i]["y"]), 2.0, Color.MAGENTA)
	if enemy_path.size() > Sim.STEPS_PER_SEGMENT:
		var half: Dictionary = enemy_path[Sim.STEPS_PER_SEGMENT]
		draw_arc(_screen(half["x"], half["y"]), 5.0, 0.0, TAU, 16, Color.MAGENTA, 1.0)
		_draw_car(car, half, Color(Color.MAGENTA, 0.45))
	_draw_car(car, enemy_path[-1], Color.MAGENTA)


func _draw_car(car: Dictionary, s: Dictionary, color: Color) -> void:
	var forward: Vector2 = Vector2.from_angle(s["heading"]) * car["length"] / 2.0
	var side: Vector2 = Vector2.from_angle(s["heading"] + PI / 2.0) * car["width"] / 2.0
	var points := PackedVector2Array()
	for corner in [forward + side, forward - side, -forward - side, -forward + side, forward + side]:
		points.append(_screen(s["x"] + corner.x, s["y"] + corner.y))
	draw_polyline(points, color, 2.0)
	draw_line(_screen(s["x"], s["y"]), _screen(s["x"] + forward.x, s["y"] + forward.y), color, 2.0)
	if Weapons.has_turret(car):
		# A ring and a barrel that reaches past the body, so its aim is clear.
		var barrel: Vector2 = Vector2.from_angle(s["heading"] + s.get("turret", 0.0)) * car["length"]
		draw_arc(_screen(s["x"], s["y"]), car["width"] * 0.3 * _scale(), 0.0, TAU, 16, color, 1.0)
		draw_line(_screen(s["x"], s["y"]), _screen(s["x"] + barrel.x, s["y"] + barrel.y), color, 1.0)
