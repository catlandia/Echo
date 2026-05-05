# Per-villager body: humanoid silhouette (torso + head), simple daily-routine
# AI (walk between home, square, neighbour's house, idle, repeat). At night,
# they walk inside their own house and sleep next to a bed point. Per
# design-doc §9.1 alpha needs basic NPC-to-NPC life so villagers are not
# statues. Conversations with nearby villagers extend idle and turn the body
# to face the partner (or the player when they're close).
class_name VillagerBody extends CharacterBody3D


const WALK_SPEED      := 1.6
const ARRIVAL_RADIUS  := 0.7
const SLEEP_ARRIVAL   := 0.45
const RECOIL_DURATION := 0.4
const DOWNED_DURATION := 1.6
const FACE_PLAYER_RANGE := 4.5
const FLEE_SUSPICION    := 0.7
const FLEE_RANGE        := 8.0
const FLEE_SPEED_MULT   := 1.6


# ----- Per-villager identity -----

var villager_name: String = ""
var home_position: Vector3 = Vector3.ZERO   # door / outside front of the house
var sleep_position: Vector3 = Vector3.ZERO  # interior point inside the house

# Where to wander between (mutated externally by main.gd at spawn).
var square_position: Vector3 = Vector3.ZERO
var other_homes: Array = []

# References created in setup()
var torso_mesh: MeshInstance3D
var torso_material: StandardMaterial3D
var head_mesh: MeshInstance3D
var head_material: StandardMaterial3D    # also used for hands → "skin"
var hair_material: StandardMaterial3D
var visual_root: Node3D
var state_label: Label3D
var name_label: Label3D
var chat_label: Label3D
var pathway_label: Label3D
var hat_mesh: MeshInstance3D    # set by _apply_job_appearance, varies per job
var base_color: Color = Color.GRAY
var display_name: String = ""

# AnimationPlayer found inside an imported villager mesh (via ModelLoader).
# Null when the body is the procedural one or the import has no AnimationPlayer.
var anim_player: AnimationPlayer
var _current_anim: String = ""

# Reference to the root of the imported GLB once attached. Stored so the
# customizer can tweak its position/rotation/scale without touching the
# physics body or any other anchor (collider, labels, nav agent are unaffected).
var imported_model_root: Node3D = null

# Procedural skeletal animation (used when the imported skeleton isn't Mixamo
# but the user has saved a rig.json that tells us which bone is which limb).
# We rotate these bones with sin patterns in tick() to fake a walk cycle that
# works on any humanoid rig regardless of rest-pose orientation. Note:
# Skeleton3D.set_bone_pose_rotation operates on the POSE relative to REST —
# the skeleton multiplies rest * pose for the final transform itself, so we
# write only the delta (no rest-multiplication on our side, that was a bug).
var _proc_skel: Skeleton3D = null
var _proc_bone_leg_l: int = -1
var _proc_bone_leg_r: int = -1
var _proc_bone_arm_l: int = -1
var _proc_bone_arm_r: int = -1

# Limb pivots — rotated each frame to swing during walk, splay when downed,
# relax when sleeping. Each pivot is a Node3D parented to visual_root at the
# joint location; the actual limb mesh hangs off the pivot.
var left_shoulder: Node3D
var right_shoulder: Node3D
var left_hip: Node3D
var right_hip: Node3D

# Pathfinding
var nav_agent: NavigationAgent3D
var _last_nav_target: Vector3 = Vector3.INF
# Time the path was last force-refreshed (so dynamic obstacles get picked up
# even when the destination hasn't changed).
var _last_path_refresh_ms: int = 0

# Need-seeking: when a need is high, target a specific interactable instead of
# wandering. _seeking_kind is one of "sink", "fridge", "home_couch",
# "home_shower", "home_bed_pre", or "" for normal wander.
var _seeking_kind: String = ""
var _seeking_pos: Vector3 = Vector3.INF

# Home reference — set by main.gd after spawn. Used to read chair_pos / fire_pos
# meta for in-house routines.
var home_house: Node3D

# Action pause: when a villager arrives at a need-target they don't fire the
# event instantly anymore — they pause 3s so the activity is visible.
var _action_kind: String = ""
var _action_until_ms: int = 0

# Cache of player position from the last tick, used in _pick_new_target.
var _player_pos: Vector3 = Vector3.ZERO

# Job system
var job: String = ""
var work_anchor: Vector3 = Vector3.INF
var patrol_route: Array = []
var _patrol_idx: int = 0

# Commute system — set by main.gd for villagers who own a car. The car is
# parked at home; the villager walks to it at work_start and rides it to
# work_drop_pos, where they get out and walk to their actual desk. Reverse at
# work_end. Non-commuters leave assigned_car == null and stick to walking.
var assigned_car: Node = null
var car_pickup_pos: Vector3 = Vector3.INF   # where the car waits at home
var car_work_drop_pos: Vector3 = Vector3.INF # parking near the office
var commute_state: String = "normal"        # "normal", "walking_to_car", "in_car"

const JOB_HOURS := {
	"barista":       Vector2(6.5 / 24.0, 14.5 / 24.0),
	"cashier":       Vector2(8.0 / 24.0, 17.0 / 24.0),
	"office_worker": Vector2(9.0 / 24.0, 17.5 / 24.0),
	"security":      Vector2(0.0, 1.0),  # always on patrol
	"nurse":         Vector2(9.0 / 24.0, 19.0 / 24.0),
	"shopkeeper":    Vector2(8.0 / 24.0, 18.0 / 24.0),
	"homemaker":     Vector2(7.0 / 24.0, 21.0 / 24.0),
}


# ----- AI state -----

enum AIState { WALKING, IDLE, DOWNED, RECOILING, SLEEPING }

var ai_state: AIState = AIState.IDLE
var current_target: Vector3 = Vector3.ZERO
var idle_until_ms: int = 0
var ai_until_ms: int = 0
var bob_phase: float = 0.0

# Conversation state — set externally by main.gd
var conversation_partner: VillagerBody = null


# ----- Setup -----

