# External-mesh override system. The procedural humanoids and props built in
# code are placeholders — when the user drops a real GLB/GLTF into res://models/
# under one of the documented names, that mesh replaces the placeholder while
# colliders, navigation, and AI keep working unchanged.
#
# All methods are static. Callers pass in the parent node that the loaded mesh
# should be attached to and get back a bool: true if an external model took
# over (caller should skip its own procedural geometry), false if not (caller
# should fall back to procedural).
#
# Slot conventions:
#   res://models/villager_<lowercase_name>.glb   per-villager body
#   res://models/villager_default.glb            shared fallback for all bodies
#   res://models/house_<index>.glb               per-house exterior shell
#   res://models/house_default.glb               shared fallback
#   res://models/car.glb                         vehicle mesh
#   res://models/streetlight.glb                 streetlight mesh
#   res://models/tree.glb                        decorative tree mesh
#
# Files are detected with ResourceLoader.exists() — missing files cost nothing.
class_name ModelLoader extends RefCounted


const MODELS_DIR := "res://models/"

# Set to true to print a one-line summary of what was found / missed for each
# slot. Helpful when a user has just dropped in a custom .glb and wants to
# verify it actually loaded.
static var verbose_logging: bool = true


static func _try_load(path: String) -> PackedScene:
	if not ResourceLoader.exists(path):
		return null
	var res := ResourceLoader.load(path)
	if res is PackedScene:
		return res
	# .glb / .gltf load as PackedScene by default. Anything else (including a
	# .glb that hasn't been re-imported yet) is unsupported.
	if verbose_logging:
		print("[Echo/ModelLoader] %s exists but isn't a PackedScene (got %s) — skipping" % [path, res])
	return null


static func _instance_first(paths: Array, slot_label: String) -> Node3D:
	for p in paths:
		var ps := _try_load(p)
		if ps != null:
			var n := ps.instantiate()
			if n is Node3D:
				if verbose_logging:
					print("[Echo/ModelLoader] %s ← loaded %s" % [slot_label, p])
				return n
			elif verbose_logging:
				print("[Echo/ModelLoader] %s root in %s isn't a Node3D — skipping" % [slot_label, p])
	# No file found — silent on purpose, we'd otherwise spam 12+ lines per run.
	return null


# Friendly absolute path string for the import dialog. Returns the OS path
# corresponding to res://models/ — handy for telling users where to drop GLBs.
static func absolute_models_path() -> String:
	return ProjectSettings.globalize_path(MODELS_DIR)


# Clip names Echo's AI maps onto. The merge step looks for files like
# `villager_anim_<clipname>.fbx` for each entry — drop your Mixamo Walking.fbx
# in as `villager_anim_walk.fbx` and the loader picks it up.
const ANIM_CLIPS := [
	"idle", "walk", "sleep_loop", "downed_loop", "recoil",
	"sit_idle", "phone_idle", "shower_idle",
	"at_register", "at_desk", "pour",
]


# Attach a villager body model. Returns the new Node3D (so the caller can keep
# a reference for alignment tweaks), or null if no model file is present.
# Also merges any companion animation files (`villager_anim_<clip>.fbx/.glb`)
# into the loaded villager's AnimationPlayer so the Mixamo workflow of one
# rigged base + many separate animation downloads works without Blender.
static func attach_villager_model(parent: Node3D, villager_name: String) -> Node3D:
	var lower := villager_name.to_lower()
	var node := _instance_first([
		"%svillager_%s.glb" % [MODELS_DIR, lower],
		"%svillager_%s.gltf" % [MODELS_DIR, lower],
		"%svillager_%s.fbx" % [MODELS_DIR, lower],
		"%svillager_default.glb" % MODELS_DIR,
		"%svillager_default.gltf" % MODELS_DIR,
		"%svillager_default.fbx" % MODELS_DIR,
	], "villager:" + villager_name)
	if node == null:
		return null
	parent.add_child(node)
	_merge_villager_animations(node, "villager:" + villager_name)
	return node


# Find the first AnimationPlayer underneath `node`, or null if none exists.
static func _find_animation_player(node: Node) -> AnimationPlayer:
	var stack: Array = [node]
	while stack.size() > 0:
		var n: Node = stack.pop_back()
		if n is AnimationPlayer:
			return n
		for ch in n.get_children():
			stack.append(ch)
	return null


