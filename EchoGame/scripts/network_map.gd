# Always-on top-down minimap that draws the literal social network of the
# village: nodes for villagers (colored by mood/paranoia), edges for
# suspicion (player↔villagers and villager↔villager), edges for active
# conversations (cyan, bright when in the telling phase). The player is a
# facing triangle. Houses, apple tree, and well are anchor markers.
class_name NetworkMap extends Control


const MAP_SIZE := 230.0
const WORLD_RADIUS := 50.0

# These are wired up by main.gd before the node enters the tree.
var villager_names: Array
var villagers_dict: Dictionary
var player_ref: Node3D
var house_nodes_ref: Array
var conversations_ref: Array


func _ready() -> void:
	custom_minimum_size = Vector2(MAP_SIZE, MAP_SIZE)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process(true)


func _process(_delta: float) -> void:
	queue_redraw()


func _world_to_map(p: Vector3) -> Vector2:
	var x: float = (p.x / WORLD_RADIUS * 0.5 + 0.5) * MAP_SIZE
	var y: float = (p.z / WORLD_RADIUS * 0.5 + 0.5) * MAP_SIZE
	return Vector2(x, y)


func _draw() -> void:
	if villagers_dict == null or villager_names == null:
		return
	var font: Font = ThemeDB.fallback_font

	# Background + border
	draw_rect(Rect2(0, 0, MAP_SIZE, MAP_SIZE), Color(0.04, 0.06, 0.09, 0.86))
	draw_rect(Rect2(0, 0, MAP_SIZE, MAP_SIZE), Color(1.0, 0.85, 0.55, 0.7), false, 2.0)
	# Title
	draw_string(font, Vector2(8, 14), "village network",
		HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1.0, 0.85, 0.55))

	# Main Street strip
	var st_a: Vector2 = _world_to_map(Vector3(-50, 0, -3.5))
	var st_b: Vector2 = _world_to_map(Vector3( 50, 0,  3.5))
	draw_rect(Rect2(st_a, st_b - st_a), Color(0.16, 0.16, 0.18, 0.85))

	# House outlines (faint)
	if house_nodes_ref != null:
		for h in house_nodes_ref:
			var pos: Vector2 = _world_to_map(h.global_position)
			draw_rect(Rect2(pos - Vector2(6.0, 6.0), Vector2(12, 12)),
				Color(0.50, 0.42, 0.32, 0.55))

	# Workplace anchors: café (warm), shop (cool), office (steel), park (green).
	var cafe_pos: Vector2 = _world_to_map(Vector3(-40.0, 0, 12.0))
	draw_circle(cafe_pos, 4.5, Color(0.85, 0.65, 0.45, 0.90))
	var shop_pos: Vector2 = _world_to_map(Vector3(40.0,  0, 12.0))
	draw_circle(shop_pos, 4.5, Color(0.45, 0.65, 0.85, 0.90))
	var office_pos: Vector2 = _world_to_map(Vector3(0, 0, -24.0))
	draw_rect(Rect2(office_pos - Vector2(6, 4), Vector2(12, 8)),
		Color(0.55, 0.58, 0.62, 0.85))
	# Park
	var park_pos: Vector2 = _world_to_map(Vector3(0, 0, 24.0))
	draw_rect(Rect2(park_pos - Vector2(8, 6), Vector2(16, 12)),
		Color(0.30, 0.55, 0.28, 0.80))

	if player_ref == null:
		return
	var player_pos: Vector2 = _world_to_map(player_ref.global_position)

	# Edges: villager → player (suspicion red, affection green)
	for n in villager_names:
		if not villagers_dict.has(n):
			continue
		var brain = Sim.find(n)
		if brain == null:
			continue
		var v_pos: Vector2 = _world_to_map(villagers_dict[n].global_position)
		var susp_player: float = float(brain.state.suspicion_of.get("player", 0.0))
		if susp_player > 0.05:
			var alpha: float = lerp(0.20, 0.95, susp_player)
			draw_line(v_pos, player_pos, Color(1.0, 0.35, 0.35, alpha), 1.0 + susp_player * 2.5)
		var aff_player: float = float(brain.state.affection_of.get("player", 0.0))
		if aff_player > 0.05:
			# Curve so suspicion + affection edges to player don't overlap
			var mid: Vector2 = (v_pos + player_pos) * 0.5
			var perp: Vector2 = (player_pos - v_pos).orthogonal().normalized() * (4.0 + aff_player * 5.0)
			draw_polyline([v_pos, mid + perp, player_pos],
				Color(0.45, 0.95, 0.55, lerp(0.25, 0.85, aff_player)), 1.5 + aff_player * 2.0)

	# Edges: villager ↔ villager
	# Suspicion in pink, affection in green — same axes can both be non-zero.
	for n in villager_names:
		if not villagers_dict.has(n):
			continue
		var brain = Sim.find(n)
		if brain == null:
			continue
		var n_pos: Vector2 = _world_to_map(villagers_dict[n].global_position)
		for other in villager_names:
			if other == n or not villagers_dict.has(other):
				continue
			var o_pos: Vector2 = _world_to_map(villagers_dict[other].global_position)
			var susp: float = float(brain.state.suspicion_of.get(other, 0.0))
			var aff: float = float(brain.state.affection_of.get(other, 0.0))
			if susp > 0.05:
				draw_line(n_pos, o_pos, Color(0.95, 0.55, 0.60, lerp(0.15, 0.70, susp)),
					1.0 + susp * 2.0)
			if aff > 0.05:
				# Curve affection slightly opposite so the two edges don't overlap
				var mid: Vector2 = (n_pos + o_pos) * 0.5
				var perp: Vector2 = (o_pos - n_pos).orthogonal().normalized() * (4.0 + aff * 6.0)
				draw_polyline([n_pos, mid + perp, o_pos],
					Color(0.45, 0.95, 0.55, lerp(0.25, 0.85, aff)), 1.5 + aff * 2.0)

	# Edges: active conversations (cyan; bright when in telling phase)
	if conversations_ref != null:
		for conv in conversations_ref:
			if not villagers_dict.has(conv["a"]) or not villagers_dict.has(conv["b"]):
				continue
			var a_pos: Vector2 = _world_to_map(villagers_dict[conv["a"]].global_position)
			var b_pos: Vector2 = _world_to_map(villagers_dict[conv["b"]].global_position)
			var c: Color = (Color(0.50, 0.95, 1.0, 0.95) if conv.get("telling", false)
				else Color(0.55, 0.85, 1.0, 0.55))
			draw_line(a_pos, b_pos, c, 2.5)

	# Villager nodes
	for n in villager_names:
		if not villagers_dict.has(n):
			continue
		var brain = Sim.find(n)
		if brain == null:
			continue
		var pos: Vector2 = _world_to_map(villagers_dict[n].global_position)
		var color: Color = Color(0.92, 0.92, 0.85)
		if Sim.paranoia_of(brain) > 0.5:
			color = Color(1.0, 0.60, 0.50)
		if brain.state.mood < -0.4:
			color = Color(1.0, 0.40, 0.40)
		elif brain.state.mood > 0.4:
			color = Color(0.55, 1.0, 0.70)
		draw_circle(pos, 7.0, color)
		draw_arc(pos, 7.0, 0.0, TAU, 18, Color(0.05, 0.05, 0.05, 0.95), 1.5, true)
		# First-letter name overlay
		draw_string(font, pos + Vector2(-3.5, 4),
			String(n).substr(0, 1), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.05, 0.05, 0.05))

	# Player triangle (facing direction)
	var fwd: Vector3 = -player_ref.transform.basis.z
	var ang: float = atan2(fwd.x, fwd.z)
	var t1: Vector2 = player_pos + Vector2(sin(ang),         cos(ang))         * 9.0
	var t2: Vector2 = player_pos + Vector2(sin(ang + 2.55),  cos(ang + 2.55))  * 6.5
	var t3: Vector2 = player_pos + Vector2(sin(ang - 2.55),  cos(ang - 2.55))  * 6.5
	draw_colored_polygon([t1, t2, t3], Color(0.45, 0.75, 1.0))
	draw_polyline([t1, t2, t3, t1], Color(0.05, 0.05, 0.05), 1.5)
