extends SceneTree
## Run: godot --headless --path . -s tests/run_weapon_tests.gd

const DataManager := preload("res://scripts/data/data_manager.gd")
const Battle := preload("res://scripts/simulation/battle_simulator.gd")
const Weapons := preload("res://scripts/simulation/weapon_system.gd")
const Calculator := preload("res://scripts/vehicles/vehicle_calculator.gd")

var failures := 0
var catalog: Dictionary = {}


func _init() -> void:
	var data := DataManager.new()
	check(data.load_all(), "data loads: %s" % str(data.errors))
	catalog = data.catalog
	if failures == 0:
		_run()
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)


## Marauder at the west facing east, and a second car east of it facing north.
func duel(distance: float, design: String = "marauder", other: String = "wasp", seed: int = 1) -> Dictionary:
	var w := Battle.new_world(1200.0, seed)
	w["weapons_live"] = true
	Battle.add_vehicle(w, "a", catalog["vehicles"][design], catalog, 100.0, 600.0, 0.0)
	Battle.add_vehicle(w, "b", catalog["vehicles"][other], catalog, 100.0 + distance, 600.0, PI / 2.0)
	return w


func run(world: Dictionary, steps: int, orders: Dictionary = {}) -> Array:
	var events: Array = []
	for i in steps:
		events.append_array(Battle.step(world, orders))
	return events


func shots(events: Array, id: String) -> Array:
	return events.filter(func(e): return e["kind"] == "shot" and e["vehicle"] == id)


func item(world: Dictionary, id: String, instance: String) -> Dictionary:
	return world["vehicles"][id]["items"].filter(func(i): return i["instance_id"] == instance)[0]


## Structure plus all armor of the second car.
func health(world: Dictionary) -> float:
	var v: Dictionary = world["vehicles"]["b"]
	return v["armor"].values().reduce(func(a, x): return a + x, v["structure"])


func _run() -> void:
	# Cadence, ammunition, arcs and range.
	var w := duel(100.0)
	var events := run(w, 60)
	check(shots(events, "a").size() == 1 and item(w, "a", "w1")["ammo"] == 19, "one autocannon shot a round")
	check(item(w, "a", "w2")["ammo"] == 60, "rear gun has no target")
	check(shots(events, "b").is_empty(), "wasp faces away")
	w = duel(100.0)
	w["vehicles"]["b"]["state"]["heading"] = PI
	events = run(w, 60)
	check(shots(events, "b").size() == 6 and item(w, "b", "w1")["ammo"] == 42 and item(w, "b", "w2")["ammo"] == 42, "linked machine guns fire together")
	w = duel(100.0)
	w["vehicles"]["b"]["state"]["heading"] = PI
	check(shots(run(w, 60, {"b": {"weapons": {"w1": "hold"}}}), "b").size() == 3, "one of a linked pair can be held")
	_one_gun()
	check(shots(run(duel(100.0), 60, {"a": {"weapons": {"w1": "hold"}}}), "a").is_empty(), "hold")
	check(shots(run(duel(520.0), 60), "a").is_empty(), "out of range")
	w = duel(100.0)
	Battle.add_rect(w, 140.0, 580.0, 10.0, 40.0)
	check(shots(run(w, 60), "a").is_empty(), "wall blocks")
	w = duel(100.0)
	w["weapons_live"] = false
	check(run(w, 60).is_empty() and item(w, "a", "w1")["ammo"] == 20, "preview does not fire")

	# Accuracy: 0.65 base, +0.10 close, +0.10 slow target, +0.10 computer.
	w = duel(100.0)
	var a: Dictionary = w["vehicles"]["a"]
	var b: Dictionary = w["vehicles"]["b"]
	var s := Battle.status(a, w["tuning"])
	check(is_equal_approx(Weapons.hit_chance(w, a, b, item(w, "a", "w1"), s), 0.95), "close chance")
	b["state"]["x"] = 550.0
	b["state"]["speed"] = 60.0
	b["state"]["skid"] = "severe"
	check(is_equal_approx(Weapons.hit_chance(w, a, b, item(w, "a", "w1"), s), 0.35), "long, fast, skidding")

	# Armor reduces weapon damage, and the struck side faces the shooter.
	w = duel(100.0)
	b = w["vehicles"]["b"]
	check(Weapons.side_facing(b, Vector2.LEFT) == "left", "facing side")
	check(Battle.apply_weapon_hit(b, "left", 18, 18) == 12.0, "penetration formula")
	check(b["armor"]["left"] == 0.0 and b["structure"] == 66.0, "overflow to structure")

	# Same seed, same battle; over many seeds both hits and misses happen.
	check(str(run(duel(100.0), 60)) == str(run(duel(100.0), 60)), "deterministic")
	var landed := 0
	for seed in 200:
		if shots(run(duel(300.0, "marauder", "wasp", seed), 1), "a")[0]["hit"]:
			landed += 1
	# 0.65 + 0.10 slow + 0.10 computer = 0.85
	check(landed > 150 and landed < 190, "hit rate %d/200" % landed)

	# Rockets take time to arrive, hurt a parked car, and can be dodged.
	var rocket := {"a": {"weapons": {"w2": "hold"}}}
	w = duel(300.0, "marauder_rocket")
	events = run(w, 10, rocket)
	check(w["projectiles"].size() == 1 and w["vehicles"]["b"]["armor"]["left"] == 8.0, "rocket in flight")
	events = run(w, 10, rocket)
	check(w["projectiles"].is_empty() and events.any(func(e): return e["kind"] == "blast"), "rocket arrives")
	var full := health(duel(300.0))
	var parked := 0
	var dodged := 0
	for seed in 100:
		w = duel(300.0, "marauder_rocket", "wasp", seed)
		run(w, 20, rocket)
		if health(w) < full:
			parked += 1
		w = duel(300.0, "marauder_rocket", "wasp", seed)
		run(w, 1, rocket)
		w["vehicles"]["b"]["state"]["speed"] = 50.0
		run(w, 19, rocket)
		if health(w) == full:
			dodged += 1
	check(parked > 70, "parked car is usually hurt %d/100" % parked)
	check(dodged == 100, "driving off after launch dodges %d/100" % dodged)

	# Splash falls off with distance and reaches the shooter.
	w = duel(300.0, "marauder_rocket")
	Battle.add_rect(w, 108.0, 580.0, 10.0, 40.0)
	var hits: Array = []
	w["projectiles"].append({"owner": "a", "pos": Vector2(104.0, 600.0), "direction": Vector2.RIGHT,
		"remaining": 100.0, "damage": 24, "penetration": 20})
	hits = Weapons.advance(w, hits)
	check(hits.size() == 1 and hits[0]["vehicle"] == "a" and hits[0]["zone"] == "front", "self damage %s" % str(hits))
	check(hits.size() == 1 and hits[0]["damage"] > 15.0 and hits[0]["damage"] < 24.0, "splash falloff")

	_turret()


