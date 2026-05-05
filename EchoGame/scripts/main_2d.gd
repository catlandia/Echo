# Echo — 2D top-down RPG-style scene. Same brain (Sim autoload) as the 3D
# version, completely different visual layer. Buildings, streets, characters
# rendered as ColorRects / Polygon2Ds / circles. The social network — gossip,
# suspicion, conversations, intrude detection — is identical because all of
# that lives in Sim, not in the rendering scene.
extends Node2D


# Roster — must match Sim's setup so the brains we drive are the same ones
# the simulation already has.
const VILLAGER_NAMES := [
	"Greta", "Bram", "Astrid", "Aldric", "Nora", "Mara",
	"Theo", "Jude", "Lila", "Owen", "Pia", "Cal",
]
const VILLAGER_COLORS := [
	Color(0.85, 0.45, 0.45), Color(0.45, 0.65, 0.85), Color(0.65, 0.85, 0.55),
	Color(0.55, 0.50, 0.45), Color(0.92, 0.78, 0.45), Color(0.85, 0.55, 0.75),
	Color(0.40, 0.55, 0.60), Color(0.30, 0.32, 0.42), Color(0.78, 0.45, 0.32),
	Color(0.55, 0.65, 0.55), Color(0.95, 0.95, 0.97), Color(0.65, 0.55, 0.85),
]
const HOUSE_COLORS := [
	Color(0.92, 0.88, 0.78), Color(0.55, 0.68, 0.72), Color(0.86, 0.74, 0.55),
	Color(0.65, 0.55, 0.50), Color(0.80, 0.85, 0.78), Color(0.78, 0.55, 0.50),
	Color(0.62, 0.70, 0.60), Color(0.85, 0.78, 0.70), Color(0.55, 0.58, 0.62),
	Color(0.75, 0.62, 0.55), Color(0.70, 0.78, 0.85), Color(0.78, 0.70, 0.60),
]


# ----- World layout (in pixels — 12 px per game unit, town ~80 m wide) -----

const HOUSE_X_SLOTS := [-360.0, -216.0, -72.0, 72.0, 216.0, 360.0]
const HOUSE_ROW_Y_N := -180.0   # north row (top of screen)
const HOUSE_ROW_Y_S :=  180.0   # south row
const STREET_HALF   :=   42.0   # asphalt extends ±this in y
const SIDEWALK_W    :=   24.0
const HOUSE_W       :=   84.0
const HOUSE_H       :=   72.0
const PARK_POS      := Vector2(0, 320)
const CAFE_POS      := Vector2(-480, 144)
const SHOP_POS      := Vector2( 480, 144)
const OFFICE_POS    := Vector2(0, -320)
const PLAYER_SPAWN  := Vector2(0, 100)

# Conversation params (mirror 3D values, distances scaled to pixels).
const CONV_PROXIMITY  := 36.0
const CONV_BREAK      := 56.0
const CONV_MIN_AGE_MS := 4000
const CONV_MAX_AGE_MS := 35000
const CONV_SHARE_PROB := 0.18
const CONV_SHARE_MIN_W := 3.5
const CONV_NEAR_PLAYER := 70.0
const WITNESS_RADIUS  := 240.0
const INTRUDE_COOLDOWN_MS := 25000
const DAY_LENGTH_SECONDS := 360.0


# ----- State -----

var player: PlayerBody2D
var villagers: Dictionary = {}
var house_nodes: Array = []        # Array[Node2D]
var house_owners: Array = []
var sleep_positions: Array = []    # Vector2[] interior bed point per house

var ui_canvas: CanvasLayer
var ui_clock: Label
var ui_log: Label
var ui_status: Label
var ui_prompt: Label
var ui_player_stats: Label
var ui_inspector: PanelContainer
var ui_inspector_text: RichTextLabel
var ui_inspector_open: bool = false
var ui_inspector_target: String = ""
var ui_pause_banner: Label
var ui_night_overlay: ColorRect

var paused: bool = false
var time_scale: float = 1.0
var time_of_day: float = 0.30
var prev_time_of_day: float = 0.30
var day_count: int = 1

var event_log: Array = []
var save_at: float = 0.0
var stats_save_pending: bool = false

var conversations: Array = []
var last_intrude_at: Dictionary = {}

var camera: Camera2D


# ----- Lifecycle -----

func _ready() -> void:
	randomize()
	_build_world()
	_build_houses()
	_build_workplaces()
	_build_park()
	_build_decoration()
	_build_villagers()
	_build_player()
	_build_camera()
	_build_ui()
	Sim.event_dispatched.connect(_on_event_dispatched)
	Sim.gossip_propagated.connect(_on_gossip_propagated)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


# ----- World -----

