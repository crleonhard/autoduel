extends CanvasLayer
## Vehicle building screen. Totals come from VehicleCalculator and legality from
## VehicleValidator; this screen only edits a design record.

## use_id is the car to drive next, or "" to just go back.
signal closed(use_id: String)

const Designs := preload("res://scripts/data/design_store.gd")
const Calculator := preload("res://scripts/vehicles/vehicle_calculator.gd")
const Validator := preload("res://scripts/vehicles/vehicle_validator.gd")
const Sim := preload("res://scripts/simulation/movement_simulator.gd")
const Weapons := preload("res://scripts/simulation/weapon_system.gd")
const LOCATION_NAMES := {"front": "F  front", "rear": "B  back", "left": "L  left", "right": "R  right", "turret": "T  turret", "internal": "Internal"}
const SLOT_ORDER := ["left", "front", "right", "turret", "rear", "internal"]
const ZONE_LETTERS := {"front": "F", "rear": "B", "left": "L", "right": "R"}
const PARTS := {"chassis_id": ["Chassis", "chassis"], "engine_id": ["Engine", "engines"], "tire_id": ["Tires", "tires"], "armor_id": ["Armor type", "armor"]}
## Errors that stop an item being added at all. Weight and power are only reported.
const BLOCKING := {"INVALID_MOUNT": "cannot mount here", "MOUNT_LOCATION_EXCEEDED": "no room here",
	"MOUNT_TOTAL_EXCEEDED": "no mount points left", "TOO_MANY_COPIES": "already fitted"}
const BETTER := Color(0.4, 0.9, 0.4)
const WORSE := Color(1.0, 0.4, 0.4)

var catalog: Dictionary
var built_in: Array
var folder: String = Designs.FOLDER
var saved := {}
var files := {}
## The design being edited, and how it looked when opened or last saved.
var draft: Dictionary
var clean: Dictionary
## "" for a design that has never been saved.
var source_id := ""

var design_list: OptionButton
var listed: Array = []
var name_edit: LineEdit
var part_lists := {}
var armor_boxes := {}
var armor_limit: Label
var diagram: Control
var slots: GridContainer
var stats_box: VBoxContainer
## The "+ Add" menus and their mounts, and what the pointer was last over.
var add_menus: Array = []
var hovered: Array = []
var issues_box: VBoxContainer
var message: Label
var save_button: Button
var delete_button: Button
var use_button: Button
var confirm: ConfirmationDialog
var confirmed := Callable()


func _ready() -> void:
	layer = 2
	visible = false


func open(new_catalog: Dictionary, built_in_ids: Array, current: String) -> void:
	catalog = new_catalog
	built_in = built_in_ids
	if design_list == null:
		_build()
	_read_folder()
	_edit(current if current in built_in or saved.has(current) else built_in[0])
	visible = true


func dirty() -> bool:
	return source_id == "" or draft != clean


func errors() -> Array:
	return Validator.validate(draft, catalog).filter(func(issue): return issue["severity"] == "error")


# --- Editing -----------------------------------------------------------------

func _read_folder() -> void:
	var loaded := Designs.load_all(catalog, built_in, folder)
	saved = loaded["designs"]
	files = loaded["files"]


func _design(id: String) -> Dictionary:
	return saved[id] if saved.has(id) else catalog["vehicles"][id]


func _edit(id: String) -> void:
	source_id = id
	_start(_design(id))


func _start(design: Dictionary) -> void:
	draft = design.duplicate(true)
	# Saved files hold numbers as floats; keep one type so comparisons work.
	for zone in draft["armor"]:
		draft["armor"][zone] = int(draft["armor"][zone])
	clean = draft.duplicate(true)
	message.text = ""
	name_edit.text = draft["name"]
	_refresh()