## The autocannon is on the front; a second gun is added beside it.
func _one_gun() -> void:
	var design: Dictionary = catalog["vehicles"]["marauder"].duplicate(true)
	design["id"] = "two_front"
	design["weapons"][1]["mount_location"] = "front"
	catalog["vehicles"]["two_front"] = design
	var w := duel(100.0, "two_front")
	run(w, 60)
	check(item(w, "a", "w1")["ammo"] == 19 and item(w, "a", "w2")["ammo"] == 60, "the harder-hitting gun has first claim")
	w = duel(100.0, "two_front")
	run(w, 60, {"a": {"priority": ["w2"]}})
	check(item(w, "a", "w1")["ammo"] == 20 and item(w, "a", "w2")["ammo"] < 60, "a ranked gun goes first")
	var attacks: int = 60 - item(w, "a", "w2")["ammo"]
	check(attacks == int(item(w, "a", "w2")["weapon"]["attacks_per_round"]), "it keeps all its attacks")
	run(w, 60, {"a": {"weapons": {"w2": "hold"}}})
	check(item(w, "a", "w1")["ammo"] == 19, "holding it lets the other fire next round")
	catalog["vehicles"].erase("two_front")


func _turret() -> void:
	# The assembly weighs 20, offset on the test car by 20 less armor.
	var stats := Calculator.calculate(catalog["vehicles"]["marauder_turret"], catalog)
	check(stats["weight"] == Calculator.calculate(catalog["vehicles"]["marauder"], catalog)["weight"], "turret car weighs the same as the Marauder")

	# Starts facing forward and turns 2 degrees a step: 120 a round.
	var w := duel(100.0, "marauder_turret")
	var car: Dictionary = w["vehicles"]["a"]
	var target: Dictionary = w["vehicles"]["b"]
	target["state"]["x"] = 100.0
	target["state"]["y"] = 700.0
	var events := run(w, 30)
	check(is_equal_approx(car["state"]["turret"], deg_to_rad(60.0)), "turret turns at its rate")
	check(item(w, "a", "w2")["ammo"] == 60, "no shot before it lines up")
	events = run(w, 30)
	check(is_equal_approx(car["state"]["turret"], deg_to_rad(90.0)), "turret stops on target")
	check(item(w, "a", "w2")["ammo"] < 60, "turret fires to the side")

	# Holding still tracks. A wall in the way stops the turret.
	w = duel(100.0, "marauder_turret")
	w["vehicles"]["b"]["state"]["x"] = 0.0
	run(w, 60, {"a": {"weapons": {"w2": "hold"}}})
	check(item(w, "a", "w2")["ammo"] == 60 and absf(w["vehicles"]["a"]["state"]["turret"]) > 2.0, "hold still tracks")
	w = duel(100.0, "marauder_turret")
	w["vehicles"]["b"]["state"]["x"] = 100.0
	w["vehicles"]["b"]["state"]["y"] = 700.0
	Battle.add_rect(w, 80.0, 640.0, 40.0, 10.0)
	run(w, 60)
	check(w["vehicles"]["a"]["state"].get("turret", 0.0) == 0.0, "no tracking without sight")

	# Damage follows total structure lost, from any side.
	w = duel(100.0, "marauder_turret")
	car = w["vehicles"]["a"]
	for step in [[71.0, "ok"], [70.0, "damaged"], [41.0, "damaged"], [40.0, "destroyed"]]:
		car["structure"] = step[0]
		check(Battle.status(car, w["tuning"])["items"]["w2"] == step[1], "turret gun %s at %d" % [step[1], step[0]])


func check(condition: bool, label: String) -> void:
	if not condition:
		failures += 1
		printerr("FAIL: " + label)