func _build_world() -> void:
	# Ground — large green rect under everything.
	_make_rect(Vector2.ZERO, Vector2(2400, 1000), Color(0.36, 0.50, 0.28), -100)
	# Asphalt main street — horizontal band centred on y=0.
	_make_rect(Vector2(0, 0), Vector2(2400, STREET_HALF * 2.0),
		Color(0.16, 0.16, 0.17), -90)
	# Sidewalks — concrete bands above and below.
	_make_rect(Vector2(0, -(STREET_HALF + SIDEWALK_W * 0.5)),
		Vector2(2400, SIDEWALK_W), Color(0.74, 0.72, 0.68), -85)
	_make_rect(Vector2(0,  (STREET_HALF + SIDEWALK_W * 0.5)),
		Vector2(2400, SIDEWALK_W), Color(0.74, 0.72, 0.68), -85)
	# Yellow centre dashed line.
	var x: float = -1000.0
	while x < 1000.0:
		_make_rect(Vector2(x + 16, 0), Vector2(28, 4),
			Color(0.95, 0.85, 0.30), -80)
		x += 50.0


func _make_rect(centre: Vector2, size: Vector2, color: Color, z_idx: int = 0) -> ColorRect:
	var rect := ColorRect.new()
	rect.color = color
	rect.size = size
	rect.position = centre - size * 0.5
	rect.z_index = z_idx
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(rect)
	return rect


# ----- Houses -----

func _build_houses() -> void:
	for i in 12:
		var slot_idx: int = i % 6
		var north: bool = i < 6
		var x: float = HOUSE_X_SLOTS[slot_idx]
		var y: float = HOUSE_ROW_Y_N if north else HOUSE_ROW_Y_S
		_build_house(i, Vector2(x, y))


func _build_house(i: int, pos: Vector2) -> void:
	var house := Node2D.new()
	add_child(house)
	house.global_position = pos
	house.set_meta("house_index", i)
	var c: Color = HOUSE_COLORS[i]

	# Floor / footprint (visual only)
	var floor := ColorRect.new()
	floor.color = c.darkened(0.10)
	floor.size = Vector2(HOUSE_W, HOUSE_H)
	floor.position = -floor.size * 0.5
	floor.z_index = -50
	floor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	house.add_child(floor)

	# Walls — top, left, right, partial bottom (with door gap).
	var thick := 6.0
	var door_w := 32.0
	# Top wall
	_house_wall(house, Vector2(0, -HOUSE_H * 0.5 + thick * 0.5),
		Vector2(HOUSE_W, thick), c.darkened(0.40))
	# Left wall
	_house_wall(house, Vector2(-HOUSE_W * 0.5 + thick * 0.5, 0),
		Vector2(thick, HOUSE_H), c.darkened(0.40))
	# Right wall
	_house_wall(house, Vector2(HOUSE_W * 0.5 - thick * 0.5, 0),
		Vector2(thick, HOUSE_H), c.darkened(0.40))
	# Bottom wall split — door gap in the middle
	var bw: float = (HOUSE_W - door_w) / 2.0
	_house_wall(house, Vector2(-(door_w * 0.5 + bw * 0.5), HOUSE_H * 0.5 - thick * 0.5),
		Vector2(bw, thick), c.darkened(0.40))
	_house_wall(house, Vector2( (door_w * 0.5 + bw * 0.5), HOUSE_H * 0.5 - thick * 0.5),
		Vector2(bw, thick), c.darkened(0.40))

	# House number sign on the door area.
	var num := Label.new()
	num.text = "%d" % (i + 1)
	num.position = Vector2(-8, HOUSE_H * 0.5 - 22)
	num.add_theme_font_size_override("font_size", 14)
	num.add_theme_color_override("font_color", Color(1, 0.9, 0.5))
	house.add_child(num)

	# Sink + fridge as labelled rects inside (interactable).
	var sink := _make_interactable(house, Vector2(-HOUSE_W * 0.5 + 18, -HOUSE_H * 0.5 + 22),
		Vector2(16, 12), Color(0.78, 0.80, 0.82), "sink")
	var fridge := _make_interactable(house, Vector2(-HOUSE_W * 0.5 + 18, -HOUSE_H * 0.5 + 44),
		Vector2(14, 22), Color(0.93, 0.93, 0.92), "fridge")
	# Couch / bed in living room and bedroom regions (visual only here).
	var couch := ColorRect.new()
	couch.color = Color(0.42, 0.46, 0.55)
	couch.size = Vector2(36, 14)
	couch.position = Vector2(HOUSE_W * 0.5 - 44, -HOUSE_H * 0.5 + 16)
	couch.z_index = -45
	couch.mouse_filter = Control.MOUSE_FILTER_IGNORE
	house.add_child(couch)
	var bed := ColorRect.new()
	bed.color = Color(0.95, 0.92, 0.85)
	bed.size = Vector2(28, 18)
	bed.position = Vector2(HOUSE_W * 0.5 - 36, HOUSE_H * 0.5 - 30)
	bed.z_index = -45
	bed.mouse_filter = Control.MOUSE_FILTER_IGNORE
	house.add_child(bed)

	# Sleep position (interior). Door position = the gap in the bottom wall.
	var sleep_world: Vector2 = pos + Vector2(HOUSE_W * 0.5 - 22, HOUSE_H * 0.5 - 21)
	var door_world: Vector2 = pos + Vector2(0, HOUSE_H * 0.5 + 16)
	house.set_meta("door_pos", door_world)
	house.set_meta("sleep_pos", sleep_world)
	house.set_meta("sink_pos", sink.global_position)
	house.set_meta("fridge_pos", fridge.global_position)

	house_nodes.append(house)
	sleep_positions.append(sleep_world)
	house_owners.append(VILLAGER_NAMES[i])


