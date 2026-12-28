extends CanvasLayer
## On-screen panels. Shows what it is given and holds no rules.

const LOG_LINES := 12
## Where an item is mounted, as the player reads it. Internal items show nothing.
const MOUNTS := {"front": "F", "rear": "B", "left": "L", "right": "R", "turret": "T"}

var you: Dictionary
var enemy: Dictionary
var header: Label
var orders: Label
var combat_log: Label
var results: Label
var plan: Label
var log_lines: Array = []
var log_top := 0


func _ready() -> void:
	you = _car_panel(Control.PRESET_TOP_LEFT)
	enemy = _car_panel(Control.PRESET_TOP_RIGHT)
	header = _panel(Control.PRESET_CENTER_TOP)[1]
	orders = _panel(Control.PRESET_BOTTOM_LEFT)[1]
	combat_log = _panel(Control.PRESET_BOTTOM_RIGHT)[1]
	# A fixed width keeps the panel under the pointer while it scrolls.
	combat_log.custom_minimum_size.x = 300
	var log_panel: Control = combat_log.get_parent().get_parent()
	log_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	log_panel.gui_input.connect(_on_log_input)
	results = _panel(Control.PRESET_CENTER)[1]
	results.add_theme_font_size_override("font_size", 18)
	show_results("")
	# Testing aid: under the opponent's panel, at the middle of the right edge.
	plan = _panel(Control.PRESET_CENTER_RIGHT)[1]
	show_plan("")


func _panel(preset: int) -> Array:
	var panel := PanelContainer.new()
	add_child(panel)
	panel.set_anchors_and_offsets_preset(preset, Control.PRESET_MODE_MINSIZE, 8)
	# Grow away from the anchored edge as the text gets longer.
	var grow := [Control.GROW_DIRECTION_END, Control.GROW_DIRECTION_BOTH, Control.GROW_DIRECTION_BEGIN]
	panel.grow_horizontal = grow[int(round(panel.anchor_left * 2))]
	panel.grow_vertical = grow[int(round(panel.anchor_top * 2))]
	var box := VBoxContainer.new()
	panel.add_child(box)
	var label := Label.new()
	label.add_theme_font_size_override("font_size", 13)
	box.add_child(label)
	return [box, label]


func _car_panel(preset: int) -> Dictionary:
	var parts := _panel(preset)
	var bar := ProgressBar.new()
	bar.custom_minimum_size = Vector2(230, 14)
	bar.show_percentage = false
	parts[0].add_child(bar)
	var detail := Label.new()
	detail.add_theme_font_size_override("font_size", 13)
	parts[0].add_child(detail)
	return {"title": parts[1], "bar": bar, "detail": detail}


func show_car(panel: Dictionary, title: String, vehicle: Dictionary, status: Dictionary) -> void:
	var state := ""
	for flag in ["destroyed", "eliminated", "disabled"]:
		if status[flag]:
			state = "  " + flag.to_upper()
			break
	var speed: float = vehicle["state"]["speed"]
	panel["title"].text = "%s%s\nStructure %d / %d\nSpeed %d%s" % [title, state, vehicle["structure"], vehicle["max_structure"],
		roundi(absf(speed)), " (reversing)" if roundi(speed) < 0 else ""]
	panel["bar"].max_value = vehicle["max_structure"]
	panel["bar"].value = vehicle["structure"]
	panel["bar"].modulate = Color.RED.lerp(Color.GREEN, vehicle["structure"] / float(vehicle["max_structure"]))
	var armor: Dictionary = vehicle["armor"]
	var lines := ["Armor  F %d  B %d  L %d  R %d" % [armor["front"], armor["rear"], armor["left"], armor["right"]],
		"Engine %s, tires %s" % [status["engine"], status["tires"]]]
	for item in vehicle["items"]:
		var name: String = item["catalog_id"].substr(item["catalog_id"].find("_") + 1).replace("_", " ")
		var ammo: String = "  (%d)" % item["ammo"] if item["group"] == "weapons" or item.has("smoke") else ""
		var mount: String = " (%s)" % MOUNTS[item["location"]] if MOUNTS.has(item["location"]) else ""
		lines.append("%s%s: %s%s" % [name.capitalize(), mount, status["items"][item["instance_id"]], ammo])
	panel["detail"].text = "\n".join(lines)


## Shows the log. A new report starts at the top.
func show_log(lines: Array) -> void:
	if lines != log_lines:
		log_lines = lines.duplicate()
		log_top = 0
	_draw_log()


## Replaces the log with a message.
func show_note(text: String) -> void:
	log_lines = []
	log_top = 0
	combat_log.text = text


func _draw_log() -> void:
	var title := "Combat log"
	if log_lines.size() > LOG_LINES:
		title += "  %d-%d of %d (wheel to scroll)" % [log_top + 1, log_top + LOG_LINES, log_lines.size()]
	var shown: Array = log_lines.slice(log_top, log_top + LOG_LINES)
	combat_log.text = title + "\n" + ("\n".join(shown) if not shown.is_empty() else "Nothing yet")


func _on_log_input(event: InputEvent) -> void:
	if not (event is InputEventMouseButton and event.pressed):
		return
	var move := 0
	if event.button_index == MOUSE_BUTTON_WHEEL_UP:
		move = -3
	elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
		move = 3
	if move == 0 or log_lines.is_empty():
		return
	log_top = clampi(log_top + move, 0, maxi(log_lines.size() - LOG_LINES, 0))
	_draw_log()
	# The map must not zoom as well.
	combat_log.accept_event()


## Empty text hides the panel.
func show_plan(text: String) -> void:
	plan.text = text
	plan.get_parent().get_parent().visible = text != ""


func show_results(text: String) -> void:
	results.text = text
	results.get_parent().get_parent().visible = text != ""
