# First-person player body. Movement, mouse-look, crouch, AND the physical
# verb-detection layer: punch (LMB), gift (R), hum (H), greet (F), stare
# (passive, look-at-villager-for-2s), teabag (crouch + bounce while close to a
# downed villager). Emits high-level signals to main.gd which does the actual
# Sim.dispatch() work — this script just senses player intent.
class_name PlayerBody extends CharacterBody3D


const SPEED_WALK     := 5.0
const SPEED_SPRINT   := 8.0
const SPEED_CROUCH   := 2.5
const GRAVITY        := 9.8
const JUMP           := 4.5
const MOUSE_SENS     := 0.0025
const CAM_HEIGHT     := 1.6
const CAM_HEIGHT_DUCK := 0.9
const INTERACT_RANGE := 3.0
const PUNCH_RANGE    := 2.2
const GIFT_RANGE     := 2.5
const STARE_TIME     := 2.0
const TEABAG_RANGE   := 1.6
const TEABAG_TAPS    := 4
const TEABAG_WINDOW  := 2.5
const SNEAK_INTERVAL := 1.5
const SNEAK_RANGE    := 5.0
const REST_RATE      := 1.0 / 8.0   # 12.5%/s when holding T


var camera: Camera3D
var ray: RayCast3D

# Top-down 2D-style mode. When on, the first-person camera is deactivated
# (main.gd activates a separate orthographic camera above the player), the
# hand rig hides, mouse-look is skipped, and verb targeting falls back to
# nearest-villager-in-radius instead of the camera raycast.
var top_down: bool = false

# First-person hands rig (parented to camera so it follows look + bob)
var hand_rig: Node3D
var right_arm_pivot: Node3D
var left_arm_pivot: Node3D
var right_hand_anchor: Node3D
var _hand_punch_anim: float = 0.0   # ramps to 1 on punch, decays

# Stare timer: which villager and how long the ray has been on them
var _stare_target: String = ""
var _stare_started_at: float = -1.0
var _stare_fired_for: String = ""

# Teabag detection: count crouch toggles within a window while close to a downed target
var _crouch_taps: Array = []   # Array[float] timestamps
var _last_teabag_target: String = ""
var _last_teabag_at: float = -10.0

# Crouch / sprint / rest state
var crouching: bool = false
var sprinting: bool = false
var resting: bool = false

# Sneak detection
var _sneak_check_at: float = 0.0
var _last_sneak_target: String = ""
var _last_sneak_at: float = -10.0

# Camera shake (per-frame trauma value 0..1)
var cam_shake: float = 0.0
var _shake_phase: float = 0.0
var _cam_base_y: float = 0.0

# Held item (for theft)
var held_item: Node3D = null

# Camera walk-bob
var _walk_phase: float = 0.0
var _walk_amount: float = 0.0

# Interactable cooldown (well, apple tree, etc.)
var _interact_cooldowns: Dictionary = {}  # node_path -> seconds_remaining

# Player living stats (§6.2). 0 = satisfied, 1 = urgent. Tick up over time.
var hunger: float = 0.10
var thirst: float = 0.10
var fatigue: float = 0.10
const HUNGER_RATE  := 1.0 / 600.0   # 100% over 10 minutes of play
const THIRST_RATE  := 1.0 / 420.0   # 100% over 7 minutes
const FATIGUE_RATE := 1.0 / 900.0   # 100% over 15 minutes


# Signals — main.gd connects these and turns them into Sim events.
signal verb_fired(verb: String, target_name: String)
signal target_changed(target_name: String)
signal item_taken(item: Node3D)
signal item_dropped(item: Node3D)
signal interactable_used(kind: String, node: Node3D)
signal inspector_requested(target_name: String)


