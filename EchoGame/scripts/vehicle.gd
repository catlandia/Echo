# A simple procedural car. Body + cabin + four wheels + headlights. Either
# parked (waiting at the curb) or actively driving a passenger to a destination.
# When commuting, the passenger VillagerBody is hidden inside; on arrival, the
# vehicle calls passenger.exit_car(world_pos) which drops the villager at the
# nearby curb and resumes their normal AI.
class_name Vehicle extends StaticBody3D


const CRUISE_SPEED := 5.5
const ARRIVE_DIST  := 1.4


# Driving-state members — `path` is the list of waypoints currently being
# followed; `passenger` is non-null while a villager is inside.
var driving: bool = false
var path: Array = []
var path_idx: int = 0
var passenger: Node = null
var _exit_pos: Vector3 = Vector3.INF

var headlight_l: SpotLight3D
var headlight_r: SpotLight3D
var visual_root: Node3D


func setup(color: Color, parked: bool, route: Array = []) -> void:
	# Standard initial state — parked, no passenger. start_commute sets the
	# rest when a villager wants to ride.
	driving = not parked and route.size() >= 2
	path = route
	path_idx = 0

	visual_root = Node3D.new()
	add_child(visual_root)
	if ModelLoader.attach_car_model(visual_root):
		_build_collision_and_lights()
		return

	# ----- Procedural body -----
	var body := MeshInstance3D.new()
	var bbm := BoxMesh.new()
	bbm.size = Vector3(1.8, 0.65, 4.0)
	body.mesh = bbm
	var body_mat := StandardMaterial3D.new()
	body_mat.albedo_color = color
	body_mat.metallic = 0.5
	body_mat.roughness = 0.35
	body.material_override = body_mat
	body.position = Vector3(0, 0.55, 0)
	visual_root.add_child(body)

	var cabin := MeshInstance3D.new()
	var cabbm := BoxMesh.new()
	cabbm.size = Vector3(1.65, 0.55, 2.0)
	cabin.mesh = cabbm
	var cab_mat := StandardMaterial3D.new()
	cab_mat.albedo_color = color.darkened(0.25)
	cab_mat.metallic = 0.4
	cab_mat.roughness = 0.30
	cabin.material_override = cab_mat
	cabin.position = Vector3(0, 1.10, -0.10)
	visual_root.add_child(cabin)

	var glass_mat := StandardMaterial3D.new()
	glass_mat.albedo_color = Color(0.10, 0.12, 0.18, 0.85)
	glass_mat.metallic = 0.85
	glass_mat.roughness = 0.10
	glass_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	for spec in [
		[Vector3(0, 1.18, -1.06), Vector3(1.45, 0.42, 0.04)],
		[Vector3(0, 1.18,  0.86), Vector3(1.45, 0.42, 0.04)],
	]:
		var w := MeshInstance3D.new()
		var wbm := BoxMesh.new()
		wbm.size = spec[1]
		w.mesh = wbm
		w.material_override = glass_mat
		w.position = spec[0]
		visual_root.add_child(w)
	for sx in [-1, 1]:
		var w := MeshInstance3D.new()
		var wbm := BoxMesh.new()
		wbm.size = Vector3(0.04, 0.42, 1.85)
		w.mesh = wbm
		w.material_override = glass_mat
		w.position = Vector3(0.83 * sx, 1.18, -0.10)
		visual_root.add_child(w)

	var wheel_mat := StandardMaterial3D.new()
	wheel_mat.albedo_color = Color(0.08, 0.08, 0.08)
	wheel_mat.roughness = 1.0
	for sx in [-1, 1]:
		for sz in [-1.30, 1.30]:
			var w := MeshInstance3D.new()
			var wcyl := CylinderMesh.new()
			wcyl.top_radius = 0.36
			wcyl.bottom_radius = 0.36
			wcyl.height = 0.20
			w.mesh = wcyl
			w.material_override = wheel_mat
			w.rotation = Vector3(0, 0, PI / 2.0)
			w.position = Vector3(0.95 * sx, 0.36, sz)
			visual_root.add_child(w)

	var head_mat := StandardMaterial3D.new()
	head_mat.albedo_color = Color(0.95, 0.95, 0.85)
	head_mat.emission_enabled = true
	head_mat.emission = Color(1.0, 0.95, 0.80)
	head_mat.emission_energy_multiplier = 0.0
	for sx in [-1, 1]:
		var h := MeshInstance3D.new()
		var hbm := BoxMesh.new()
		hbm.size = Vector3(0.32, 0.18, 0.04)
		h.mesh = hbm
		h.material_override = head_mat
		h.position = Vector3(0.55 * sx, 0.62, -2.02)
		visual_root.add_child(h)
	var tail_mat := StandardMaterial3D.new()
	tail_mat.albedo_color = Color(0.45, 0.10, 0.10)
	tail_mat.emission_enabled = true
	tail_mat.emission = Color(1.0, 0.20, 0.20)
	tail_mat.emission_energy_multiplier = 0.0
	for sx in [-1, 1]:
		var t := MeshInstance3D.new()
		var tbm := BoxMesh.new()
		tbm.size = Vector3(0.30, 0.16, 0.04)
		t.mesh = tbm
		t.material_override = tail_mat
		t.position = Vector3(0.55 * sx, 0.62, 2.02)
		visual_root.add_child(t)
	visual_root.set_meta("headlight_mat", head_mat)
	visual_root.set_meta("taillight_mat", tail_mat)

	_build_collision_and_lights()


