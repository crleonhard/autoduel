extends Node2D
## Bare path preview. Draws simulator output; holds no movement rules.

const DataManager := preload("res://scripts/data/data_manager.gd")
const Calculator := preload("res://scripts/vehicles/vehicle_calculator.gd")
const Sim := preload("res://scripts/simulation/movement_simulator.gd")
const THROTTLES := ["accelerate", "maintain", "coast", "brake", "reverse"]
const STEERING := ["straight", "left", "right"]
const LEVELS := [0.33, 0.67, 1.0]
const ARENA := 1200.0

var data := DataManager.new()
var vehicle_ids := ["wasp", "marauder", "marauder_rocket"]
var vehicle := 1
var segment := 0
var orders: Array = []
var state: Dictionary
var path: Array[Dictionary] = []
var params: Dictionary
var zoom := 2.0
var label := Label.new()


func _ready() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	label.position = Vector2(16, 16)
	layer.add_child(label)
	if data.load_all():
		_reset()
	else:
		label.text = "\n".join(data.errors)


func _reset() -> void:
	var design: Dictionary = data.catalog["vehicles"][vehicle_ids[vehicle]]
	params = Sim.params(Calculator.calculate(design, data.catalog))
	state = Sim.initial_state(ARENA / 2.0, ARENA / 2.0, 0.0)
	orders = []
	for i in 2:
		orders.append({"throttle": "accelerate", "throttle_intensity": 1.0, "steering": "straight", "steering_intensity": 0.67})
	segment = 0
	_refresh()


func _refresh() -> void:
	path = Sim.simulate(state, orders, params)
	var last: Dictionary = path[-1]
	var lines := ["%s   speed %.1f -> %.1f" % [vehicle_ids[vehicle], state["speed"], last["speed"]]]
	for i in 2:
		var o: Dictionary = orders[i]
		lines.append("%s Segment %d: %s %.2f, %s %.2f" % [">" if i == segment else " ", i + 1, o["throttle"], o["throttle_intensity"], o["steering"], o["steering_intensity"]])
	lines.append("Tab segment | Q throttle | W throttle intensity | A left, S straight, D right | E steering intensity")
	lines.append("Enter commit round | V vehicle | R reset | mouse wheel zoom")
	label.text = "\n".join(lines)
	queue_redraw()


func _unhandled_input(event: InputEvent) -> void:
	if path.is_empty():
		return
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			zoom = minf(zoom * 1.2, 12.0)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			zoom = maxf(zoom / 1.2, 0.5)
		queue_redraw()
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	var o: Dictionary = orders[segment]
	match event.keycode:
		KEY_TAB: segment = 1 - segment
		KEY_Q: o["throttle"] = _next(THROTTLES, o["throttle"])
		KEY_W: o["throttle_intensity"] = _next(LEVELS, o["throttle_intensity"])
		KEY_E: o["steering_intensity"] = _next(LEVELS, o["steering_intensity"])
		KEY_A: o["steering"] = STEERING[1]
		KEY_S: o["steering"] = STEERING[0]
		KEY_D: o["steering"] = STEERING[2]
		KEY_ENTER: state = path[-1].duplicate()
		KEY_V:
			vehicle = (vehicle + 1) % vehicle_ids.size()
			_reset()
			return
		KEY_R:
			_reset()
			return
	_refresh()


func _next(list: Array, value: Variant) -> Variant:
	return list[(list.find(value) + 1) % list.size()]


## The only place where Y is flipped. The camera is centered on the vehicle.
func _screen(x: float, y: float) -> Vector2:
	return get_viewport_rect().size / 2.0 + Vector2(x - state["x"], state["y"] - y) * zoom


func _draw() -> void:
	if path.is_empty():
		return
	draw_rect(Rect2(_screen(0, ARENA), Vector2(ARENA, ARENA) * zoom), Color.GRAY, false, 2.0)
	var previous := "none"
	for i in range(1, path.size()):
		var a: Dictionary = path[i - 1]
		var b: Dictionary = path[i]
		draw_line(_screen(a["x"], a["y"]), _screen(b["x"], b["y"]), Color.CYAN if i <= 30 else Color.YELLOW, 2.0)
		if b["skid"] != previous and b["skid"] != "none":
			draw_string(ThemeDB.fallback_font, _screen(b["x"], b["y"]), b["skid"])
		previous = b["skid"]
	_draw_car(state, Color.WHITE)
	_draw_car(path[30], Color.CYAN)
	_draw_car(path[-1], Color.YELLOW)


func _draw_car(s: Dictionary, color: Color) -> void:
	var design: Dictionary = data.catalog["vehicles"][vehicle_ids[vehicle]]
	var size: Dictionary = data.catalog["chassis"][design["chassis_id"]]["dimensions"]
	var forward: Vector2 = Vector2(cos(s["heading"]), sin(s["heading"])) * size["length"] / 2.0
	var side: Vector2 = Vector2(-sin(s["heading"]), cos(s["heading"])) * size["width"] / 2.0
	var points := PackedVector2Array()
	for corner in [forward + side, forward - side, -forward - side, -forward + side, forward + side]:
		points.append(_screen(s["x"] + corner.x, s["y"] + corner.y))
	draw_polyline(points, color, 2.0)
	draw_line(_screen(s["x"], s["y"]), _screen(s["x"] + forward.x, s["y"] + forward.y), color, 2.0)
