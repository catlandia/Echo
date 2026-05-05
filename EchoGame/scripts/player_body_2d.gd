# 2D top-down player body. WASD movement, verbs by key/mouse, nearest-villager
# targeting (no aim ray needed in top-down — we just pick the closest body).
# Same signal contract as PlayerBody (3D) so main_2d can reuse main.gd's
# verb-fired handlers if it imports them.
class_name PlayerBody2D extends CharacterBody2D


const SPEED         := 130.0
const SPRINT_SPEED  := 200.0
const TARGET_RADIUS := 64.0
const PUNCH_RANGE   := 60.0
const INTERACT_RANGE := 70.0
const STARE_TIME    := 2.0


signal verb_fired(verb: String, target_name: String)
signal target_changed(target_name: String)
signal interactable_used(kind: String, node: Node)


var _current_target: String = ""
var _stare_target: String = ""
var _stare_started_at: float = -1.0
var _stare_fired_for: String = ""

# Living stats — match the 3D player so the brain math stays consistent.
var hunger: float = 0.10
var thirst: float = 0.10
var fatigue: float = 0.10
const HUNGER_RATE := 1.0 / 600.0
const THIRST_RATE := 1.0 / 420.0

var crouching: bool = false
var sprinting: bool = false
var resting: bool = false

# Held-item state matches 3D so the brain pipeline behaves the same.
var held_item: Node = null


func setup() -> void:
	var cs := CollisionShape2D.new()
	var circle := CircleShape2D.new()
	circle.radius = 12
	cs.shape = circle
	add_child(cs)
	# Visible body drawn in _draw().


func _draw() -> void:
	# Player as a solid blue circle with a forward triangle.
	draw_circle(Vector2.ZERO, 12, Color(0.40, 0.75, 1.0))
	draw_arc(Vector2.ZERO, 12, 0, TAU, 24, Color(0.05, 0.05, 0.05), 1.5, true)
	# Forward indicator: a chevron pointing in the direction of velocity, or
	# straight up when stationary.
	var dir: Vector2 = velocity.normalized() if velocity.length() > 1.0 else Vector2.UP
	var tip: Vector2 = dir * 18.0
	var l: Vector2 = dir.rotated(2.5) * 9.0
	var r: Vector2 = dir.rotated(-2.5) * 9.0
	draw_colored_polygon(PackedVector2Array([tip, l, r]), Color(1, 0.92, 0.55))
	draw_polyline(PackedVector2Array([tip, l, r, tip]), Color(0.05, 0.05, 0.05), 1.5)


func tick(delta: float) -> void:
	_drive_movement(delta)
	_emit_target()
	_check_stare()
	# Living stats tick.
	hunger = clampf(hunger + HUNGER_RATE * delta, 0.0, 1.0)
	thirst = clampf(thirst + THIRST_RATE * delta, 0.0, 1.0)
	fatigue = clampf(fatigue + 1.0 / 900.0 * delta, 0.0, 1.0)
	queue_redraw()


func _drive_movement(_delta: float) -> void:
	crouching = Input.is_key_pressed(KEY_C) or Input.is_key_pressed(KEY_CTRL)
	sprinting = Input.is_key_pressed(KEY_SHIFT) and not crouching
	resting   = Input.is_key_pressed(KEY_T)
	var dir := Vector2.ZERO
	if not resting:
		if Input.is_key_pressed(KEY_W):
			dir.y -= 1
		if Input.is_key_pressed(KEY_S):
			dir.y += 1
		if Input.is_key_pressed(KEY_A):
			dir.x -= 1
		if Input.is_key_pressed(KEY_D):
			dir.x += 1
	dir = dir.normalized()
	var spd: float = SPRINT_SPEED if sprinting else SPEED
	if crouching:
		spd *= 0.5
	velocity = dir * spd
	move_and_slide()


# ----- Targeting -----

func current_target_name() -> String:
	# Closest villager within TARGET_RADIUS.
	var best_d: float = TARGET_RADIUS
	var best_name: String = ""
	for child in get_parent().get_children():
		if child.has_meta("villager_name") and child is Node2D:
			var d: float = global_position.distance_to(child.global_position)
			if d < best_d:
				best_d = d
				best_name = String(child.get_meta("villager_name"))
	return best_name


func _emit_target() -> void:
	var t: String = current_target_name()
	if t != _current_target:
		_current_target = t
		_stare_target = t
		_stare_started_at = Time.get_ticks_msec() / 1000.0 if t != "" else -1.0
		_stare_fired_for = ""
		target_changed.emit(t)


func _check_stare() -> void:
	if _stare_target == "" or _stare_started_at < 0.0:
		return
	if _stare_target == _stare_fired_for:
		return
	if velocity.length() > 5.0:
		_stare_started_at = Time.get_ticks_msec() / 1000.0
		return
	var elapsed: float = Time.get_ticks_msec() / 1000.0 - _stare_started_at
	if elapsed >= STARE_TIME:
		_stare_fired_for = _stare_target
		verb_fired.emit("stare", _stare_target)


# ----- Verbs (key/mouse handlers) -----

func handle_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT:
			_try_punch()
		elif event.button_index == MOUSE_BUTTON_RIGHT:
			_try_threaten()
	elif event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_F:
				_try_greet()
			KEY_R:
				_try_gift()
			KEY_Y:
				_try_yell()
			KEY_E:
				_try_use_or_take()


func _within(name: String, range: float) -> bool:
	if name == "":
		return false
	for child in get_parent().get_children():
		if child.has_meta("villager_name") and String(child.get_meta("villager_name")) == name:
			return global_position.distance_to(child.global_position) < range
	return false


func _try_punch() -> void:
	var t: String = current_target_name()
	if _within(t, PUNCH_RANGE):
		verb_fired.emit("punch", t)


func _try_threaten() -> void:
	var t: String = current_target_name()
	if _within(t, PUNCH_RANGE):
		verb_fired.emit("threaten", t)


func _try_greet() -> void:
	var t: String = current_target_name()
	if _within(t, INTERACT_RANGE):
		verb_fired.emit("greet", t)


func _try_gift() -> void:
	var t: String = current_target_name()
	if _within(t, INTERACT_RANGE):
		verb_fired.emit("gift", t)


func _try_yell() -> void:
	var t: String = current_target_name()
	if _within(t, INTERACT_RANGE * 1.5):
		verb_fired.emit("yell", t)


func _try_use_or_take() -> void:
	# Use nearest interactable in range.
	var best: Node = null
	var best_d: float = INTERACT_RANGE
	for child in get_parent().get_children():
		if child.has_meta("interactable_kind"):
			var d: float = global_position.distance_to(child.global_position)
			if d < best_d:
				best_d = d
				best = child
	if best != null:
		var kind: String = best.get_meta("interactable_kind")
		if kind == "sink":
			thirst = clampf(thirst - 0.5, 0.0, 1.0)
			interactable_used.emit("sink", best)
		elif kind == "fridge":
			hunger = clampf(hunger - 0.4, 0.0, 1.0)
			interactable_used.emit("fridge", best)
		else:
			interactable_used.emit(kind, best)