func _build_collision_and_lights() -> void:
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(2.0, 1.6, 4.2)
	cs.shape = bs
	cs.position = Vector3(0, 0.85, 0)
	add_child(cs)

	headlight_l = SpotLight3D.new()
	headlight_l.light_color = Color(1.0, 0.95, 0.78)
	headlight_l.light_energy = 0.0
	headlight_l.spot_range = 18.0
	headlight_l.spot_angle = 35.0
	headlight_l.position = Vector3(-0.55, 0.65, -2.05)
	headlight_l.rotation = Vector3(deg_to_rad(-8.0), 0, 0)
	add_child(headlight_l)
	headlight_r = SpotLight3D.new()
	headlight_r.light_color = Color(1.0, 0.95, 0.78)
	headlight_r.light_energy = 0.0
	headlight_r.spot_range = 18.0
	headlight_r.spot_angle = 35.0
	headlight_r.position = Vector3(0.55, 0.65, -2.05)
	headlight_r.rotation = Vector3(deg_to_rad(-8.0), 0, 0)
	add_child(headlight_r)


# ----- Passenger commute API -----

# Begin a commute trip. The passenger has just stepped into the car; we need to
# drive them to dest_world. exit_pos is the world point where the villager will
# be placed when they get out (usually the same as dest, slightly offset).
#
# Path is built by hopping into the correct travel lane on Main Street, driving
# along the lane to the dest's x, then pulling out to the destination.
func start_commute(p: Node, dest_world: Vector3, exit_pos: Vector3) -> void:
	passenger = p
	_exit_pos = exit_pos
	# Choose a travel lane based on direction. With our coordinate system, +x is
	# east. We'll use the lane on the side closer to the destination so the car
	# doesn't cross oncoming traffic mid-trip.
	var lane_z: float = 1.6 if dest_world.z >= 0.0 else -1.6
	# If dest and origin are far on the same side already, hop to the lane only
	# once. Build a simple polyline path.
	var p0 := global_position
	var enter_lane := Vector3(p0.x, 0.0, lane_z)
	var leave_lane := Vector3(dest_world.x, 0.0, lane_z)
	var p_path: Array = []
	# Avoid a zero-length first segment.
	if p0.distance_to(enter_lane) > 0.5:
		p_path.append(enter_lane)
	if enter_lane.distance_to(leave_lane) > 0.5:
		p_path.append(leave_lane)
	p_path.append(dest_world)
	path = p_path
	path_idx = 0
	driving = true


# Called every physics tick by main.gd. delta is sim_dt (scaled by time_scale).
func tick(delta: float) -> void:
	if not driving or path.size() == 0:
		return
	var target: Vector3 = path[path_idx]
	target.y = global_position.y
	var to_target := target - global_position
	to_target.y = 0
	if to_target.length() < ARRIVE_DIST:
		path_idx += 1
		if path_idx >= path.size():
			# Reached the end of the path. If we have a passenger, drop them.
			driving = false
			if passenger != null and passenger.has_method("exit_car"):
				passenger.exit_car(_exit_pos)
				passenger = null
		return
	var dir := to_target.normalized()
	global_position += dir * CRUISE_SPEED * delta
	# Smoothly turn to face direction of travel.
	var desired_yaw: float = atan2(dir.x, dir.z) + PI
	rotation.y = lerp_angle(rotation.y, desired_yaw, 4.0 * delta)


# Called each frame with the current night intensity (0..1).
func update_lights(night_amount: float) -> void:
	# Headlights only on while actively driving — parked cars don't shine.
	var energy := night_amount * 1.4 if driving else 0.0
	if headlight_l != null:
		headlight_l.light_energy = energy * 1.6
	if headlight_r != null:
		headlight_r.light_energy = energy * 1.6
	if visual_root == null:
		return
	var head_mat: StandardMaterial3D = visual_root.get_meta("headlight_mat", null)
	var tail_mat: StandardMaterial3D = visual_root.get_meta("taillight_mat", null)
	if head_mat != null:
		head_mat.emission_energy_multiplier = (night_amount * 2.0) if driving else 0.0
	if tail_mat != null:
		tail_mat.emission_energy_multiplier = (night_amount * 1.2) if driving else 0.0