func new_design() -> void:
	source_id = ""
	var design := {"id": "new", "version": 1, "name": _free_name("New design"), "chassis_id": "chassis_standard",
		"engine_id": "engine_performance", "tire_id": "tires_standard", "armor_id": "armor_steel",
		"armor": {"front": 10, "rear": 10, "left": 10, "right": 10}, "weapons": [], "equipment": []}
	_start(design)


func copy_design() -> void:
	source_id = ""
	var design := draft.duplicate(true)
	design["name"] = _free_name(draft["name"] + " copy")
	_start(design)


func _free_name(base: String) -> String:
	var name := base
	var n := 1
	while _name_taken(name):
		n += 1
		name = "%s %d" % [base, n]
	return name


func _name_taken(name: String) -> bool:
	for id in built_in + saved.keys():
		if id != source_id and _design(id)["name"].to_lower() == name.to_lower():
			return true
	return false


## Saves the draft. A changed built-in car is saved as a new design.
func save() -> bool:
	var design := draft.duplicate(true)
	design["name"] = design["name"].strip_edges()
	var fresh: bool = source_id == "" or source_id in built_in
	if source_id in built_in and design["name"] == catalog["vehicles"][source_id]["name"]:
		design["name"] = _free_name(design["name"] + " copy")
	var problem := ""
	if design["name"] == "":
		problem = "the name is empty"
	elif _name_taken(design["name"]):
		problem = "another design already has this name"
	if problem == "":
		if fresh:
			design["id"] = Designs.id_for(design["name"], built_in + saved.keys(), folder)
		problem = Designs.save(design, catalog, folder, "" if fresh else files[source_id])
	if problem != "":
		message.text = "Not saved: " + problem
		return false
	_read_folder()
	_edit(design["id"])
	message.text = "Saved as %s" % files[source_id]
	return true


func delete_design() -> void:
	var gone: String = draft["name"]
	var problem := Designs.delete(files[source_id], folder)
	if problem != "":
		message.text = "Not deleted: " + problem
		return
	_read_folder()
	_edit(built_in[0])
	message.text = "Deleted %s" % gone


func use_in_battle() -> void:
	if dirty() and not save():
		return
	visible = false
	closed.emit(source_id)


func go_back() -> void:
	visible = false
	closed.emit("")


func add_item(group: String, catalog_id: String, location: String) -> void:
	var taken: Array = (draft["weapons"] + draft["equipment"]).map(func(item): return item["instance_id"])
	var n := 1
	while "%s%d" % [group[0], n] in taken:
		n += 1
	draft[group].append({"instance_id": "%s%d" % [group[0], n], "catalog_id": catalog_id, "mount_location": location})
	_refresh()


func remove_item(group: String, instance_id: String) -> void:
	draft[group] = draft[group].filter(func(item): return item["instance_id"] != instance_id)
	_refresh()


## Why this item cannot be added at this mount, or "".
func blocked(group: String, catalog_id: String, location: String) -> String:
	var trial := draft.duplicate(true)
	trial[group].append({"instance_id": "trial", "catalog_id": catalog_id, "mount_location": location})
	for issue in Validator.validate(trial, catalog):
		if BLOCKING.has(issue["code"]) and issue["location"] in [location, "vehicle"]:
			return BLOCKING[issue["code"]]
	return ""


## Asks before an action that would lose work.
func _ask(question: String, action: Callable) -> void:
	confirmed = action
	confirm.dialog_text = question
	confirm.popup_centered()


## A never-saved design or a changed one counts as work worth asking about.
func _unless_unsaved(action: Callable) -> void:
	if draft != clean or source_id == "":
		_ask("Discard the unsaved changes to %s?" % draft["name"], action)
	else:
		action.call()


func _unhandled_input(event: InputEvent) -> void:
	if visible and event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		_unless_unsaved(go_back)


# --- Layout ------------------------------------------------------------------