func setup() -> void:
	var pcs := CollisionShape3D.new()
	var pcaps := CapsuleShape3D.new()
	pcaps.radius = 0.32
	pcaps.height = 1.7
	pcs.shape = pcaps
	pcs.position.y = 0.85
	add_child(pcs)

	# Path-level avoidance via attached navigation regions/obstacles ended up
	# warping path queries toward the player (villagers followed like zombies)
	# and turning a busy intersection into an isolated nav island so paths
	# went degenerate and villagers froze. Cheaper and more reliable: don't
	# advertise the player to the navigation system at all. Villagers compute
	# paths on the static world navmesh, walk in a straight line of waypoints,
	# and bump into the player's CharacterBody3D capsule via physics if their
	# route happens to lead right through us. This matches the user's spec
	# ("they can cross the area where I am in") while keeping path queries
	# stable.

	camera = Camera3D.new()
	camera.position = Vector3(0, CAM_HEIGHT, 0)
	camera.current = true
	add_child(camera)

	ray = RayCast3D.new()
	ray.target_position = Vector3(0, 0, -INTERACT_RANGE)
	ray.collision_mask = 0xFFFFFFFF
	camera.add_child(ray)

	# ----- First-person hands -----
	# Two arm meshes anchored under the camera. The right hand has an anchor
	# Node3D where held items are attached (so picking up an item physically
	# places it in the hand rather than floating in space).
	hand_rig = Node3D.new()
	hand_rig.position = Vector3(0, -0.25, -0.05)
	camera.add_child(hand_rig)

	var skin := StandardMaterial3D.new()
	skin.albedo_color = Color(0.86, 0.74, 0.62)
	skin.roughness = 0.85

	# Right arm — pivot at the shoulder, mesh hangs forward+down so we see it
	right_arm_pivot = Node3D.new()
	right_arm_pivot.position = Vector3(0.32, 0.0, 0.0)
	right_arm_pivot.rotation = Vector3(deg_to_rad(-65.0), deg_to_rad(-8.0), 0.0)
	hand_rig.add_child(right_arm_pivot)
	var r_arm := MeshInstance3D.new()
	var ram := BoxMesh.new()
	ram.size = Vector3(0.10, 0.55, 0.10)
	r_arm.mesh = ram
	r_arm.material_override = skin
	r_arm.position = Vector3(0, -0.275, 0)
	right_arm_pivot.add_child(r_arm)
	# Right hand block at the end of the arm
	var r_hand := MeshInstance3D.new()
	var rhm := BoxMesh.new()
	rhm.size = Vector3(0.13, 0.13, 0.14)
	r_hand.mesh = rhm
	r_hand.material_override = skin
	r_hand.position = Vector3(0, -0.61, 0)
	right_arm_pivot.add_child(r_hand)
	# Anchor for held items, just past the fingers
	right_hand_anchor = Node3D.new()
	right_hand_anchor.position = Vector3(0, -0.74, 0)
	right_arm_pivot.add_child(right_hand_anchor)

	# Left arm — mirror
	left_arm_pivot = Node3D.new()
	left_arm_pivot.position = Vector3(-0.32, 0.0, 0.0)
	left_arm_pivot.rotation = Vector3(deg_to_rad(-65.0), deg_to_rad(8.0), 0.0)
	hand_rig.add_child(left_arm_pivot)
	var l_arm := MeshInstance3D.new()
	var lam := BoxMesh.new()
	lam.size = Vector3(0.10, 0.55, 0.10)
	l_arm.mesh = lam
	l_arm.material_override = skin
	l_arm.position = Vector3(0, -0.275, 0)
	left_arm_pivot.add_child(l_arm)
	var l_hand := MeshInstance3D.new()
	var lhm := BoxMesh.new()
	lhm.size = Vector3(0.13, 0.13, 0.14)
	l_hand.mesh = lhm
	l_hand.material_override = skin
	l_hand.position = Vector3(0, -0.61, 0)
	left_arm_pivot.add_child(l_hand)


# ----- Per-frame -----

