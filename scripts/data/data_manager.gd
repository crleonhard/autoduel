extends RefCounted
## Loads catalog JSON and reports problems by file and field.

const REQUIRED := {
	"chassis": ["weight", "max_loaded_weight", "structure", "handling", "dimensions", "mount_capacity_total", "mount_capacity_by_location", "armor_limit_per_zone", "cost", "availability_tier"],
	"engines": ["weight", "power", "max_speed", "reference_acceleration", "electrical_supply", "cost", "availability_tier"],
	"tires": ["weight_adjustment", "traction_multiplier", "handling_modifier", "durability", "cost", "availability_tier"],
	"armor": ["weight_per_point", "cost_per_point"],
	"weapons": ["class", "weight", "cost", "mount_points", "power_demand", "range", "base_accuracy", "attacks_per_round", "availability_tier"],
	"equipment": ["category", "weight", "cost", "mount_points", "power_demand", "availability_tier", "effect"],
	"vehicles": ["chassis_id", "engine_id", "tire_id", "armor_id", "armor", "weapons", "equipment"],
}

var catalog: Dictionary = {}
var errors: Array[String] = []


func load_all(root: String = "res://data") -> bool:
	catalog.clear()
	errors.clear()
	for category in REQUIRED:
		catalog[category] = {}
		var folder: String = root + "/" + category
		var files := DirAccess.get_files_at(folder)
		files.sort()
		if files.is_empty():
			errors.append("%s: no data files" % folder)
		for file_name in files:
			if file_name.ends_with(".json"):
				_load_file(category, folder + "/" + file_name)
	return errors.is_empty()


func _load_file(category: String, path: String) -> void:
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) != OK:
		errors.append("%s line %d: %s" % [path, json.get_error_line(), json.get_error_message()])
		return
	var records: Array = json.data if json.data is Array else [json.data]
	for record in records:
		if not record is Dictionary:
			errors.append("%s: record is not an object" % path)
			continue
		var missing: Array = []
		for field in ["id", "version", "name"] + REQUIRED[category]:
			if not record.has(field):
				missing.append(field)
		if not missing.is_empty():
			errors.append("%s: %s is missing %s" % [path, record.get("id", "?"), ", ".join(missing)])
		elif catalog[category].has(record["id"]):
			errors.append("%s: duplicate id %s" % [path, record["id"]])
		else:
			catalog[category][record["id"]] = record
