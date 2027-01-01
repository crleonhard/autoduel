extends SceneTree
## AI against AI on the real battlefield, for comparing cars.
## godot --headless --path . -s tests/run_balance.gd -- marauder wasp 100
## Arguments: car A, car B, number of battles (default 100), first seed (default 1).
## A car is a built-in ID, a saved design's ID, or the path to a design file.
## Both drivers are Hard. Each seed is fought twice with the sides swapped.

const DataManager := preload("res://scripts/data/data_manager.gd")
const DesignStore := preload("res://scripts/data/design_store.gd")
const Calculator := preload("res://scripts/vehicles/vehicle_calculator.gd")
const Sim := preload("res://scripts/simulation/movement_simulator.gd")
const Battle := preload("res://scripts/simulation/battle_simulator.gd")
const AI := preload("res://scripts/ai/ai_controller.gd")

var catalog: Dictionary = {}
var saved: Dictionary = {}


func _init() -> void:
	quit(_run(OS.get_cmdline_user_args()))


func _run(args: PackedStringArray) -> int:
	var data := DataManager.new()
	if not data.load_all():
		printerr(str(data.errors))
		return 1
	catalog = data.catalog
	var loaded := DesignStore.load_all(catalog, catalog["vehicles"].keys())
	saved = loaded["designs"]
	for problem in loaded["errors"]:
		print("Skipped " + problem)
	if args.size() < 2:
		printerr("Usage: ... -s tests/run_balance.gd -- <car A> <car B> [battles] [first seed]")
		printerr("Cars: " + ", ".join(catalog["vehicles"].keys() + saved.keys()))
		return 1
	var a := _design(args[0])
	var b := _design(args[1])
	if a.is_empty() or b.is_empty():
		return 1
	var count := int(args[2]) if args.size() > 2 else 100
	var first_seed := int(args[3]) if args.size() > 3 else 1
	if count < 1:
		printerr("The number of battles must be 1 or more.")
		return 1

	var names := [a["name"], b["name"]]
	if names[0] == names[1]:
		names = [names[0] + " (A)", names[1] + " (B)"]
	for i in 2:
		var car: Dictionary = [a, b][i]
		print("%s: $%d" % [names[i], Calculator.calculate(car, catalog)["cost"]])

	var wins := [0, 0]
	var draws := 0
	var timeouts := 0
	var rounds := 0
	var left := [0.0, 0.0] # share of structure remaining, summed
	var started := Time.get_ticks_msec()
	for n in count:
		var swapped := n % 2 == 1
		var result := _battle(b if swapped else a, a if swapped else b, first_seed + n / 2)
		# Index 0 is always car A, whichever side it started on.
		var ids := ["target", "player"] if swapped else ["player", "target"]
		var winner := ids.find(result["winner"])
		if winner < 0:
			draws += 1
		else:
			wins[winner] += 1
		timeouts += 1 if result["timed_out"] else 0
		rounds += result["rounds"]
		for i in 2:
			left[i] += result["left"][ids[i]]
		if (n + 1) % 10 == 0 and n + 1 < count:
			print("  %d of %d: %d - %d, %d draws" % [n + 1, count, wins[0], wins[1], draws])

	print("\n%d battles, seeds %d to %d" % [count, first_seed, first_seed + (count - 1) / 2])
	for i in 2:
		print("%s: %d wins (%.0f%%), average structure left %.0f%%" % [names[i], wins[i], 100.0 * wins[i] / count, 100.0 * left[i] / count])
	print("Draws: %d   Reached the round limit: %d   Average rounds: %.1f" % [draws, timeouts, float(rounds) / count])
	print("Time: %.0f s" % ((Time.get_ticks_msec() - started) / 1000.0))
	return 0


## A built-in car, a saved design or a design file. Empty when it cannot be used.
func _design(name: String) -> Dictionary:
	if catalog["vehicles"].has(name):
		return catalog["vehicles"][name]
	if saved.has(name):
		return saved[name]
	if not FileAccess.file_exists(name):
		printerr("No car called '%s'. Cars: %s" % [name, ", ".join(catalog["vehicles"].keys() + saved.keys())])
		return {}
	var json: Variant = JSON.parse_string(FileAccess.get_file_as_string(name))
	var problem: String = DesignStore.check(json, catalog) if json is Dictionary else "not a design"
	if problem != "":
		printerr("%s: %s" % [name, problem])
		return {}
	return json


## One battle, set up and resolved the way the game does it, except that both
## cars are placed at random and driven by the AI.
func _battle(west: Dictionary, east: Dictionary, battle_seed: int) -> Dictionary:
	var field := Battle.field()
	var world := Battle.new_world(1200.0, battle_seed)
	Battle.load_field(world, field)
	Battle.add_vehicle(world, "player", west, catalog, 240.0, 600.0, 0.0)
	Battle.add_vehicle(world, "target", east, catalog, 900.0, 600.0, PI)
	Battle.deploy_random(world, "player", 0.0, field["zones"]["player"], field["deploy_clearance"])
	Battle.deploy_random(world, "target", PI, field["zones"]["target"], field["deploy_clearance"])
	var drivers := {"player": AI.new(), "target": AI.new()}
	var rounds := 0
	while not Battle.outcome(world)["over"]:
		rounds += 1
		# Both plan from the same start, so neither sees the other's orders.
		var plans := {}
		for id in drivers:
			plans[id] = drivers[id].plan(world, id)
		world["weapons_live"] = true
		for n in Sim.STEPS_PER_SEGMENT * 2:
			var half: int = n / Sim.STEPS_PER_SEGMENT
			Battle.step(world, {"player": plans["player"][half], "target": plans["target"][half]})
			if Battle.outcome(world)["over"]:
				break
		world["weapons_live"] = false
	var result := Battle.outcome(world)
	var left := {}
	for id in drivers:
		var car: Dictionary = world["vehicles"][id]
		left[id] = maxf(car["structure"], 0.0) / float(car["max_structure"])
	return {"winner": result["winner"], "timed_out": result.has("timed_out"), "rounds": rounds, "left": left}
