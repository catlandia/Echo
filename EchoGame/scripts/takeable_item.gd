# A small object the player can pick up. Each item is "owned" by one villager
# (set via the takeable_owner meta). When the player takes the item and any
# villager has line-of-sight to its position at that moment, the owning
# villager receives a `theft` event with witnesses; or if the owner is not a
# witness, a `vandalize` event so the act still registers somewhere.
class_name TakeableItem extends RigidBody3D


var owner_name: String = ""
var label: String = ""
var held: bool = false


func setup(p_owner: String, p_label: String, color: Color) -> void:
	owner_name = p_owner
	label = p_label
	mass = 0.4
	gravity_scale = 1.0
	# Visual mesh
	var mesh := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.3, 0.3, 0.3)
	mesh.mesh = bm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.metallic = 0.4
	mat.roughness = 0.4
	mesh.material_override = mat
	add_child(mesh)
	# Collision
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(0.3, 0.3, 0.3)
	cs.shape = bs
	add_child(cs)
	# A floating name label
	var lbl := Label3D.new()
	lbl.text = "%s — %s's" % [label, owner_name]
	lbl.position.y = 0.45
	lbl.font_size = 16
	lbl.outline_size = 4
	lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lbl.no_depth_test = false
	add_child(lbl)
	# Discoverability for player ray
	set_meta("takeable_owner", owner_name)
	set_meta("takeable_label", label)


func set_held(h: bool) -> void:
	held = h
	freeze = h
	# Hide from raycasts/physics queries while held — otherwise the player's
	# interact ray hits the held item (it's right in front of the camera) and
	# nothing else can be aimed at.
	if h:
		collision_layer = 0
		collision_mask = 0
	else:
		collision_layer = 1
		collision_mask = 1
		sleeping = false