func setup(n: String, color: Color, home: Vector3, sleep: Vector3) -> void:
	villager_name = n
	base_color = color
	home_position = home
	sleep_position = sleep
	current_target = home

	# Deterministic per-name appearance variety so each of the 5 looks
	# distinct: head size, skin tone, hair color/style, torso proportions.
	var rng := RandomNumberGenerator.new()
	rng.seed = abs(n.hash())
	var head_scale: float = rng.randf_range(0.92, 1.10)
	var skin_tone: Color = Color(rng.randf_range(0.70, 0.94),
								  rng.randf_range(0.55, 0.78),
								  rng.randf_range(0.45, 0.65))
	var hair_options := [
		Color(0.18, 0.12, 0.08),  # near-black
		Color(0.42, 0.28, 0.16),  # brown
		Color(0.62, 0.50, 0.30),  # blond
		Color(0.30, 0.20, 0.16),  # dark brown
		Color(0.55, 0.40, 0.22),  # auburn
	]
	var hair_color: Color = hair_options[rng.randi() % hair_options.size()]
	var torso_w: float = rng.randf_range(0.50, 0.62)
	var torso_d: float = rng.randf_range(0.32, 0.42)

	var caps := CapsuleShape3D.new()
	caps.radius = 0.30
	caps.height = 1.6
	var cs := CollisionShape3D.new()
	cs.shape = caps
	cs.position.y = 0.85
	add_child(cs)

	visual_root = Node3D.new()
	add_child(visual_root)

	# Model-import slot. If the user has dropped an external mesh at
	# res://models/villager_<lowercase_name>.glb (or villager_default.glb),
	# load it as the visual and skip building the procedural humanoid. The
	# rest of the body (collision, labels, nav agent) is unaffected.
	imported_model_root = ModelLoader.attach_villager_model(visual_root, n)
	if imported_model_root != null:
		# Apply persisted alignment from user://model_alignment.json so the
		# imported mesh sits flush with the body's feet and faces the right way.
		var rec: Dictionary = ModelAlignmentStore.entry_for(n)
		apply_model_alignment(rec["offset"], rec["yaw_deg"], rec["scale"])
		_setup_labels_and_nav(n)
		set_meta("villager_name", n)
		_find_imported_animation_player()
		_setup_procedural_skeleton(n)
		return

	# Torso — varied width/depth per villager
	torso_mesh = MeshInstance3D.new()
	var tbm := BoxMesh.new()
	tbm.size = Vector3(torso_w, 0.75, torso_d)
	torso_mesh.mesh = tbm
	torso_material = StandardMaterial3D.new()
	torso_material.albedo_color = color
	torso_material.roughness = 0.85
	torso_mesh.material_override = torso_material
	torso_mesh.position.y = 1.0
	visual_root.add_child(torso_mesh)

	# Head — varied scale and skin tone
	head_mesh = MeshInstance3D.new()
	var hbm := BoxMesh.new()
	hbm.size = Vector3(0.32, 0.32, 0.32)
	head_mesh.mesh = hbm
	head_material = StandardMaterial3D.new()
	head_material.albedo_color = skin_tone
	head_material.roughness = 0.75
	head_mesh.material_override = head_material
	head_mesh.position.y = 1.55
	head_mesh.scale = Vector3(head_scale, head_scale, head_scale)
	visual_root.add_child(head_mesh)

	# Hair patch — varied color (material stored as member so the customizer
	# can recolor it later via apply_customization).
	var hair := MeshInstance3D.new()
	var hairbm := BoxMesh.new()
	hairbm.size = Vector3(0.34, 0.08, 0.34)
	hair.mesh = hairbm
	hair_material = StandardMaterial3D.new()
	hair_material.albedo_color = hair_color
	hair_material.roughness = 0.95
	hair.material_override = hair_material
	hair.position.y = 1.71
	hair.scale = Vector3(head_scale, head_scale, head_scale)
	visual_root.add_child(hair)

	# Eyes — pushed slightly past the head's front face so they don't z-fight
	# with the head box (head front sits at z = -0.16 × head_scale).
	for sx in [-1, 1]:
		var eye := MeshInstance3D.new()
		var ebm := BoxMesh.new()
		ebm.size = Vector3(0.045, 0.05, 0.02)
		eye.mesh = ebm
		var emat := StandardMaterial3D.new()
		emat.albedo_color = Color(0.10, 0.08, 0.06)
		eye.material_override = emat
		eye.position = Vector3(0.07 * sx * head_scale, 1.57, -0.185 * head_scale)
		visual_root.add_child(eye)

	# Nose — small skin-colored box protruding from the centre of the face.
	# This is the body's unambiguous front-direction indicator: even if the user
	# can't see eyes from across the street, the silhouette of the head will
	# show which way the villager is facing.
	var nose := MeshInstance3D.new()
	var nbm := BoxMesh.new()
	nbm.size = Vector3(0.06, 0.08, 0.06)
	nose.mesh = nbm
	nose.material_override = head_material
	nose.position = Vector3(0.0, 1.51, -0.20 * head_scale)
	visual_root.add_child(nose)

	# ----- Limbs -----
	# Each pivot sits at the joint; the mesh hangs below the pivot so rotating
	# the pivot swings the limb naturally.
	left_shoulder = Node3D.new()
	left_shoulder.position = Vector3(-0.32, 1.32, 0)
	visual_root.add_child(left_shoulder)
	_make_limb(left_shoulder, color, Vector3(0.13, 0.50, 0.18), Vector3(0, -0.27, 0))

	right_shoulder = Node3D.new()
	right_shoulder.position = Vector3(0.32, 1.32, 0)
	visual_root.add_child(right_shoulder)
	_make_limb(right_shoulder, color, Vector3(0.13, 0.50, 0.18), Vector3(0, -0.27, 0))

	left_hip = Node3D.new()
	left_hip.position = Vector3(-0.16, 0.62, 0)
	visual_root.add_child(left_hip)
	_make_limb(left_hip, color.darkened(0.25), Vector3(0.18, 0.58, 0.20), Vector3(0, -0.30, 0))

	right_hip = Node3D.new()
	right_hip.position = Vector3(0.16, 0.62, 0)
	visual_root.add_child(right_hip)
	_make_limb(right_hip, color.darkened(0.25), Vector3(0.18, 0.58, 0.20), Vector3(0, -0.30, 0))

	# Hands at the ends of the arms (children of the shoulders, swing with arm).
	# Shared material with the head so apply_customization recolors them in lockstep.
	_make_hand(left_shoulder, head_material)
	_make_hand(right_shoulder, head_material)
	# Feet at the bottoms of the legs (slight forward offset to read as feet)
	_make_foot(left_hip)
	_make_foot(right_hip)

	# Belt — thin leather strip across the bottom of the torso
	var belt := MeshInstance3D.new()
	var belt_bm := BoxMesh.new()
	belt_bm.size = Vector3(torso_w + 0.025, 0.06, torso_d + 0.025)
	belt.mesh = belt_bm
	var belt_mat := StandardMaterial3D.new()
	belt_mat.albedo_color = Color(0.28, 0.18, 0.10)
	belt_mat.roughness = 1.0
	belt.material_override = belt_mat
	belt.position.y = 0.70
	visual_root.add_child(belt)

	# Chest stripe / collar — a vertical contrasting box ON THE FRONT of the
	# torso. This makes it impossible to mistake which way a villager is
	# facing: the stripe is always on the side they're looking toward.
	var chest := MeshInstance3D.new()
	var chest_bm := BoxMesh.new()
	chest_bm.size = Vector3(0.06, 0.50, 0.025)
	chest.mesh = chest_bm
	var chest_mat := StandardMaterial3D.new()
	chest_mat.albedo_color = color.darkened(0.45)
	chest_mat.roughness = 0.8
	chest.material_override = chest_mat
	# Push the stripe a hair past the front face so it doesn't z-fight.
	chest.position = Vector3(0.0, 1.10, -torso_d / 2.0 - 0.005)
	visual_root.add_child(chest)

	_setup_labels_and_nav(n)
	set_meta("villager_name", n)