func _house_wall(parent: Node2D, centre: Vector2, size: Vector2, color: Color) -> void:
	# Visible wall.
	var rect := ColorRect.new()
	rect.color = color
	rect.size = size
	rect.position = centre - size * 0.5
	rect.z_index = -40
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(rect)
	# Static collision body so characters slide along it.
	var body := StaticBody2D.new()
	var cs := CollisionShape2D.new()
	var shape := RectangleShape2D.new()
	shape.size = size
	cs.shape = shape
	body.add_child(cs)
	body.position = centre
	parent.add_child(body)


func _make_interactable(parent: Node2D, local_pos: Vector2, size: Vector2,
		color: Color, kind: String) -> Node2D:
	var node := Node2D.new()
	parent.add_child(node)
	node.position = local_pos
	var rect := ColorRect.new()
	rect.color = color
	rect.size = size
	rect.position = -size * 0.5
	rect.z_index = -30
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	node.add_child(rect)
	var lbl := Label.new()
	lbl.text = kind
	lbl.position = Vector2(-20, -size.y * 0.5 - 14)
	lbl.add_theme_font_size_override("font_size", 9)
	lbl.add_theme_color_override("font_color", Color(0.85, 0.85, 0.78))
	node.add_child(lbl)
	if kind == "fridge":
		node.set_meta("food_remaining", 8)
	node.set_meta("interactable_kind", kind)
	return node


# ----- Workplaces (decorative only in 2D) -----

func _build_workplaces() -> void:
	# Café (warm) west.
	var cafe := Node2D.new()
	add_child(cafe)
	cafe.global_position = CAFE_POS
	_storefront_visual(cafe, "Ember Café", Color(0.85, 0.65, 0.45), Vector2(140, 90))
	# Shop (cool) east.
	var shop := Node2D.new()
	add_child(shop)
	shop.global_position = SHOP_POS
	_storefront_visual(shop, "Corner Mart", Color(0.92, 0.92, 0.88), Vector2(140, 90))
	# Office (steel) south.
	var office := Node2D.new()
	add_child(office)
	office.global_position = OFFICE_POS
	_storefront_visual(office, "Echo Office", Color(0.55, 0.58, 0.62), Vector2(220, 130))


func _storefront_visual(parent: Node2D, sign_text: String, color: Color, size: Vector2) -> void:
	# Floor.
	var floor := ColorRect.new()
	floor.color = color.darkened(0.10)
	floor.size = size
	floor.position = -size * 0.5
	floor.z_index = -50
	parent.add_child(floor)
	# Outer wall ring — 4 walls, no door gap (decorative).
	var thick := 6.0
	for spec in [
		[Vector2(0, -size.y * 0.5 + thick * 0.5), Vector2(size.x, thick)],
		[Vector2(0,  size.y * 0.5 - thick * 0.5), Vector2(size.x, thick)],
		[Vector2(-size.x * 0.5 + thick * 0.5, 0), Vector2(thick, size.y)],
		[Vector2( size.x * 0.5 - thick * 0.5, 0), Vector2(thick, size.y)],
	]:
		_house_wall(parent, spec[0], spec[1], color.darkened(0.45))
	# Sign.
	var lbl := Label.new()
	lbl.text = sign_text
	lbl.position = Vector2(-60, -size.y * 0.5 - 18)
	lbl.size = Vector2(120, 16)
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.add_theme_font_size_override("font_size", 14)
	lbl.add_theme_color_override("font_color", Color(1.0, 0.95, 0.85))
	lbl.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	lbl.add_theme_constant_override("outline_size", 3)
	parent.add_child(lbl)


# ----- Park, decoration -----

func _build_park() -> void:
	var park := Node2D.new()
	add_child(park)
	park.global_position = PARK_POS
	# Grass slab.
	var grass := ColorRect.new()
	grass.color = Color(0.30, 0.55, 0.28)
	grass.size = Vector2(300, 200)
	grass.position = -grass.size * 0.5
	grass.z_index = -70
	park.add_child(grass)
	# A few trees (green polygon circles).
	for i in 4:
		var tree := Node2D.new()
		park.add_child(tree)
		tree.position = Vector2(-100 + i * 70, -40 + (i % 2) * 60)
		tree.add_child(_make_circle_node(Color(0.22, 0.50, 0.28), 18.0))


func _build_decoration() -> void:
	# Just a few trees scattered along the world edges.
	for i in 14:
		var x: float = lerp(-1100.0, 1100.0, float(i) / 13.0)
		var sign_y: float = -260.0 if i % 2 == 0 else 280.0
		var tree := Node2D.new()
		add_child(tree)
		tree.position = Vector2(x, sign_y)
		tree.add_child(_make_circle_node(Color(0.22, 0.50, 0.28), 16.0))


