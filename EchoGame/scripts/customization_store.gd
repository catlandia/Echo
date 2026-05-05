# Customization store — reads and writes per-villager appearance overrides
# from user://customization.json. Used by the Customize menu when saving and
# by main.gd when spawning villagers.
#
# JSON schema:
# {
#   "Greta": {
#     "display_name": "Greta",   # what shows above the villager (brain key stays "Greta")
#     "skin":  [r, g, b],
#     "hair":  [r, g, b],
#     "shirt": [r, g, b]
#   },
#   ...
# }
#
# Any missing field falls back to the default in main.gd's roster.
class_name CustomizationStore extends RefCounted


const PATH := "user://customization.json"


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
	if d.file_exists("customization.json"):
		d.remove("customization.json")
	return true


# Pull and decode one villager's record. Returns null if no record exists.
static func entry_for(villager_name: String) -> Dictionary:
	var data := read_all()
	if not data.has(villager_name):
		return {}
	return data[villager_name]


static func _decode_color(arr) -> Color:
	if typeof(arr) != TYPE_ARRAY or arr.size() < 3:
		return Color.WHITE
	return Color(float(arr[0]), float(arr[1]), float(arr[2]))


# Convenience: parse and return a typed (display_name, skin, hair, shirt)
# tuple-as-Dictionary for one villager. Caller can check has() per key.
static func decoded_entry(villager_name: String) -> Dictionary:
	var rec := entry_for(villager_name)
	var out := {}
	if rec.has("display_name"):
		out["display_name"] = String(rec["display_name"])
	if rec.has("skin"):
		out["skin"] = _decode_color(rec["skin"])
	if rec.has("hair"):
		out["hair"] = _decode_color(rec["hair"])
	if rec.has("shirt"):
		out["shirt"] = _decode_color(rec["shirt"])
	return out


static func encode_color(c: Color) -> Array:
	return [c.r, c.g, c.b]