func _setup_labels_and_nav(n: String) -> void:
	name_label = Label3D.new()
	name_label.text = n
	name_label.position.y = 2.05
	name_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	name_label.no_depth_test = true
	name_label.font_size = 28
	name_label.outline_size = 6
	add_child(name_label)

	state_label = Label3D.new()
	state_label.text = ""
	state_label.position.y = 1.85
	state_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	state_label.no_depth_test = true
	state_label.font_size = 18
	state_label.outline_size = 4
	state_label.modulate = Color(1, 1, 0.85)
	add_child(state_label)

	chat_label = Label3D.new()
	chat_label.text = "..."
	chat_label.position = Vector3(0.45, 1.85, 0)
	chat_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	chat_label.no_depth_test = true
	chat_label.font_size = 24
	chat_label.outline_size = 4
	chat_label.modulate = Color(0.9, 0.95, 1.0)
	chat_label.visible = false
	add_child(chat_label)

	pathway_label = Label3D.new()
	pathway_label.text = ""
	pathway_label.position.y = 2.32
	pathway_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	pathway_label.no_depth_test = true
	pathway_label.font_size = 16
	pathway_label.outline_size = 4
	add_child(pathway_label)

	nav_agent = NavigationAgent3D.new()
	nav_agent.path_desired_distance = 0.4
	nav_agent.target_desired_distance = 0.5
	nav_agent.radius = 0.32
	nav_agent.height = 1.7
	# Avoidance OFF — we let paths route around the player obstacle and
	# everything else fall through to physics-collision. RVO at velocity
	# level was causing constant nudging which felt twitchy in The Sims-style
	# behaviour; villagers should walk a clean line and only adjust when their
	# planned path passes through a navigation obstacle.
	nav_agent.avoidance_enabled = false
	nav_agent.max_speed = WALK_SPEED * 4.0
	add_child(nav_agent)


# ----- Imported model: animation hook -----

# Look up the leg and arm bone indices from the saved rig.json so we can
# drive them procedurally in tick() — gives non-Mixamo rigs a real walk
# cycle without needing animation retargeting math (which requires per-bone
# rest-pose alignment that varies across DCC tools).
func _setup_procedural_skeleton(p_name: String) -> void:
	_proc_skel = ModelLoader._find_skeleton(imported_model_root)
	if _proc_skel == null:
		return
	var rig_map: Dictionary = RigStore.entry_for(p_name)
	if rig_map.is_empty():
		return
	_proc_bone_leg_l = _proc_skel.find_bone(String(rig_map.get("mixamorig_LeftUpLeg", "")))
	_proc_bone_leg_r = _proc_skel.find_bone(String(rig_map.get("mixamorig_RightUpLeg", "")))
	_proc_bone_arm_l = _proc_skel.find_bone(String(rig_map.get("mixamorig_LeftArm", "")))
	_proc_bone_arm_r = _proc_skel.find_bone(String(rig_map.get("mixamorig_RightArm", "")))


# Drive the legs/arms with a sin-pattern swing. Called from tick() during
# WALKING. set_bone_pose_rotation already operates as a delta on top of the
# bone's rest pose (the skeleton itself does rest * pose), so we write the
# raw swing quaternion directly — multiplying by rest here would apply rest
# twice and contort the limb.
func _drive_procedural_walk(amount: float) -> void:
	if _proc_skel == null:
		return
	var leg_swing: float = sin(bob_phase) * amount
	var arm_swing: float = sin(bob_phase) * amount * 0.7
	if _proc_bone_leg_l >= 0:
		_proc_skel.set_bone_pose_rotation(_proc_bone_leg_l,
			Quaternion(Vector3(1, 0, 0), leg_swing))
	if _proc_bone_leg_r >= 0:
		_proc_skel.set_bone_pose_rotation(_proc_bone_leg_r,
			Quaternion(Vector3(1, 0, 0), -leg_swing))
	if _proc_bone_arm_l >= 0:
		_proc_skel.set_bone_pose_rotation(_proc_bone_arm_l,
			Quaternion(Vector3(1, 0, 0), -arm_swing))
	if _proc_bone_arm_r >= 0:
		_proc_skel.set_bone_pose_rotation(_proc_bone_arm_r,
			Quaternion(Vector3(1, 0, 0), arm_swing))


# When idle, snap the bones back to identity-pose so the limb returns to
# rest. The skeleton multiplies rest * pose, so identity-pose = rest.
func _drive_procedural_idle() -> void:
	if _proc_skel == null:
		return
	if _proc_bone_leg_l >= 0:
		_proc_skel.set_bone_pose_rotation(_proc_bone_leg_l, Quaternion.IDENTITY)
	if _proc_bone_leg_r >= 0:
		_proc_skel.set_bone_pose_rotation(_proc_bone_leg_r, Quaternion.IDENTITY)
	if _proc_bone_arm_l >= 0:
		_proc_skel.set_bone_pose_rotation(_proc_bone_arm_l, Quaternion.IDENTITY)
	if _proc_bone_arm_r >= 0:
		_proc_skel.set_bone_pose_rotation(_proc_bone_arm_r, Quaternion.IDENTITY)


# Externally-callable for the customize preview where tick() is disabled. It
# just advances bob_phase + drives the walk pose so the user can see the
# limbs swinging while editing the rig.
func preview_drive_walk(delta: float) -> void:
	bob_phase += delta * 8.0
	_drive_procedural_walk(0.6)


func _find_imported_animation_player() -> void:
	# Walk visual_root's subtree for the first AnimationPlayer.
	var stack: Array = [visual_root]
	while stack.size() > 0:
		var n: Node = stack.pop_back()
		if n is AnimationPlayer:
			anim_player = n
			# One-time per villager: print which clips this rig actually has,
			# so the user can see whether their authored names matched the
			# convention (idle / walk / sleep_loop / etc.).
			var clips: Array = anim_player.get_animation_list()
			print("[Echo/ModelLoader]   %s anim clips: %s" % [
				villager_name, ", ".join(clips) if clips.size() > 0 else "(none)"])
			# Default to "idle" if present, else whatever the player loads with.
			if anim_player.has_animation("idle"):
				anim_player.play("idle")
				_current_anim = "idle"
			return
		for ch in n.get_children():
			stack.append(ch)
	# No AnimationPlayer at all — the imported mesh will pose statically.
	print("[Echo/ModelLoader]   %s: no AnimationPlayer in imported model (will be static)" % villager_name)


# Returns true when the body is using an imported mesh that ships without an
# AnimationPlayer. In that case we drive visual_root with code in tick() so
# the mesh isn't a frozen statue. When anim_player IS present, we leave the
# transform alone so the authored clips win.
func _is_imported_unanimated() -> bool:
	return imported_model_root != null and anim_player == null


func _drive_animation() -> void:
	# Map current AI/action state to a clip name and play if it exists.
	# Silent fallback: missing clips → reuse "idle".
	if anim_player == null:
		return
	var want: String = "idle"
	match ai_state:
		AIState.SLEEPING:
			want = "sleep_loop"
		AIState.DOWNED:
			want = "downed_loop"
		AIState.RECOILING:
			want = "recoil"
		AIState.WALKING:
			want = "walk"
		AIState.IDLE:
			if _action_kind == "home_couch":
				want = "sit_idle"
			elif _action_kind == "home_phone":
				want = "phone_idle"
			elif _action_kind == "home_shower":
				want = "shower_idle"
			elif _is_work_hours() and work_anchor != Vector3.INF \
					and global_position.distance_to(work_anchor) < 1.6:
				match job:
					"barista":
						want = "pour"
					"cashier", "shopkeeper":
						want = "at_register"
					"office_worker":
						want = "at_desk"
					_:
						want = "idle"
			else:
				want = "idle"
	if want == _current_anim:
		return
	# Fall back to "idle" if requested clip is missing.
	if not anim_player.has_animation(want):
		want = "idle"
		if want == _current_anim:
			return
		if not anim_player.has_animation("idle"):
			return
	anim_player.play(want, 0.15)
	_current_anim = want