func _make_circle_node(color: Color, radius: float) -> Node2D:
	# Tiny helper: a Node2D that draws a single filled circle when added to
	# the tree. We do this with a script-less Node2D + a child that has a
	# custom _draw is cumbersome — instead we use a Polygon2D approximation.
	var n := Polygon2D.new()
	n.color = color
	var pts := PackedVector2Array()
	var sides := 14
	for k in sides:
		var a: float = k * TAU / float(sides)
		pts.append(Vector2(cos(a), sin(a)) * radius)
	n.polygon = pts
	return n


# ----- Villagers -----

func _build_villagers() -> void:
	for i in 12:
		var name: String = VILLAGER_NAMES[i]
		var color: Color = VILLAGER_COLORS[i]
		var v: VillagerBody2D = VillagerBody2D.new()
		v.name = name
		add_child(v)
		var door_pos: Vector2 = house_nodes[i].get_meta("door_pos")
		var sleep_pos: Vector2 = sleep_positions[i]
		v.setup(name, color, door_pos, sleep_pos)
		v.global_position = door_pos
		v.square_pos = PARK_POS
		# Other doors for wandering.
		var others: Array = []
		for j in 12:
			if j != i:
				others.append(house_nodes[j].get_meta("door_pos"))
		v.other_homes = others
		villagers[name] = v


# ----- Player -----

func _build_player() -> void:
	player = PlayerBody2D.new()
	player.name = "Player"
	add_child(player)
	player.setup()
	player.global_position = PLAYER_SPAWN
	player.verb_fired.connect(_on_verb_fired)
	player.target_changed.connect(_on_target_changed)
	player.interactable_used.connect(_on_interactable_used)


func _build_camera() -> void:
	camera = Camera2D.new()
	camera.position_smoothing_enabled = true
	camera.position_smoothing_speed = 6.0
	camera.zoom = Vector2(1.0, 1.0)
	player.add_child(camera)
	camera.make_current()


# ----- UI -----

func _build_ui() -> void:
	ui_canvas = CanvasLayer.new()
	add_child(ui_canvas)

	ui_clock = _ui_label("", 14, Color.WHITE)
	ui_clock.anchor_left = 1.0
	ui_clock.anchor_right = 1.0
	ui_clock.offset_left = -260
	ui_clock.offset_top = 8
	ui_clock.offset_right = -16
	ui_clock.offset_bottom = 32
	ui_clock.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	ui_canvas.add_child(ui_clock)

	ui_prompt = _ui_label("", 16, Color.WHITE)
	ui_prompt.anchor_left = 0.0
	ui_prompt.anchor_right = 1.0
	ui_prompt.offset_top = 60
	ui_prompt.offset_bottom = 84
	ui_prompt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ui_canvas.add_child(ui_prompt)

	ui_log = _ui_label("", 12, Color(0.85, 0.85, 0.85))
	ui_log.anchor_left = 0.0
	ui_log.anchor_right = 0.5
	ui_log.anchor_top = 1.0
	ui_log.anchor_bottom = 1.0
	ui_log.offset_left = 16
	ui_log.offset_top = -180
	ui_log.offset_right = -16
	ui_log.offset_bottom = -16
	ui_log.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	ui_canvas.add_child(ui_log)

	ui_status = _ui_label("", 12, Color.WHITE)
	ui_status.anchor_left = 1.0
	ui_status.anchor_right = 1.0
	ui_status.anchor_top = 0.0
	ui_status.anchor_bottom = 1.0
	ui_status.offset_left = -240
	ui_status.offset_top = 50
	ui_status.offset_right = -16
	ui_status.offset_bottom = -16
	ui_canvas.add_child(ui_status)

	ui_player_stats = _ui_label("", 12, Color(0.95, 0.95, 0.85))
	ui_player_stats.anchor_left = 0.0
	ui_player_stats.anchor_right = 0.0
	ui_player_stats.anchor_top = 1.0
	ui_player_stats.anchor_bottom = 1.0
	ui_player_stats.offset_left = 16
	ui_player_stats.offset_top = -78
	ui_player_stats.offset_right = 280
	ui_player_stats.offset_bottom = -16
	ui_player_stats.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	ui_canvas.add_child(ui_player_stats)

	var hint := _ui_label(
		"WASD move · LMB punch · RMB threaten · F greet · R gift · Y yell · "
		+ "E use · B inspector · I instability · P pause · Esc menu",
		11, Color(1, 1, 1, 0.65))
	hint.anchor_right = 1.0
	hint.offset_top = 8
	hint.offset_bottom = 28
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ui_canvas.add_child(hint)

	# Brain inspector
	ui_inspector = PanelContainer.new()
	ui_inspector.anchor_left = 0.5
	ui_inspector.anchor_right = 0.5
	ui_inspector.anchor_top = 0.5
	ui_inspector.anchor_bottom = 0.5
	ui_inspector.offset_left = -260
	ui_inspector.offset_right = 260
	ui_inspector.offset_top = -300
	ui_inspector.offset_bottom = 300
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.07, 0.08, 0.10, 0.94)
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = Color(1.0, 0.85, 0.55)
	sb.content_margin_left = 16
	sb.content_margin_right = 16
	sb.content_margin_top = 12
	sb.content_margin_bottom = 12
	ui_inspector.add_theme_stylebox_override("panel", sb)
	ui_inspector_text = RichTextLabel.new()
	ui_inspector_text.bbcode_enabled = true
	ui_inspector_text.fit_content = true
	ui_inspector_text.scroll_active = true
	ui_inspector_text.add_theme_font_size_override("normal_font_size", 12)
	ui_inspector_text.add_theme_color_override("default_color", Color(0.92, 0.92, 0.92))
	ui_inspector.add_child(ui_inspector_text)
	ui_inspector.visible = false
	ui_canvas.add_child(ui_inspector)

	ui_pause_banner = _ui_label("⏸ PAUSED  (P to resume)", 28, Color(1.0, 0.7, 0.4))
	ui_pause_banner.anchor_left = 0.5
	ui_pause_banner.anchor_right = 0.5
	ui_pause_banner.offset_left = -200
	ui_pause_banner.offset_right = 200
	ui_pause_banner.offset_top = 30
	ui_pause_banner.offset_bottom = 70
	ui_pause_banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ui_pause_banner.visible = false
	ui_canvas.add_child(ui_pause_banner)

	# Night overlay — translucent dark blue ColorRect tinted by time of day.
	ui_night_overlay = ColorRect.new()
	ui_night_overlay.color = Color(0.05, 0.06, 0.18, 0.0)
	ui_night_overlay.anchor_right = 1.0
	ui_night_overlay.anchor_bottom = 1.0
	ui_night_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui_canvas.add_child(ui_night_overlay)


