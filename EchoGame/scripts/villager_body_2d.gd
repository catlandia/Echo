# 2D top-down villager body. Same brain (Sim singleton) as the 3D version,
# but rendered as a colored circle with a name + chat label. AI is a simpler
# wander loop — no commute cars, no work patrol, no skeletal animation —
# so the social network reads cleanly even on a less detailed visual layer.
class_name VillagerBody2D extends CharacterBody2D


const SPEED         := 50.0
const RADIUS        := 14.0
const ARRIVAL_DIST  := 6.0
const FACE_PLAYER_R := 80.0
const FLEE_SUSPICION := 0.7
const FLEE_RANGE    := 220.0
const FLEE_SPEED_MULT := 1.6


enum AIState { IDLE, WALKING, DOWNED, RECOILING, SLEEPING }


var villager_name: String
var color: Color
var home_pos: Vector2
var sleep_pos: Vector2
var square_pos: Vector2
var other_homes: Array = []
var ai_state: int = AIState.IDLE
var current_target: Vector2
var idle_until_ms: int = 0
var ai_until_ms: int = 0
var bob_phase: float = 0.0

var name_label: Label
var state_label: Label
var chat_label: Label

var conversation_partner: VillagerBody2D = null
var _player_pos: Vector2 = Vector2.ZERO

var _seeking_kind: String = ""
var _seeking_pos: Vector2 = Vector2.ZERO
var _action_kind: String = ""
var _action_until_ms: int = 0


func setup(n: String, c: Color, home: Vector2, sleep: Vector2) -> void:
	villager_name = n
	color = c
	home_pos = home
	sleep_pos = sleep
	current_target = home

	# Collision capsule for sliding around buildings.
	var cs := CollisionShape2D.new()
	var circle := CircleShape2D.new()
	circle.radius = RADIUS
	cs.shape = circle
	add_child(cs)

	# Visible body — drawn in _draw for tightness.
	# Name label above.
	name_label = Label.new()
	name_label.text = n
	name_label.position = Vector2(-40, -40)
	name_label.size = Vector2(80, 14)
	name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name_label.add_theme_font_size_override("font_size", 11)
	name_label.add_theme_color_override("font_color", Color(1, 1, 0.9))
	name_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	name_label.add_theme_constant_override("outline_size", 4)
	add_child(name_label)

	# State label below name (mood/attention).
	state_label = Label.new()
	state_label.position = Vector2(-60, -28)
	state_label.size = Vector2(120, 12)
	state_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	state_label.add_theme_font_size_override("font_size", 9)
	state_label.add_theme_color_override("font_color", Color(0.95, 0.95, 0.78))
	state_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	state_label.add_theme_constant_override("outline_size", 3)
	add_child(state_label)

	# Chat label — appears when speaking.
	chat_label = Label.new()
	chat_label.position = Vector2(20, -40)
	chat_label.size = Vector2(160, 16)
	chat_label.add_theme_font_size_override("font_size", 11)
	chat_label.add_theme_color_override("font_color", Color(0.9, 0.95, 1.0))
	chat_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	chat_label.add_theme_constant_override("outline_size", 3)
	chat_label.visible = false
	add_child(chat_label)

	set_meta("villager_name", n)


func _draw() -> void:
	# Body — filled circle in shirt color, dark border.
	draw_circle(Vector2.ZERO, RADIUS, color)
	draw_arc(Vector2.ZERO, RADIUS, 0, TAU, 24, Color(0.05, 0.05, 0.05), 1.5, true)
	# Direction nub — small skin-colored circle on the facing side, plus a
	# darker chevron showing forward direction.
	if ai_state == AIState.SLEEPING:
		# Lying down marker — a soft "z".
		draw_circle(Vector2.ZERO, RADIUS - 3, Color(0.55, 0.55, 0.65, 0.7))
	elif ai_state == AIState.DOWNED:
		# Dazed — red ring.
		draw_arc(Vector2.ZERO, RADIUS + 2, 0, TAU, 24, Color(1.0, 0.25, 0.25), 2.0, true)