# ----- Imported-model alignment -----

# Apply per-villager visual offset / rotation / scale to the imported GLB.
# Only the imported_model_root's local transform is touched, so the body's
# collider, labels, navigation agent, and AI never move with these tweaks.
func apply_model_alignment(offset: Vector3, yaw_deg: float, scale: float) -> void:
	if imported_model_root == null:
		return
	imported_model_root.position = offset
	imported_model_root.rotation.y = deg_to_rad(yaw_deg)
	var s: float = max(0.05, scale)
	imported_model_root.scale = Vector3(s, s, s)


# ----- Customization (called by main.gd after setup) -----

# Override appearance per the customize menu's saved record. All four args are
# optional; pass null/empty to keep the default. Only affects the procedural
# body — imported meshes use their own materials.
func apply_customization(skin: Variant, hair: Variant, shirt: Variant, p_display_name: String) -> void:
	if p_display_name != "" and name_label != null:
		display_name = p_display_name
		name_label.text = p_display_name
	if torso_material != null and shirt is Color:
		base_color = shirt
		torso_material.albedo_color = shirt
	if head_material != null and skin is Color:
		head_material.albedo_color = skin
	if hair_material != null and hair is Color:
		hair_material.albedo_color = hair


func _make_limb(pivot: Node3D, color: Color, size: Vector3, mesh_offset: Vector3) -> void:
	var m := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	m.mesh = bm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.85
	m.material_override = mat
	m.position = mesh_offset
	pivot.add_child(m)


func _make_hand(arm_pivot: Node3D, mat: StandardMaterial3D) -> void:
	var hand := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.14, 0.13, 0.14)
	hand.mesh = bm
	hand.material_override = mat
	# Position at the bottom of the arm mesh (mesh size y=0.50, offset y=-0.27)
	# so y_local = -0.27 - 0.25 - 0.06 ≈ -0.58
	hand.position = Vector3(0, -0.58, 0)
	arm_pivot.add_child(hand)


func _make_foot(hip_pivot: Node3D) -> void:
	var foot := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.20, 0.09, 0.30)
	foot.mesh = bm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.20, 0.14, 0.10)  # dark leather
	mat.roughness = 0.95
	foot.material_override = mat
	# Bottom of leg mesh (size y=0.58, offset y=-0.30) plus slight forward shift.
	foot.position = Vector3(0, -0.63, 0.06)
	hip_pivot.add_child(foot)


# ----- Per-frame -----

func tick(delta: float, is_night: bool, player_pos: Vector3) -> void:
	_player_pos = player_pos
	var now := Time.get_ticks_msec()

	# Commute override: when riding in a car, the vehicle owns our position.
	# Hide the body so we don't visually overlap the car mesh.
	if commute_state == "in_car":
		if assigned_car != null and is_instance_valid(assigned_car):
			global_position = assigned_car.global_position + Vector3(0.0, 0.6, 0.0)
		velocity = Vector3.ZERO
		if visual_root != null and visual_root.visible:
			visual_root.visible = false
		return
	# Coming back from a ride — make sure we're visible again.
	if visual_root != null and not visual_root.visible:
		visual_root.visible = true

	if ai_state == AIState.RECOILING and now >= ai_until_ms:
		ai_state = AIState.IDLE
	if ai_state == AIState.DOWNED and now >= ai_until_ms:
		ai_state = AIState.IDLE
		if visual_root:
			visual_root.rotation.z = 0.0

	# Decide nighttime target. At night, walk to bed (inside house). During day,
	# the existing wander logic picks targets.
	if is_night and ai_state != AIState.DOWNED and ai_state != AIState.RECOILING:
		# At night, override target to be the interior bed.
		current_target = sleep_position
		var d_sleep := global_position.distance_to(sleep_position)
		if d_sleep < SLEEP_ARRIVAL:
			ai_state = AIState.SLEEPING
		elif ai_state == AIState.SLEEPING:
			# Got moved (e.g. punched out of bed) but not far — stay sleeping if
			# we're still close-ish.
			if d_sleep > 1.5:
				ai_state = AIState.WALKING
		elif ai_state != AIState.WALKING:
			ai_state = AIState.WALKING
	elif not is_night and ai_state == AIState.SLEEPING:
		ai_state = AIState.IDLE
		idle_until_ms = now + 1500

	# Movement
	if ai_state == AIState.DOWNED:
		velocity.x = move_toward(velocity.x, 0, 8.0 * delta)
		velocity.z = move_toward(velocity.z, 0, 8.0 * delta)
	elif ai_state == AIState.RECOILING:
		velocity.x = move_toward(velocity.x, 0, 4.0 * delta)
		velocity.z = move_toward(velocity.z, 0, 4.0 * delta)
	elif ai_state == AIState.SLEEPING:
		velocity.x = 0
		velocity.z = 0
		# Lay down: tilt visual root slightly
		if visual_root:
			visual_root.rotation.x = lerp(visual_root.rotation.x, -0.4, 4.0 * delta)
	else:
		_drive_walk(delta, now)
		if visual_root:
			# Subtle forward lean for imported meshes that aren't being driven
			# by an AnimationPlayer — reads as "moving with intent" instead
			# of standing perfectly upright. Procedural bodies + meshes with
			# real walk clips skip this.
			var lean_target: float = 0.0
			if ai_state == AIState.WALKING and _is_imported_unanimated():
				lean_target = 0.06
			visual_root.rotation.x = lerp(visual_root.rotation.x, lean_target, 6.0 * delta)

	# Conversation: stay put and face partner
	if conversation_partner != null and ai_state == AIState.IDLE:
		_face(conversation_partner.global_position)
		idle_until_ms = max(idle_until_ms, now + 2000)
	elif ai_state == AIState.IDLE and player_pos.distance_to(global_position) < FACE_PLAYER_RANGE:
		_face(player_pos)

	# Flee response: high suspicion + player close → back away regardless of AI plan
	if not is_busy() and conversation_partner == null:
		var brain = Sim.find(villager_name)
		if brain != null:
			var susp: float = brain.state.suspicion_of.get("player", 0.0)
			var d := global_position.distance_to(player_pos)
			if susp > FLEE_SUSPICION and d < FLEE_RANGE:
				var away := global_position - player_pos
				away.y = 0
				if away.length() > 0.05:
					away = away.normalized()
					var flee_spd: float = WALK_SPEED * FLEE_SPEED_MULT * Sim.time_scale
					velocity.x = away.x * flee_spd
					velocity.z = away.z * flee_spd
					ai_state = AIState.WALKING
					_face(global_position - away)  # face the threat — backing away

	# Walking bob + limb swing
	if ai_state == AIState.WALKING and visual_root:
		bob_phase += delta * 8.0
		visual_root.position.y = sin(bob_phase * 2.0) * 0.04
		var leg_swing: float = sin(bob_phase) * 0.55
		var arm_swing: float = sin(bob_phase) * 0.40
		if left_hip:       left_hip.rotation.x       = leg_swing
		if right_hip:      right_hip.rotation.x      = -leg_swing
		# Arms swing opposite to legs (left arm forward when right leg forward)
		if left_shoulder:  left_shoulder.rotation.x  = -arm_swing
		if right_shoulder: right_shoulder.rotation.x = arm_swing
		# Procedural side-to-side rock for imported meshes — gives them a
		# walking gait without bones. Half the bob frequency reads as a
		# weight-shift between feet rather than a frantic jiggle.
		if _is_imported_unanimated():
			visual_root.rotation.z = sin(bob_phase * 0.5) * 0.06
		# If we have a saved rig that resolved to actual bones, swing them.
		_drive_procedural_walk(0.45)
	elif ai_state == AIState.SLEEPING:
		# Lying down, arms relaxed slightly behind, legs together
		if left_shoulder:  left_shoulder.rotation.x  = lerp(left_shoulder.rotation.x,  0.18, 4.0 * delta)
		if right_shoulder: right_shoulder.rotation.x = lerp(right_shoulder.rotation.x, 0.18, 4.0 * delta)
		if left_hip:       left_hip.rotation.x       = lerp(left_hip.rotation.x,       0.0,  6.0 * delta)
		if right_hip:      right_hip.rotation.x      = lerp(right_hip.rotation.x,      0.0,  6.0 * delta)
		if visual_root:
			visual_root.position.y = lerp(visual_root.position.y, 0.0, 6.0 * delta)
	elif ai_state == AIState.DOWNED:
		# Splayed limbs — they hit the ground hard
		if left_shoulder:  left_shoulder.rotation.x  = lerp(left_shoulder.rotation.x,  -1.4, 8.0 * delta)
		if right_shoulder: right_shoulder.rotation.x = lerp(right_shoulder.rotation.x,  1.4, 8.0 * delta)
		if left_hip:       left_hip.rotation.x       = lerp(left_hip.rotation.x,       -0.6, 8.0 * delta)
		if right_hip:      right_hip.rotation.x      = lerp(right_hip.rotation.x,       0.6, 8.0 * delta)
		if visual_root:
			visual_root.position.y = lerp(visual_root.position.y, 0.0, 6.0 * delta)
	elif visual_root:
		# Idle — settle limbs back to neutral and lerp the walking-rock back to 0.
		var idle_target_y: float = 0.0
		if _is_imported_unanimated():
			# Subtle 16-bpm breathing for imported meshes — tiny vertical
			# oscillation so the body looks alive while standing still.
			var t: float = Time.get_ticks_msec() / 1000.0
			idle_target_y = sin(t * 1.05) * 0.012
		visual_root.position.y = lerp(visual_root.position.y, idle_target_y, 6.0 * delta)
		visual_root.rotation.z = lerp(visual_root.rotation.z, 0.0, 6.0 * delta)
		if left_shoulder:  left_shoulder.rotation.x  = lerp(left_shoulder.rotation.x,  0.0, 6.0 * delta)
		if right_shoulder: right_shoulder.rotation.x = lerp(right_shoulder.rotation.x, 0.0, 6.0 * delta)
		if left_hip:       left_hip.rotation.x       = lerp(left_hip.rotation.x,       0.0, 6.0 * delta)
		if right_hip:      right_hip.rotation.x      = lerp(right_hip.rotation.x,      0.0, 6.0 * delta)
		# Reset imported skeleton bones to rest while idling.
		_drive_procedural_idle()
		bob_phase = 0.0

	# Drive the imported AnimationPlayer (no-op for procedural bodies).
	_drive_animation()

	# Gravity
	if not is_on_floor():
		velocity.y -= 9.8 * delta
	move_and_slide()


