extends SceneTree
## Run: godot --headless --path . -s tests/run_collision_tests.gd

const DataManager := preload("res://scripts/data/data_manager.gd")
const Sim := preload("res://scripts/simulation/movement_simulator.gd")
const Battle := preload("res://scripts/simulation/battle_simulator.gd")
const KEEP := {"throttle": "maintain"}

var failures := 0
var catalog: Dictionary = {}
var losses: Array = []


func _init() -> void:
	var data := DataManager.new()
	check(data.load_all(), "data loads: %s" % str(data.errors))
	catalog = data.catalog
	if failures == 0:
		_run()
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)


func car(world: Dictionary, id: String, design: String, x: float, y: float, heading: float, speed: float) -> Dictionary:
	var v := Battle.add_vehicle(world, id, catalog["vehicles"][design], catalog, x, y, heading)
	v["state"]["speed"] = speed
	return v


## Returns the impacts; component losses are kept apart in losses.
func run(world: Dictionary, steps: int, orders: Dictionary = {}) -> Array:
	var impacts: Array = []
	losses = []
	for i in steps:
		for event in Battle.step(world, orders):
			(losses if event["kind"] == "component_destroyed" else impacts).append(event)
	return impacts


func summary(impacts: Array) -> Array:
	return impacts.map(func(i): return [i["vehicle"], i["zone"], int(i["damage"])])


func _run() -> void:
	# Top speed into the arena edge.
	for case in [["wasp", 38], ["marauder", 61]]:
		var w := Battle.new_world(400.0)
		var v := car(w, "a", case[0], 385.0, 200.0, 0.0, 70.0)
		var hits := run(w, 10, {"a": KEEP})
		check(summary(hits) == [["a", "front", case[1]]], "wall %s %s" % [case[0], str(summary(hits))])
		check(v["state"]["x"] <= 400.0 - v["length"] / 2.0 and absf(v["state"]["speed"]) < 2.0, "wall stops " + case[0])

	# Head-on at top speed.
	var world := Battle.new_world(400.0)
	var wasp := car(world, "a", "wasp", 180.0, 200.0, 0.0, 70.0)
	var marauder := car(world, "b", "marauder", 200.0, 200.0, PI, 70.0)
	var impacts := run(world, 5, {"a": KEEP, "b": KEEP})
	check(summary(impacts) == [["a", "front", 58], ["b", "front", 36]], "head-on %s" % str(summary(impacts)))
	check(wasp["state"]["x"] < marauder["state"]["x"], "no pass through")
	var lost := losses.map(func(e): return [e["vehicle"], e["name"]])
	check(lost.count(["a", "engine"]) == 1 and lost.all(func(l): return l[0] == "a"), "losses reported %s" % str(lost))
	run(world, 5)
	check(losses.is_empty(), "each loss is reported once")
	var s := Battle.status(wasp, world["tuning"])
	check(s["engine"] == "destroyed" and s["items"]["w1"] == "destroyed" and s["eliminated"], "wasp eliminated")
	s = Battle.status(marauder, world["tuning"])
	check(s["items"]["w1"] == "damaged" and s["engine"] == "ok" and not s["disabled"], "marauder gun damaged")
	check(Battle.outcome(world) == {"over": true, "winner": "b"}, "outcome")

	# Ramming a parked car.
	world = Battle.new_world(400.0)
	car(world, "a", "marauder", 190.0, 200.0, 0.0, 70.0)
	var parked := car(world, "b", "wasp", 200.0, 200.0, 0.0, 0.0)
	impacts = run(world, 3, {"a": KEEP})
	check(summary(impacts) == [["a", "front", 9], ["b", "rear", 14]], "ram %s" % str(summary(impacts)))
	check(parked["state"]["speed"] > 30.0, "parked car is shoved")

	# T-bone picks the struck side.
	world = Battle.new_world(400.0)
	car(world, "a", "marauder", 200.0, 188.0, PI / 2.0, 40.0)
	car(world, "b", "wasp", 200.0, 200.0, 0.0, 0.0)
	impacts = run(world, 3, {"a": KEEP})
	check(impacts.size() == 2 and impacts[1]["zone"] == "right" and impacts[0]["zone"] == "front", "t-bone %s" % str(summary(impacts)))

	# Glancing wall hit keeps sliding speed; continued contact does no more damage.
	world = Battle.new_world(400.0)
	var glance := car(world, "a", "marauder", 100.0, 390.0, deg_to_rad(20.0), 50.0)
	impacts = run(world, 30, {"a": KEEP})
	check(impacts.size() == 1, "one glancing impact %s" % str(summary(impacts)))
	check(glance["state"]["x"] > 180.0 and glance["state"]["speed"] > 20.0, "slides along wall")

	# Slow contact is harmless, and a stopped car can back away.
	world = Battle.new_world(400.0)
	var slow := car(world, "a", "marauder", 394.0, 200.0, 0.0, 8.0)
	check(run(world, 10, {"a": KEEP}).is_empty(), "slow contact")
	run(world, 20, {"a": {"throttle": "reverse"}})
	check(slow["state"]["x"] < 390.0 and world["contacts"].is_empty(), "reverses away")

	# A thin obstacle cannot be tunnelled through.
	world = Battle.new_world(400.0)
	Battle.add_rect(world, 210.0, 150.0, 0.5, 100.0)
	var fast := car(world, "a", "wasp", 195.0, 200.0, 0.0, 70.0)
	run(world, 10, {"a": KEEP})
	check(fast["state"]["x"] < 210.0, "thin wall holds")

	# Without contact the result matches the movement simulator exactly.
	world = Battle.new_world(1200.0)
	var free := car(world, "a", "marauder", 600.0, 600.0, 0.0, 0.0)
	var order := {"throttle": "accelerate", "steering": "left", "steering_intensity": 0.67}
	var alone: Dictionary = Sim.simulate(free["state"], [order], free["p"])[-1]
	run(world, Sim.STEPS_PER_SEGMENT, {"a": order})
	check(free["state"] == alone, "matches movement simulator")

	# Armor, structure and component effects.
	world = Battle.new_world(400.0)
	var t: Dictionary = world["tuning"]
	var target := car(world, "a", "marauder", 200.0, 200.0, 0.0, 0.0)
	Battle.apply_damage(target, "left", 10)
	check(target["armor"]["left"] == 4.0 and target["structure"] == 100.0, "armor absorbs")
	Battle.apply_damage(target, "left", 19)
	check(target["structure"] == 85.0 and Battle.status(target, t)["tires"] == "damaged", "tires damaged")
	Battle.apply_damage(target, "front", 60)
	check(Battle.status(target, t)["engine"] == "destroyed", "engine destroyed")
	run(world, 10, {"a": {"throttle": "accelerate"}})
	check(target["state"]["speed"] == 0.0, "no power without engine")
	check(not Battle.status(target, t)["eliminated"], "rear gun keeps it in the fight")
	Battle.apply_damage(target, "rear", 34)
	s = Battle.status(target, t)
	check(s["items"]["w2"] == "destroyed" and s["eliminated"] and not s["destroyed"], "eliminated")
	Battle.apply_damage(target, "rear", 500)
	check(target["structure"] == 0.0 and Battle.status(target, t)["destroyed"], "destroyed at zero")


func check(condition: bool, label: String) -> void:
	if not condition:
		failures += 1
		printerr("FAIL: " + label)
