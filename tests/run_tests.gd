extends SceneTree
## Run: godot --headless --path . -s tests/run_tests.gd

const DataManager := preload("res://scripts/data/data_manager.gd")
const Calculator := preload("res://scripts/vehicles/vehicle_calculator.gd")
const Validator := preload("res://scripts/vehicles/vehicle_validator.gd")
const Sim := preload("res://scripts/simulation/movement_simulator.gd")

var failures := 0
var catalog: Dictionary = {}


func _init() -> void:
	var data := DataManager.new()
	check(data.load_all(), "data loads: %s" % str(data.errors))
	catalog = data.catalog
	if failures == 0:
		_run()
		_run_movement()
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)


func _run() -> void:
	# id: [weight, cost, handling]
	var expected := {"wasp": [93.0, 12400.0, 93.5], "marauder": [149.0, 15100.0, 74.8125], "marauder_rocket": [148.0, 14900.0, 74.8125]}
	for id in expected:
		var design: Dictionary = catalog["vehicles"][id]
		var stats := Calculator.calculate(design, catalog)
		check(is_equal_approx(stats["weight"], expected[id][0]), id + " weight")
		check(is_equal_approx(stats["cost"], expected[id][1]), id + " cost")
		check(is_equal_approx(stats["handling"], expected[id][2]), id + " handling")
		check(Validator.validate(design, catalog).is_empty(), id + " is valid")

	expect("OVERWEIGHT", func(d): d["armor"] = {"front": 60, "rear": 60, "left": 60, "right": 60})
	expect("ARMOR_LIMIT_EXCEEDED", func(d): d["armor"]["front"] = 61)
	expect("INVALID_REFERENCE", func(d): d["engine_id"] = "nope")
	expect("MISSING_COMPONENT", func(d): d.erase("tire_id"))
	expect("INVALID_MOUNT", func(d): d["weapons"][0]["mount_location"] = "internal")
	expect("MOUNT_LOCATION_EXCEEDED", func(d): d["weapons"][0]["mount_location"] = "rear")
	expect("DUPLICATE_INSTANCE_ID", func(d): d["weapons"][1]["instance_id"] = "w1")

	catalog["engines"]["engine_performance"]["electrical_supply"] = 0
	catalog["equipment"]["equipment_targeting_computer"]["power_demand"] = 1
	expect("POWER_INSUFFICIENT", func(_d): pass)


func _run_movement() -> void:
	var stats := Calculator.calculate(catalog["vehicles"]["marauder"], catalog)
	var p := Sim.params(stats)
	var rest := Sim.initial_state(0.0, 0.0, 0.0)
	var go := {"throttle": "accelerate"}
	var end: Dictionary = Sim.simulate(rest, [go], p)[-1]
	check(absf(end["speed"] - 28.99) < 0.05 and end["x"] > 0.0 and is_zero_approx(end["y"]), "straight acceleration east")
	check(rest["speed"] == 0.0 and rest["x"] == 0.0, "preview leaves input unchanged")
	check(Sim.simulate(rest, [go], p)[-1] == end, "deterministic")
	check(is_equal_approx(Sim.simulate(rest, [go, go, go, go], p)[-1]["speed"], 70.0), "top speed")

	var back := {"throttle": "reverse"}
	end = Sim.simulate(rest, [back, back], p)[-1]
	check(is_equal_approx(end["speed"], -20.0) and end["x"] < 0.0, "reverse cap")

	var turn := {"throttle": "maintain", "steering": "left", "steering_intensity": 1.0}
	check(Sim.step(rest, turn, p)["heading"] == 0.0, "no pivot when stopped")
	var moving := rest.duplicate()
	moving["speed"] = 20.0
	check(Sim.simulate(moving, [turn], p)[-1]["y"] > 0.0, "left turn goes north")
	moving["speed"] = -10.0
	check(Sim.step(moving, turn, p)["heading"] < 0.0, "reverse steering flips")
	moving["speed"] = 10.0
	check(Sim.step(moving, {"throttle": "reverse"}, p)["speed"] > 9.0, "no reverse while moving forward")

	moving["speed"] = 70.0
	var hard := Sim.step(moving, turn, p)
	check(hard["skid"] == "moderate", "hard turn at top speed skids")
	check(hard["travel"] < hard["heading"], "travel lags heading in a skid")
	turn["steering_intensity"] = 0.67
	check(Sim.step(moving, turn, p)["skid"] == "none", "moderate turn grips")
	turn["steering_intensity"] = 1.0
	check(Sim.step(moving, turn, Sim.params(stats, 0.35))["skid"] == "spinout", "ice spinout")


## Breaks a copy of Marauder and checks that the error code appears.
func expect(code: String, mutate: Callable) -> void:
	var design: Dictionary = catalog["vehicles"]["marauder"].duplicate(true)
	mutate.call(design)
	var codes := Validator.validate(design, catalog).map(func(issue): return issue["code"])
	check(code in codes, "expected " + code)


func check(condition: bool, label: String) -> void:
	if not condition:
		failures += 1
		printerr("FAIL: " + label)