func _drive_walk(delta: float, now: int) -> void:
	# Push our destination into the agent. The agent runs an async path query
	# whenever target_position changes; we also force-refresh every 1.2s so
	# stale paths catch up to moved obstacles. Slower than before — re-
	# planning every frame causes oscillation and the "constantly figuring
	# it out on the way" feel. Once a path is chosen we stick with it.
	if commute_state == "in_car":
		return
	var path_dirty: bool = current_target.distance_to(_last_nav_target) > 0.1 \
			or now - _last_path_refresh_ms > 1200
	if path_dirty:
		nav_agent.target_position = current_target
		_last_nav_target = current_target
		_last_path_refresh_ms = now

	var to_target := current_target - global_position
	to_target.y = 0
	var dist := to_target.length()

	# Targets at well / apple tree / oven all have static colliders that the
	# navmesh routes AROUND — the agent can't reach the center, only the rim.
	# So loosen the arrival check for those cases.
	var arrival_check: float = ARRIVAL_RADIUS
	if _seeking_kind != "":
		arrival_check = 1.6
	elif commute_state == "walking_to_car":
		# A car is a big static body — the navmesh agent_radius keeps us ~1.0m
		# off centre. Use a roomy arrival check so we don't stand frozen 1.5m
		# from our own car waiting for the radius to converge.
		arrival_check = 2.4
	elif _is_work_hours() and job != "" and patrol_route.is_empty():
		arrival_check = 1.4

	if dist < arrival_check:
		velocity.x = 0
		velocity.z = 0
		# Reached our parked car — climb in and let it drive us.
		if commute_state == "walking_to_car" and assigned_car != null and is_instance_valid(assigned_car):
			_enter_car()
			return
		# Just arrived at a need-target → start an action pause. Visible bend-
		# forward pose. Brain event fires when the action completes (for need
		# kinds — home routines just spend time without firing brain events).
		if _seeking_kind != "" and _action_kind == "":
			_action_kind = _seeking_kind
			var dur: int = 3000
			if _action_kind == "home_couch":
				dur = 9000
			elif _action_kind == "home_shower":
				dur = 4500
			elif _action_kind == "home_phone":
				dur = 6000
			_action_until_ms = now + dur
			_seeking_kind = ""
		if ai_state != AIState.IDLE:
			ai_state = AIState.IDLE
			idle_until_ms = now + randi_range(2500, 5000)
		# Hold the action pose; finalize when timer expires.
		if _action_kind != "":
			if visual_root:
				var lean: float = -0.32
				if _action_kind == "home_couch":
					lean = -0.55     # slouched on the couch
				elif _action_kind == "home_phone":
					lean = -0.12     # head bent looking at phone
				elif _action_kind == "home_shower":
					lean = 0.0       # standing upright
				visual_root.rotation.x = lerp(visual_root.rotation.x, lean, 5.0 * delta)
			if now >= _action_until_ms:
				_finalize_action()
			return
		else:
			if visual_root and abs(visual_root.rotation.x) > 0.001:
				visual_root.rotation.x = lerp(visual_root.rotation.x, 0.0, 6.0 * delta)
		if now >= idle_until_ms and conversation_partner == null:
			# When idle at home, occasionally do a home routine. Kept at 25%
			# so villagers are mostly out and visible on the street rather
			# than tucked away inside their house posing on the couch.
			if _at_home() and home_house != null and randf() < 0.25:
				_start_home_activity()
			else:
				_pick_new_target()
			ai_state = AIState.WALKING
			idle_until_ms = now + randi_range(2500, 5000)
	else:
		ai_state = AIState.WALKING
		var next_pos: Vector3 = nav_agent.get_next_path_position()
		var dir := next_pos - global_position
		dir.y = 0
		# Fallback to straight-line motion when the agent's next waypoint
		# coincides with our position (path query still computing or path is
		# degenerate). Standing still here was causing villagers to freeze
		# permanently when the navmesh state was momentarily inconsistent.
		# Better: walk toward the target and let physics handle collisions.
		if dir.length() < 0.05:
			dir = to_target.normalized()
		else:
			dir = dir.normalized()
		var spd: float = WALK_SPEED * Sim.time_scale
		velocity.x = dir.x * spd
		velocity.z = dir.z * spd
		_face(global_position + dir)