func tick(delta: float) -> void:
	# Movement runs whenever the game is the active focus: in first-person
	# we gate on mouse-capture, in top-down the mouse is uncaptured by design.
	if top_down or Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		_drive_movement(delta)
		_check_stare(delta)
		_check_teabag()
		_check_sneak(delta)
	_emit_target()
	# Smooth camera height for crouch
	var target_h: float = CAM_HEIGHT_DUCK if crouching else CAM_HEIGHT
	_cam_base_y = lerp(_cam_base_y, target_h, 12.0 * delta)
	# Camera shake
	cam_shake = max(0.0, cam_shake - 3.5 * delta)
	_shake_phase += delta * 70.0
	var shake_y := sin(_shake_phase) * cam_shake * 0.06
	var shake_x := cos(_shake_phase * 1.3) * cam_shake * 0.06
	# Walking bob (subtle vertical + lateral wobble at footfall rate)
	var moving := velocity.length() > 0.5 and is_on_floor()
	_walk_amount = lerp(_walk_amount, 1.0 if moving else 0.0, 8.0 * delta)
	_walk_phase += delta * (12.0 if sprinting else 7.5) * (_walk_amount + 0.05)
	var bob_y := sin(_walk_phase) * 0.025 * _walk_amount
	var bob_x := sin(_walk_phase * 0.5) * 0.02 * _walk_amount
	camera.position.x = bob_x + shake_x
	camera.position.y = _cam_base_y + bob_y + shake_y
	camera.rotation.z = bob_x * 0.4 + shake_x

	# Interactable cooldowns tick down
	for k in _interact_cooldowns.keys().duplicate():
		_interact_cooldowns[k] -= delta
		if _interact_cooldowns[k] <= 0.0:
			_interact_cooldowns.erase(k)
	# Living stats tick
	hunger  = clampf(hunger  + HUNGER_RATE  * delta, 0.0, 1.0)
	thirst  = clampf(thirst  + THIRST_RATE  * delta, 0.0, 1.0)
	if resting:
		fatigue = clampf(fatigue - REST_RATE * delta, 0.0, 1.0)
	else:
		fatigue = clampf(fatigue + FATIGUE_RATE * delta, 0.0, 1.0)
	# Held item snaps to the right hand anchor (so it's visibly held).
	if held_item != null and right_hand_anchor != null:
		held_item.global_transform = right_hand_anchor.global_transform

	# Punch animation: ramps the right arm forward briefly when LMB swings.
	_hand_punch_anim = max(0.0, _hand_punch_anim - 4.5 * delta)
	if right_arm_pivot != null:
		# Base rotation ~-65deg (forward/down), modulated by punch anim.
		var base_x: float = deg_to_rad(-65.0) - _hand_punch_anim * 1.0
		# Subtle hand sway during walking
		var sway: float = sin(_walk_phase) * 0.10 * _walk_amount
		right_arm_pivot.rotation.x = base_x + sway
	if left_arm_pivot != null:
		var sway_l: float = -sin(_walk_phase) * 0.10 * _walk_amount
		left_arm_pivot.rotation.x = deg_to_rad(-65.0) + sway_l


func _drive_movement(delta: float) -> void:
	var was_crouch := crouching
	crouching = Input.is_key_pressed(KEY_C) or Input.is_key_pressed(KEY_CTRL)
	sprinting = Input.is_key_pressed(KEY_SHIFT) and not crouching and fatigue < 0.95
	resting   = Input.is_key_pressed(KEY_T) and not crouching
	if crouching and not was_crouch:
		_record_crouch_tap()

	if not is_on_floor():
		velocity.y -= GRAVITY * delta
	if Input.is_key_pressed(KEY_SPACE) and is_on_floor() and not crouching:
		velocity.y = JUMP

	var dir := Vector3.ZERO
	if not resting:
		if Input.is_key_pressed(KEY_W):
			dir -= transform.basis.z
		if Input.is_key_pressed(KEY_S):
			dir += transform.basis.z
		if Input.is_key_pressed(KEY_A):
			dir -= transform.basis.x
		if Input.is_key_pressed(KEY_D):
			dir += transform.basis.x
	dir.y = 0
	dir = dir.normalized()
	var spd: float
	if crouching:
		spd = SPEED_CROUCH
	elif sprinting:
		spd = SPEED_SPRINT
	else:
		spd = SPEED_WALK
	# Sprinting drains fatigue faster
	if sprinting and dir.length() > 0.1:
		fatigue = clampf(fatigue + 0.04 * delta, 0.0, 1.0)
	# Critical-needs penalty: when starving / dehydrated / exhausted, you slow
	# down. Each need stacks multiplicatively above 0.85.
	var penalty: float = 1.0
	if hunger > 0.85:
		penalty *= lerp(1.0, 0.55, (hunger - 0.85) / 0.15)
	if thirst > 0.85:
		penalty *= lerp(1.0, 0.55, (thirst - 0.85) / 0.15)
	if fatigue > 0.85:
		penalty *= lerp(1.0, 0.50, (fatigue - 0.85) / 0.15)
	spd *= penalty
	velocity.x = dir.x * spd
	velocity.z = dir.z * spd
	move_and_slide()


# ----- Aiming / target -----

func current_target_name() -> String:
	# In top-down mode there is no aim ray (the camera looks straight down,
	# so a forward ray would just hit the floor). Fall back to nearest
	# villager within reach. INTERACT_RANGE doubles as the targeting radius.
	if top_down:
		var v: Node3D = _nearest_villager_within(INTERACT_RANGE)
		if v != null and v.has_meta("villager_name"):
			return String(v.get_meta("villager_name"))
		return ""
	if not ray.is_colliding():
		return ""
	var n: Node = ray.get_collider()
	while n != null:
		if n.has_meta("villager_name"):
			return String(n.get_meta("villager_name"))
		n = n.get_parent()
	return ""