func tick(delta: float, is_night: bool, player_pos: Vector2) -> void:
	_player_pos = player_pos
	var now: int = Time.get_ticks_msec()

	# Recover from recoil/down after timeout.
	if ai_state == AIState.RECOILING and now >= ai_until_ms:
		ai_state = AIState.IDLE
	if ai_state == AIState.DOWNED and now >= ai_until_ms:
		ai_state = AIState.IDLE

	# Night = sleep at home.
	if is_night and ai_state != AIState.DOWNED and ai_state != AIState.RECOILING:
		current_target = sleep_pos
		var d_sleep: float = global_position.distance_to(sleep_pos)
		if d_sleep < ARRIVAL_DIST:
			ai_state = AIState.SLEEPING
		elif ai_state == AIState.SLEEPING and d_sleep > 30.0:
			ai_state = AIState.WALKING
		elif ai_state != AIState.WALKING and ai_state != AIState.SLEEPING:
			ai_state = AIState.WALKING
	elif not is_night and ai_state == AIState.SLEEPING:
		ai_state = AIState.IDLE
		idle_until_ms = now + 1500

	# Movement state machine.
	if ai_state == AIState.SLEEPING or ai_state == AIState.DOWNED:
		velocity = Vector2.ZERO
	elif ai_state == AIState.RECOILING:
		velocity = velocity.move_toward(Vector2.ZERO, 200.0 * delta)
	else:
		_drive_walk(delta, now)

	# Conversation: face partner while talking, extend idle.
	if conversation_partner != null and ai_state == AIState.IDLE:
		idle_until_ms = max(idle_until_ms, now + 2000)

	# Flee response on high suspicion + nearby player.
	if not is_busy() and conversation_partner == null:
		var brain = Sim.find(villager_name)
		if brain != null:
			var susp: float = brain.state.suspicion_of.get("player", 0.0)
			var d: float = global_position.distance_to(player_pos)
			if susp > FLEE_SUSPICION and d < FLEE_RANGE:
				var away: Vector2 = (global_position - player_pos).normalized()
				velocity = away * SPEED * FLEE_SPEED_MULT * Sim.time_scale
				ai_state = AIState.WALKING

	# Walking bob (for visual) — used by name_label modulation.
	if ai_state == AIState.WALKING:
		bob_phase += delta * 8.0
	queue_redraw()
	move_and_slide()


func _drive_walk(_delta: float, now: int) -> void:
	var to_target: Vector2 = current_target - global_position
	var dist: float = to_target.length()
	var arrival: float = ARRIVAL_DIST
	if _seeking_kind != "":
		arrival = 22.0
	if dist < arrival:
		velocity = Vector2.ZERO
		# Action pause at need-target.
		if _seeking_kind != "" and _action_kind == "":
			_action_kind = _seeking_kind
			_action_until_ms = now + 3000
			_seeking_kind = ""
		if ai_state != AIState.IDLE:
			ai_state = AIState.IDLE
			idle_until_ms = now + randi_range(2500, 5000)
		if _action_kind != "":
			if now >= _action_until_ms:
				_finalize_action()
			return
		if now >= idle_until_ms and conversation_partner == null:
			_pick_new_target()
			ai_state = AIState.WALKING
			idle_until_ms = now + randi_range(2500, 5000)
	else:
		ai_state = AIState.WALKING
		velocity = to_target.normalized() * SPEED * Sim.time_scale


func _pick_new_target() -> void:
	_seeking_kind = ""
	var brain = Sim.find(villager_name)

	# Needs trump everything.
	if brain != null:
		var n: Dictionary = brain.state.needs
		var thirst: float = float(n.get("water", 0.0))
		var hunger: float = float(n.get("food", 0.0))
		var seek := ""
		if thirst > 0.7 and thirst >= hunger:
			seek = "sink"
		elif hunger > 0.65:
			seek = "fridge"
		if seek != "":
			var pos := _find_nearest_interactable(seek)
			if pos != Vector2.INF:
				_seeking_kind = seek
				_seeking_pos = pos
				current_target = pos
				return

	# High-affection villagers occasionally drift toward the player.
	if brain != null:
		var aff: float = float(brain.state.affection_of.get("player", 0.0))
		var d_player: float = global_position.distance_to(_player_pos)
		if aff > 0.8 and d_player < 240.0 and d_player > 40.0 and randf() < 0.5:
			var dir: Vector2 = (_player_pos - global_position).normalized()
			current_target = global_position + dir * (d_player - 40.0)
			return

	# Random wander. Don't cluster on the player.
	for retry in 4:
		var r: float = randf()
		if r < 0.20:
			current_target = home_pos
		elif r < 0.55:
			current_target = square_pos + Vector2(randf_range(-50, 50), randf_range(-40, 40))
		elif r < 0.85 and other_homes.size() > 0:
			current_target = other_homes[randi() % other_homes.size()]
		else:
			# Random sidewalk-ish point.
			current_target = Vector2(randf_range(-500, 500), randf_range(-150, 150))
		var ok_dist: bool = current_target.distance_to(global_position) > 30
		var not_near_player: bool = current_target.distance_to(_player_pos) > 100
		if ok_dist and not_near_player:
			break