func _ui_label(t: String, font_size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = t
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	l.add_theme_constant_override("outline_size", 4)
	return l


# ----- Per-frame -----

func _physics_process(delta: float) -> void:
	if paused:
		_refresh_status()
		if ui_inspector_open:
			_refresh_inspector()
		return
	var sim_dt: float = delta * time_scale
	Sim.time_scale = time_scale
	_advance_time(sim_dt)
	player.tick(delta)
	var night := _is_night()
	for v in villagers.values():
		v.tick(sim_dt, night, player.global_position)
		var brain = Sim.find(v.villager_name)
		if brain != null:
			v.refresh_visual(brain.state)
	Sim.tick(sim_dt)
	_update_conversations(sim_dt)
	_check_intrude()
	_refresh_status()
	_periodic_save(delta)
	if ui_inspector_open:
		_refresh_inspector()


func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var key: int = event.keycode
		if ui_inspector_open and (key == KEY_B or key == KEY_ESCAPE):
			_close_inspector()
			get_viewport().set_input_as_handled()
			return
		match key:
			KEY_ESCAPE:
				get_tree().change_scene_to_file("res://scenes/menu.tscn")
				return
			KEY_P:
				paused = not paused
				ui_pause_banner.visible = paused
				return
			KEY_B:
				var t: String = player.current_target_name()
				if t != "":
					_open_inspector(t)
				return
			KEY_I:
				Sim.toggle_instability()
				_log_line("--- instability %s ---" % ("ON" if Sim.instability_on else "OFF"))
				return
			KEY_1:
				time_scale = 1.0
				return
			KEY_2:
				time_scale = 2.0
				return
			KEY_4:
				time_scale = 4.0
				return
	player.handle_input(event)


# ----- Time / lighting -----

func _advance_time(delta: float) -> void:
	prev_time_of_day = time_of_day
	time_of_day = fposmod(time_of_day + delta / DAY_LENGTH_SECONDS, 1.0)
	Sim.time_of_day = time_of_day
	if prev_time_of_day > 0.95 and time_of_day < 0.05:
		day_count += 1
		_log_day_summary()
	# Night overlay alpha — peaks at midnight, fades away at noon.
	var day_amount: float = clampf(sin(time_of_day * TAU - PI / 2.0) * 0.5 + 0.5, 0.0, 1.0)
	var alpha: float = lerp(0.55, 0.0, day_amount)
	ui_night_overlay.color = Color(0.05, 0.06, 0.18, alpha)


func _is_night() -> bool:
	return time_of_day < 0.22 or time_of_day > 0.82


# ----- Verb firing -----

func _on_verb_fired(verb: String, target_name: String) -> void:
	if not villagers.has(target_name):
		return
	var target: VillagerBody2D = villagers[target_name]
	if verb == "punch":
		target.apply_punch(player.global_position, 1.0)
	elif verb == "teabag" or verb == "stare" or verb == "threaten" or verb == "yell":
		target.apply_recoil(player.global_position)
	var witnesses: Array = _scan_witnesses(target.global_position, target_name)
	var ev := Sim.make_event(verb, "player", target_name, witnesses)
	Sim.dispatch(ev)
	stats_save_pending = true


func _scan_witnesses(at_pos: Vector2, exclude_name: String) -> Array:
	var witnesses: Array = []
	var ignore: Array = [player]
	if exclude_name != "" and villagers.has(exclude_name):
		ignore.append(villagers[exclude_name])
	for n in VILLAGER_NAMES:
		if n == exclude_name:
			continue
		if not villagers.has(n):
			continue
		var v: VillagerBody2D = villagers[n]
		if v.is_busy():
			continue
		if v.global_position.distance_to(at_pos) > WITNESS_RADIUS:
			continue
		if v.has_los_to(at_pos, ignore):
			witnesses.append(n)
	return witnesses


func _on_target_changed(target_name: String) -> void:
	if target_name == "":
		ui_prompt.text = ""
	else:
		ui_prompt.text = "[F]greet  [LMB]punch  [R]gift · %s" % target_name


func _on_interactable_used(kind: String, _node: Node) -> void:
	if kind == "sink":
		_log_line("• you drink from the sink")
	elif kind == "fridge":
		_log_line("• you grab something from the fridge")


# ----- Brain -> log -----

const SELF_EVENT_KINDS := ["eat", "drink", "sleep"]

func _on_event_dispatched(villager_name: String, event_kind: String, note: String, via: String) -> void:
	_log_line("%s ← %s [%s] %s" % [villager_name, event_kind, via, note])


func _on_gossip_propagated(teller: String, listener: String, subject: String) -> void:
	_log_line("• %s told %s about %s" % [teller, listener, subject])


# ----- Conversation system (mirrors 3D, distances scaled to pixels) -----

func _update_conversations(_delta: float) -> void:
	var now: int = Time.get_ticks_msec()
	for i in range(conversations.size() - 1, -1, -1):
		var conv: Dictionary = conversations[i]
		var va: VillagerBody2D = villagers.get(conv["a"], null)
		var vb: VillagerBody2D = villagers.get(conv["b"], null)
		if va == null or vb == null or va.is_busy() or vb.is_busy():
			_end_conversation(conv)
			conversations.remove_at(i)
			continue
		var d: float = va.global_position.distance_to(vb.global_position)
		if d > CONV_BREAK:
			_end_conversation(conv)
			conversations.remove_at(i)
			continue
		var midpoint: Vector2 = (va.global_position + vb.global_position) * 0.5
		if midpoint.distance_to(player.global_position) < CONV_NEAR_PLAYER:
			_end_conversation(conv)
			conversations.remove_at(i)
			continue
		if now - int(conv["started_ms"]) > CONV_MAX_AGE_MS:
			_end_conversation(conv)
			conversations.remove_at(i)
			continue
		if conv.get("telling", false):
			if now - int(conv["tell_started_ms"]) >= int(conv["tell_duration_ms"]):
				conv["telling"] = false
				conv["responding"] = true
				conv["respond_started_ms"] = now
				conv["respond_duration_ms"] = 3000
				if va != null: va.clear_say()
				var lv: VillagerBody2D = villagers.get(conv["tell_listener"], null)
				if lv != null:
					lv.say(_listener_response_phrase(String(conv["tell_phrase_kind"])), 3.0)
				Sim.gossip(String(conv["tell_speaker"]),
						   String(conv["tell_listener"]),
						   String(conv["tell_subject"]))
			continue
		if conv.get("responding", false):
			if now - int(conv["respond_started_ms"]) >= int(conv["respond_duration_ms"]):
				conv["responding"] = false
				conv["shared"] = true
				var lv: VillagerBody2D = villagers.get(conv["tell_listener"], null)
				if lv != null:
					lv.clear_say()
			continue
		if not conv["shared"] and now - int(conv["started_ms"]) >= CONV_MIN_AGE_MS:
			if now - int(conv["last_share_check_ms"]) >= 1000:
				conv["last_share_check_ms"] = now
				if randf() < CONV_SHARE_PROB:
					_attempt_share(conv)
		# NPC-to-NPC small interactions.
		var last_inter: int = int(conv.get("last_inter_ms", 0))
		if now - last_inter > 2500 and randf() < 0.20:
			conv["last_inter_ms"] = now
			var actor: String = conv["a"] if randf() < 0.5 else conv["b"]
			var recipient: String = conv["b"] if actor == conv["a"] else conv["a"]
			var verb: String = "compliment" if randf() < 0.35 else "greet"
			var inter_witnesses: Array = []
			Sim.dispatch(Sim.make_event(verb, actor, recipient, inter_witnesses))

	# Spawn new conversations among idle nearby villagers.
	for i in VILLAGER_NAMES.size():
		for j in range(i + 1, VILLAGER_NAMES.size()):
			var na: String = VILLAGER_NAMES[i]
			var nb: String = VILLAGER_NAMES[j]
			var va: VillagerBody2D = villagers[na]
			var vb: VillagerBody2D = villagers[nb]
			if va.is_busy() or vb.is_busy():
				continue
			if va.global_position.distance_to(vb.global_position) > CONV_PROXIMITY:
				continue
			if va.conversation_partner != null or vb.conversation_partner != null:
				continue
			var mid: Vector2 = (va.global_position + vb.global_position) * 0.5
			if mid.distance_to(player.global_position) < CONV_NEAR_PLAYER:
				continue
			va.set_conversing(vb)
			vb.set_conversing(va)
			conversations.append({
				"a": na, "b": nb,
				"started_ms": now,
				"last_share_check_ms": now,
				"shared": false,
			})


func _end_conversation(conv: Dictionary) -> void:
	var va: VillagerBody2D = villagers.get(conv["a"], null)
	var vb: VillagerBody2D = villagers.get(conv["b"], null)
	if va != null:
		va.clear_conversing()
	if vb != null:
		vb.clear_conversing()


func _attempt_share(conv: Dictionary) -> void:
	var na: String = conv["a"]
	var nb: String = conv["b"]
	var ba = Sim.find(na)
	var bb = Sim.find(nb)
	if ba == null or bb == null:
		return
	var max_a: float = _max_player_memory_weight(ba)
	var max_b: float = _max_player_memory_weight(bb)
	var teller := ""
	var listener := ""
	if max_a >= CONV_SHARE_MIN_W and max_a >= max_b:
		teller = na
		listener = nb
	elif max_b >= CONV_SHARE_MIN_W and max_b > max_a:
		teller = nb
		listener = na
	if teller == "":
		return
	var teller_brain = Sim.find(teller)
	var traces: Array = teller_brain.history.recall_about("player")
	if traces.is_empty():
		return
	var pick = traces[0]
	for t in traces:
		if t.weight > pick.weight:
			pick = t
	var phrase: String = _gossip_phrase(String(pick.event.kind))
	conv["telling"] = true
	conv["tell_started_ms"] = Time.get_ticks_msec()
	conv["tell_duration_ms"] = 5500
	conv["tell_speaker"] = teller
	conv["tell_listener"] = listener
	conv["tell_subject"] = "player"
	conv["tell_phrase"] = phrase
	conv["tell_phrase_kind"] = String(pick.event.kind)
	var tv: VillagerBody2D = villagers.get(teller, null)
	if tv != null:
		tv.say(phrase, 5.5)


func _gossip_phrase(kind: String) -> String:
	match kind:
		"punch":     return "they decked me on the street"
		"theft":     return "they took my things"
		"vandalize": return "they trashed my place"
		"teabag":    return "i can't even say it"
		"stare":     return "they just stared"
		"sneak":     return "skulking around the house"
		"intrude":   return "walked right in"
		"threaten":  return "got in my face"
		"yell":      return "screamed at me"
		"betray":    return "turned on me"
		"gift":      return "gave me something"
		"compliment":return "said something nice"
		_:           return "something happened"


func _listener_response_phrase(kind: String) -> String:
	var k: String = kind
	if k.begins_with("gossip:"):
		k = k.substr(7, k.length() - 7)
	match k:
		"punch":     return "no — really?"
		"theft":     return "that's awful"
		"vandalize": return "you're kidding"
		"teabag":    return "what is wrong with them"
		"stare":     return "ugh, creepy"
		"intrude":   return "in your house?"
		"threaten":  return "asshole"
		"yell":      return "in your face?"
		"betray":    return "didn't see it coming"
		"gift":      return "huh — nice"
		"compliment":return "ha, fair"
		_:           return "wow"


func _max_player_memory_weight(brain) -> float:
	var traces: Array = brain.history.recall_about("player")
	var m: float = 0.0
	for t in traces:
		if t.weight > m:
			m = t.weight
	return m


# ----- Intrude detection (simple radius-based in 2D) -----

func _check_intrude() -> void:
	var now: int = Time.get_ticks_msec()
	for i in house_nodes.size():
		var house: Node2D = house_nodes[i]
		var local: Vector2 = player.global_position - house.global_position
		# Inside the house's footprint?
		var inside: bool = absf(local.x) < HOUSE_W * 0.5 - 4 and absf(local.y) < HOUSE_H * 0.5 - 4
		if not inside:
			continue
		var owner_name: String = house_owners[i]
		var last_at: int = last_intrude_at.get(owner_name, 0)
		if now - last_at < INTRUDE_COOLDOWN_MS:
			continue
		var ignore: Array = [player]
		var any_witness: Array = []
		var owner_sees := false
		for n in VILLAGER_NAMES:
			var v: VillagerBody2D = villagers[n]
			if v.is_busy():
				continue
			if v.global_position.distance_to(player.global_position) > WITNESS_RADIUS:
				continue
			if v.has_los_to(player.global_position, ignore):
				if n == owner_name:
					owner_sees = true
				else:
					any_witness.append(n)
		if owner_sees:
			last_intrude_at[owner_name] = now
			Sim.dispatch(Sim.make_event("intrude", "player", owner_name, any_witness))
		elif any_witness.size() > 0:
			last_intrude_at[owner_name] = now
			var primary: String = any_witness[0]
			var others: Array = any_witness.slice(1)
			Sim.dispatch(Sim.make_event("intrude", "player", primary, others))


# ----- Save -----

func _periodic_save(delta: float) -> void:
	save_at += delta
	if stats_save_pending and save_at > 2.0:
		save_at = 0.0
		stats_save_pending = false
		Sim.save_to_disk()


# ----- Status / log -----

func _refresh_status() -> void:
	var hours: int = int(time_of_day * 24.0)
	var minutes: int = int(fposmod(time_of_day * 24.0 * 60.0, 60.0))
	var insta: String = "  ⚡INSTABILITY" if Sim.instability_on else ""
	var speed_tag: String = ""
	if time_scale != 1.0:
		speed_tag = "  ×%dx" % int(time_scale)
	ui_clock.text = "Day %d   %02d:%02d %s%s%s" % [day_count, hours, minutes,
		("☼" if not _is_night() else "☾"), insta, speed_tag]

	if player != null:
		ui_player_stats.text = "you\n  hunger %.0f%%   thirst %.0f%%" % [
			player.hunger * 100.0, player.thirst * 100.0]
	var s: String = "town\n"
	for n in VILLAGER_NAMES:
		var v = Sim.find(n)
		if v == null:
			continue
		var susp: float = v.state.suspicion_of.get("player", 0.0)
		var body: VillagerBody2D = villagers.get(n, null)
		var status_tag: String = ""
		if body != null:
			if body.is_downed():
				status_tag = " [downed]"
			elif body.ai_state == VillagerBody2D.AIState.SLEEPING:
				status_tag = " [sleep]"
			elif body.conversation_partner != null:
				status_tag = " [talking]"
		s += "%-7s%s  m %+.1f  s %.1f\n" % [
			n, status_tag, v.state.mood, susp]
	ui_status.text = s
	ui_log.text = "\n".join(event_log)


func _log_line(line: String) -> void:
	event_log.append(line)
	while event_log.size() > 12:
		event_log.pop_front()


func _log_day_summary() -> void:
	var avg_susp: float = 0.0
	var avg_mood: float = 0.0
	for n in VILLAGER_NAMES:
		var v = Sim.find(n)
		if v == null:
			continue
		avg_susp += v.state.suspicion_of.get("player", 0.0)
		avg_mood += v.state.mood
	avg_susp /= float(VILLAGER_NAMES.size())
	avg_mood /= float(VILLAGER_NAMES.size())
	var verdict: String = ""
	if avg_susp < 0.15:
		verdict = "the town trusts you"
	elif avg_susp < 0.4:
		verdict = "the town watches you"
	elif avg_susp < 0.7:
		verdict = "the town is wary"
	else:
		verdict = "the town fears you"
	_log_line("=== Day %d ends. avg susp %.2f · %s ===" % [day_count - 1, avg_susp, verdict])


# ----- Brain inspector -----

func _open_inspector(target_name: String) -> void:
	ui_inspector_target = target_name
	ui_inspector_open = true
	ui_inspector.visible = true
	_refresh_inspector()


func _close_inspector() -> void:
	ui_inspector_open = false
	ui_inspector.visible = false
	ui_inspector_target = ""


func _refresh_inspector() -> void:
	if ui_inspector_text == null or ui_inspector_target == "":
		return
	var v = Sim.find(ui_inspector_target)
	if v == null:
		_close_inspector()
		return
	var paranoia: float = Sim.paranoia_of(v)
	var grief: float = Sim.grief_of(v)
	var dread: float = Sim.dread_of(v)
	var s: String = "[b][color=#ffd]%s[/color][/b]\n\n" % v.villager_name
	s += "[i]mood[/i] %+.2f   [i]arousal[/i] %.2f\n" % [v.state.mood, v.state.arousal]
	s += "[i]paranoia[/i] %.2f   [i]grief[/i] %.2f   [i]dread[/i] %.2f\n" % [paranoia, grief, dread]
	s += "[i]needs[/i]: food %.2f · water %.2f · sleep %.2f\n\n" % [
		v.state.needs.get("food", 0.0), v.state.needs.get("water", 0.0),
		v.state.needs.get("sleep", 0.0)]
	s += "[b]wiring[/b]\n"
	var pathways: Dictionary = v.wiring.pathways
	if pathways.is_empty():
		s += "  (none)\n"
	else:
		var keys: Array = pathways.keys()
		keys.sort_custom(func(a, b): return float(pathways[a]) > float(pathways[b]))
		for k in keys:
			var w: float = float(pathways[k])
			var filled: int = int(w * 18.0)
			var bar: String = "█".repeat(filled) + "░".repeat(18 - filled)
			s += "  %-12s %s %.2f\n" % [k, bar, w]
	s += "\n[b]suspicion[/b]\n"
	if v.state.suspicion_of.is_empty():
		s += "  (none)\n"
	else:
		var ks: Array = v.state.suspicion_of.keys()
		ks.sort_custom(func(a, b): return float(v.state.suspicion_of[a]) > float(v.state.suspicion_of[b]))
		for who in ks:
			var sus: float = float(v.state.suspicion_of[who])
			var filled: int = int(sus * 18.0)
			var bar: String = "█".repeat(filled) + "░".repeat(18 - filled)
			s += "  %-12s %s %.2f\n" % [who, bar, sus]
	s += "\n[b]top memories[/b]\n"
	var traces: Array = v.history.traces.duplicate()
	traces.sort_custom(func(a, b): return a.weight > b.weight)
	var n_show: int = min(8, traces.size())
	for i in n_show:
		var tr = traces[i]
		var desc: String = tr.event.description if tr.event.description != "" else "%s by %s" % [tr.event.kind, tr.event.actor]
		if desc.length() > 56:
			desc = desc.substr(0, 53) + "..."
		s += "  [%5.2f] %s\n" % [tr.weight, desc]
	s += "\n[i]B or ESC to close[/i]"
	ui_inspector_text.text = s