# Switch between first-person and top-down 2D-style modes. Called by main.gd.
func set_top_down(on: bool) -> void:
	top_down = on
	if camera != null:
		camera.current = not on
	if hand_rig != null:
		hand_rig.visible = not on
	if on:
		# Body should sit at identity rotation so WASD aligns with world axes.
		rotation = Vector3.ZERO
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	else:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _emit_target() -> void:
	var t := current_target_name()
	if t != _stare_target:
		# Reset stare timer when target changes
		_stare_target = t
		_stare_started_at = Time.get_ticks_msec() / 1000.0 if t != "" else -1.0
		_stare_fired_for = ""
		target_changed.emit(t)


func _check_stare(delta: float) -> void:
	# Stare = aim at a single villager continuously for >= STARE_TIME, while
	# the player is mostly still. Fires once per "lock-on session".
	if _stare_target == "" or _stare_started_at < 0.0:
		return
	if _stare_target == _stare_fired_for:
		return
	if velocity.length() > 0.5:
		# Player is moving; reset stare clock
		_stare_started_at = Time.get_ticks_msec() / 1000.0
		return
	var elapsed := Time.get_ticks_msec() / 1000.0 - _stare_started_at
	if elapsed >= STARE_TIME:
		_stare_fired_for = _stare_target
		verb_fired.emit("stare", _stare_target)


# ----- Teabag detection -----

func _record_crouch_tap() -> void:
	_crouch_taps.append(Time.get_ticks_msec() / 1000.0)
	# Drop old taps
	while _crouch_taps.size() > 0 and Time.get_ticks_msec() / 1000.0 - _crouch_taps[0] > TEABAG_WINDOW:
		_crouch_taps.pop_front()


func _check_teabag() -> void:
	if _crouch_taps.size() < TEABAG_TAPS:
		return
	# Need a nearby villager (within TEABAG_RANGE). Prefer downed.
	var nearest := _nearest_villager_within(TEABAG_RANGE)
	if nearest == null:
		return
	var nname: String = nearest.get_meta("villager_name")
	# Debounce — don't spam-fire on the same target
	var now := Time.get_ticks_msec() / 1000.0
	if nname == _last_teabag_target and now - _last_teabag_at < 4.0:
		return
	_last_teabag_target = nname
	_last_teabag_at = now
	_crouch_taps.clear()
	verb_fired.emit("teabag", nname)


func _nearest_villager_within(radius: float) -> Node3D:
	var nearest: Node3D = null
	var nearest_d := radius
	for child in get_parent().get_children():
		if child is VillagerBody:
			var d := global_position.distance_to(child.global_position)
			if d < nearest_d:
				nearest_d = d
				nearest = child
	return nearest


# Sneak: while crouched, if a villager is close AND has line-of-sight to the
# player, fire `sneak` for them. Debounced so it doesn't spam.
func _check_sneak(delta: float) -> void:
	if not crouching:
		return
	_sneak_check_at += delta
	if _sneak_check_at < SNEAK_INTERVAL:
		return
	_sneak_check_at = 0.0
	var now := Time.get_ticks_msec() / 1000.0
	for child in get_parent().get_children():
		if not (child is VillagerBody):
			continue
		var v: VillagerBody = child
		var d := global_position.distance_to(v.global_position)
		if d > SNEAK_RANGE:
			continue
		# Does the villager have LOS to the player?
		var ignore: Array = [self, v]
		if not v.has_los_to(global_position + Vector3.UP * 0.8, ignore):
			continue
		var nm: String = v.get_meta("villager_name")
		if nm == _last_sneak_target and now - _last_sneak_at < 6.0:
			continue
		_last_sneak_target = nm
		_last_sneak_at = now
		verb_fired.emit("sneak", nm)
		return  # one sneak event per check tick


# ----- Input event handler -----

func handle_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and not top_down \
			and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		rotate_y(-event.relative.x * MOUSE_SENS)
		camera.rotate_x(-event.relative.y * MOUSE_SENS)
		camera.rotation.x = clamp(camera.rotation.x, -PI / 2.0, PI / 2.0)
		return

	if event is InputEventMouseButton and event.pressed:
		# In first-person, the first click after losing focus recaptures the
		# mouse rather than firing a verb. In top-down the mouse is meant to
		# stay free, so clicks fire verbs immediately.
		if not top_down and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
			return
		if event.button_index == MOUSE_BUTTON_LEFT:
			_try_punch()
		elif event.button_index == MOUSE_BUTTON_RIGHT:
			_try_threaten()

	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_F:
				var t := current_target_name()
				if t != "":
					verb_fired.emit("greet", t)
			KEY_R:
				_try_gift()
			KEY_E:
				_try_take_or_drop()
			KEY_Y:
				_try_yell()
			KEY_B:
				inspector_requested.emit(current_target_name())
			KEY_I:
				var on := Sim.toggle_instability()
				verb_fired.emit("__instability__", "on" if on else "off")
			KEY_Q:
				get_tree().quit()
			KEY_ESCAPE:
				Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _try_punch() -> void:
	if not ray.is_colliding():
		return
	var c := ray.get_collider()
	if not c is VillagerBody:
		return
	if global_position.distance_to(c.global_position) > PUNCH_RANGE:
		return
	verb_fired.emit("punch", c.get_meta("villager_name"))
	cam_shake = 1.0
	_hand_punch_anim = 1.0


