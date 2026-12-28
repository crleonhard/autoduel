extends SceneTree
## Run: godot --headless --path . -s tests/run_tests.gd

const DataManager := preload("res://scripts/data/data_manager.gd")
const Calculator := preload("res://scripts/vehicles/vehicle_calculator.gd")
const Validator := preload("res://scripts/vehicles/vehicle_validator.gd")
const Designs := preload("res://scripts/data/design_store.gd")
const Battle := preload("res://scripts/simulation/battle_simulator.gd")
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
		_run_designs()
		_run_limits()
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


func _run_designs() -> void:
	var data := DataManager.new()
	data.load_all()
	var cars: Dictionary = data.catalog["vehicles"]
	var folder := "user://test_designs"
	_clear(folder)
	check(Designs.load_all(data.catalog, cars.keys(), folder)["designs"].is_empty(), "no folder, no designs")
	for id in cars:
		var copy := Designs.copy_of(cars[id], cars.keys(), folder)
		check(Designs.save(copy, data.catalog, folder) == "", id + " copy saves")
		var back: Dictionary = Designs.load_all(data.catalog, cars.keys(), folder)["designs"]
		check(back.get(copy["id"]) == JSON.parse_string(JSON.stringify(copy)), id + " copy loads unchanged")
	check(Designs.copy_of(cars["wasp"], cars.keys(), folder)["id"] == "wasp_copy_2", "second copy gets a new ID")

	var bad: Dictionary = cars["wasp"].duplicate(true)
	bad["armor"]["front"] = 999
	check(Designs.save(bad, data.catalog, folder) != "", "illegal design is not saved")
	bad["armor"]["front"] = "lots"
	check(Designs.check(bad, data.catalog) != "", "wrong type is reported")
	_write(folder + "/broken.json", "{ not json")
	_write(folder + "/clash.json", JSON.stringify(cars["wasp"]))
	var result := Designs.load_all(data.catalog, cars.keys(), folder)
	check(result["errors"].size() == 2 and result["designs"].size() == cars.size(), "bad files skipped: %s" % str(result["errors"]))
	_clear(folder)


## The workshop rules: one targeting computer, and damage to every mount.
func _run_limits() -> void:
	var data := DataManager.new()
	data.load_all()
	var two: Dictionary = data.catalog["vehicles"]["marauder"].duplicate(true)
	two["equipment"].append({"instance_id": "e2", "catalog_id": "equipment_targeting_computer", "mount_location": "internal"})
	var codes := Validator.validate(two, data.catalog).map(func(issue): return issue["code"])
	check("TOO_MANY_COPIES" in codes, "one targeting computer per car")

	var design: Dictionary = data.catalog["vehicles"]["marauder"].duplicate(true)
	design["weapons"] = [{"instance_id": "w1", "catalog_id": "weapon_light_machine_gun", "mount_location": "left"},
		{"instance_id": "w2", "catalog_id": "weapon_light_machine_gun", "mount_location": "right"}]
	design["equipment"] = [{"instance_id": "e1", "catalog_id": "equipment_smoke_dispenser", "mount_location": "front"}]
	var world := Battle.new_world(1200.0)
	var car := Battle.add_vehicle(world, "a", design, data.catalog, 100.0, 100.0, 0.0)
	for case in [[9.0, "ok"], [10.0, "damaged"], [20.0, "destroyed"]]:
		car["zone_damage"] = {"front": case[0], "rear": 0.0, "left": case[0], "right": 0.0}
		var items: Dictionary = Battle.status(car, world["tuning"])["items"]
		check(items["w1"] == case[1] and items["e1"] == case[1] and items["w2"] == "ok", "side and front damage at %d" % case[0])


func _write(path: String, text: String) -> void:
	FileAccess.open(path, FileAccess.WRITE).store_string(text)


func _clear(folder: String) -> void:
	if DirAccess.dir_exists_absolute(folder):
		for file_name in DirAccess.get_files_at(folder):
			DirAccess.remove_absolute(folder + "/" + file_name)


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
