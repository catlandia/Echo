# Per-villager alignment overrides for imported models. The body collider is
# always at fixed local coordinates (capsule centred at y=0.85), but a custom
# GLB might have its origin at the head, sit a metre underground, or face the
# wrong way. This store lets the customizer dial in offset/rotation/scale for
# each model — visual only, never affecting the hit box, AI nav, or labels.
#
# JSON schema (user://model_alignment.json):
# {
#   "Greta":    { "offset": [x, y, z], "yaw_deg": float, "scale": float },
#   "Bram":     { ... },
#   "_default": { ... }   # fallback used when a villager has no per-name record
# }
class_name ModelAlignmentStore extends RefCounted


const PATH := "user://model_alignment.json"

const DEFAULT_OFFSET := Vector3.ZERO
const DEFAULT_YAW    := 0.0
const DEFAULT_SCALE  := 1.0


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
	if d.file_exists("model_alignment.json"):
		d.remove("model_alignment.json")
	return true


# Pull one villager's record. Falls back to the "_default" key, then to a
# zero-offset record. Always returns valid floats.
static func entry_for(villager_name: String) -> Dictionary:
	var data := read_all()
	var rec: Dictionary = {}
	if data.has(villager_name):
		rec = data[villager_name]
	elif data.has("_default"):
		rec = data["_default"]
	return _normalise(rec)


static func _normalise(rec: Dictionary) -> Dictionary:
	var off: Vector3 = DEFAULT_OFFSET
	var yaw: float = DEFAULT_YAW
	var scl: float = DEFAULT_SCALE
	if rec.has("offset") and typeof(rec["offset"]) == TYPE_ARRAY and rec["offset"].size() >= 3:
		off = Vector3(float(rec["offset"][0]), float(rec["offset"][1]), float(rec["offset"][2]))
	if rec.has("yaw_deg"):
		yaw = float(rec["yaw_deg"])
	if rec.has("scale"):
		scl = float(rec["scale"])
	return {"offset": off, "yaw_deg": yaw, "scale": scl}


static func encode(offset: Vector3, yaw_deg: float, scale: float) -> Dictionary:
	return {
		"offset": [offset.x, offset.y, offset.z],
		"yaw_deg": yaw_deg,
		"scale": scale,
	}