# Walk the subtree of `node` for every Animation contained in any
# AnimationPlayer's libraries. Returns an Array[Animation], the unique set.
static func _collect_animations_from(node: Node) -> Array:
	var out: Array = []
	var stack: Array = [node]
	while stack.size() > 0:
		var n: Node = stack.pop_back()
		if n is AnimationPlayer:
			for lib_name in n.get_animation_library_list():
				var lib: AnimationLibrary = n.get_animation_library(lib_name)
				if lib == null:
					continue
				for anim_name in lib.get_animation_list():
					var anim: Animation = lib.get_animation(anim_name)
					if anim != null:
						out.append(anim)
		for ch in n.get_children():
			stack.append(ch)
	return out


# Find the first Skeleton3D under `node`, depth-first.
static func _find_skeleton(node: Node) -> Skeleton3D:
	var stack: Array = [node]
	while stack.size() > 0:
		var n: Node = stack.pop_back()
		if n is Skeleton3D:
			return n
	# Fallback: walk children manually since pop_back changes order vs DFS.
	for ch in node.get_children():
		var hit := _find_skeleton(ch)
		if hit != null:
			return hit
	return null


# True when `skel` has at least one bone whose name starts with "mixamorig".
# This is the marker we use to decide whether Mixamo-rigged animations can be
# attached to this skeleton — animations target bones by name, so two skeletons
# that don't share the same naming convention can't share animations.
static func _is_mixamo_skeleton(skel: Skeleton3D) -> bool:
	if skel == null:
		return false
	for i in skel.get_bone_count():
		if skel.get_bone_name(i).begins_with("mixamorig"):
			return true
	return false


# Look for files named villager_anim_<clipname>.fbx (or .glb / .gltf) and add
# the first animation found in each onto `villager_node`'s AnimationPlayer
# under the clip name. Animation tracks reference bones by name, so we either
# - use them directly when both sides are Mixamo-rigged, or
# - retarget bone names through RigStore.entry_for(name) when the target
#   skeleton uses different naming. Tracks for unmapped Mixamo bones are
#   silently dropped from the cloned animation.
static func _merge_villager_animations(villager_node: Node3D, label: String) -> void:
	var target_skel: Skeleton3D = _find_skeleton(villager_node)
	if target_skel == null:
		return

	# Pull villager name out of label "villager:Greta" → "Greta".
	var v_name: String = label
	if v_name.begins_with("villager:"):
		v_name = v_name.substr("villager:".length())
	var rig_map: Dictionary = RigStore.entry_for(v_name)
	var direct_compat: bool = _is_mixamo_skeleton(target_skel)
	# Non-Mixamo skeleton? We DON'T retarget Mixamo animation tracks onto it
	# — the bone rest-pose orientations differ enough between rigs that just
	# renaming track paths produces ugly contortion. Instead, VillagerBody
	# reads the saved rig.json and drives the leg + arm bones procedurally
	# (sin-pattern walking), which is rotation-axis-agnostic and looks
	# correct for any humanoid skeleton.
	if not direct_compat:
		if verbose_logging:
			if rig_map.is_empty():
				print("[Echo/ModelLoader]   %s skeleton isn't Mixamo-rigged " % label
					+ "and no rig.json saved — body sits in rest pose. "
					+ "Open Customize → Retarget rig to map your bones.")
			else:
				print("[Echo/ModelLoader]   %s using procedural walk via saved " % label
					+ "rig (Mixamo→source mapping). Tracks not retargeted directly "
					+ "to avoid rest-pose deformation.")
		return

	var ap: AnimationPlayer = _find_animation_player(villager_node)
	if ap == null:
		ap = AnimationPlayer.new()
		ap.name = "AnimationPlayer"
		villager_node.add_child(ap)
	# Rebase root_node to the target skeleton's parent so animation tracks
	# of the form "Skeleton3D:bone_name" resolve to OUR skeleton, regardless
	# of where the AnimationPlayer sits in the imported scene tree.
	var skel_parent: Node = target_skel.get_parent()
	if skel_parent != null:
		ap.root_node = ap.get_path_to(skel_parent)

	var lib: AnimationLibrary
	if ap.has_animation_library(""):
		lib = ap.get_animation_library("")
	else:
		lib = AnimationLibrary.new()
		ap.add_animation_library("", lib)
	var added: Array = []
	var target_skel_name: String = target_skel.name
	for clip in ANIM_CLIPS:
		var paths: Array = [
			"%svillager_anim_%s.fbx"  % [MODELS_DIR, clip],
			"%svillager_anim_%s.glb"  % [MODELS_DIR, clip],
			"%svillager_anim_%s.gltf" % [MODELS_DIR, clip],
		]
		var loaded := false
		for p in paths:
			if not ResourceLoader.exists(p):
				continue
			var ps: Resource = ResourceLoader.load(p)
			if not (ps is PackedScene):
				continue
			var inst: Node = ps.instantiate()
			var src_skel: Skeleton3D = _find_skeleton(inst)
			if not _is_mixamo_skeleton(src_skel):
				inst.queue_free()
				continue
			var anims: Array = _collect_animations_from(inst)
			if anims.size() > 0:
				var anim: Animation = anims[0].duplicate(true)
				_retarget_animation(anim, target_skel_name, rig_map, direct_compat)
				if lib.has_animation(clip):
					lib.remove_animation(clip)
				lib.add_animation(clip, anim)
				added.append(clip)
				loaded = true
			inst.queue_free()
			if loaded:
				break
	if added.size() > 0 and verbose_logging:
		var note: String = " (retargeted)" if not direct_compat else ""
		print("[Echo/ModelLoader]   %s merged anims%s: %s" % [label, note, ", ".join(added)])
		if not direct_compat:
			# When retargeting, also print how many tracks survived per clip —
			# tells the user whether their rig map covered enough joints to
			# actually drive the body.
			for clip in added:
				var anim: Animation = lib.get_animation(clip)
				if anim != null:
					print("[Echo/ModelLoader]     %s.%s tracks: %d" % [label, clip, anim.get_track_count()])


