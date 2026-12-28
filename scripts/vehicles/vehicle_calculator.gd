extends RefCounted
## The only source of derived vehicle statistics. Unknown IDs count as zero;
## VehicleValidator reports them.


static func calculate(design: Dictionary, catalog: Dictionary) -> Dictionary:
	var chassis: Dictionary = catalog["chassis"].get(design.get("chassis_id"), {})
	var engine: Dictionary = catalog["engines"].get(design.get("engine_id"), {})
	var tire: Dictionary = catalog["tires"].get(design.get("tire_id"), {})
	var material: Dictionary = catalog["armor"].get(design.get("armor_id"), {})

	var weight: float = chassis.get("weight", 0.0) + engine.get("weight", 0.0) + tire.get("weight_adjustment", 0.0)
	var cost: float = chassis.get("cost", 0.0) + engine.get("cost", 0.0) + tire.get("cost", 0.0)
	var armor: Dictionary = design.get("armor", {})
	for zone in armor:
		weight += armor[zone] * material.get("weight_per_point", 0.0)
		cost += armor[zone] * material.get("cost_per_point", 0.0)

	var power_demand := 0.0
	var mounts_used := 0
	var mounts_by_location: Dictionary = {}
	for group in ["weapons", "equipment"]:
		for item in design.get(group, []):
			var record: Dictionary = catalog[group].get(item.get("catalog_id"), {})
			weight += record.get("weight", 0.0)
			cost += record.get("cost", 0.0)
			power_demand += record.get("power_demand", 0.0)
			var points := int(record.get("mount_points", 0))
			var location: String = item.get("mount_location", "")
			mounts_used += points
			mounts_by_location[location] = mounts_by_location.get(location, 0) + points

	# The assembly that rotates a turret, counted once however many guns it holds.
	if mounts_by_location.has("turret"):
		weight += chassis.get("turret_weight", 0.0)

	var max_weight: float = chassis.get("max_loaded_weight", 0.0)
	var utilization: float = weight / max_weight if max_weight > 0.0 else 0.0
	var handling_penalty := 1.0
	var acceleration_penalty := 1.0
	if utilization > 0.90:
		handling_penalty = 0.85
		acceleration_penalty = 0.85
	elif utilization > 0.75:
		handling_penalty = 0.95

	return {
		"weight": weight,
		"weight_utilization": utilization,
		"cost": cost,
		"power_to_weight": engine.get("power", 0.0) / weight if weight > 0.0 else 0.0,
		"max_speed": engine.get("max_speed", 0.0),
		"acceleration": engine.get("reference_acceleration", 0.0) * acceleration_penalty,
		"handling": chassis.get("handling", 0.0) * tire.get("handling_modifier", 1.0) * handling_penalty,
		"traction": tire.get("traction_multiplier", 1.0),
		"structure": chassis.get("structure", 0.0),
		"armor": armor.duplicate(),
		"mounts_used": mounts_used,
		"mounts_by_location": mounts_by_location,
		"power_demand": power_demand,
		"power_supply": engine.get("electrical_supply", 0.0),
	}