func _pick_new_target() -> void:
	# Priority order:
	#   1. Commute — if we own a car and the time/position calls for a ride
	#   2. Critical needs → seek interactable
	#   3. Work hours → go to work
	#   4. High affection toward player → approach the player
	#   5. Random wander
	_seeking_kind = ""
	var brain = Sim.find(villager_name)

	# ----- Commute decision -----
	if assigned_car != null and is_instance_valid(assigned_car) and JOB_HOURS.has(job):
		var hours: Vector2 = JOB_HOURS[job]
		var t: float = Sim.time_of_day
		var should_be_at_work: bool = t >= hours.x and t < hours.y
		var d_work: float = INF if work_anchor == Vector3.INF else global_position.distance_to(work_anchor)
		var d_home: float = global_position.distance_to(home_position)
		if should_be_at_work and d_work > 6.0 and commute_state == "normal":
			# Time to head to work — walk to our parked car.
			commute_state = "walking_to_car"
			current_target = assigned_car.global_position
			return
		if not should_be_at_work and d_home > 6.0 and d_work < 6.0 and commute_state == "normal":
			# End of shift — walk to the car at the office.
			commute_state = "walking_to_car"
			current_target = assigned_car.global_position
			return
		if commute_state == "walking_to_car":
			current_target = assigned_car.global_position
			return

	# Needs trump everything — even working villagers stop to drink if dying of thirst.
	if brain != null:
		var n: Dictionary = brain.state.needs
		var thirst: float = float(n.get("water", 0.0))
		var hunger: float = float(n.get("food",  0.0))
		var seek := ""
		if thirst > 0.7 and thirst >= hunger:
			seek = "sink"
		elif hunger > 0.65:
			seek = "fridge"
		if seek != "":
			# Prefer a sink/fridge inside the villager's own home if they have one,
			# otherwise the nearest in the world (café, shop, neighbour's place).
			var pos := _find_home_interactable(seek)
			if pos.x == INF:
				pos = _find_nearest_interactable(seek)
			if pos.x != INF:
				_seeking_kind = seek
				_seeking_pos = pos
				current_target = pos
				return

	# Work hours → go to job target
	if _is_work_hours():
		var work_target := _pick_work_target(brain)
		if work_target != Vector3.INF:
			current_target = work_target
			return

	# Strongly-bonded villagers occasionally drift toward the player. Bumped
	# the threshold to 0.8 (was 0.5) so casual greets/gifts don't make every
	# villager bee-line over and follow you like zombies. The 50% randomized
	# probability gate further breaks up cluster behaviour.
	if brain != null:
		var aff_player: float = float(brain.state.affection_of.get("player", 0.0))
		var d_player: float = global_position.distance_to(_player_pos)
		if aff_player > 0.8 and d_player < 14.0 and d_player > 2.5 and randf() < 0.5:
			var dir: Vector3 = _player_pos - global_position
			dir.y = 0
			current_target = global_position + dir.normalized() * (d_player - 2.5)
			return

	# Random wander fallback. Lower the "stay home" probability so the streets
	# actually have foot-traffic. If the picked target is where we already
	# stand OR is right on top of the player (which would look like
	# zombie-following), retry up to 4 times with different buckets.
	for retry in 4:
		var r := randf()
		if r < 0.18:
			current_target = home_position
		elif r < 0.55:
			current_target = square_position + Vector3(randf_range(-3.5, 3.5), 0.0, randf_range(-2.5, 2.5))
		elif r < 0.85 and other_homes.size() > 0:
			current_target = other_homes[randi() % other_homes.size()]
		else:
			# A random spot along Main Street's sidewalk — gives villagers a
			# reason to walk past each other and bump into conversations.
			var sw_z: float = 4.5 if randf() < 0.5 else -4.5
			current_target = Vector3(randf_range(-30.0, 30.0), 0.0, sw_z)
		# Accept the target if it's far enough from our current position AND
		# not anchored next to where the player is standing.
		var ok_dist: bool = current_target.distance_to(global_position) > 1.5
		var not_near_player: bool = current_target.distance_to(_player_pos) > 6.0
		if ok_dist and not_near_player:
			break


func set_job(j: String, anchor: Vector3) -> void:
	job = j
	work_anchor = anchor
	patrol_route = []
	_apply_job_appearance()


# Wire this villager up as a commuter. assign_commute_car must be called after
# the car has been added to the scene tree (so global_position is valid).
func assign_commute_car(car: Node, pickup: Vector3, work_drop: Vector3) -> void:
	assigned_car = car
	car_pickup_pos = pickup
	car_work_drop_pos = work_drop


func _enter_car() -> void:
	if assigned_car == null or not is_instance_valid(assigned_car):
		return
	commute_state = "in_car"
	velocity = Vector3.ZERO
	if visual_root != null:
		visual_root.visible = false
	# Decide where the car should drive us based on what time it is.
	var hours: Vector2 = JOB_HOURS.get(job, Vector2(0.0, 1.0))
	var t: float = Sim.time_of_day
	var dest: Vector3
	var exit: Vector3
	if t >= hours.x and t < hours.y:
		# Off to work.
		dest = car_work_drop_pos
		exit = car_work_drop_pos
	else:
		# Heading home.
		dest = car_pickup_pos
		exit = car_pickup_pos
	if assigned_car.has_method("start_commute"):
		assigned_car.start_commute(self, dest, exit)


# Called by Vehicle.tick when the car arrives at its destination. Resumes the
# normal AI loop with the villager standing on the curb beside the car.
func exit_car(at_pos: Vector3) -> void:
	commute_state = "normal"
	# Plant ourselves on the kerb a metre to the side of the car.
	global_position = at_pos + Vector3(1.5, 0.0, 0.0)
	velocity = Vector3.ZERO
	if visual_root != null:
		visual_root.visible = true
	ai_state = AIState.IDLE
	idle_until_ms = Time.get_ticks_msec() + 600
	# Force _pick_new_target on the next tick by flagging that we just arrived.
	current_target = global_position
	_last_nav_target = Vector3.INF


func set_job_patrol(j: String, route: Array) -> void:
	job = j
	patrol_route = route
	_patrol_idx = 0
	work_anchor = route[0] if route.size() > 0 else Vector3.INF
	_apply_job_appearance()