# Walk every track in `anim`, rewriting bone-keyed paths so they resolve
# against `target_skel_name`. When `direct_compat` is true the track path's
# bone suffix is kept as-is (Mixamo→Mixamo, names already match). Otherwise
# the suffix is looked up in `rig_map` and replaced; missing entries cause
# the track to be removed entirely so we don't get warning spam.
static func _retarget_animation(anim: Animation, target_skel_name: String,
		rig_map: Dictionary, direct_compat: bool) -> void:
	var to_remove: Array = []
	for i in anim.get_track_count():
		var p: NodePath = anim.track_get_path(i)
		var s: String = str(p)
		var colon_idx: int = s.rfind(":")
		# Non-bone tracks (no `:bone_name` suffix) — leave alone.
		if colon_idx < 0:
			continue
		var bone: String = s.substr(colon_idx + 1)
		# We only care about bones starting with mixamorig_ (the source
		# convention). Everything else — material tracks, etc. — passes through.
		if not bone.begins_with("mixamorig"):
			continue
		var target_bone: String = ""
		if direct_compat:
			target_bone = bone
		elif rig_map.has(bone):
			target_bone = String(rig_map[bone])
		# Drop unmapped or explicitly-blanked tracks.
		if target_bone == "":
			to_remove.append(i)
			continue
		anim.track_set_path(i, NodePath(target_skel_name + ":" + target_bone))
	# Reverse-remove so we don't shift indices we still need.
	to_remove.reverse()
	for idx in to_remove:
		anim.remove_track(idx)


# Helper used by the customize UI: returns the bone-name list of the imported
# villager's skeleton, sorted. Returns [] if no skeleton or no model loaded.
static func get_villager_bone_names(villager_node: Node3D) -> Array:
	var skel: Skeleton3D = _find_skeleton(villager_node)
	if skel == null:
		return []
	var names: Array = []
	for i in skel.get_bone_count():
		names.append(skel.get_bone_name(i))
	names.sort()
	return names