func _build() -> void:
	var background := ColorRect.new()
	background.color = Color(0.11, 0.12, 0.14)
	background.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(background)
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 24)
	background.add_child(margin)
	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 24)
	margin.add_child(columns)

	var left := _column(columns, 420)
	_label(left, "WORKSHOP", 24)
	design_list = OptionButton.new()
	design_list.item_selected.connect(func(index):
		var id: String = listed[index]
		design_list.select(listed.find(source_id))
		_unless_unsaved(_edit.bind(id)))
	left.add_child(design_list)
	var row := _row(left)
	_button(row, "New", func(): _unless_unsaved(new_design))
	_button(row, "Copy", func(): _unless_unsaved(copy_design))
	save_button = _button(row, "Save", save)
	delete_button = _button(row, "Delete", func(): _ask("Delete %s? Its file is removed." % draft["name"], delete_design))
	_label(left, "Name")
	name_edit = LineEdit.new()
	name_edit.max_length = 40
	name_edit.text_changed.connect(func(text):
		draft["name"] = text
		_refresh())
	left.add_child(name_edit)
	for field in PARTS:
		_label(left, PARTS[field][0])
		var list := OptionButton.new()
		var records: Dictionary = catalog[PARTS[field][1]]
		for id in records:
			list.add_item(_part_text(field, records[id]))
			list.set_item_metadata(list.item_count - 1, id)
		list.item_selected.connect(func(index):
			draft[field] = list.get_item_metadata(index)
			_refresh())
		left.add_child(list)
		part_lists[field] = list
	armor_limit = _label(left, "Armor")
	var armor_grid := GridContainer.new()
	armor_grid.columns = 4
	left.add_child(armor_grid)
	for zone in Validator.ZONES:
		_label(armor_grid, ZONE_LETTERS[zone])
		var box := SpinBox.new()
		box.max_value = 999
		box.custom_minimum_size.x = 150
		box.value_changed.connect(func(value):
			draft["armor"][zone] = int(value)
			_refresh())
		armor_grid.add_child(box)
		armor_boxes[zone] = box

	var middle := _column(columns, 0)
	middle.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	diagram = Control.new()
	diagram.custom_minimum_size.y = 400
	diagram.size_flags_vertical = Control.SIZE_EXPAND_FILL
	diagram.clip_contents = true
	diagram.draw.connect(_draw_diagram)
	middle.add_child(diagram)
	slots = GridContainer.new()
	slots.columns = 3
	slots.add_theme_constant_override("h_separation", 8)
	slots.add_theme_constant_override("v_separation", 8)
	middle.add_child(slots)

	var right := _column(columns, 420)
	stats_box = VBoxContainer.new()
	stats_box.add_theme_constant_override("separation", 2)
	right.add_child(stats_box)
	issues_box = VBoxContainer.new()
	right.add_child(issues_box)
	var filler := Control.new()
	filler.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right.add_child(filler)
	message = _label(right, "")
	message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	use_button = _button(right, "", use_in_battle)
	_button(right, "Back (Esc)", func(): _unless_unsaved(go_back))

	confirm = ConfirmationDialog.new()
	confirm.confirmed.connect(func(): confirmed.call())
	add_child(confirm)


func _column(parent: Control, width: int) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.custom_minimum_size.x = width
	box.add_theme_constant_override("separation", 6)
	parent.add_child(box)
	return box


func _row(parent: Control) -> HBoxContainer:
	var row := HBoxContainer.new()
	parent.add_child(row)
	return row


func _label(parent: Control, text: String, size: int = 14) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	parent.add_child(label)
	return label


