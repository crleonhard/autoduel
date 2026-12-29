extends SceneTree
## Run: godot --headless --path . -s tests/run_ai_tests.gd
## Plays several whole battles, so it takes about a minute.

const DataManager := preload("res://scripts/data/data_manager.gd")
const Sim := preload("res://scripts/simulation/movement_simulator.gd")
const Battle := preload("res://scripts/simulation/battle_simulator.gd")
const AI := preload("res://scripts/ai/ai_controller.gd")
const Weapons := preload("res://scripts/simulation/weapon_system.gd")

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


func arena(a: String, b: String, seed: int = 1) -> Dictionary:
	var w := Battle.new_world(1200.0, seed)
	Battle.add_rect(w, 590.0, 420.0, 20.0, 120.0)
	Battle.add_rect(w, 590.0, 660.0, 20.0, 120.0)
	Battle.add_vehicle(w, "a", catalog["vehicles"][a], catalog, 300.0, 600.0, 0.0)
	Battle.add_vehicle(w, "b", catalog["vehicles"][b], catalog, 900.0, 600.0, PI)
	return w


## Both drivers plan from the same start, then the round resolves.
func battle(w: Dictionary) -> Dictionary:
	var drivers := {"a": AI.new(), "b": AI.new()}
	var stats := {"rounds": 0, "shots": 0, "hits": 0, "crashes": 0, "slowest": 0}
	for round_number in 30:
		if Battle.outcome(w)["over"]:
			break
		stats["rounds"] += 1
		var plans := {}
		for id in drivers:
			var started := Time.get_ticks_msec()
			plans[id] = drivers[id].plan(w, id)
			stats["slowest"] = maxi(stats["slowest"], Time.get_ticks_msec() - started)
		w["weapons_live"] = true
		for i in 2:
			for n in Sim.STEPS_PER_SEGMENT:
				for e in Battle.step(w, {"a": plans["a"][i], "b": plans["b"][i]}):
					if e["kind"] == "shot":
						stats["shots"] += 1
					if e["kind"] == "damage":
						stats["hits"] += 1
					if e["kind"] == "impact":
						stats["crashes"] += 1
	for id in ["a", "b"]:
		var v: Dictionary = w["vehicles"][id]
		stats[id] = int(v["structure"])
	stats["winner"] = Battle.outcome(w)["winner"]
	return stats


func _run() -> void:
	var w := arena("marauder", "wasp")
	var before := str(w)
	var driver := AI.new()
	var plan := driver.plan(w, "b")
	check(str(w) == before, "planning leaves the world alone")
	check(plan.size() == 2 and plan == AI.new().plan(w, "b"), "two orders, repeatable")

	# Hidden damage does not change the plan.
	var hurt: Dictionary = w.duplicate(true)
	Battle.apply_damage(hurt["vehicles"]["a"], "front", 50)
	check(AI.new().plan(hurt, "b") == plan, "ignores hidden damage")

	# Difficulty: each level plans repeatably, and changing level is the same as
	# starting at it.
	check(AI.new("aggressive", "hard").plan(w, "b") == plan, "hard is the default")
	for level in ["easy", "medium"]:
		var changed := AI.new()
		changed.plan(w, "b")
		changed.set_level(level)
		check(changed.plan(w, "b") == AI.new("aggressive", level).plan(w, "b"), level + " is repeatable")

	# A target behind the car makes it turn.
	w = arena("marauder", "wasp")
	w["vehicles"]["b"]["state"]["heading"] = 0.0
	w["vehicles"]["b"]["state"]["speed"] = 30.0
	plan = AI.new().plan(w, "b")
	check(plan[0]["steering"] != "straight" or plan[1]["steering"] != "straight", "turns toward enemy")

	for pair in [["marauder", "wasp"], ["marauder", "marauder"], ["marauder_rocket", "wasp"], ["wasp", "wasp"]]:
		var stats := battle(arena(pair[0], pair[1]))
		print("%s vs %s: %s" % [pair[0], pair[1], str(stats)])
		check(stats["shots"] > 0 and stats["hits"] > 0, "the drivers fight")


func check(condition: bool, label: String) -> void:
	if not condition:
		failures += 1
		printerr("FAIL: " + label)