# Look at bone NAMES first (head/foot/arm/hand/etc., English + Spanish), then
# walk the hierarchy from those anchor points to fill in unnamed joints.
# Returns a Mixamo→source map. Way more reliable than position-only matching:
# rigs that have name conventions (CABEZA, PIE, BRAZO, MANO + DER/IZQ; or
# foot/arm/hand + L/R) get clean detection. As a last resort the function
# falls back to position-based picks for anything still unmapped.
static func auto_detect_rig(villager_node: Node3D) -> Dictionary:
	var skel: Skeleton3D = _find_skeleton(villager_node)
	if skel == null:
		return {}
	var n := skel.get_bone_count()
	if n == 0:
		return {}
	# Collect everything in a flat per-bone array.
	var pos: Array = []
	var parent: Array = []
	var nm: Array = []
	for i in n:
		pos.append(skel.get_bone_global_pose(i).origin)
		parent.append(skel.get_bone_parent(i))
		nm.append(skel.get_bone_name(i))

	# ----- Helpers -----
	# Side hints — substrings that flag a bone as the right or left side of
	# the body, in either English or Spanish.
	var RIGHT_TOKENS: Array = ["right", "_r_", "_r0", "_r1", "_r ", "der", ".r", "rgt"]
	var LEFT_TOKENS: Array = ["left", "_l_", "_l0", "_l1", "_l ", "izq", ".l", "lft"]

	var bone_is_right := func(bone_name: String) -> bool:
		var s: String = bone_name.to_lower()
		for t in RIGHT_TOKENS:
			if s.find(t) >= 0:
				return true
		return false
	var bone_is_left := func(bone_name: String) -> bool:
		var s: String = bone_name.to_lower()
		for t in LEFT_TOKENS:
			if s.find(t) >= 0:
				return true
		return false

	# Look for the first bone whose lowercase name contains any of `keywords`.
	# `side` is +1 to require a right-side token, -1 for left, 0 for either.
	var find_named := func(keywords: Array, side: int) -> int:
		for i in n:
			var s: String = nm[i].to_lower()
			var matched := false
			for kw in keywords:
				if s.find(kw) >= 0:
					matched = true
					break
			if not matched:
				continue
			if side == 1 and not bone_is_right.call(nm[i]):
				continue
			if side == -1 and not bone_is_left.call(nm[i]):
				continue
			return i
		return -1

	# Helper: true if `idx` is the skeleton root (parent is -1). Intermediate
	# Mixamo joints (Neck, ForeArm, Shoulder, etc.) should not bind to the
	# root — that would slap a root-frame animation on top of every joint and
	# the model would jitter wildly. Root is acceptable only for Hips.
	var is_root := func(idx: int) -> bool:
		return idx >= 0 and idx < parent.size() and int(parent[idx]) == -1

	var result: Dictionary = {}

	# ----- Head (and walk up to neck/spine through the parent chain).
	var head: int = find_named.call(["head", "cabeza"], 0)
	if head >= 0:
		result["mixamorig_Head"] = nm[head]
		var neck: int = int(parent[head])
		if neck >= 0 and not is_root.call(neck):
			result["mixamorig_Neck"] = nm[neck]
			var spine1: int = int(parent[neck])
			if spine1 >= 0 and not is_root.call(spine1):
				result["mixamorig_Spine1"] = nm[spine1]
				var spine: int = int(parent[spine1])
				if spine >= 0 and not is_root.call(spine):
					result["mixamorig_Spine"] = nm[spine]

	# ----- Right leg chain — find foot by name, walk up.
	# "pie_" (with trailing underscore) avoids matching "PIERNA" — leg in Spanish.
	var foot_r: int = find_named.call(["foot", "pie_"], 1)
	if foot_r >= 0:
		result["mixamorig_RightFoot"] = nm[foot_r]
		var leg_r: int = int(parent[foot_r])
		if leg_r >= 0:
			result["mixamorig_RightLeg"] = nm[leg_r]
			var upleg_r: int = int(parent[leg_r])
			if upleg_r >= 0:
				result["mixamorig_RightUpLeg"] = nm[upleg_r]
				if not result.has("mixamorig_Hips"):
					var hips_r: int = int(parent[upleg_r])
					if hips_r >= 0:
						result["mixamorig_Hips"] = nm[hips_r]

	# ----- Left leg chain — same but mirrored.
	var foot_l: int = find_named.call(["foot", "pie_"], -1)
	if foot_l >= 0:
		result["mixamorig_LeftFoot"] = nm[foot_l]
		var leg_l: int = int(parent[foot_l])
		if leg_l >= 0:
			result["mixamorig_LeftLeg"] = nm[leg_l]
			var upleg_l: int = int(parent[leg_l])
			if upleg_l >= 0:
				result["mixamorig_LeftUpLeg"] = nm[upleg_l]
				if not result.has("mixamorig_Hips"):
					var hips_l: int = int(parent[upleg_l])
					if hips_l >= 0:
						result["mixamorig_Hips"] = nm[hips_l]

	# ----- Right arm chain — find hand or forearm or arm by name.
	# "mano_" stops "MANO" (hand in Spanish) accidentally matching elsewhere.
	var hand_r: int = find_named.call(["hand", "mano_"], 1)
	if hand_r >= 0:
		var fa_r: int = int(parent[hand_r])
		if fa_r >= 0 and not is_root.call(fa_r):
			result["mixamorig_RightForeArm"] = nm[fa_r]
			var arm_r: int = int(parent[fa_r])
			if arm_r >= 0 and not is_root.call(arm_r):
				result["mixamorig_RightArm"] = nm[arm_r]
				var sh_r: int = int(parent[arm_r])
				if sh_r >= 0 and not is_root.call(sh_r):
					result["mixamorig_RightShoulder"] = nm[sh_r]
	# Fallback: if no hand by name, use arm bone directly.
	if not result.has("mixamorig_RightArm"):
		var arm_r2: int = find_named.call(["arm", "brazo"], 1)
		if arm_r2 >= 0:
			result["mixamorig_RightArm"] = nm[arm_r2]
			var sh_r2: int = int(parent[arm_r2])
			if sh_r2 >= 0 and not is_root.call(sh_r2):
				result["mixamorig_RightShoulder"] = nm[sh_r2]

	# ----- Left arm chain.
	var hand_l: int = find_named.call(["hand", "mano_"], -1)
	if hand_l >= 0:
		var fa_l: int = int(parent[hand_l])
		if fa_l >= 0 and not is_root.call(fa_l):
			result["mixamorig_LeftForeArm"] = nm[fa_l]
			var arm_l: int = int(parent[fa_l])
			if arm_l >= 0 and not is_root.call(arm_l):
				result["mixamorig_LeftArm"] = nm[arm_l]
				var sh_l: int = int(parent[arm_l])
				if sh_l >= 0 and not is_root.call(sh_l):
					result["mixamorig_LeftShoulder"] = nm[sh_l]
	if not result.has("mixamorig_LeftArm"):
		var arm_l2: int = find_named.call(["arm", "brazo"], -1)
		if arm_l2 >= 0:
			result["mixamorig_LeftArm"] = nm[arm_l2]
			var sh_l2: int = int(parent[arm_l2])
			if sh_l2 >= 0 and not is_root.call(sh_l2):
				result["mixamorig_LeftShoulder"] = nm[sh_l2]

	return result