func _try_threaten() -> void:
	# Threaten = aimed verbal threat, no physical hit. Range slightly more than
	# punch since you don't have to be in arm's reach to look menacing.
	if not ray.is_colliding():
		return
	var c := ray.get_collider()
	if not c is VillagerBody:
		return
	if global_position.distance_to(c.global_position) > 4.0:
		return
	verb_fired.emit("threaten", c.get_meta("villager_name"))


func _try_yell() -> void:
	# Yell affects whoever's nearby. Closest villager is the recipient; the
	# rest within range are witnesses (handled in main.gd via LOS scan).
	var nearest := _nearest_villager_within(8.0)
	if nearest == null:
		return
	verb_fired.emit("yell", nearest.get_meta("villager_name"))


# E key: priority-ordered:
#   1. If holding an item -> drop it
#   2. If aimed at an interactable (well, apple tree) within range -> use it
#   3. If aimed at a takeable item -> pick it up
func _try_take_or_drop() -> void:
	if held_item != null:
		_drop_item()
		return
	if not ray.is_colliding():
		return
	var c: Node = ray.get_collider()
	while c != null:
		if c.has_meta("interactable_kind"):
			_use_interactable(c)
			return
		if c.has_meta("takeable_owner"):
			_take_item(c)
			return
		c = c.get_parent()


func _use_interactable(node: Node3D) -> void:
	var path := str(node.get_path())
	if _interact_cooldowns.has(path):
		return
	var kind: String = node.get_meta("interactable_kind")
	if kind == "sink":
		thirst = clampf(thirst - 0.5, 0.0, 1.0)
		_interact_cooldowns[path] = 2.0
		interactable_used.emit("sink", node)
	elif kind == "fridge":
		var remaining: int = node.get_meta("food_remaining", 6)
		if remaining <= 0:
			_interact_cooldowns[path] = 0.5
			return
		node.set_meta("food_remaining", remaining - 1)
		hunger = clampf(hunger - 0.4, 0.0, 1.0)
		_interact_cooldowns[path] = 1.5
		interactable_used.emit("fridge", node)
	elif kind == "couch":
		# Resting on a couch: drops fatigue a small amount per use, and is the
		# room for "watching tv" at home.
		fatigue = clampf(fatigue - 0.15, 0.0, 1.0)
		_interact_cooldowns[path] = 1.5
		interactable_used.emit("couch", node)
	elif kind == "shower":
		# Refresh — small fatigue and thirst bump down (water on the body).
		fatigue = clampf(fatigue - 0.10, 0.0, 1.0)
		_interact_cooldowns[path] = 2.0
		interactable_used.emit("shower", node)


func _take_item(item: Node3D) -> void:
	held_item = item
	# Disable physics on the item while held (it follows the camera in tick).
	if item.has_method("set_held"):
		item.set_held(true)
	item_taken.emit(item)


func _drop_item() -> void:
	if held_item == null:
		return
	if held_item.has_method("set_held"):
		held_item.set_held(false)
	# Drop slightly in front of the player
	var fwd := -camera.global_transform.basis.z
	held_item.global_position = global_position + fwd * 1.0 + Vector3.UP * 0.25
	item_dropped.emit(held_item)
	held_item = null


func _try_gift() -> void:
	var t := current_target_name()
	if t == "":
		return
	# Range-check the aimed villager
	var found_target: VillagerBody = null
	for child in get_parent().get_children():
		if child is VillagerBody and child.get_meta("villager_name") == t:
			if global_position.distance_to(child.global_position) <= GIFT_RANGE:
				found_target = child
			break
	if found_target == null:
		return
	if held_item != null:
		# Real gift — consume the item.
		var item := held_item
		held_item = null
		# Tell main.gd via signal so it can fire the right Sim event with item info
		item_dropped.emit(item)  # main.gd doesn't theft-check on drop
		item.queue_free()
		verb_fired.emit("gift", t)
	else:
		# No item — register as a smaller social act.
		verb_fired.emit("compliment", t)
