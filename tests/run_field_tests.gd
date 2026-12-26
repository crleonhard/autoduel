extends SceneTree
## Deployment, destructible obstacles and smoke.
## godot --headless --path . -s tests/run_field_tests.gd

const DataManager := preload("res://scripts/data/data_manager.gd")
const Battle := preload("res://scripts/simulation/battle_simulator.gd")
const Weapons := preload("res://scripts/simulation/weapon_system.gd")

var failures := 0
var data := DataManager.new()


func _init() -> void:
	check(data.load_all(), "data loads")
	_deployment()
	_obstacles()
	_smoke()
	print("Field tests: %s" % ("all passed" if failures == 0 else "%d FAILED" % failures))
	quit(1 if failures > 0 else 0)


func check(ok: bool, what: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: " + what)


func _world() -> Dictionary:
	var world := Battle.new_world(1200.0)
	Battle.add_vehicle(world, "player", data.catalog["vehicles"]["wasp"], data.catalog, 200.0, 600.0, 0.0)
	Battle.add_vehicle(world, "target", data.catalog["vehicles"]["marauder"], data.catalog, 400.0, 600.0, PI)
	return world


func _deployment() -> void:
	var world := _world()
	var field := Battle.field()
	Battle.load_field(world, field)
	var zone: Array = field["zones"]["player"]
	check(Battle.deployment_error(world, "player", Vector2(200, 600), 0.0, zone, 5.0) == "", "open ground is legal")
	check(Battle.deployment_error(world, "player", Vector2(900, 600), 0.0, zone, 5.0) != "", "outside the zone is illegal")
	Battle.add_rect(world, 206.0, 590.0, 10.0, 20.0)
	check(Battle.deployment_error(world, "player", Vector2(200, 600), 0.0, zone, 5.0) != "", "no clearance is illegal")
	Battle.deploy_random(world, "target", PI, field["zones"]["target"], 5.0)
	var state: Dictionary = world["vehicles"]["target"]["state"]
	check(state["speed"] == 0.0 and Battle.deployment_error(world, "target", Vector2(state["x"], state["y"]), PI, field["zones"]["target"], 5.0) == "", "random spot is legal and at rest")


func _obstacles() -> void:
	var world := _world()
	Battle.add_destructible(world, {"name": "Barricade", "integrity": 15}, 260.0, 580.0, 10.0, 40.0)
	var n: int = world["obstacles"].size() - 1
	var events: Array = []
	Weapons.damage_obstacle(world, n, 10.0, events)
	check(world["destructibles"][n]["integrity"] == 5.0 and events.is_empty(), "damage lowers integrity")
	check(not Weapons.clear_line(world, Vector2(200, 600), Vector2(400, 600)), "standing barricade blocks sight")
	Weapons.damage_obstacle(world, n, 10.0, events)
	check(events.size() == 1 and world["obstacles"][n].is_empty(), "destroyed barricade is removed")
	check(Weapons.clear_line(world, Vector2(200, 600), Vector2(400, 600)), "rubble does not block sight")

	# A fast crash breaks a barricade.
	world = _world()
	Battle.add_destructible(world, {"name": "Barricade", "integrity": 15}, 260.0, 580.0, 10.0, 40.0)
	world["vehicles"]["player"]["state"]["x"] = 250.0
	world["vehicles"]["player"]["state"]["speed"] = 60.0
	var broke := false
	for i in 30:
		for e in Battle.step(world, {}):
			broke = broke or e["kind"] == "obstacle_destroyed"
	check(broke, "crash destroys a barricade")

	# A rocket that strikes a barricade destroys it.
	world = _world()
	Battle.add_destructible(world, {"name": "Barricade", "integrity": 15}, 260.0, 580.0, 10.0, 40.0)
	world["projectiles"].append({"owner": "player", "pos": Vector2(230, 600), "direction": Vector2.RIGHT, "remaining": 100.0, "damage": 24, "penetration": 20})
	var events_2: Array = []
	for i in 5:
		Weapons.advance(world, events_2)
	check(world["destructibles"].values()[0]["integrity"] == 0.0, "rocket destroys a barricade")


func _smoke() -> void:
	var world := _world()
	var shooter: Dictionary = world["vehicles"]["target"]
	var target: Dictionary = world["vehicles"]["player"]
	var status := Battle.status(shooter, world["tuning"])
	var clear := Weapons.hit_chance(world, shooter, target, shooter["items"][0], status)
	world["weapons_live"] = true
	var held := {"w1": "hold", "w2": "hold"}
	var orders := {"player": {"smoke": {"e1": true}, "weapons": held}, "target": {"weapons": held}}
	var dropped := 0
	for i in 60:
		for e in Battle.step(world, orders):
			dropped += 1 if e["kind"] == "smoke" else 0
	check(dropped == 1 and world["smoke"].size() == 1, "one cloud per order")
	check(target["items"][2]["ammo"] == 2, "a use is spent")
	check(is_equal_approx(Weapons.hit_chance(world, shooter, target, shooter["items"][0], status), clear - 0.20), "smoke costs 20 points")
	for i in 61:
		Battle.step(world, {"player": {"weapons": held}, "target": {"weapons": held}})
	check(world["smoke"].is_empty(), "smoke lasts two rounds")