func _find_nearest_interactable(kind: String) -> Vector2:
	var best: Vector2 = Vector2.INF
	var best_d: float = INF
	for child in get_parent().get_children():
		if child.has_meta("interactable_kind") and child.get_meta("interactable_kind") == kind:
			var pos: Vector2 = child.global_position
			var d: float = global_position.distance_to(pos)
			if d < best_d:
				best_d = d
				best = pos
	return best


func _finalize_action() -> void:
	var k: String = _action_kind
	_action_kind = ""
	var ev_kind: String = ""
	if k == "sink":
		ev_kind = "drink"
	elif k == "fridge":
		ev_kind = "eat"
	if ev_kind == "":
		return
	Sim.dispatch(Sim.make_event(ev_kind, villager_name, villager_name))


# ----- External API (mirrors VillagerBody for main_2d compatibility) -----

func is_busy() -> bool:
	return ai_state == AIState.DOWNED or ai_state == AIState.RECOILING or ai_state == AIState.SLEEPING


func is_downed() -> bool:
	return ai_state == AIState.DOWNED


func apply_punch(from_pos: Vector2, intensity: float) -> void:
	ai_state = AIState.DOWNED
	ai_until_ms = Time.get_ticks_msec() + 1600
	var dir: Vector2 = (global_position - from_pos).normalized()
	velocity = dir * 240.0 * intensity
	clear_conversing()


func apply_recoil(from_pos: Vector2) -> void:
	if ai_state == AIState.DOWNED:
		return
	ai_state = AIState.RECOILING
	ai_until_ms = Time.get_ticks_msec() + 400
	var dir: Vector2 = (global_position - from_pos).normalized()
	velocity = dir * 80.0


func set_conversing(partner: VillagerBody2D) -> void:
	conversation_partner = partner
	if ai_state == AIState.WALKING:
		ai_state = AIState.IDLE
		velocity = Vector2.ZERO
	idle_until_ms = max(idle_until_ms, Time.get_ticks_msec() + 6000)
	chat_label.visible = true
	chat_label.text = "..."


func clear_conversing() -> void:
	conversation_partner = null
	chat_label.visible = false
	chat_label.text = ""
	if ai_state == AIState.IDLE:
		idle_until_ms = Time.get_ticks_msec() + 1500


func say(text: String, duration_sec: float = 3.0) -> void:
	if chat_label == null:
		return
	chat_label.text = text
	chat_label.visible = true
	get_tree().create_timer(duration_sec).timeout.connect(func() -> void:
		if not is_instance_valid(self) or not is_instance_valid(chat_label):
			return
		if conversation_partner != null:
			chat_label.text = "..."
		else:
			chat_label.visible = false
	)


func clear_say() -> void:
	if chat_label == null:
		return
	if conversation_partner != null:
		chat_label.text = "..."
	else:
		chat_label.visible = false


func has_los_to(target_pos: Vector2, exclude_bodies: Array) -> bool:
	# 2D space-state line check — matches the 3D behaviour: occluded by walls
	# but not by other characters.
	var space := get_world_2d().direct_space_state
	var query := PhysicsRayQueryParameters2D.create(global_position, target_pos)
	query.exclude = exclude_bodies
	# Only collide with static walls (collision_layer 1 by convention).
	query.collision_mask = 1
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		return true
	var hit_pos: Vector2 = hit["position"]
	return hit_pos.distance_to(target_pos) < 12.0


func refresh_visual(brain_state) -> void:
	# Update the small text below the name with the brain's mood + suspicion
	# of player so the user can read the network state at a glance.
	if state_label == null:
		return
	var att: String = brain_state.current_attention if brain_state.current_attention != "" else "—"
	var susp: float = brain_state.suspicion_of.get("player", 0.0)
	if ai_state == AIState.DOWNED:
		state_label.text = "*ouch*"
	elif ai_state == AIState.SLEEPING:
		state_label.text = "*sleeping*"
	elif _action_kind != "":
		state_label.text = "*at the %s*" % _action_kind
	elif _seeking_kind != "":
		state_label.text = "→ %s" % _seeking_kind
	else:
		state_label.text = "%s  m %+.1f  s %.1f" % [att, brain_state.mood, susp]
	# Mood tint on body color.
	queue_redraw()