# Adds (or replaces) a job-specific hat / accessory so each profession reads at
# a glance: barista cap, cashier visor, office tie (visible at chest, hat slot
# unused), security peaked cap, nurse band, shopkeeper apron strap (chest band).
func _apply_job_appearance() -> void:
	if visual_root == null:
		return
	if hat_mesh != null:
		hat_mesh.queue_free()
		hat_mesh = null
	match job:
		"barista":
			hat_mesh = _make_hat(Vector3(0.36, 0.10, 0.36), Color(0.20, 0.18, 0.16), 1.78)
		"cashier":
			hat_mesh = _make_hat(Vector3(0.38, 0.10, 0.32), Color(0.35, 0.50, 0.65), 1.78)
		"office_worker":
			# A small dark "tie" patch on the torso; no hat.
			hat_mesh = _make_hat(Vector3(0.07, 0.30, 0.02), Color(0.22, 0.25, 0.40), 1.18)
		"security":
			hat_mesh = _make_hat(Vector3(0.40, 0.14, 0.40), Color(0.18, 0.22, 0.32), 1.83)
		"nurse":
			hat_mesh = _make_hat(Vector3(0.36, 0.06, 0.36), Color(0.95, 0.95, 0.97), 1.79)
		"shopkeeper":
			# Apron-strap chest band rather than a hat.
			hat_mesh = _make_hat(Vector3(0.55, 0.09, 0.04), Color(0.55, 0.40, 0.28), 1.32)
		"homemaker":
			# Light scarf around the shoulders.
			hat_mesh = _make_hat(Vector3(0.50, 0.06, 0.30), Color(0.78, 0.50, 0.55), 1.45)


func _make_hat(size: Vector3, color: Color, y_pos: float) -> MeshInstance3D:
	var hat := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	hat.mesh = bm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.85
	hat.material_override = mat
	hat.position.y = y_pos
	visual_root.add_child(hat)
	return hat


func _is_work_hours() -> bool:
	if not JOB_HOURS.has(job):
		return false
	var hr: Vector2 = JOB_HOURS[job]
	var t: float = Sim.time_of_day
	return t >= hr.x and t < hr.y


func _pick_work_target(brain) -> Vector3:
	if job == "":
		return Vector3.INF
	if patrol_route.size() > 0:
		# Security: rotate through patrol points along Main Street.
		var current := patrol_route[_patrol_idx] as Vector3
		if global_position.distance_to(current) < 1.6:
			_patrol_idx = (_patrol_idx + 1) % patrol_route.size()
		return patrol_route[_patrol_idx]
	if job == "nurse":
		# Visit whoever is most upset (mood < -0.3); fall back to anchor.
		var most_upset_name := ""
		var lowest_mood: float = -0.3
		for other_name in Sim.villagers.keys():
			if other_name == villager_name:
				continue
			var other_brain = Sim.villagers[other_name]
			if other_brain.state.mood < lowest_mood:
				lowest_mood = other_brain.state.mood
				most_upset_name = other_name
		if most_upset_name != "":
			for sibling in get_parent().get_children():
				if sibling is VillagerBody and sibling.villager_name == most_upset_name:
					return sibling.global_position
	if job == "homemaker" and home_house != null:
		# Homemaker stays on or near their own lot.
		var couch: Vector3 = home_house.get_meta("couch_pos", Vector3.INF)
		if couch.x != INF:
			return couch
		return home_house.get_meta("door_pos", work_anchor)
	return work_anchor


func _find_nearest_interactable(kind: String) -> Vector3:
	var best := Vector3(INF, 0, 0)
	var best_d := INF
	for child in get_parent().get_children():
		if child.has_meta("interactable_kind") and child.get_meta("interactable_kind") == kind:
			var d := global_position.distance_to(child.global_position)
			if d < best_d:
				best_d = d
				best = child.global_position
	return best


# Prefer the villager's own home interactable when seeking food/water — they
# walk to their own kitchen rather than dragging across town to a neighbour's.
# home_house exposes meta keys like "fridge_pos" and "sink_pos" set during
# _build_house in main.gd.
func _find_home_interactable(kind: String) -> Vector3:
	if home_house == null:
		return Vector3(INF, 0, 0)
	var meta_key: String = "%s_pos" % kind
	var pos: Vector3 = home_house.get_meta(meta_key, Vector3.INF)
	if pos.x == INF:
		return Vector3(INF, 0, 0)
	return pos


func _finalize_action() -> void:
	# Called when the action pose pause completes. For need-kinds, fires the
	# corresponding self-event so the cheap brain resets the need. For home
	# routines (home_couch / home_phone / home_shower), no eat/drink event
	# fires — the villager just spent visible time at home.
	var k := _action_kind
	_action_kind = ""
	var ev_kind := ""
	if k == "sink":
		ev_kind = "drink"
	elif k == "fridge":
		ev_kind = "eat"
	if ev_kind == "":
		return
	Sim.dispatch(Sim.make_event(ev_kind, villager_name, villager_name))


func _at_home() -> bool:
	if home_house == null:
		return false
	return global_position.distance_to(home_house.global_position) < 4.5


func _start_home_activity() -> void:
	if home_house == null:
		return
	# Pick from the rooms the home actually exposes — couch, phone-on-couch, or
	# shower. Each has its own meta key set in main.gd's _build_house.
	var roll := randf()
	var pick: String = ""
	var meta_key: String = ""
	if roll < 0.55:
		pick = "home_couch"
		meta_key = "couch_pos"
	elif roll < 0.85:
		pick = "home_phone"
		meta_key = "couch_pos"   # they scroll on the couch too
	else:
		pick = "home_shower"
		meta_key = "shower_pos"
	var pos: Vector3 = home_house.get_meta(meta_key, Vector3.INF)
	if pos.x == INF:
		return
	current_target = pos
	_seeking_kind = pick
	_last_nav_target = Vector3.INF


func _face(world_pos: Vector3) -> void:
	var here := global_position
	var dir := world_pos - here
	dir.y = 0
	if dir.length() < 0.05:
		return
	look_at(Vector3(here.x + dir.x, here.y, here.z + dir.z), Vector3.UP)


# ----- Conversation hooks (called by main.gd) -----

func set_conversing(partner: VillagerBody) -> void:
	conversation_partner = partner
	# Stop walking, settle into idle
	if ai_state == AIState.WALKING:
		ai_state = AIState.IDLE
		velocity.x = 0
		velocity.z = 0
	idle_until_ms = max(idle_until_ms, Time.get_ticks_msec() + 6000)
	if chat_label:
		chat_label.visible = true


func clear_conversing() -> void:
	conversation_partner = null
	if chat_label:
		chat_label.visible = false
		chat_label.text = "..."
		chat_label.font_size = 24
		chat_label.modulate = Color(0.9, 0.95, 1.0)
	# Resume normal idle countdown
	if ai_state == AIState.IDLE:
		idle_until_ms = Time.get_ticks_msec() + 1500


# Speak a phrase above the villager's head for the given duration, using the
# chat label. Used by main.gd's staged-gossip telling phase so memory-sharing
# is visibly a process, not telepathy.
func say(text: String, duration_sec: float = 3.0) -> void:
	if chat_label == null:
		return
	chat_label.text = text
	chat_label.font_size = 18
	chat_label.modulate = Color(1.0, 1.0, 0.85)
	chat_label.visible = true
	get_tree().create_timer(duration_sec).timeout.connect(func() -> void:
		# Guard: if the villager (or their chat label) was freed before the
		# timer fired, do nothing.
		if not is_instance_valid(self) or not is_instance_valid(chat_label):
			return
		if conversation_partner != null:
			chat_label.text = "..."
			chat_label.font_size = 24
			chat_label.modulate = Color(0.9, 0.95, 1.0)
		else:
			chat_label.visible = false
	)


