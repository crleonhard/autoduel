extends RefCounted
## Saves and loads the player's own vehicle designs, one JSON file each.
## Legality comes from VehicleValidator; this adds only file and type checks.

const Validator := preload("res://scripts/vehicles/vehicle_validator.gd")
const FOLDER := "user://designs"


## Writes the design to <folder>/<id>.json. Returns "" or what went wrong.
static func save(design: Dictionary, catalog: Dictionary, folder: String = FOLDER) -> String:
	var problem := check(design, catalog)
	if problem != "":
		return problem
	DirAccess.make_dir_recursive_absolute(folder)
	var file := FileAccess.open("%s/%s.json" % [folder, design["id"]], FileAccess.WRITE)
	if file == null:
		return "cannot write (%s)" % error_string(FileAccess.get_open_error())
	file.store_string(JSON.stringify(design, "  "))
	return ""


## A copy under an unused ID and a matching name, ready to edit.
static func copy_of(design: Dictionary, taken: Array, folder: String = FOLDER) -> Dictionary:
	var copy := design.duplicate(true)
	var n := 1
	var id: String = design["id"] + "_copy"
	while id in taken or FileAccess.file_exists("%s/%s.json" % [folder, id]):
		n += 1
		id = "%s_copy_%d" % [design["id"], n]
	copy["id"] = id
	copy["name"] = "%s copy%s" % [design["name"], "" if n == 1 else " %d" % n]
	return copy


## Reads every design in the folder. A bad file is reported and skipped.
## IDs in taken (the built-in cars) cannot be replaced.
static func load_all(catalog: Dictionary, taken: Array, folder: String = FOLDER) -> Dictionary:
	var designs := {}
	var errors: Array[String] = []
	var files := DirAccess.get_files_at(folder) if DirAccess.dir_exists_absolute(folder) else PackedStringArray()
	files.sort()
	for file_name in files:
		if not file_name.ends_with(".json"):
			continue
		var json := JSON.new()
		var problem := ""
		if json.parse(FileAccess.get_file_as_string(folder + "/" + file_name)) != OK:
			problem = "line %d: %s" % [json.get_error_line(), json.get_error_message()]
		elif not json.data is Dictionary:
			problem = "not a design"
		else:
			problem = check(json.data, catalog)
			if problem == "" and (json.data["id"] in taken or designs.has(json.data["id"])):
				problem = "ID '%s' is already used" % json.data["id"]
		if problem == "":
			designs[json.data["id"]] = json.data
		else:
			errors.append("%s: %s" % [file_name, problem])
	return {"designs": designs, "errors": errors}


## "" when the design can be used. Types are checked first, because the
## validator and calculator expect them.
static func check(design: Dictionary, catalog: Dictionary) -> String:
	var id: Variant = design.get("id")
	if not id is String or RegEx.create_from_string("^[a-z0-9_]+$").search(id) == null:
		return "id must use only a-z, 0-9 and _"
	if not design.get("name") is String or design["name"].is_empty():
		return "name is missing"
	if not (design.get("version") is float or design.get("version") is int):
		return "version must be a number"
	if not design.get("armor") is Dictionary:
		return "armor is missing"
	for zone in design["armor"]:
		var points: Variant = design["armor"][zone]
		if not zone in Validator.ZONES or not (points is float or points is int):
			return "armor '%s' is not a valid zone and number" % zone
	for group in ["weapons", "equipment"]:
		if not design.get(group) is Array:
			return "%s must be a list" % group
		for item in design[group]:
			if not item is Dictionary:
				return "%s has an entry that is not an item" % group
			for field in ["instance_id", "catalog_id", "mount_location"]:
				if not item.get(field) is String:
					return "%s item is missing %s" % [group, field]
	for issue in Validator.validate(design, catalog):
		if issue["severity"] == "error":
			return issue["message"]
	return ""