func _button(parent: Control, text: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.pressed.connect(action)
	parent.add_child(button)
	return button


func _part_text(field: String, record: Dictionary) -> String:
	match field:
		"chassis_id":
			return "%s  (weight %d, max %d, $%d)" % [record["name"], record["weight"], record["max_loaded_weight"], record["cost"]]
		"engine_id":
			return "%s  (weight %d, $%d)" % [record["name"], record["weight"], record["cost"]]
		"tire_id":
			return "%s  (weight %d, $%d)" % [record["name"], record["weight_adjustment"], record["cost"]]
	return "%s  (per point: weight %s, $%d)" % [record["name"], str(record["weight_per_point"]), record["cost_per_point"]]


func _item_details(group: String, record: Dictionary) -> String:
	var text := "Weight %d, $%d, mount points %d" % [record["weight"], record["cost"], record["mount_points"]]
	if group == "weapons":
		text += "\nDamage %d, penetration %d, range %d\nAccuracy %d%%, attacks per round %d, ammo %d" % [record["damage"], record["penetration"],
			record["range"], roundi(record["base_accuracy"] * 100), record["attacks_per_round"], record["ammo_capacity"]]
	return text


# --- Totals and hover preview ------------------------------------------------

## The numbers in the upper-right panel, rounded as they are shown.
func _figures(design: Dictionary) -> Dictionary:
	var chassis: Dictionary = catalog["chassis"][design["chassis_id"]]
	var stats := Calculator.calculate(design, catalog)
	# The same conversion the battle uses, so speeds match the car panels.
	var move := Sim.params(stats)
	var armor_total := 0
	for zone in design["armor"]:
		armor_total += int(design["armor"][zone])
	return {"weight": roundi(stats["weight"]), "max_weight": roundi(chassis["max_loaded_weight"]),
		"load": roundi(stats["weight_utilization"] * 100), "cost": roundi(stats["cost"]),
		"speed": roundi(move["max_speed"]), "accel": snappedf(move["accel"], 0.1),
		"handling": snappedf(stats["handling"], 0.1), "traction": snappedf(stats["traction"], 0.01),
		"structure": roundi(stats["structure"]), "armor": armor_total,
		"mounts": int(stats["mounts_used"]), "mount_total": int(chassis["mount_capacity_total"]),
		"power": roundi(stats["power_demand"]), "supply": roundi(stats["power_supply"])}


## The draft as it would be with this part fitted or this item added.
func preview(key: String, catalog_id: String, location: String = "") -> Dictionary:
	var trial := draft.duplicate(true)
	if key in PARTS:
		trial[key] = catalog_id
	else:
		trial[key].append({"instance_id": "trial", "catalog_id": catalog_id, "mount_location": location})
	return trial


## One row per figure. With a trial design, each figure that would change is
## followed by the difference, green if it is better and red if it is worse.
func _show_figures(trial: Dictionary) -> void:
	var now := _figures(draft)
	var then := now if trial.is_empty() else _figures(trial)
	for child in stats_box.get_children():
		stats_box.remove_child(child)
		child.queue_free()
	# Each entry: text, then [figure, higher is better, format, prefix] per modifier.
	var lines := [
		["Weight  %d / %d  (%d%%)" % [now["weight"], now["max_weight"], now["load"]],
			["weight", false, "%+d", ""], ["max_weight", true, "%+d", "max "]],
		["Cost  $%d" % now["cost"], ["cost", false, "%+d", ""]],
		["Top speed  %d" % now["speed"], ["speed", true, "%+d", ""]],
		["Acceleration  %.1f" % now["accel"], ["accel", true, "%+.1f", ""]],
		["Handling  %.1f" % now["handling"], ["handling", true, "%+.1f", ""]],
		["Traction  %.2f" % now["traction"], ["traction", true, "%+.2f", ""]],
		["Structure  %d" % now["structure"], ["structure", true, "%+d", ""]],
		["Armor points  %d" % now["armor"], ["armor", true, "%+d", ""]],
		["Mount points  %d / %d" % [now["mounts"], now["mount_total"]],
			["mounts", false, "%+d", "used "], ["mount_total", true, "%+d", "max "]],
		["Power  %d / %d" % [now["power"], now["supply"]],
			["power", false, "%+d", "used "], ["supply", true, "%+d", "max "]],
	]
	for line in lines:
		var row := _row(stats_box)
		row.add_theme_constant_override("separation", 10)
		_label(row, line[0], 16)
		for entry in line.slice(1):
			var change: float = then[entry[0]] - now[entry[0]]
			if is_zero_approx(change):
				continue
			var label := _label(row, entry[3] + entry[2] % change, 16)
			var better: bool = (change > 0) == entry[1]
			label.add_theme_color_override("font_color", BETTER if better else WORSE)


## The part under the pointer in an open list, as [key, catalog id, location].
func _pointed_at() -> Array:
	for field in part_lists:
		var menu: PopupMenu = part_lists[field].get_popup()
		var index := menu.get_focused_item() if menu.visible else -1
		if index >= 0:
			return [field, part_lists[field].get_item_metadata(index), ""]
	for entry in add_menus:
		var menu: PopupMenu = entry[0]
		var index := menu.get_focused_item() if menu.visible else -1
		if index >= 0 and not menu.is_item_disabled(index):
			var choice: Array = menu.get_item_metadata(index)
			return [choice[0], choice[1], entry[1]]
	return []


# Menus have no signal for the pointer moving over an item, so look each frame.
func _process(_delta: float) -> void:
	if not visible:
		return
	var at := _pointed_at()
	if at != hovered:
		hovered = at
		_show_figures({} if at.is_empty() else preview(at[0], at[1], at[2]))


# --- Display -----------------------------------------------------------------

func _refresh() -> void:
	listed = built_in + saved.keys()
	design_list.clear()
	for id in listed:
		design_list.add_item(_design(id)["name"] + ("  (built-in)" if id in built_in else ""))
	# A never-saved design is not in the list yet.
	design_list.select(listed.find(source_id))
	if source_id == "":
		design_list.text = "(not saved yet)"
	for field in part_lists:
		var list: OptionButton = part_lists[field]
		for i in list.item_count:
			if list.get_item_metadata(i) == draft[field]:
				list.select(i)
	var chassis: Dictionary = catalog["chassis"][draft["chassis_id"]]
	armor_limit.text = "Armor points (limit %d per facing)" % chassis["armor_limit_per_zone"]
	for zone in armor_boxes:
		armor_boxes[zone].set_value_no_signal(draft["armor"][zone])
	_refresh_slots(chassis)
	_refresh_totals(chassis)
	diagram.queue_redraw()


func _refresh_slots(chassis: Dictionary) -> void:
	for child in slots.get_children():
		slots.remove_child(child)
		child.queue_free()
	add_menus.clear()
	var used: Dictionary = Calculator.calculate(draft, catalog)["mounts_by_location"]
	for location in SLOT_ORDER:
		var panel := PanelContainer.new()
		panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		panel.custom_minimum_size.y = 150
		slots.add_child(panel)
		var box := VBoxContainer.new()
		panel.add_child(box)
		_label(box, "%s    %d / %d" % [LOCATION_NAMES[location], used.get(location, 0), chassis["mount_capacity_by_location"][location]], 15)
		for group in ["weapons", "equipment"]:
			for item in draft[group]:
				if item["mount_location"] != location:
					continue
				var record: Dictionary = catalog[group][item["catalog_id"]]
				var row := _row(box)
				var name := _label(row, record["name"])
				name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				name.mouse_filter = Control.MOUSE_FILTER_STOP
				name.tooltip_text = _item_details(group, record)
				var remove := _button(row, "Remove", remove_item.bind(group, item["instance_id"]))
				remove.size_flags_horizontal = Control.SIZE_SHRINK_END
		var add := MenuButton.new()
		add.text = "+ Add"
		add.flat = false
		box.add_child(add)
		var menu := add.get_popup()
		add_menus.append([menu, location])
		var choices: Array = []
		for group in ["weapons", "equipment"]:
			for id in catalog[group]:
				var record: Dictionary = catalog[group][id]
				var reason := blocked(group, id, location)
				# Items that never fit this kind of mount are left out.
				if reason == BLOCKING["INVALID_MOUNT"]:
					continue
				menu.add_item("%s  (weight %d, points %d, $%d)%s" % [record["name"], record["weight"], record["mount_points"], record["cost"],
					"" if reason == "" else "  - " + reason], choices.size())
				menu.set_item_disabled(choices.size(), reason != "")
				menu.set_item_tooltip(choices.size(), _item_details(group, record))
				menu.set_item_metadata(choices.size(), [group, id])
				choices.append([group, id])
		# Deferred, because adding an item rebuilds this menu.
		menu.id_pressed.connect(func(index): add_item.call_deferred(choices[index][0], choices[index][1], location))


func _refresh_totals(chassis: Dictionary) -> void:
	hovered = []
	_show_figures({})
	for child in issues_box.get_children():
		issues_box.remove_child(child)
		child.queue_free()
	var issues := Validator.validate(draft, catalog)
	if issues.is_empty():
		_issue("Design is legal", Color.PALE_GREEN)
	for issue in issues:
		var bad: bool = issue["severity"] == "error"
		# The player reads "back" for the rear facing.
		_issue("%s: %s" % ["Error" if bad else "Warning", issue["message"].replace("rear", "back")], Color.SALMON if bad else Color.KHAKI)
	var illegal := not errors().is_empty()
	var built: bool = source_id in built_in
	save_button.text = "Save as copy" if built else "Save"
	save_button.disabled = illegal or not dirty()
	delete_button.disabled = built or source_id == ""
	use_button.text = "Save and use in battle" if dirty() else "Use in battle"
	use_button.disabled = illegal


func _issue(text: String, color: Color) -> void:
	var label := _label(issues_box, text)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_color_override("font_color", color)


## The car from above, nose up, with each weapon's firing arc out to its range.
func _draw_diagram() -> void:
	var chassis: Dictionary = catalog["chassis"][draft["chassis_id"]]
	var middle := diagram.size / 2.0
	var longest := 1.0
	for id in catalog["weapons"]:
		longest = maxf(longest, catalog["weapons"][id]["range"])
	var reach: float = minf(diagram.size.x, diagram.size.y) / 2.0 - 8.0
	var font := ThemeDB.fallback_font
	for item in draft["weapons"]:
		var radius: float = catalog["weapons"][item["catalog_id"]]["range"] / longest * reach
		var location: String = item["mount_location"]
		if location == "turret":
			diagram.draw_arc(middle, radius, 0.0, TAU, 72, Color.MAGENTA, 1.0)
		elif Weapons.MOUNT_ANGLE.has(location):
			# Screen angles run clockwise from the right, so the nose is -90 degrees.
			var aim: float = -PI / 2.0 - Weapons.MOUNT_ANGLE[location]
			var points := PackedVector2Array([middle])
			for i in 25:
				points.append(middle + Vector2.from_angle(aim - PI / 4.0 + PI / 2.0 * i / 24.0) * radius)
			diagram.draw_colored_polygon(points, Color(Color.CYAN, 0.08))
			points.append(middle)
			diagram.draw_polyline(points, Color(Color.CYAN, 0.6), 1.0)
	var size := Vector2(chassis["dimensions"]["width"], chassis["dimensions"]["length"]) * 14.0
	var body := Rect2(middle - size / 2.0, size)
	diagram.draw_rect(body, Color(0.25, 0.27, 0.3))
	diagram.draw_rect(body, Color.WHITE, false, 2.0)
	var places := {"front": Vector2(0, -1), "rear": Vector2(0, 1), "left": Vector2(-1, 0), "right": Vector2(1, 0)}
	for zone in places:
		var at: Vector2 = middle + places[zone] * (size / 2.0 + Vector2(16, 14))
		diagram.draw_string(font, at + Vector2(-14, 5), "%s %d" % [ZONE_LETTERS[zone], draft["armor"][zone]], HORIZONTAL_ALIGNMENT_CENTER, 28, 13)
	diagram.draw_string(font, Vector2(8, 16), "Firing arcs (nose up). Turret range is the magenta circle.", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color.GRAY)
