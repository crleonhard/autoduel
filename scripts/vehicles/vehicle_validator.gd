extends RefCounted
## The only source of design legality. Reports every problem in one pass.

const Calculator := preload("res://scripts/vehicles/vehicle_calculator.gd")
const ZONES := ["front", "rear", "left", "right"]
const LOCATIONS := ["front", "rear", "left", "right", "turret", "internal"]


static func validate(design: Dictionary, catalog: Dictionary) -> Array[Dictionary]:
	var issues: Array[Dictionary] = []
	var refs := {"chassis_id": "chassis", "engine_id": "engines", "tire_id": "tires", "armor_id": "armor"}
	for field in refs:
		if str(design.get(field, "")).is_empty():
			_add(issues, "MISSING_COMPONENT", field, "%s is required" % field)
		elif not catalog[refs[field]].has(design[field]):
			_add(issues, "INVALID_REFERENCE", field, "Unknown ID %s" % design[field])

	var chassis: Dictionary = catalog["chassis"].get(design.get("chassis_id"), {})
	var armor: Dictionary = design.get("armor", {})
	for zone in ZONES:
		if not armor.has(zone) or armor[zone] < 0:
			_add(issues, "ARMOR_INVALID", zone, "%s armor must be zero or more" % zone)
		elif not chassis.is_empty() and armor[zone] > chassis["armor_limit_per_zone"]:
			_add(issues, "ARMOR_LIMIT_EXCEEDED", zone, "%s armor exceeds %d" % [zone, chassis["armor_limit_per_zone"]])

	var seen: Dictionary = {}
	var copies: Dictionary = {}
	for group in ["weapons", "equipment"]:
		for item in design.get(group, []):
			var id: String = item.get("instance_id", "")
			var location: String = item.get("mount_location", "")
			if id.is_empty() or seen.has(id):
				_add(issues, "DUPLICATE_INSTANCE_ID", location, "Instance ID '%s' is empty or repeated" % id)
			seen[id] = true
			var record: Dictionary = catalog[group].get(item.get("catalog_id"), {})
			if record.is_empty():
				_add(issues, "INVALID_REFERENCE", location, "Unknown ID %s" % item.get("catalog_id"))
				continue
			var catalog_id: String = item["catalog_id"]
			copies[catalog_id] = copies.get(catalog_id, 0) + 1
			if copies[catalog_id] > record.get("max_per_vehicle", INF):
				_add(issues, "TOO_MANY_COPIES", location, "Only %d %s per car" % [record["max_per_vehicle"], record["name"]])
			var allowed: Array = record.get("allowed_locations", LOCATIONS)
			# Internal mounts have no direct-fire arc.
			if not location in LOCATIONS or not location in allowed or (group == "weapons" and location == "internal"):
				_add(issues, "INVALID_MOUNT", location, "%s cannot be mounted at '%s'" % [record["name"], location])

	if design.get("weapons", []).is_empty():
		_add(issues, "NO_WEAPONS", "vehicle", "The car has no weapons", "warning")

	var stats := Calculator.calculate(design, catalog)
	if not chassis.is_empty():
		if stats["weight"] > chassis["max_loaded_weight"]:
			_add(issues, "OVERWEIGHT", "vehicle", "Weight %.1f exceeds %.1f" % [stats["weight"], chassis["max_loaded_weight"]])
		elif stats["weight_utilization"] > 0.90:
			_add(issues, "HIGH_WEIGHT", "vehicle", "Weight is above 90% of maximum", "warning")
		if stats["mounts_used"] > chassis["mount_capacity_total"]:
			_add(issues, "MOUNT_TOTAL_EXCEEDED", "vehicle", "Too many mount points in total")
		var limits: Dictionary = chassis["mount_capacity_by_location"]
		for location in stats["mounts_by_location"]:
			if limits.has(location) and stats["mounts_by_location"][location] > limits[location]:
				_add(issues, "MOUNT_LOCATION_EXCEEDED", location, "Too many mount points at %s" % location)
	if stats["power_demand"] > stats["power_supply"]:
		_add(issues, "POWER_INSUFFICIENT", "vehicle", "Electrical demand exceeds supply")
	return issues


static func _add(issues: Array[Dictionary], code: String, location: String, message: String, severity: String = "error") -> void:
	issues.append({"code": code, "severity": severity, "location": location, "message": message})