func clear_say() -> void:
	# Force-revert the chat label to whatever's appropriate for the current
	# conversation state. Used when a telling is interrupted or finished early.
	if chat_label == null:
		return
	if conversation_partner != null:
		chat_label.text = "..."
		chat_label.font_size = 24
		chat_label.modulate = Color(0.9, 0.95, 1.0)
		chat_label.visible = true
	else:
		chat_label.visible = false


# ----- Reactions to events -----

func apply_punch(from_pos: Vector3, intensity: float) -> void:
	ai_state = AIState.DOWNED
	ai_until_ms = Time.get_ticks_msec() + int(DOWNED_DURATION * 1000.0)
	var dir := global_position - from_pos
	dir.y = 0
	if dir.length() > 0.01:
		dir = dir.normalized()
		velocity = dir * 6.0 * intensity
		velocity.y = 3.5
	if visual_root:
		visual_root.rotation.z = -0.6
	clear_conversing()


func apply_recoil(from_pos: Vector3) -> void:
	if ai_state == AIState.DOWNED:
		return
	ai_state = AIState.RECOILING
	ai_until_ms = Time.get_ticks_msec() + int(RECOIL_DURATION * 1000.0)
	var dir := global_position - from_pos
	dir.y = 0
	if dir.length() > 0.01:
		velocity += dir.normalized() * 1.5


func is_downed() -> bool:
	return ai_state == AIState.DOWNED


func is_busy() -> bool:
	return ai_state == AIState.DOWNED or ai_state == AIState.RECOILING or ai_state == AIState.SLEEPING


# ----- Visual refresh from brain state -----

func refresh_visual(brain_state) -> void:
	var att: String = brain_state.current_attention if brain_state.current_attention != "" else "—"
	var susp: float = brain_state.suspicion_of.get("player", 0.0)
	var v = Sim.find(villager_name)
	var paranoid := false
	if v != null:
		paranoid = Sim.paranoia_of(v) > 0.55
	# Mental-state derived flags
	var grieving := false
	var dreading := false
	if v != null:
		grieving = Sim.grief_of(v) > 0.45
		dreading = Sim.dread_of(v) > 0.55

	if ai_state == AIState.DOWNED:
		state_label.text = "*ouch*"
	elif ai_state == AIState.SLEEPING:
		state_label.text = "*sleeping*"
	elif _action_kind == "home_chair":
		state_label.text = "*at the table*"
	elif _action_kind == "home_fire":
		state_label.text = "*by the fire*"
	elif _action_kind != "":
		state_label.text = "*at the %s*" % _action_kind.replace("_", " ")
	elif _seeking_kind != "":
		state_label.text = "*heading to %s*" % _seeking_kind.replace("_", " ")
	elif _is_work_hours() and work_anchor != Vector3.INF and global_position.distance_to(work_anchor) < ARRIVAL_RADIUS * 2.0:
		state_label.text = "*working as %s*" % job
	elif _is_work_hours() and job != "":
		state_label.text = "*on the way to work (%s)*" % job
	elif grieving:
		state_label.text = "%s  *grieving*  mood %+.1f" % [att, brain_state.mood]
	elif dreading:
		state_label.text = "%s  *dread*  arousal %.2f" % [att, brain_state.arousal]
	elif paranoid:
		state_label.text = "%s  *on edge*  susp %.2f" % [att, susp]
	else:
		state_label.text = "%s   mood %+.1f   susp %.2f" % [att, brain_state.mood, susp]

	# Top-pathway always-on label — show the strongest wiring pathway and weight,
	# color-coded by concept type. Lets you read the village's wiring at a glance.
	if v != null and pathway_label != null:
		var top_kind := ""
		var top_w: float = 0.0
		for k in v.wiring.pathways:
			var w: float = float(v.wiring.pathways[k])
			if w > top_w:
				top_w = w
				top_kind = String(k)
		if top_w > 0.10:
			pathway_label.text = "[%s · %.2f]" % [top_kind, top_w]
			pathway_label.modulate = _pathway_color(top_kind)
		else:
			pathway_label.text = ""

	# Mood tint on the procedural torso. Skipped silently when an external
	# model has taken over (torso_material is null in that case — imported
	# meshes use their own materials and the customizer can't repaint them).
	if torso_material != null:
		var t: float = clamp(brain_state.mood, -1.0, 1.0)
		var tint: Color
		if t < 0.0:
			tint = base_color.lerp(Color(0.85, 0.20, 0.20), -t * 0.7)
		else:
			tint = base_color.lerp(Color(0.55, 0.95, 0.55), t * 0.6)
		torso_material.albedo_color = tint

	if brain_state.mood < -0.3:
		state_label.modulate = Color(1.0, 0.55, 0.55)
	elif brain_state.mood > 0.3:
		state_label.modulate = Color(0.65, 1.0, 0.7)
	else:
		state_label.modulate = Color(1.0, 1.0, 0.85)


# Spawn a brief floating "+weight" label above the villager when their brain
# encodes a memory. Color matches the event valence so positive (gift) shows
# green, hostile (punch) shows red, etc.
func flash_memory(weight: float, color: Color = Color(1.0, 0.9, 0.55)) -> void:
	var lbl := Label3D.new()
	lbl.text = "+%.1f" % weight
	lbl.position.y = 1.95
	lbl.font_size = 22
	lbl.outline_size = 4
	lbl.modulate = color
	lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lbl.no_depth_test = true
	add_child(lbl)
	# Tween bound to the label so its lifetime governs the animation.
	var tw := lbl.create_tween()
	tw.set_parallel(true)
	tw.tween_property(lbl, "position:y", 2.75, 1.4)
	tw.tween_property(lbl, "modulate:a", 0.0, 1.4)
	tw.set_parallel(false)
	tw.tween_callback(lbl.queue_free)


func _pathway_color(p_name: String) -> Color:
	match p_name:
		"betrayal":    return Color(0.95, 0.55, 0.95)
		"threat":      return Color(1.00, 0.50, 0.50)
		"watched":     return Color(0.95, 0.65, 0.55)
		"ownership":   return Color(1.00, 0.78, 0.45)
		"kindness":    return Color(0.55, 1.00, 0.70)
		"curiosity":   return Color(0.65, 0.95, 1.00)
		"dignity":     return Color(1.00, 0.50, 0.70)
		"strangeness": return Color(0.85, 0.85, 1.00)
		_:             return Color(0.90, 0.95, 1.00)


# ----- Witness LOS check -----

func has_los_to(target_pos: Vector3, exclude_bodies: Array) -> bool:
	var space := get_world_3d().direct_space_state
	var from := global_position + Vector3.UP * 1.5
	var query := PhysicsRayQueryParameters3D.create(from, target_pos)
	query.exclude = exclude_bodies
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		return true
	var hit_pos: Vector3 = hit["position"]
	return hit_pos.distance_to(target_pos) < 1.2
