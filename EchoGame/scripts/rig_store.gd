# Per-villager bone retargeting map. Lets the user wire a custom skeleton
# (e.g., a non-Mixamo character pulled from Sketchfab) to play Mixamo
# animations without leaving the game.
#
# JSON schema (user://rig.json):
# {
#   "Greta": {
#     "mixamorig_Hips":  "Junta_1_01",
#     "mixamorig_Head":  "CABEZA__00",
#     "mixamorig_LeftUpLeg": "PIERNA_IZQ_03",
#     ...
#   },
#   "_default": { ... fallback used when a villager has no entry ... }
# }
#
# An empty string for a value means "no target" — the corresponding
# animation track is dropped during merge.
class_name RigStore extends RefCounted


const PATH := "user://rig.json"


# The Mixamo bones Echo cares about — the minimal set needed for legible
# walking + idle. The retarget UI shows a row per bone.
const MIXAMO_BONES := [
	"mixamorig_Hips",
	"mixamorig_Spine",
	"mixamorig_Spine1",
	"mixamorig_Neck",
	"mixamorig_Head",
	"mixamorig_LeftShoulder",
	"mixamorig_LeftArm",
	"mixamorig_LeftForeArm",
	"mixamorig_RightShoulder",
	"mixamorig_RightArm",
	"mixamorig_RightForeArm",
	"mixamorig_LeftUpLeg",
	"mixamorig_LeftLeg",
	"mixamorig_LeftFoot",
	"mixamorig_RightUpLeg",
	"mixamorig_RightLeg",
	"mixamorig_RightFoot",
]


static func read_all() -> Dictionary:
	if not FileAccess.file_exists(PATH):
		return {}
	var f := FileAccess.open(PATH, FileAccess.READ)
	if f == null:
		return {}
	var raw := f.get_as_text()
	f.close()
	var parsed = JSON.parse_string(raw)
	if typeof(parsed) != TYPE_DICTIONARY:
		return {}
	return parsed


static func write_all(data: Dictionary) -> bool:
	var f := FileAccess.open(PATH, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(data, "\t"))
	f.close()
	return true


static func erase_all() -> bool:
	var d := DirAccess.open("user://")
	if d == null:
		return false
	if d.file_exists("rig.json"):
		d.remove("rig.json")
	return true


# Returns the rig mapping for a given villager. Falls back to "_default" so
# one mapping can serve a whole town that shares a base mesh.
static func entry_for(villager_name: String) -> Dictionary:
	var data := read_all()
	if data.has(villager_name) and typeof(data[villager_name]) == TYPE_DICTIONARY:
		return data[villager_name]
	if data.has("_default") and typeof(data["_default"]) == TYPE_DICTIONARY:
		return data["_default"]
	return {}