static func _debug_dump_scene(n: Node, indent: String) -> void:
	var extra := ""
	if n is Skeleton3D:
		var sk: Skeleton3D = n
		extra = " [Skeleton3D bones: %d]" % sk.get_bone_count()
		var sample: Array = []
		for i in min(5, sk.get_bone_count()):
			sample.append(sk.get_bone_name(i))
		extra += " sample=" + str(sample)
	elif n is AnimationPlayer:
		var ap: AnimationPlayer = n
		extra = " [AnimationPlayer root_node=%s]" % ap.root_node
	print("%s- %s (%s)%s" % [indent, n.name, n.get_class(), extra])
	for ch in n.get_children():
		_debug_dump_scene(ch, indent + "  ")


static func attach_house_model(parent: Node3D, index: int) -> Node3D:
	var node := _instance_first([
		"%shouse_%d.glb" % [MODELS_DIR, index],
		"%shouse_%d.gltf" % [MODELS_DIR, index],
		"%shouse_default.glb" % MODELS_DIR,
		"%shouse_default.gltf" % MODELS_DIR,
	], "house:%d" % index)
	if node == null:
		return null
	parent.add_child(node)
	return node


static func attach_car_model(parent: Node3D) -> Node3D:
	var node := _instance_first([
		"%scar.glb" % MODELS_DIR,
		"%scar.gltf" % MODELS_DIR,
	], "car")
	if node == null:
		return null
	parent.add_child(node)
	return node


static func attach_simple(parent: Node3D, slot: String) -> Node3D:
	var node := _instance_first([
		"%s%s.glb" % [MODELS_DIR, slot],
		"%s%s.gltf" % [MODELS_DIR, slot],
	], slot)
	if node == null:
		return null
	parent.add_child(node)
	return node
