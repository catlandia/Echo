# Top-level scene. Builds a small modern town: a single Main Street with
# sidewalks, twelve houses on lots, a café and corner shop, an office building,
# a park, parked + cruising cars, streetlights, and the rest of the dressing.
# Spawns 12 VillagerBody instances on a daily-routine AI, runs conversations,
# witness/intrude detection, gossip, item theft, and connects brain reactions
# back to the visible world (mood tints, sleep, headlights at night, etc.).
extends Node3D


# ----- Roster (parallel arrays — 12 entries) -----

const VILLAGER_NAMES   := [
	"Greta", "Bram",   "Astrid", "Aldric", "Nora",  "Mara",
	"Theo",  "Jude",   "Lila",   "Owen",   "Pia",   "Cal",
]
# Stable color per villager (their shirt). Matches roster order.
const VILLAGER_COLORS  := [
	Color(0.85, 0.45, 0.45),  # Greta — warm red
	Color(0.45, 0.65, 0.85),  # Bram — sky
	Color(0.65, 0.85, 0.55),  # Astrid — pale green
	Color(0.55, 0.50, 0.45),  # Aldric — taupe
	Color(0.92, 0.78, 0.45),  # Nora — wheat
	Color(0.85, 0.55, 0.75),  # Mara — pink
	Color(0.40, 0.55, 0.60),  # Theo — slate
	Color(0.30, 0.32, 0.42),  # Jude — navy
	Color(0.78, 0.45, 0.32),  # Lila — terracotta
	Color(0.55, 0.65, 0.55),  # Owen — sage
	Color(0.95, 0.95, 0.97),  # Pia — soft white
	Color(0.65, 0.55, 0.85),  # Cal — lavender
]
# House facade colours. Suburban palette.
const HOUSE_COLORS := [
	Color(0.92, 0.88, 0.78),  # cream
	Color(0.55, 0.68, 0.72),  # blue-grey
	Color(0.86, 0.74, 0.55),  # mustard
	Color(0.65, 0.55, 0.50),  # cocoa
	Color(0.80, 0.85, 0.78),  # mint
	Color(0.78, 0.55, 0.50),  # rust
	Color(0.62, 0.70, 0.60),  # olive
	Color(0.85, 0.78, 0.70),  # sand
	Color(0.55, 0.58, 0.62),  # steel
	Color(0.75, 0.62, 0.55),  # pecan
	Color(0.70, 0.78, 0.85),  # ice
	Color(0.78, 0.70, 0.60),  # bone
]

# Map roster index → job. Three offices, two retail, two security on patrol,
# two visiting nurses, one barista, one shopkeeper, one homemaker.
const VILLAGER_JOBS := [
	"office_worker", "security",      "cashier",       "office_worker",
	"nurse",         "barista",       "office_worker", "security",
	"cashier",       "homemaker",     "nurse",         "shopkeeper",
]

# ----- World layout -----

const STREET_X_MIN  := -50.0
const STREET_X_MAX  :=  50.0
const STREET_HALF_W :=   3.5      # asphalt extends ±this in z from centre line
const SIDEWALK_W    :=   2.0      # concrete strip on each side
const HOUSE_ROW_Z_N :=  14.0      # north row of houses sits at this z
const HOUSE_ROW_Z_S := -14.0      # south row
const HOUSE_X_SLOTS := [-30.0, -18.0, -6.0, 6.0, 18.0, 30.0]
const PARK_POS      := Vector3(0, 0, 24.0)
const CAFE_POS      := Vector3(-40.0, 0, 12.0)
const SHOP_POS      := Vector3(40.0,  0, 12.0)
const OFFICE_POS    := Vector3(0, 0, -24.0)

const WITNESS_RADIUS     := 18.0
const DAY_LENGTH_SECONDS := 360.0

const PLAYER_SPAWN := Vector3(0.0, 1.0, 7.0)

# Conversation params (unchanged)
const CONV_PROXIMITY     := 2.5
const CONV_BREAK         := 4.0
const CONV_MIN_AGE_MS    := 4000
const CONV_MAX_AGE_MS    := 35000
const CONV_SHARE_PROB    := 0.18
const CONV_SHARE_MIN_W   := 3.5
const CONV_NEAR_PLAYER   := 5.5

const INTRUDE_COOLDOWN_MS := 25000


# ----- State -----

var player: PlayerBody
var villagers: Dictionary = {}
var sun: DirectionalLight3D
var environment: Environment

# UI
var ui_prompt: Label
var ui_log: Label
var ui_status: Label
var ui_crosshair: Label
var ui_player_stats: Label
var ui_clock: Label
var ui_inspector: PanelContainer
var ui_inspector_text: RichTextLabel
var ui_inspector_open: bool = false
var ui_inspector_target: String = ""
var ui_network: NetworkMap
var ui_restart_dialog: PanelContainer
var ui_help_overlay: PanelContainer
var ui_pause_banner: Label
var restart_dialog_open: bool = false
var help_open: bool = false
var paused: bool = false
var time_scale: float = 1.0
# Top-down 2D-style camera mode (V toggles).
var top_down: bool = false
var top_down_camera: Camera3D
const TOP_DOWN_HEIGHT := 18.0
const TOP_DOWN_ORTHO_SIZE := 24.0

# Atmosphere
var grass_tufts: Array = []
var tree_foliage_nodes: Array = []
var star_dome: Node3D
var nav_region: NavigationRegion3D
var house_lamps: Array = []        # OmniLight3D inside each house (kitchen ceiling)
var streetlamps: Array = []        # OmniLight3D mounted on streetlight poles
var streetlamp_panels: Array = []  # MeshInstance3D — emissive lamp head, glows at night
var window_mats: Array = []        # StandardMaterial3D — house window panes

# Vehicles
var vehicles: Array = []           # Array[Vehicle]

# Day cycle
var day_count: int = 1
var prev_time_of_day: float = 0.30

var event_log: Array = []
var time_of_day: float = 0.30
var save_at: float = 0.0
var stats_save_pending: bool = false

# Houses (parallel arrays)
var house_nodes: Array = []        # Array[Node3D]
var house_owners: Array = []       # parallel — name of the owning villager
var sleep_positions: Array = []    # parallel — interior bed point

# Workplace anchors (resolved during _build_workplaces, used by _assign_jobs).
var cafe_node: Node3D
var shop_node: Node3D
var office_node: Node3D
var cafe_anchor: Vector3 = Vector3.INF
var shop_anchor: Vector3 = Vector3.INF
var office_anchors: Array = []    # one per office_worker so they don't pile up

# Items
var items: Array = []

# Conversations: Array of {a, b, started_ms, last_share_check_ms, shared}
var conversations: Array = []

# Intrude debounce: name -> last-fired-ms
var last_intrude_at: Dictionary = {}


# ----- Lifecycle -----

func _ready() -> void:
	randomize()
	# Print the on-disk path to the models folder once on startup so users who
	# want to drop in custom GLBs can find it without digging through docs.
	print("[Echo] custom models folder: %s" % ModelLoader.absolute_models_path())
	_build_world()
	_build_houses()
	_build_workplaces()
	_build_park()
	_build_streetlights()
	_build_decoration()
	_build_villagers()
	_build_items()
	_build_vehicles()
	_assign_commute_cars()
	_build_player()
	_build_ui()
	_bake_navigation()
	Sim.event_dispatched.connect(_on_event_dispatched)
	Sim.gossip_propagated.connect(_on_gossip_propagated)
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		Sim.save_to_disk()


# ----- World: ground, street, sidewalks -----

func _build_world() -> void:
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.40, 0.55, 0.78)
	sky_mat.sky_horizon_color = Color(0.78, 0.78, 0.72)
	sky_mat.ground_horizon_color = Color(0.55, 0.50, 0.40)
	sky_mat.ground_bottom_color = Color(0.30, 0.28, 0.22)
	var sky := Sky.new()
	sky.sky_material = sky_mat
	environment = Environment.new()
	environment.background_mode = Environment.BG_SKY
	environment.sky = sky
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	environment.ssao_enabled = true
	var we := WorldEnvironment.new()
	we.environment = environment
	add_child(we)

	sun = DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, -30, 0)
	sun.light_energy = 1.1
	sun.shadow_enabled = true
	add_child(sun)

	# Grass ground beneath everything. Big — town extends to ±50 on x.
	var ground := StaticBody3D.new()
	var gm := MeshInstance3D.new()
	var gbm := BoxMesh.new()
	gbm.size = Vector3(140, 0.4, 90)
	gm.mesh = gbm
	var gmat := StandardMaterial3D.new()
	gmat.albedo_color = Color(0.36, 0.50, 0.28)
	gmat.roughness = 1.0
	gm.material_override = gmat
	var gcs := CollisionShape3D.new()
	var gbs := BoxShape3D.new()
	gbs.size = Vector3(140, 0.4, 90)
	gcs.shape = gbs
	ground.add_child(gcs)
	ground.add_child(gm)
	ground.position.y = -0.2
	add_child(ground)

	# Asphalt main street, centred on z=0.
	var street := MeshInstance3D.new()
	var sbm := BoxMesh.new()
	sbm.size = Vector3(STREET_X_MAX - STREET_X_MIN, 0.04, STREET_HALF_W * 2.0)
	street.mesh = sbm
	var asphalt := StandardMaterial3D.new()
	asphalt.albedo_color = Color(0.16, 0.16, 0.17)
	asphalt.roughness = 0.95
	street.material_override = asphalt
	street.position = Vector3((STREET_X_MIN + STREET_X_MAX) * 0.5, 0.02, 0.0)
	add_child(street)

	# Yellow centre line — dashed.
	var line_mat := StandardMaterial3D.new()
	line_mat.albedo_color = Color(0.95, 0.85, 0.30)
	line_mat.roughness = 1.0
	var dash_len := 2.0
	var gap_len := 1.5
	var x := STREET_X_MIN
	while x < STREET_X_MAX:
		var dash := MeshInstance3D.new()
		var dbm := BoxMesh.new()
		dbm.size = Vector3(dash_len, 0.02, 0.18)
		dash.mesh = dbm
		dash.material_override = line_mat
		dash.position = Vector3(x + dash_len * 0.5, 0.045, 0.0)
		add_child(dash)
		x += dash_len + gap_len

	# White edge lines.
	var edge_mat := StandardMaterial3D.new()
	edge_mat.albedo_color = Color(0.92, 0.92, 0.90)
	edge_mat.roughness = 1.0
	for sz in [-1, 1]:
		var edge := MeshInstance3D.new()
		var ebm := BoxMesh.new()
		ebm.size = Vector3(STREET_X_MAX - STREET_X_MIN, 0.02, 0.14)
		edge.mesh = ebm
		edge.material_override = edge_mat
		edge.position = Vector3((STREET_X_MIN + STREET_X_MAX) * 0.5, 0.045,
			float(sz) * (STREET_HALF_W - 0.10))
		add_child(edge)

	# Concrete sidewalks on each side.
	var concrete := StandardMaterial3D.new()
	concrete.albedo_color = Color(0.74, 0.72, 0.68)
	concrete.roughness = 1.0
	for sz in [-1, 1]:
		var sw := MeshInstance3D.new()
		var swbm := BoxMesh.new()
		swbm.size = Vector3(STREET_X_MAX - STREET_X_MIN, 0.06, SIDEWALK_W)
		sw.mesh = swbm
		sw.material_override = concrete
		sw.position = Vector3((STREET_X_MIN + STREET_X_MAX) * 0.5, 0.05,
			float(sz) * (STREET_HALF_W + SIDEWALK_W * 0.5))
		add_child(sw)
		# Faint expansion-joint lines every 3m.
		var seam_x := STREET_X_MIN
		while seam_x < STREET_X_MAX:
			var seam := MeshInstance3D.new()
			var sebm := BoxMesh.new()
			sebm.size = Vector3(0.04, 0.02, SIDEWALK_W)
			seam.mesh = sebm
			var seam_mat := StandardMaterial3D.new()
			seam_mat.albedo_color = Color(0.55, 0.54, 0.52)
			seam_mat.roughness = 1.0
			seam.material_override = seam_mat
			seam.position = Vector3(seam_x, 0.085,
				float(sz) * (STREET_HALF_W + SIDEWALK_W * 0.5))
			add_child(seam)
			seam_x += 3.0

	# Crosswalk stripes at each intersection point (in front of houses' driveways).
	var stripe_mat := StandardMaterial3D.new()
	stripe_mat.albedo_color = Color(0.95, 0.93, 0.88)
	stripe_mat.roughness = 1.0
	for cx in HOUSE_X_SLOTS:
		for k in 6:
			var stripe := MeshInstance3D.new()
			var stbm := BoxMesh.new()
			stbm.size = Vector3(0.50, 0.02, 0.55)
			stripe.mesh = stbm
			stripe.material_override = stripe_mat
			var sz := -STREET_HALF_W + 0.45 + k * (STREET_HALF_W * 2.0 - 0.9) / 5.0
			stripe.position = Vector3(cx, 0.045, sz)
			add_child(stripe)

	# Driveways from each house lot to the sidewalk.
	for i in 6:
		_make_driveway(HOUSE_X_SLOTS[i], HOUSE_ROW_Z_N, true)
		_make_driveway(HOUSE_X_SLOTS[i], HOUSE_ROW_Z_S, false)


func _make_driveway(lot_x: float, lot_z: float, north_side: bool) -> void:
	var dw := MeshInstance3D.new()
	var dbm := BoxMesh.new()
	# Drive runs from lot center to sidewalk edge.
	var sidewalk_z: float = (STREET_HALF_W + SIDEWALK_W * 0.5) * (1.0 if north_side else -1.0)
	var driveway_len: float = absf(lot_z - sidewalk_z) - 1.0
	dbm.size = Vector3(2.4, 0.05, driveway_len)
	dw.mesh = dbm
	var dmat := StandardMaterial3D.new()
	dmat.albedo_color = Color(0.65, 0.62, 0.58)
	dmat.roughness = 1.0
	dw.material_override = dmat
	dw.position = Vector3(lot_x, 0.04, (lot_z + sidewalk_z) * 0.5)
	add_child(dw)


# ----- Houses with rooms -----

func _build_houses() -> void:
	for i in 12:
		var slot_idx: int = i % 6
		var north: bool = i < 6
		var x: float = HOUSE_X_SLOTS[slot_idx]
		var z: float = HOUSE_ROW_Z_N if north else HOUSE_ROW_Z_S
		_build_house(i, Vector3(x, 0.0, z), north)


# Builds one suburban-style house. Rooms: kitchen (front-left), living (front-
# right with couch + tv), bedroom (back-left), bathroom (back-right). Hallway
# down the middle so the navmesh has a clear strip from doorway to every room.
func _build_house(i: int, world_pos: Vector3, faces_south: bool) -> void:
	var house := Node3D.new()
	add_child(house)
	house.global_position = world_pos
	# Local -Z faces toward the street. North-row houses face south (-z); south-row faces north (+z).
	var look_target := Vector3(world_pos.x, world_pos.y, 0.0 if faces_south else 0.0)
	if faces_south:
		look_target.z = world_pos.z - 1.0   # face the street (south of them)
	else:
		look_target.z = world_pos.z + 1.0   # face the street (north of them)
	house.look_at(look_target, Vector3.UP)

	# Allow a full mesh override.
	if ModelLoader.attach_house_model(house, i):
		# When using imported geometry, still expose room meta points so the AI
		# has fixed targets. Best-effort defaults below.
		house.set_meta("door_pos", _world(house, Vector3(0, 0, -4.0)))
		house.set_meta("fridge_pos", _world(house, Vector3(-1.5, 0, -1.0)))
		house.set_meta("sink_pos",   _world(house, Vector3(-1.5, 0,  0.5)))
		house.set_meta("couch_pos",  _world(house, Vector3( 1.5, 0,  0.0)))
		house.set_meta("shower_pos", _world(house, Vector3( 1.5, 0,  2.0)))
		var sleep_w: Vector3 = _world(house, Vector3(-1.5, 0,  2.0))
		sleep_positions.append(sleep_w)
		house_nodes.append(house)
		house_owners.append(VILLAGER_NAMES[i])
		return

	var c: Color = HOUSE_COLORS[i]
	var thick := 0.20
	var wid := 7.0          # wider than the medieval houses → 4 rooms fit
	var dep := 6.0
	var ht := 2.7
	var door_w := 2.0

	var make_wall := func(local_pos: Vector3, size: Vector3, col: Color) -> void:
		var sb := StaticBody3D.new()
		var m := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = size
		m.mesh = bm
		var mat := StandardMaterial3D.new()
		mat.albedo_color = col
		mat.roughness = 0.85
		m.material_override = mat
		var cs := CollisionShape3D.new()
		var bs := BoxShape3D.new()
		bs.size = size
		cs.shape = bs
		sb.add_child(cs)
		sb.add_child(m)
		sb.position = local_pos + Vector3(0, ht / 2.0, 0)
		house.add_child(sb)

	# Outer walls (back, both sides, split front with doorway).
	make_wall.call(Vector3(0, 0, dep / 2.0), Vector3(wid, ht, thick), c)
	make_wall.call(Vector3(-wid / 2.0, 0, 0), Vector3(thick, ht, dep), c)
	make_wall.call(Vector3(+wid / 2.0, 0, 0), Vector3(thick, ht, dep), c)
	var fpw: float = (wid - door_w) / 2.0
	var foff: float = wid / 2.0 - fpw / 2.0
	make_wall.call(Vector3(-foff, 0, -dep / 2.0), Vector3(fpw, ht, thick), c)
	make_wall.call(Vector3(+foff, 0, -dep / 2.0), Vector3(fpw, ht, thick), c)

	# Interior partition: divides front vs back rooms (wall at z=0, with a 2.4m
	# hallway opening in the middle so the navmesh has a clear strip front-back).
	var hall_w := 2.4
	var part_w: float = (wid - hall_w) / 2.0
	var part_off: float = wid / 2.0 - part_w / 2.0
	make_wall.call(Vector3(-part_off, 0, 0), Vector3(part_w, ht, thick), c.darkened(0.05))
	make_wall.call(Vector3(+part_off, 0, 0), Vector3(part_w, ht, thick), c.darkened(0.05))

	# Roof — flat low-pitch.
	var roof := StaticBody3D.new()
	var rm := MeshInstance3D.new()
	var rbm := BoxMesh.new()
	rbm.size = Vector3(wid + 0.5, 0.20, dep + 0.5)
	rm.mesh = rbm
	var rmat := StandardMaterial3D.new()
	rmat.albedo_color = Color(0.20, 0.20, 0.22)
	rmat.roughness = 1.0
	rm.material_override = rmat
	var rcs := CollisionShape3D.new()
	var rbs := BoxShape3D.new()
	rbs.size = Vector3(wid + 0.5, 0.20, dep + 0.5)
	rcs.shape = rbs
	roof.add_child(rcs)
	roof.add_child(rm)
	roof.position = Vector3(0, ht + 0.10, 0)
	house.add_child(roof)

	# Doorframe + door.
	var dframe_mat := StandardMaterial3D.new()
	dframe_mat.albedo_color = Color(0.20, 0.18, 0.16)
	dframe_mat.roughness = 1.0
	var make_frame := func(local_pos: Vector3, size: Vector3) -> void:
		var fr := MeshInstance3D.new()
		var fbm := BoxMesh.new()
		fbm.size = size
		fr.mesh = fbm
		fr.material_override = dframe_mat
		fr.position = local_pos
		house.add_child(fr)
	make_frame.call(Vector3(0, 2.25, -dep / 2.0 - 0.01), Vector3(door_w + 0.4, 0.18, 0.18))
	make_frame.call(Vector3(-door_w / 2.0 - 0.09, 1.12, -dep / 2.0 - 0.01), Vector3(0.18, 2.25, 0.18))
	make_frame.call(Vector3(+door_w / 2.0 + 0.09, 1.12, -dep / 2.0 - 0.01), Vector3(0.18, 2.25, 0.18))
	var door_hinge := Node3D.new()
	door_hinge.position = Vector3(-door_w / 2.0 + 0.02, 0, -dep / 2.0 - 0.04)
	house.add_child(door_hinge)
	var door := MeshInstance3D.new()
	var ddm := BoxMesh.new()
	ddm.size = Vector3(door_w - 0.08, 2.05, 0.06)
	door.mesh = ddm
	var ddmat := StandardMaterial3D.new()
	ddmat.albedo_color = c.darkened(0.40)
	ddmat.roughness = 0.90
	door.material_override = ddmat
	door.position = Vector3((door_w - 0.08) / 2.0, 1.025, 0)
	door_hinge.add_child(door)
	# Brass house number on the door.
	var num := Label3D.new()
	num.text = "%d" % (i + 1)
	num.position = Vector3((door_w - 0.08) / 2.0, 1.65, 0.06)
	num.font_size = 28
	num.outline_size = 4
	num.modulate = Color(0.95, 0.85, 0.45)
	num.no_depth_test = true
	num.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	door_hinge.add_child(num)
	house.set_meta("door_hinge", door_hinge)

	# Windows on each visible facade — emissive panels lit at night.
	var windows: Array = []
	var make_window := func(local_pos: Vector3, size: Vector3) -> void:
		var win := MeshInstance3D.new()
		var wbm := BoxMesh.new()
		wbm.size = size
		win.mesh = wbm
		var wmat := StandardMaterial3D.new()
		wmat.albedo_color = Color(0.35, 0.45, 0.62)
		wmat.metallic = 0.5
		wmat.roughness = 0.30
		wmat.emission_enabled = true
		wmat.emission = Color(1.0, 0.92, 0.62)
		wmat.emission_energy_multiplier = 0.0
		win.material_override = wmat
		win.position = local_pos
		house.add_child(win)
		windows.append(win)
		window_mats.append(wmat)
	# Two front windows flanking the door.
	make_window.call(Vector3(-2.4, 1.45, -dep / 2.0 - 0.005), Vector3(1.10, 0.80, 0.04))
	make_window.call(Vector3( 2.4, 1.45, -dep / 2.0 - 0.005), Vector3(1.10, 0.80, 0.04))
	# Two back windows.
	make_window.call(Vector3(-1.7, 1.55, dep / 2.0 + 0.005), Vector3(0.90, 0.70, 0.04))
	make_window.call(Vector3( 1.7, 1.55, dep / 2.0 + 0.005), Vector3(0.90, 0.70, 0.04))
	house.set_meta("windows", windows)

	# Mailbox out on the curb.
	var mb := MeshInstance3D.new()
	var mbm := BoxMesh.new()
	mbm.size = Vector3(0.20, 0.30, 0.40)
	mb.mesh = mbm
	var mbmat := StandardMaterial3D.new()
	mbmat.albedo_color = Color(0.75, 0.20, 0.20)
	mbmat.roughness = 0.6
	mb.material_override = mbmat
	mb.position = Vector3(door_w / 2.0 + 1.4, 1.05, -dep / 2.0 - 1.4)
	house.add_child(mb)
	var mb_post := MeshInstance3D.new()
	var mpbm := BoxMesh.new()
	mpbm.size = Vector3(0.06, 1.05, 0.06)
	mb_post.mesh = mpbm
	var mp_mat := StandardMaterial3D.new()
	mp_mat.albedo_color = Color(0.30, 0.20, 0.14)
	mp_mat.roughness = 1.0
	mb_post.material_override = mp_mat
	mb_post.position = Vector3(door_w / 2.0 + 1.4, 0.50, -dep / 2.0 - 1.4)
	house.add_child(mb_post)

	# ----- Interior: kitchen (front-left) -----
	# Counter along the front-left wall.
	var counter_mat := StandardMaterial3D.new()
	counter_mat.albedo_color = Color(0.78, 0.74, 0.68)
	counter_mat.roughness = 0.6
	var counter := MeshInstance3D.new()
	var counter_bm := BoxMesh.new()
	counter_bm.size = Vector3(0.55, 0.95, 2.4)
	counter.mesh = counter_bm
	counter.material_override = counter_mat
	counter.position = Vector3(-wid / 2.0 + 0.40, 0.475, -1.4)
	house.add_child(counter)
	# Sink — shallow stainless rectangle inset on the counter.
	var sink := StaticBody3D.new()
	var sink_mesh := MeshInstance3D.new()
	var sink_bm := BoxMesh.new()
	sink_bm.size = Vector3(0.45, 0.05, 0.55)
	sink_mesh.mesh = sink_bm
	var sink_mat := StandardMaterial3D.new()
	sink_mat.albedo_color = Color(0.78, 0.80, 0.82)
	sink_mat.metallic = 0.8
	sink_mat.roughness = 0.20
	sink_mesh.material_override = sink_mat
	sink_mesh.position = Vector3(0, 0.04, 0)
	sink.add_child(sink_mesh)
	sink.position = Vector3(-wid / 2.0 + 0.45, 0.96, -2.0)
	# A faucet behind it.
	var faucet := MeshInstance3D.new()
	var fbm := BoxMesh.new()
	fbm.size = Vector3(0.06, 0.32, 0.06)
	faucet.mesh = fbm
	faucet.material_override = sink_mat
	faucet.position = Vector3(0, 0.20, -0.20)
	sink.add_child(faucet)
	sink.set_meta("interactable_kind", "sink")
	var sink_label := Label3D.new()
	sink_label.text = "sink"
	sink_label.position = Vector3(0, 0.55, 0)
	sink_label.font_size = 14
	sink_label.outline_size = 4
	sink_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	sink.add_child(sink_label)
	house.add_child(sink)

	# Fridge — tall white box at the front corner.
	var fridge := StaticBody3D.new()
	var fr_mesh := MeshInstance3D.new()
	var fr_bm := BoxMesh.new()
	fr_bm.size = Vector3(0.65, 1.80, 0.65)
	fr_mesh.mesh = fr_bm
	var fr_mat := StandardMaterial3D.new()
	fr_mat.albedo_color = Color(0.93, 0.93, 0.92)
	fr_mat.roughness = 0.45
	fr_mesh.material_override = fr_mat
	fridge.add_child(fr_mesh)
	# Handle stripe.
	var fr_handle := MeshInstance3D.new()
	var fh_bm := BoxMesh.new()
	fh_bm.size = Vector3(0.04, 0.50, 0.05)
	fr_handle.mesh = fh_bm
	var fh_mat := StandardMaterial3D.new()
	fh_mat.albedo_color = Color(0.55, 0.55, 0.58)
	fh_mat.metallic = 0.5
	fr_handle.material_override = fh_mat
	fr_handle.position = Vector3(0.32, 0.30, 0.35)
	fridge.add_child(fr_handle)
	var fcs := CollisionShape3D.new()
	var fbs := BoxShape3D.new()
	fbs.size = Vector3(0.65, 1.80, 0.65)
	fcs.shape = fbs
	fridge.add_child(fcs)
	fridge.position = Vector3(-wid / 2.0 + 0.45, 0.90, -dep / 2.0 + 0.50)
	fridge.set_meta("interactable_kind", "fridge")
	fridge.set_meta("food_remaining", 8)
	var fr_label := Label3D.new()
	fr_label.text = "fridge"
	fr_label.position = Vector3(0, 1.05, 0)
	fr_label.font_size = 14
	fr_label.outline_size = 4
	fr_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	fridge.add_child(fr_label)
	house.add_child(fridge)

	# Kitchen ceiling lamp (off by day, on at night).
	var k_lamp := OmniLight3D.new()
	k_lamp.light_color = Color(1.0, 0.95, 0.78)
	k_lamp.light_energy = 0.0
	k_lamp.omni_range = 5.0
	k_lamp.position = Vector3(-wid / 2.0 + 1.5, 2.30, -1.3)
	house.add_child(k_lamp)
	house_lamps.append(k_lamp)

	# ----- Interior: living (front-right) -----
	# Couch facing the TV (back wall of the room).
	var couch := StaticBody3D.new()
	var couch_mesh := MeshInstance3D.new()
	var couch_bm := BoxMesh.new()
	couch_bm.size = Vector3(2.0, 0.55, 0.85)
	couch_mesh.mesh = couch_bm
	var couch_mat := StandardMaterial3D.new()
	couch_mat.albedo_color = Color(0.42, 0.46, 0.55)
	couch_mat.roughness = 1.0
	couch_mesh.material_override = couch_mat
	couch_mesh.position = Vector3(0, 0.275, 0)
	couch.add_child(couch_mesh)
	# Backrest.
	var back := MeshInstance3D.new()
	var back_bm := BoxMesh.new()
	back_bm.size = Vector3(2.0, 0.50, 0.20)
	back.mesh = back_bm
	back.material_override = couch_mat
	back.position = Vector3(0, 0.65, -0.32)
	couch.add_child(back)
	var c_cs := CollisionShape3D.new()
	var c_bs := BoxShape3D.new()
	c_bs.size = Vector3(2.0, 0.55, 0.85)
	c_cs.shape = c_bs
	c_cs.position = Vector3(0, 0.275, 0)
	couch.add_child(c_cs)
	couch.position = Vector3(wid / 2.0 - 1.4, 0.0, -dep / 2.0 + 1.0)
	couch.set_meta("interactable_kind", "couch")
	var couch_label := Label3D.new()
	couch_label.text = "couch"
	couch_label.position = Vector3(0, 1.10, 0)
	couch_label.font_size = 14
	couch_label.outline_size = 4
	couch_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	couch.add_child(couch_label)
	house.add_child(couch)

	# Coffee table in front of the couch.
	var table := MeshInstance3D.new()
	var tbm := BoxMesh.new()
	tbm.size = Vector3(1.10, 0.04, 0.55)
	table.mesh = tbm
	var twood := StandardMaterial3D.new()
	twood.albedo_color = Color(0.36, 0.24, 0.18)
	twood.roughness = 0.7
	table.material_override = twood
	table.position = Vector3(wid / 2.0 - 1.4, 0.42, -dep / 2.0 + 2.0)
	house.add_child(table)
	for tx in [-0.45, 0.45]:
		for tz in [-0.20, 0.20]:
			var leg := MeshInstance3D.new()
			var leg_bm := BoxMesh.new()
			leg_bm.size = Vector3(0.05, 0.42, 0.05)
			leg.mesh = leg_bm
			leg.material_override = twood
			leg.position = Vector3((wid / 2.0 - 1.4) + tx, 0.21, (-dep / 2.0 + 2.0) + tz)
			house.add_child(leg)

	# TV mounted on the front wall.
	var tv := MeshInstance3D.new()
	var tvbm := BoxMesh.new()
	tvbm.size = Vector3(1.30, 0.78, 0.06)
	tv.mesh = tvbm
	var tv_mat := StandardMaterial3D.new()
	tv_mat.albedo_color = Color(0.05, 0.05, 0.08)
	tv_mat.metallic = 0.3
	tv_mat.roughness = 0.20
	tv_mat.emission_enabled = true
	tv_mat.emission = Color(0.55, 0.65, 0.95)
	tv_mat.emission_energy_multiplier = 0.4
	tv.material_override = tv_mat
	tv.position = Vector3(wid / 2.0 - 1.4, 1.30, -dep / 2.0 + 0.10)
	house.add_child(tv)

	# Living room lamp.
	var l_lamp := OmniLight3D.new()
	l_lamp.light_color = Color(1.0, 0.92, 0.70)
	l_lamp.light_energy = 0.0
	l_lamp.omni_range = 5.5
	l_lamp.position = Vector3(wid / 2.0 - 1.4, 2.30, -dep / 2.0 + 1.5)
	house.add_child(l_lamp)
	house_lamps.append(l_lamp)

	# ----- Interior: bedroom (back-left) -----
	var bed := MeshInstance3D.new()
	var bed_bm := BoxMesh.new()
	bed_bm.size = Vector3(1.45, 0.36, 1.95)
	bed.mesh = bed_bm
	var bed_mat := StandardMaterial3D.new()
	bed_mat.albedo_color = Color(0.95, 0.92, 0.85)
	bed_mat.roughness = 1.0
	bed.material_override = bed_mat
	bed.position = Vector3(-wid / 2.0 + 1.10, 0.18, dep / 2.0 - 1.50)
	house.add_child(bed)
	var pillow := MeshInstance3D.new()
	var pbm := BoxMesh.new()
	pbm.size = Vector3(1.30, 0.08, 0.40)
	pillow.mesh = pbm
	var pmat := StandardMaterial3D.new()
	pmat.albedo_color = Color(0.98, 0.96, 0.92)
	pmat.roughness = 1.0
	pillow.material_override = pmat
	pillow.position = Vector3(-wid / 2.0 + 1.10, 0.42, dep / 2.0 - 0.65)
	house.add_child(pillow)
	# Dresser
	var dresser := StaticBody3D.new()
	var dr_mesh := MeshInstance3D.new()
	var drbm := BoxMesh.new()
	drbm.size = Vector3(1.0, 0.85, 0.50)
	dr_mesh.mesh = drbm
	var dr_mat := StandardMaterial3D.new()
	dr_mat.albedo_color = Color(0.40, 0.30, 0.22)
	dr_mat.roughness = 0.8
	dr_mesh.material_override = dr_mat
	dr_mesh.position.y = 0.425
	dresser.add_child(dr_mesh)
	var dr_cs := CollisionShape3D.new()
	var dr_bs := BoxShape3D.new()
	dr_bs.size = Vector3(1.0, 0.85, 0.50)
	dr_cs.shape = dr_bs
	dr_cs.position.y = 0.425
	dresser.add_child(dr_cs)
	dresser.position = Vector3(-wid / 2.0 + 0.50, 0, dep / 2.0 - 2.7)
	house.add_child(dresser)

	# ----- Interior: bathroom (back-right) -----
	# Shower stall in the corner.
	var shower := StaticBody3D.new()
	var sh_mesh := MeshInstance3D.new()
	var shbm := BoxMesh.new()
	shbm.size = Vector3(1.0, 1.95, 1.0)
	sh_mesh.mesh = shbm
	var sh_mat := StandardMaterial3D.new()
	sh_mat.albedo_color = Color(0.85, 0.92, 0.95, 0.50)
	sh_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	sh_mat.metallic = 0.4
	sh_mat.roughness = 0.10
	sh_mesh.material_override = sh_mat
	sh_mesh.position.y = 0.975
	shower.add_child(sh_mesh)
	# A frame around it.
	var sh_frame := MeshInstance3D.new()
	var shfbm := BoxMesh.new()
	shfbm.size = Vector3(1.05, 0.05, 1.05)
	sh_frame.mesh = shfbm
	var shf_mat := StandardMaterial3D.new()
	shf_mat.albedo_color = Color(0.75, 0.78, 0.80)
	shf_mat.metallic = 0.5
	shf_mat.roughness = 0.20
	sh_frame.material_override = shf_mat
	sh_frame.position.y = 1.95
	shower.add_child(sh_frame)
	shower.position = Vector3(wid / 2.0 - 0.70, 0, dep / 2.0 - 0.80)
	shower.set_meta("interactable_kind", "shower")
	var sh_label := Label3D.new()
	sh_label.text = "shower"
	sh_label.position.y = 2.30
	sh_label.font_size = 14
	sh_label.outline_size = 4
	sh_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	shower.add_child(sh_label)
	house.add_child(shower)
	# Toilet
	var toilet := MeshInstance3D.new()
	var tobm := BoxMesh.new()
	tobm.size = Vector3(0.45, 0.50, 0.65)
	toilet.mesh = tobm
	var tomat := StandardMaterial3D.new()
	tomat.albedo_color = Color(0.95, 0.95, 0.95)
	tomat.roughness = 0.4
	toilet.material_override = tomat
	toilet.position = Vector3(wid / 2.0 - 0.45, 0.25, dep / 2.0 - 2.30)
	house.add_child(toilet)

	# Anchor positions (read by villager_body.gd via meta).
	var local_door := Vector3(0, 0, -dep / 2.0 - 1.0)
	var local_fridge := Vector3(-wid / 2.0 + 0.95, 0, -dep / 2.0 + 0.55)
	var local_sink   := Vector3(-wid / 2.0 + 1.05, 0, -2.0)
	var local_couch  := Vector3(wid / 2.0 - 1.4,  0, -dep / 2.0 + 1.85)
	var local_shower := Vector3(wid / 2.0 - 0.70, 0, dep / 2.0 - 1.95)
	var local_sleep  := Vector3(-wid / 2.0 + 1.10, 0, dep / 2.0 - 1.50)

	house.set_meta("door_pos",   _world_xz(house, local_door))
	house.set_meta("fridge_pos", _world_xz(house, local_fridge))
	house.set_meta("sink_pos",   _world_xz(house, local_sink))
	house.set_meta("couch_pos",  _world_xz(house, local_couch))
	house.set_meta("shower_pos", _world_xz(house, local_shower))
	# Bookkeeping arrays
	sleep_positions.append(_world_xz(house, local_sleep))
	house_nodes.append(house)
	house_owners.append(VILLAGER_NAMES[i])


func _world(house: Node3D, local: Vector3) -> Vector3:
	return house.global_transform * local


func _world_xz(house: Node3D, local: Vector3) -> Vector3:
	# Same as _world but flatten y to ground (used for AI nav targets).
	var w: Vector3 = house.global_transform * local
	w.y = 0.0
	return w


# ----- Workplaces: café, corner shop, office -----

func _build_workplaces() -> void:
	cafe_node = _build_storefront(CAFE_POS, "Ember Café",
		Color(0.85, 0.65, 0.45), Color(0.45, 0.32, 0.22),
		Vector3(8.0, 3.0, 6.0))
	cafe_anchor = cafe_node.global_position + Vector3(0.0, 0.0, -3.5)
	cafe_anchor.y = 0.0

	shop_node = _build_storefront(SHOP_POS, "Corner Mart",
		Color(0.92, 0.92, 0.88), Color(0.32, 0.45, 0.55),
		Vector3(8.0, 3.2, 6.0))
	shop_anchor = shop_node.global_position + Vector3(0.0, 0.0, -3.5)
	shop_anchor.y = 0.0

	office_node = _build_office(OFFICE_POS)
	# Three desk anchors inside (so multiple office workers don't pile on top).
	office_anchors = [
		office_node.global_position + Vector3(-2.0, 0.0, 0.0),
		office_node.global_position + Vector3(0.0, 0.0, 0.0),
		office_node.global_position + Vector3(2.0, 0.0, 0.0),
	]


func _build_storefront(world_pos: Vector3, sign_text: String,
		facade: Color, accent: Color, size: Vector3) -> Node3D:
	var building := Node3D.new()
	add_child(building)
	building.global_position = world_pos
	# Face the street (z=0)
	building.look_at(Vector3(world_pos.x, world_pos.y, world_pos.z - 1.0), Vector3.UP)

	var w := size.x
	var h := size.y
	var d := size.z
	var thick := 0.18
	var door_w := 1.6

	var make_wall := func(pos: Vector3, sz: Vector3, col: Color) -> void:
		var sb := StaticBody3D.new()
		var m := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = sz
		m.mesh = bm
		var mat := StandardMaterial3D.new()
		mat.albedo_color = col
		mat.roughness = 0.85
		m.material_override = mat
		var cs := CollisionShape3D.new()
		var bs := BoxShape3D.new()
		bs.size = sz
		cs.shape = bs
		sb.add_child(cs)
		sb.add_child(m)
		sb.position = pos + Vector3(0, h / 2.0, 0)
		building.add_child(sb)

	# Solid back, sides, half-front (the front is mostly glass/door).
	make_wall.call(Vector3(0, 0, d / 2.0), Vector3(w, h, thick), facade)
	make_wall.call(Vector3(-w / 2.0, 0, 0), Vector3(thick, h, d), facade.darkened(0.05))
	make_wall.call(Vector3(w / 2.0, 0, 0), Vector3(thick, h, d), facade.darkened(0.05))
	# Two small front pillars flanking a wide entry.
	var fpw: float = (w - door_w - 4.0) / 2.0
	if fpw > 0.4:
		var foff: float = w / 2.0 - fpw / 2.0
		make_wall.call(Vector3(-foff, 0, -d / 2.0), Vector3(fpw, h, thick), facade)
		make_wall.call(Vector3(foff, 0, -d / 2.0), Vector3(fpw, h, thick), facade)

	# Big storefront window across the front.
	var win := MeshInstance3D.new()
	var wbm := BoxMesh.new()
	wbm.size = Vector3(4.0, h - 1.0, 0.06)
	win.mesh = wbm
	var win_mat := StandardMaterial3D.new()
	win_mat.albedo_color = Color(0.30, 0.40, 0.55, 0.55)
	win_mat.metallic = 0.6
	win_mat.roughness = 0.10
	win_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	win_mat.emission_enabled = true
	win_mat.emission = Color(1.0, 0.92, 0.62)
	win_mat.emission_energy_multiplier = 0.0
	win.material_override = win_mat
	win.position = Vector3(0.0, h * 0.55, -d / 2.0 - 0.005)
	building.add_child(win)
	window_mats.append(win_mat)

	# Roof
	var roof := MeshInstance3D.new()
	var rbm := BoxMesh.new()
	rbm.size = Vector3(w + 0.5, 0.18, d + 0.5)
	roof.mesh = rbm
	var rmat := StandardMaterial3D.new()
	rmat.albedo_color = Color(0.20, 0.20, 0.20)
	rmat.roughness = 1.0
	roof.material_override = rmat
	roof.position.y = h + 0.09
	building.add_child(roof)

	# Awning + sign
	var awn := MeshInstance3D.new()
	var awbm := BoxMesh.new()
	awbm.size = Vector3(w * 0.8, 0.12, 1.4)
	awn.mesh = awbm
	var awmat := StandardMaterial3D.new()
	awmat.albedo_color = accent
	awmat.roughness = 0.85
	awn.material_override = awmat
	awn.position = Vector3(0, h - 0.5, -d / 2.0 - 0.7)
	building.add_child(awn)
	var sign := Label3D.new()
	sign.text = sign_text
	sign.font_size = 36
	sign.outline_size = 4
	sign.modulate = Color(1.0, 0.95, 0.85)
	sign.position = Vector3(0, h + 0.20, -d / 2.0 - 0.6)
	sign.no_depth_test = true
	building.add_child(sign)

	# Floor inside (visual only).
	var floor := MeshInstance3D.new()
	var fbm := BoxMesh.new()
	fbm.size = Vector3(w - 0.4, 0.04, d - 0.4)
	floor.mesh = fbm
	var fmat := StandardMaterial3D.new()
	fmat.albedo_color = Color(0.60, 0.55, 0.50)
	fmat.roughness = 0.95
	floor.material_override = fmat
	floor.position.y = 0.02
	building.add_child(floor)

	# Counter inside (interior decoration; a static collider).
	var counter := StaticBody3D.new()
	var cm := MeshInstance3D.new()
	var cbm := BoxMesh.new()
	cbm.size = Vector3(w - 1.6, 1.0, 0.7)
	cm.mesh = cbm
	var cmat := StandardMaterial3D.new()
	cmat.albedo_color = Color(0.40, 0.32, 0.24)
	cmat.roughness = 0.8
	cm.material_override = cmat
	cm.position.y = 0.5
	counter.add_child(cm)
	var ccs := CollisionShape3D.new()
	var cbs := BoxShape3D.new()
	cbs.size = Vector3(w - 1.6, 1.0, 0.7)
	ccs.shape = cbs
	ccs.position.y = 0.5
	counter.add_child(ccs)
	counter.position = Vector3(0, 0, 0.6)
	building.add_child(counter)

	return building


func _build_office(world_pos: Vector3) -> Node3D:
	var office := Node3D.new()
	add_child(office)
	office.global_position = world_pos
	office.look_at(Vector3(world_pos.x, world_pos.y, world_pos.z + 1.0), Vector3.UP)

	var w := 12.0
	var h := 6.0
	var d := 9.0
	var thick := 0.20
	var door_w := 2.0
	var facade := Color(0.55, 0.58, 0.62)
	var glass := Color(0.30, 0.40, 0.50, 0.60)

	var make_wall := func(pos: Vector3, sz: Vector3, col: Color) -> void:
		var sb := StaticBody3D.new()
		var m := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = sz
		m.mesh = bm
		var mat := StandardMaterial3D.new()
		mat.albedo_color = col
		mat.roughness = 0.85
		m.material_override = mat
		var cs := CollisionShape3D.new()
		var bs := BoxShape3D.new()
		bs.size = sz
		cs.shape = bs
		sb.add_child(cs)
		sb.add_child(m)
		sb.position = pos + Vector3(0, h / 2.0, 0)
		office.add_child(sb)

	make_wall.call(Vector3(0, 0, d / 2.0), Vector3(w, h, thick), facade)
	make_wall.call(Vector3(-w / 2.0, 0, 0), Vector3(thick, h, d), facade)
	make_wall.call(Vector3(w / 2.0, 0, 0), Vector3(thick, h, d), facade)
	var fpw: float = (w - door_w) / 2.0
	var foff: float = w / 2.0 - fpw / 2.0
	make_wall.call(Vector3(-foff, 0, -d / 2.0), Vector3(fpw, h, thick), facade)
	make_wall.call(Vector3(foff, 0, -d / 2.0), Vector3(fpw, h, thick), facade)

	# Two floors of glass strip on each side (visual only — the office is a
	# closed shell, you can't enter it without aimed verb action).
	for sx in [-1.0, 1.0]:
		for level in 2:
			var pane := MeshInstance3D.new()
			var pbm := BoxMesh.new()
			pbm.size = Vector3(0.04, 0.95, d - 1.6)
			pane.mesh = pbm
			var p_mat := StandardMaterial3D.new()
			p_mat.albedo_color = glass
			p_mat.metallic = 0.7
			p_mat.roughness = 0.08
			p_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			p_mat.emission_enabled = true
			p_mat.emission = Color(1.0, 0.95, 0.78)
			p_mat.emission_energy_multiplier = 0.0
			pane.material_override = p_mat
			pane.position = Vector3(sx * (w / 2.0 + 0.005), 1.7 + level * 1.8, 0)
			office.add_child(pane)
			window_mats.append(p_mat)

	# Roof
	var roof := MeshInstance3D.new()
	var rbm := BoxMesh.new()
	rbm.size = Vector3(w + 0.4, 0.20, d + 0.4)
	roof.mesh = rbm
	var rmat := StandardMaterial3D.new()
	rmat.albedo_color = Color(0.20, 0.20, 0.22)
	roof.material_override = rmat
	roof.position.y = h + 0.10
	office.add_child(roof)

	# Sign
	var sign := Label3D.new()
	sign.text = "Echo Office"
	sign.font_size = 42
	sign.outline_size = 4
	sign.modulate = Color(0.95, 0.92, 0.78)
	sign.position = Vector3(0, h + 0.30, -d / 2.0 - 0.05)
	sign.no_depth_test = true
	office.add_child(sign)

	# Sidewalk slab in front for nav.
	var ent := MeshInstance3D.new()
	var ebm := BoxMesh.new()
	ebm.size = Vector3(6.0, 0.04, 2.0)
	ent.mesh = ebm
	var emat := StandardMaterial3D.new()
	emat.albedo_color = Color(0.74, 0.72, 0.68)
	emat.roughness = 1.0
	ent.material_override = emat
	ent.position = Vector3(0, 0.04, -d / 2.0 - 1.0)
	office.add_child(ent)

	return office


# ----- Park (with benches + shrubs) -----

func _build_park() -> void:
	var park := Node3D.new()
	add_child(park)
	park.global_position = PARK_POS

	# Grass plot (slightly greener than the surrounding ground).
	var grass := MeshInstance3D.new()
	var gbm := BoxMesh.new()
	gbm.size = Vector3(20.0, 0.05, 14.0)
	grass.mesh = gbm
	var gmat := StandardMaterial3D.new()
	gmat.albedo_color = Color(0.30, 0.55, 0.28)
	gmat.roughness = 1.0
	grass.material_override = gmat
	grass.position.y = 0.025
	park.add_child(grass)

	# Park path crossing (concrete X).
	var path_mat := StandardMaterial3D.new()
	path_mat.albedo_color = Color(0.74, 0.72, 0.68)
	path_mat.roughness = 1.0
	for sz in [Vector3(20.0, 0.04, 1.4), Vector3(1.4, 0.04, 14.0)]:
		var path := MeshInstance3D.new()
		var pbm := BoxMesh.new()
		pbm.size = sz
		path.mesh = pbm
		path.material_override = path_mat
		path.position.y = 0.06
		park.add_child(path)

	# Three trees inside the park.
	for k in 3:
		var tx: float = lerp(-7.0, 7.0, (k + 0.5) / 3.0)
		_make_tree(PARK_POS + Vector3(tx, 0, 4.0), false)

	# A few benches on the path edge.
	for sx in [-5.0, 5.0]:
		_make_bench(PARK_POS + Vector3(sx, 0, 0), sx > 0)

	# A central planter.
	var planter := MeshInstance3D.new()
	var pbm := BoxMesh.new()
	pbm.size = Vector3(2.0, 0.40, 2.0)
	planter.mesh = pbm
	var pmat := StandardMaterial3D.new()
	pmat.albedo_color = Color(0.45, 0.32, 0.24)
	pmat.roughness = 1.0
	planter.material_override = pmat
	planter.position = PARK_POS + Vector3(0, 0.20, 0)
	add_child(planter)


func _make_bench(world_pos: Vector3, mirror: bool) -> void:
	var bench := Node3D.new()
	add_child(bench)
	bench.global_position = world_pos
	if mirror:
		bench.rotation.y = PI
	var seat := MeshInstance3D.new()
	var sbm := BoxMesh.new()
	sbm.size = Vector3(0.45, 0.05, 1.40)
	seat.mesh = sbm
	var smat := StandardMaterial3D.new()
	smat.albedo_color = Color(0.42, 0.30, 0.22)
	smat.roughness = 1.0
	seat.material_override = smat
	seat.position.y = 0.45
	bench.add_child(seat)
	var back := MeshInstance3D.new()
	var bbm := BoxMesh.new()
	bbm.size = Vector3(0.05, 0.50, 1.40)
	back.mesh = bbm
	back.material_override = smat
	back.position = Vector3(-0.20, 0.70, 0)
	bench.add_child(back)
	for sz in [-0.55, 0.55]:
		var leg := MeshInstance3D.new()
		var lbm := BoxMesh.new()
		lbm.size = Vector3(0.05, 0.45, 0.10)
		leg.mesh = lbm
		var lmat := StandardMaterial3D.new()
		lmat.albedo_color = Color(0.18, 0.18, 0.20)
		lmat.metallic = 0.5
		leg.material_override = lmat
		leg.position = Vector3(0, 0.225, sz)
		bench.add_child(leg)


# ----- Streetlights -----

func _build_streetlights() -> void:
	# One every 12m along each sidewalk.
	var x := STREET_X_MIN
	while x <= STREET_X_MAX:
		_make_streetlight(Vector3(x, 0, STREET_HALF_W + SIDEWALK_W - 0.30))
		_make_streetlight(Vector3(x, 0, -(STREET_HALF_W + SIDEWALK_W - 0.30)))
		x += 12.0


func _make_streetlight(world_pos: Vector3) -> void:
	var pole_anchor := Node3D.new()
	add_child(pole_anchor)
	pole_anchor.global_position = world_pos

	if ModelLoader.attach_simple(pole_anchor, "streetlight"):
		# Caller still needs a light source we can drive at night.
		var sl := OmniLight3D.new()
		sl.light_color = Color(1.0, 0.85, 0.55)
		sl.light_energy = 0.0
		sl.omni_range = 9.0
		sl.position.y = 4.5
		pole_anchor.add_child(sl)
		streetlamps.append(sl)
		return

	var pole := MeshInstance3D.new()
	var pbm := BoxMesh.new()
	pbm.size = Vector3(0.10, 4.5, 0.10)
	pole.mesh = pbm
	var pmat := StandardMaterial3D.new()
	pmat.albedo_color = Color(0.18, 0.18, 0.20)
	pmat.metallic = 0.4
	pmat.roughness = 0.4
	pole.material_override = pmat
	pole.position.y = 2.25
	pole_anchor.add_child(pole)
	# Arm reaching toward the road.
	var arm := MeshInstance3D.new()
	var abm := BoxMesh.new()
	abm.size = Vector3(0.10, 0.10, 1.40)
	arm.mesh = abm
	arm.material_override = pmat
	# Direction: positive z if north sidewalk (face -z toward road), or -z otherwise.
	var face_dir: float = -1.0 if world_pos.z > 0 else 1.0
	arm.position = Vector3(0, 4.40, face_dir * 0.70)
	pole_anchor.add_child(arm)
	# Lamp head.
	var head := MeshInstance3D.new()
	var hbm := BoxMesh.new()
	hbm.size = Vector3(0.40, 0.12, 0.40)
	head.mesh = hbm
	var hmat := StandardMaterial3D.new()
	hmat.albedo_color = Color(0.10, 0.10, 0.10)
	hmat.emission_enabled = true
	hmat.emission = Color(1.0, 0.85, 0.50)
	hmat.emission_energy_multiplier = 0.0
	head.material_override = hmat
	head.position = Vector3(0, 4.32, face_dir * 1.40)
	pole_anchor.add_child(head)
	streetlamp_panels.append(head)
	# Light source itself.
	var sl := OmniLight3D.new()
	sl.light_color = Color(1.0, 0.85, 0.55)
	sl.light_energy = 0.0
	sl.omni_range = 9.0
	sl.position = Vector3(0, 4.30, face_dir * 1.40)
	pole_anchor.add_child(sl)
	streetlamps.append(sl)


# ----- Vehicles -----

func _build_vehicles() -> void:
	# Two commuter cars — owned by Aldric (north side, house 3) and Theo
	# (south side, house 6). They sit parked at their owner's curb, are
	# driven to work when the owner walks up at work_start, and ferry the
	# owner home in the evening. Wired in _assign_commute_cars() once
	# villagers exist.
	var aldric_car := Vehicle.new()
	add_child(aldric_car)
	aldric_car.setup(Color(0.22, 0.45, 0.65), true)
	aldric_car.global_position = Vector3(8.0, 0.0, STREET_HALF_W + 1.4)
	aldric_car.rotation.y = -PI / 2.0   # parallel to street, nose west
	aldric_car.set_meta("commuter", "Aldric")
	vehicles.append(aldric_car)

	var theo_car := Vehicle.new()
	add_child(theo_car)
	theo_car.setup(Color(0.85, 0.65, 0.30), true)
	theo_car.global_position = Vector3(-28.0, 0.0, -(STREET_HALF_W + 1.4))
	theo_car.rotation.y = PI / 2.0       # parallel to street, nose east
	theo_car.set_meta("commuter", "Theo")
	vehicles.append(theo_car)

	# Four background parked cars between houses (purely visual).
	var parked_x := [-22.0, -12.0, 14.0, 24.0]
	var parked_colors := [
		Color(0.45, 0.55, 0.50),
		Color(0.78, 0.78, 0.80),
		Color(0.62, 0.42, 0.35),
		Color(0.30, 0.32, 0.40),
	]
	for i in 4:
		var c := Vehicle.new()
		add_child(c)
		c.setup(parked_colors[i], true)
		var north_side: bool = i % 2 == 0
		var z: float = (STREET_HALF_W + 1.4) * (1.0 if north_side else -1.0)
		c.global_position = Vector3(parked_x[i], 0.0, z)
		c.rotation.y = (-PI / 2.0 if north_side else PI / 2.0)
		vehicles.append(c)


# Wire each commute car to its owning villager. Called from _ready after
# vehicles + villagers both exist. Pickup is the parked spot (where the car
# sits while at home). Work-drop is the south-curb spot where the car will
# park near the office.
func _assign_commute_cars() -> void:
	for veh in vehicles:
		if not veh.has_meta("commuter"):
			continue
		var owner_name: String = veh.get_meta("commuter")
		var villager: VillagerBody = villagers.get(owner_name, null)
		if villager == null:
			continue
		var pickup: Vector3 = veh.global_position
		# Drop-off lane on the south kerb just in front of the office. Two
		# commuters stagger by ±1.5m so the cars don't overlap there.
		var drop_x: float = -2.0 if owner_name == "Aldric" else 2.0
		var work_drop := Vector3(drop_x, 0.0, -(STREET_HALF_W + 1.4))
		villager.assign_commute_car(veh, pickup, work_drop)


# ----- Decoration: trees, grass tufts, stars -----

func _build_decoration() -> void:
	# Trees lining the back of the lots.
	for i in 6:
		_make_tree(Vector3(HOUSE_X_SLOTS[i] - 4.0, 0, HOUSE_ROW_Z_N + 6.0), false)
		_make_tree(Vector3(HOUSE_X_SLOTS[i] + 4.0, 0, HOUSE_ROW_Z_S - 6.0), false)
	# Some farther-out trees for skyline depth.
	for i in 8:
		var a: float = (i / 8.0) * TAU + randf_range(-0.05, 0.05)
		var r: float = randf_range(40.0, 50.0)
		_make_tree(Vector3(cos(a) * r, 0, sin(a) * r), false)
	# Grass and rocks (away from streets and lots).
	_scatter_grass(70)
	_build_stars()


func _make_tree(world_pos: Vector3, _placeholder: bool) -> void:
	var tree := StaticBody3D.new()
	add_child(tree)
	tree.global_position = world_pos
	if ModelLoader.attach_simple(tree, "tree"):
		var tcs := CollisionShape3D.new()
		var tcyl := CylinderShape3D.new()
		tcyl.radius = 0.30
		tcyl.height = 2.8
		tcs.shape = tcyl
		tcs.position.y = 1.4
		tree.add_child(tcs)
		return
	# Trunk
	var trunk := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.22
	cyl.bottom_radius = 0.30
	cyl.height = 2.8
	trunk.mesh = cyl
	var tmat := StandardMaterial3D.new()
	tmat.albedo_color = Color(0.32, 0.22, 0.18)
	tmat.roughness = 1.0
	trunk.material_override = tmat
	trunk.position.y = 1.4
	tree.add_child(trunk)
	var tcs := CollisionShape3D.new()
	var tcyl := CylinderShape3D.new()
	tcyl.radius = 0.30
	tcyl.height = 2.8
	tcs.shape = tcyl
	tcs.position.y = 1.4
	tree.add_child(tcs)
	# Foliage
	var foliage_root := Node3D.new()
	foliage_root.position.y = 3.2
	tree.add_child(foliage_root)
	var base_color: Color = Color(0.30, 0.55, 0.30)
	for k in 4:
		var lobe := MeshInstance3D.new()
		var sph := SphereMesh.new()
		var lr: float = randf_range(1.05, 1.55)
		sph.radius = lr
		sph.height = lr * 2.0
		lobe.mesh = sph
		var fmat := StandardMaterial3D.new()
		fmat.albedo_color = base_color.lerp(Color(0.18, 0.40, 0.22), randf_range(-0.12, 0.30))
		fmat.roughness = 1.0
		lobe.material_override = fmat
		lobe.position = Vector3(randf_range(-0.6, 0.6), randf_range(-0.3, 0.5), randf_range(-0.6, 0.6))
		foliage_root.add_child(lobe)
	tree_foliage_nodes.append(foliage_root)


func _build_stars() -> void:
	star_dome = Node3D.new()
	add_child(star_dome)
	var rng := RandomNumberGenerator.new()
	rng.seed = 0xCAFE
	for i in 90:
		var theta: float = rng.randf() * TAU
		var phi: float = acos(rng.randf_range(0.05, 0.95))
		var r: float = 90.0
		var pos := Vector3(sin(phi) * cos(theta), cos(phi), sin(phi) * sin(theta)) * r
		var star := MeshInstance3D.new()
		var sph := SphereMesh.new()
		var sr: float = rng.randf_range(0.18, 0.45)
		sph.radius = sr
		sph.height = sr * 2.0
		star.mesh = sph
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(1.0, 1.0, 1.0)
		mat.emission_enabled = true
		mat.emission = Color(1.0, 0.97, 0.90)
		mat.emission_energy_multiplier = 0.0
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		star.material_override = mat
		star.position = pos
		star_dome.add_child(star)


func _scatter_grass(count: int) -> void:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.32, 0.55, 0.22)
	mat.roughness = 1.0
	for i in count:
		var pos := _scatter_pick_pos()
		if pos == Vector3.INF:
			continue
		var tuft := Node3D.new()
		add_child(tuft)
		tuft.global_position = pos
		for k in 3:
			var blade := MeshInstance3D.new()
			var bm := BoxMesh.new()
			bm.size = Vector3(0.08, randf_range(0.10, 0.18), 0.08)
			blade.mesh = bm
			blade.material_override = mat
			blade.position = Vector3(randf_range(-0.10, 0.10), bm.size.y / 2.0, randf_range(-0.10, 0.10))
			blade.rotation.y = randf() * TAU
			tuft.add_child(blade)
		grass_tufts.append(tuft)


func _scatter_pick_pos() -> Vector3:
	for tries in 12:
		var x := randf_range(-48.0, 48.0)
		var z := randf_range(-30.0, 30.0)
		# Avoid the road and sidewalks.
		if absf(z) < STREET_HALF_W + SIDEWALK_W + 0.5:
			continue
		# Avoid being on top of a house lot (very rough check).
		var on_lot := false
		for cx in HOUSE_X_SLOTS:
			if absf(x - cx) < 4.5 and (absf(z - HOUSE_ROW_Z_N) < 4.0 or absf(z - HOUSE_ROW_Z_S) < 4.0):
				on_lot = true
				break
		if on_lot:
			continue
		return Vector3(x, 0, z)
	return Vector3.INF


# ----- Navigation bake -----

func _bake_navigation() -> void:
	nav_region = NavigationRegion3D.new()
	add_child(nav_region)
	var nm := NavigationMesh.new()
	nm.cell_size = 0.16
	nm.cell_height = 0.10
	nm.agent_radius = 0.32
	nm.agent_height = 1.7
	nm.agent_max_climb = 0.4
	nm.agent_max_slope = 45.0
	nm.geometry_parsed_geometry_type = NavigationMesh.PARSED_GEOMETRY_STATIC_COLLIDERS
	nm.geometry_collision_mask = 1
	nm.filter_baking_aabb = AABB(Vector3(-60, -2, -40), Vector3(120, 12, 80))
	nav_region.navigation_mesh = nm
	nav_region.bake_navigation_mesh(false)


# ----- Villagers + jobs -----

func _build_villagers() -> void:
	# Pull saved customization (display name + skin/hair/shirt overrides) once
	# so we avoid re-reading the file 12 times.
	var custom: Dictionary = CustomizationStore.read_all()
	for i in 12:
		var n: String = VILLAGER_NAMES[i]
		var color: Color = VILLAGER_COLORS[i]
		# Shirt color override is applied after setup so the rest of the
		# procedural geometry (limb tint, belt) still uses the original tone.
		var rec: Dictionary = custom.get(n, {})
		var body: VillagerBody = VillagerBody.new()
		body.name = n
		add_child(body)
		var door_pos: Vector3 = house_nodes[i].get_meta("door_pos")
		var sleep_pos: Vector3 = sleep_positions[i]
		body.setup(n, color, door_pos, sleep_pos)
		body.square_position = PARK_POS
		body.global_position = door_pos
		body.home_house = house_nodes[i]
		# Spawn rotation: face Main Street so south-row villagers don't appear
		# backwards on the first frame (the procedural body's default forward
		# is local -Z; without this rotation, south-row bodies face further south).
		var to_street := Vector3(door_pos.x, door_pos.y, 0.0) - door_pos
		to_street.y = 0.0
		if to_street.length() > 0.05:
			body.look_at(door_pos + to_street.normalized(), Vector3.UP)
		var others: Array = []
		for j in 12:
			if j != i:
				others.append(house_nodes[j].get_meta("door_pos"))
		body.other_homes = others
		# Apply per-villager overrides if any.
		var skin: Variant = null
		var hair: Variant = null
		var shirt: Variant = null
		var disp: String = ""
		if rec.has("skin")  and typeof(rec["skin"])  == TYPE_ARRAY: skin  = _decode_color_array(rec["skin"])
		if rec.has("hair")  and typeof(rec["hair"])  == TYPE_ARRAY: hair  = _decode_color_array(rec["hair"])
		if rec.has("shirt") and typeof(rec["shirt"]) == TYPE_ARRAY: shirt = _decode_color_array(rec["shirt"])
		if rec.has("display_name"): disp = String(rec["display_name"])
		body.apply_customization(skin, hair, shirt, disp)
		villagers[n] = body
	_assign_jobs()


func _decode_color_array(arr: Array) -> Color:
	if arr.size() < 3:
		return Color.WHITE
	return Color(float(arr[0]), float(arr[1]), float(arr[2]))


func _assign_jobs() -> void:
	# Multiple desks for office workers — pop them from the pool.
	var desks := office_anchors.duplicate()
	for i in 12:
		var n: String = VILLAGER_NAMES[i]
		var job: String = VILLAGER_JOBS[i]
		var body: VillagerBody = villagers[n]
		match job:
			"barista":
				body.set_job(job, cafe_anchor)
			"cashier", "shopkeeper":
				body.set_job(job, shop_anchor)
			"office_worker":
				if desks.size() > 0:
					body.set_job(job, desks.pop_front())
				else:
					body.set_job(job, office_anchors[0])
			"security":
				# Patrol Main Street west↔east on alternate sidewalks.
				var route: Array
				if i == 1:
					route = [
						Vector3(STREET_X_MIN + 4, 0, STREET_HALF_W + SIDEWALK_W * 0.5),
						Vector3(STREET_X_MAX - 4, 0, STREET_HALF_W + SIDEWALK_W * 0.5),
					]
				else:
					route = [
						Vector3(STREET_X_MAX - 4, 0, -(STREET_HALF_W + SIDEWALK_W * 0.5)),
						Vector3(STREET_X_MIN + 4, 0, -(STREET_HALF_W + SIDEWALK_W * 0.5)),
					]
				body.set_job_patrol(job, route)
			"nurse":
				# Falls back to anchor; _pick_work_target overrides to whoever's most upset.
				body.set_job(job, house_nodes[i].get_meta("door_pos"))
			"homemaker":
				body.set_job(job, house_nodes[i].get_meta("couch_pos"))
			_:
				body.set_job(job, house_nodes[i].get_meta("door_pos"))


# ----- Items -----

const ITEM_LABELS := [
	"locket", "phone", "wallet", "keys", "pill bottle",
	"laptop", "watch", "ring", "notebook", "scarf",
	"camera", "book",
]
const ITEM_COLORS := [
	Color(0.95, 0.85, 0.30), Color(0.20, 0.20, 0.22), Color(0.40, 0.30, 0.20),
	Color(0.85, 0.85, 0.85), Color(0.85, 0.55, 0.30), Color(0.30, 0.30, 0.34),
	Color(0.65, 0.55, 0.40), Color(0.85, 0.78, 0.40), Color(0.55, 0.45, 0.65),
	Color(0.78, 0.55, 0.50), Color(0.30, 0.30, 0.30), Color(0.65, 0.45, 0.30),
]


func _build_items() -> void:
	for i in 12:
		var n: String = VILLAGER_NAMES[i]
		var item: TakeableItem = TakeableItem.new()
		item.name = "%s_item" % n
		add_child(item)
		item.setup(n, ITEM_LABELS[i], ITEM_COLORS[i])
		var door: Vector3 = house_nodes[i].get_meta("door_pos")
		item.global_position = door + Vector3(0.0, 0.4, 0.0)
		items.append(item)


# ----- Player -----

func _build_player() -> void:
	player = PlayerBody.new()
	player.name = "Player"
	add_child(player)
	player.setup()
	player.global_position = PLAYER_SPAWN
	player.verb_fired.connect(_on_verb_fired)
	player.target_changed.connect(_on_target_changed)
	player.item_taken.connect(_on_item_taken)
	player.item_dropped.connect(_on_item_dropped)
	player.interactable_used.connect(_on_interactable_used)
	player.inspector_requested.connect(_on_inspector_requested)

	# Top-down ortho camera that follows the player from above. Created here
	# but only goes "current" when V is pressed.
	top_down_camera = Camera3D.new()
	top_down_camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	top_down_camera.size = TOP_DOWN_ORTHO_SIZE
	top_down_camera.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	top_down_camera.position = PLAYER_SPAWN + Vector3(0.0, TOP_DOWN_HEIGHT, 0.0)
	top_down_camera.current = false
	add_child(top_down_camera)


# ----- UI -----

func _build_ui() -> void:
	var canvas := CanvasLayer.new()
	canvas.name = "UI"
	add_child(canvas)

	ui_crosshair = _make_label("+", 22, Color.WHITE)
	ui_crosshair.anchor_left = 0.5
	ui_crosshair.anchor_right = 0.5
	ui_crosshair.anchor_top = 0.5
	ui_crosshair.anchor_bottom = 0.5
	ui_crosshair.offset_left = -8
	ui_crosshair.offset_right = 8
	ui_crosshair.offset_top = -14
	ui_crosshair.offset_bottom = 14
	ui_crosshair.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	canvas.add_child(ui_crosshair)

	ui_prompt = _make_label("", 18, Color.WHITE)
	ui_prompt.anchor_left = 0.0
	ui_prompt.anchor_right = 1.0
	ui_prompt.anchor_top = 0.84
	ui_prompt.anchor_bottom = 0.84
	ui_prompt.offset_top = -16
	ui_prompt.offset_bottom = 16
	ui_prompt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	canvas.add_child(ui_prompt)

	ui_log = _make_label("", 14, Color(0.85, 0.85, 0.85))
	ui_log.anchor_left = 0.0
	ui_log.anchor_right = 0.5
	ui_log.anchor_top = 1.0
	ui_log.anchor_bottom = 1.0
	ui_log.offset_left = 16
	ui_log.offset_top = -200
	ui_log.offset_right = -16
	ui_log.offset_bottom = -16
	ui_log.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	canvas.add_child(ui_log)

	ui_status = _make_label("", 13, Color.WHITE)
	ui_status.anchor_left = 1.0
	ui_status.anchor_right = 1.0
	ui_status.anchor_top = 0.0
	ui_status.anchor_bottom = 1.0
	ui_status.offset_left = -290
	ui_status.offset_top = 320
	ui_status.offset_right = -16
	ui_status.offset_bottom = -16
	canvas.add_child(ui_status)

	ui_clock = _make_label("", 14, Color.WHITE)
	ui_clock.anchor_left = 1.0
	ui_clock.anchor_right = 1.0
	ui_clock.anchor_top = 0.0
	ui_clock.anchor_bottom = 0.0
	ui_clock.offset_left = -200
	ui_clock.offset_top = 8
	ui_clock.offset_right = -16
	ui_clock.offset_bottom = 32
	ui_clock.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	canvas.add_child(ui_clock)

	ui_player_stats = _make_label("", 13, Color(0.95, 0.95, 0.85))
	ui_player_stats.anchor_left = 0.0
	ui_player_stats.anchor_right = 0.0
	ui_player_stats.anchor_top = 1.0
	ui_player_stats.anchor_bottom = 1.0
	ui_player_stats.offset_left = 16
	ui_player_stats.offset_top = -78
	ui_player_stats.offset_right = 280
	ui_player_stats.offset_bottom = -16
	ui_player_stats.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	canvas.add_child(ui_player_stats)

	var hint := _make_label(
		"WASD · Shift · Space · C crouch · LMB punch · RMB threaten · F greet · "
		+ "R gift · Y yell · E take/use · T rest · B brain inspector · I instability · "
		+ "V top-down · F1 help · F12 reset",
		11, Color(1, 1, 1, 0.65))
	hint.anchor_left = 0.0
	hint.anchor_right = 1.0
	hint.anchor_top = 0.0
	hint.anchor_bottom = 0.0
	hint.offset_top = 8
	hint.offset_bottom = 30
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	canvas.add_child(hint)

	# Brain inspector
	ui_inspector = PanelContainer.new()
	ui_inspector.anchor_left = 0.5
	ui_inspector.anchor_right = 0.5
	ui_inspector.anchor_top = 0.5
	ui_inspector.anchor_bottom = 0.5
	ui_inspector.offset_left = -270
	ui_inspector.offset_right = 270
	ui_inspector.offset_top = -310
	ui_inspector.offset_bottom = 310
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.07, 0.08, 0.10, 0.94)
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = Color(1.0, 0.85, 0.55)
	sb.content_margin_left = 18
	sb.content_margin_right = 18
	sb.content_margin_top = 14
	sb.content_margin_bottom = 14
	ui_inspector.add_theme_stylebox_override("panel", sb)
	ui_inspector_text = RichTextLabel.new()
	ui_inspector_text.bbcode_enabled = true
	ui_inspector_text.fit_content = true
	ui_inspector_text.scroll_active = true
	ui_inspector_text.add_theme_font_size_override("normal_font_size", 13)
	ui_inspector_text.add_theme_color_override("default_color", Color(0.92, 0.92, 0.92))
	ui_inspector.add_child(ui_inspector_text)
	ui_inspector.visible = false
	canvas.add_child(ui_inspector)

	# Restart dialog
	ui_restart_dialog = _make_modal_panel(Color(1.0, 0.55, 0.45), 220, 110)
	var rd_vb := VBoxContainer.new()
	rd_vb.add_theme_constant_override("separation", 12)
	var rd_title := Label.new()
	rd_title.text = "Reset the town?"
	rd_title.add_theme_font_size_override("font_size", 22)
	rd_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	rd_vb.add_child(rd_title)
	var rd_sub := Label.new()
	rd_sub.text = "All memories, suspicions, gossip and affection — and the save file —\nwill be erased. Villagers reset to their authored backstory."
	rd_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	rd_vb.add_child(rd_sub)
	var rd_hb := HBoxContainer.new()
	rd_hb.add_theme_constant_override("separation", 12)
	rd_hb.alignment = BoxContainer.ALIGNMENT_CENTER
	var rd_yes := Button.new()
	rd_yes.text = "yes — reset"
	rd_yes.pressed.connect(_do_restart)
	rd_hb.add_child(rd_yes)
	var rd_no := Button.new()
	rd_no.text = "cancel"
	rd_no.pressed.connect(_close_restart_dialog)
	rd_hb.add_child(rd_no)
	rd_vb.add_child(rd_hb)
	ui_restart_dialog.add_child(rd_vb)
	ui_restart_dialog.visible = false
	canvas.add_child(ui_restart_dialog)

	# Help overlay
	ui_help_overlay = _make_modal_panel(Color(0.55, 0.85, 1.0), 320, 280)
	var help_rt := RichTextLabel.new()
	help_rt.bbcode_enabled = true
	help_rt.fit_content = true
	help_rt.add_theme_font_size_override("normal_font_size", 14)
	help_rt.text = ("[b]Echo — controls[/b]\n\n"
		+ "[b]movement[/b]\n"
		+ "  WASD — walk     Shift — sprint     Space — jump\n"
		+ "  C / Ctrl — crouch (tap close to villager = teabag)\n"
		+ "  T — rest in place (recover fatigue)\n\n"
		+ "[b]verbs[/b]\n"
		+ "  LMB — punch     RMB — threaten\n"
		+ "  F — greet      R — gift (uses held item)     Y — yell\n"
		+ "  E — take / drop / use (sink, fridge, couch, shower)\n"
		+ "  stand still aimed at someone for 2s — stare\n\n"
		+ "[b]inspection[/b]\n"
		+ "  B — brain inspector (live wiring/memories/suspicion/affection)\n"
		+ "  top-right minimap — live network graph\n\n"
		+ "[b]simulation[/b]\n"
		+ "  I — toggle instability     P — pause\n"
		+ "  1 / 2 / 4 — time speed (sim only)\n\n"
		+ "[b]session[/b]\n"
		+ "  Esc — release mouse · click — recapture\n"
		+ "  F1 — this help     F12 — reset town     Q — quit\n")
	ui_help_overlay.add_child(help_rt)
	ui_help_overlay.visible = false
	canvas.add_child(ui_help_overlay)

	# Pause banner
	ui_pause_banner = _make_label("⏸ PAUSED  (P to resume)", 28, Color(1.0, 0.7, 0.4))
	ui_pause_banner.anchor_left = 0.5
	ui_pause_banner.anchor_right = 0.5
	ui_pause_banner.anchor_top = 0.06
	ui_pause_banner.anchor_bottom = 0.06
	ui_pause_banner.offset_left = -200
	ui_pause_banner.offset_right = 200
	ui_pause_banner.offset_top = 0
	ui_pause_banner.offset_bottom = 50
	ui_pause_banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ui_pause_banner.visible = false
	canvas.add_child(ui_pause_banner)

	# Network minimap
	ui_network = NetworkMap.new()
	ui_network.villager_names = VILLAGER_NAMES
	ui_network.villagers_dict = villagers
	ui_network.player_ref = player
	ui_network.house_nodes_ref = house_nodes
	ui_network.conversations_ref = conversations
	ui_network.anchor_left = 1.0
	ui_network.anchor_right = 1.0
	ui_network.anchor_top = 0.0
	ui_network.anchor_bottom = 0.0
	ui_network.offset_left = -260
	ui_network.offset_top = 36
	ui_network.offset_right = -16
	ui_network.offset_bottom = 290
	canvas.add_child(ui_network)


func _make_modal_panel(border_color: Color, half_width: int, half_height: int) -> PanelContainer:
	var p := PanelContainer.new()
	p.anchor_left = 0.5
	p.anchor_right = 0.5
	p.anchor_top = 0.5
	p.anchor_bottom = 0.5
	p.offset_left = -half_width
	p.offset_right = half_width
	p.offset_top = -half_height
	p.offset_bottom = half_height
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.05, 0.06, 0.09, 0.96)
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = border_color
	sb.content_margin_left = 22
	sb.content_margin_right = 22
	sb.content_margin_top = 16
	sb.content_margin_bottom = 16
	p.add_theme_stylebox_override("panel", sb)
	return p


func _make_label(text: String, font_size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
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
	# Push the current speed factor onto Sim so villager and vehicle bodies can
	# scale their actual world-space velocity (move_and_slide doesn't care about
	# delta — speed only changes if velocity itself changes).
	Sim.time_scale = time_scale
	_advance_time(sim_dt)
	player.tick(delta)
	var night := _is_night()
	for v in villagers.values():
		v.tick(sim_dt, night, player.global_position)
		var brain = Sim.find(v.villager_name)
		if brain != null:
			v.refresh_visual(brain.state)
		var recovering: bool = v.ai_state == VillagerBody.AIState.SLEEPING
		Sim.nudge_sleep_need(v.villager_name, sim_dt, recovering)
	for c in vehicles:
		c.tick(sim_dt)
	Sim.tick(sim_dt)
	_update_conversations(sim_dt)
	_check_intrude()
	_refresh_status()
	_periodic_save(delta)
	if ui_inspector_open:
		_refresh_inspector()

	# Top-down camera follows the player every frame so panning the body via
	# WASD keeps the player centred on screen.
	if top_down and player != null and top_down_camera != null:
		top_down_camera.position = player.global_position + Vector3(0.0, TOP_DOWN_HEIGHT, 0.0)

	# Animated swinging doors — open if anyone is within range of the threshold.
	for h in house_nodes:
		var hinge: Node3D = h.get_meta("door_hinge", null)
		if hinge == null:
			continue
		var hinge_world: Vector3 = hinge.global_position
		var open: bool = player.global_position.distance_to(hinge_world) < 2.4
		if not open:
			for body in villagers.values():
				if body.global_position.distance_to(hinge_world) < 2.0:
					open = true
					break
		var target_yaw: float = -PI / 2.0 if open else 0.0
		hinge.rotation.y = lerp(hinge.rotation.y, target_yaw, 5.0 * delta)

	# Wind sway, stars, etc.
	var t := Time.get_ticks_msec() / 1000.0
	for tuft in grass_tufts:
		if tuft != null:
			tuft.rotation.y = sin(t + tuft.global_position.x * 0.3) * 0.10
	for foliage in tree_foliage_nodes:
		if foliage != null:
			foliage.rotation.x = sin(t * 0.7 + foliage.global_position.x * 0.15) * 0.04
			foliage.rotation.z = cos(t * 0.5 + foliage.global_position.z * 0.15) * 0.04
	if star_dome != null:
		var night_amt: float = 1.0 - clampf(sin(time_of_day * TAU - PI / 2.0) * 0.5 + 0.5, 0.0, 1.0)
		var idx := 0
		for star in star_dome.get_children():
			var smat: StandardMaterial3D = star.material_override
			if smat != null:
				var twinkle: float = sin(t * 1.6 + idx * 0.83) * 0.35 + 0.65
				smat.emission_energy_multiplier = night_amt * twinkle * 1.4
			idx += 1


func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var key: int = event.keycode
		if ui_inspector_open and (key == KEY_B or key == KEY_ESCAPE):
			_close_inspector()
			get_viewport().set_input_as_handled()
			return
		if restart_dialog_open and (key == KEY_F12 or key == KEY_ESCAPE):
			_close_restart_dialog()
			get_viewport().set_input_as_handled()
			return
		if help_open and (key == KEY_F1 or key == KEY_ESCAPE):
			_close_help()
			get_viewport().set_input_as_handled()
			return
		if not (ui_inspector_open or restart_dialog_open or help_open):
			match key:
				KEY_F12:
					_open_restart_dialog()
					get_viewport().set_input_as_handled()
					return
				KEY_F1:
					_open_help()
					get_viewport().set_input_as_handled()
					return
				KEY_P:
					paused = not paused
					ui_pause_banner.visible = paused
					get_viewport().set_input_as_handled()
					return
				KEY_V:
					_toggle_top_down()
					get_viewport().set_input_as_handled()
					return
				KEY_1:
					time_scale = 1.0
					get_viewport().set_input_as_handled()
					return
				KEY_2:
					time_scale = 2.0
					get_viewport().set_input_as_handled()
					return
				KEY_4:
					time_scale = 4.0
					get_viewport().set_input_as_handled()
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
	var sun_pitch_deg := -90.0 + 180.0 * time_of_day
	sun.rotation_degrees = Vector3(sun_pitch_deg, -30.0, 0)
	var day_amount: float = clampf(sin(time_of_day * TAU - PI / 2.0) * 0.5 + 0.5, 0.0, 1.0)
	sun.light_energy = lerp(0.05, 1.2, day_amount)
	# House lamps inside.
	var lamp_energy: float = lerp(2.0, 0.0, day_amount)
	for lamp in house_lamps:
		lamp.light_energy = lamp_energy
	# Window emission.
	var window_emission: float = lerp(2.2, 0.0, day_amount)
	for wmat in window_mats:
		wmat.emission_energy_multiplier = window_emission
	# Streetlamps.
	var sl_energy: float = lerp(2.5, 0.0, day_amount)
	for sl in streetlamps:
		sl.light_energy = sl_energy
	for panel in streetlamp_panels:
		var pmat: StandardMaterial3D = panel.material_override
		if pmat != null:
			pmat.emission_energy_multiplier = window_emission * 1.4
	# Vehicle headlights.
	for veh in vehicles:
		veh.update_lights(1.0 - day_amount)
	# Sky tint.
	if environment != null:
		var psm: ProceduralSkyMaterial = environment.sky.sky_material
		var dawn := Color(0.95, 0.65, 0.45)
		var noon := Color(0.40, 0.55, 0.78)
		var dusk := Color(0.85, 0.40, 0.30)
		var night := Color(0.05, 0.06, 0.12)
		var sky_top: Color
		var sky_horizon: Color
		if time_of_day < 0.25:
			sky_top = night.lerp(dawn, time_of_day / 0.25)
			sky_horizon = night.lerp(dawn, time_of_day / 0.25)
		elif time_of_day < 0.5:
			sky_top = dawn.lerp(noon, (time_of_day - 0.25) / 0.25)
			sky_horizon = dawn.lerp(Color(0.78, 0.78, 0.72), (time_of_day - 0.25) / 0.25)
		elif time_of_day < 0.75:
			sky_top = noon.lerp(dusk, (time_of_day - 0.5) / 0.25)
			sky_horizon = Color(0.78, 0.78, 0.72).lerp(dusk, (time_of_day - 0.5) / 0.25)
		else:
			sky_top = dusk.lerp(night, (time_of_day - 0.75) / 0.25)
			sky_horizon = dusk.lerp(night, (time_of_day - 0.75) / 0.25)
		psm.sky_top_color = sky_top
		psm.sky_horizon_color = sky_horizon


func _is_night() -> bool:
	return time_of_day < 0.22 or time_of_day > 0.82


# ----- Verb firing (player → brain) -----

func _on_verb_fired(verb: String, target_name: String) -> void:
	if verb == "__instability__":
		_log_line("--- instability %s ---" % target_name)
		return
	if not villagers.has(target_name):
		return
	var target: VillagerBody = villagers[target_name]
	if verb == "punch":
		target.apply_punch(player.global_position, 1.0)
	elif verb == "teabag" or verb == "stare" or verb == "threaten" or verb == "yell":
		target.apply_recoil(player.global_position)

	var witnesses: Array = _scan_witnesses(target.global_position + Vector3.UP * 1.0, target_name)
	var ev := Sim.make_event(verb, "player", target_name, witnesses)
	Sim.dispatch(ev)
	stats_save_pending = true

	var color := _verb_color(verb)
	_spawn_arc(player.global_position + Vector3.UP * 1.5,
		target.global_position + Vector3.UP * 1.7,
		color, 1.4, 0.5)
	if verb == "punch":
		_spawn_dust_burst(target.global_position + Vector3.UP * 1.0)
	for wn in witnesses:
		if villagers.has(wn):
			var wb: VillagerBody = villagers[wn]
			var faded := color
			faded.a = 0.55
			_spawn_arc(target.global_position + Vector3.UP * 1.7,
				wb.global_position + Vector3.UP * 1.7,
				faded, 1.4, 0.35)


func _scan_witnesses(at_pos: Vector3, exclude_name: String) -> Array:
	var witnesses: Array = []
	var ignore: Array = [player]
	if exclude_name != "" and villagers.has(exclude_name):
		ignore.append(villagers[exclude_name])
	for n in VILLAGER_NAMES:
		if n == exclude_name:
			continue
		if not villagers.has(n):
			continue
		var v: VillagerBody = villagers[n]
		if v.is_busy():
			continue
		var d := v.global_position.distance_to(at_pos)
		if d > WITNESS_RADIUS:
			continue
		if v.has_los_to(at_pos, ignore):
			witnesses.append(n)
	return witnesses


func _on_target_changed(target_name: String) -> void:
	if target_name == "":
		ui_prompt.text = ""
	else:
		var holding := player.held_item != null
		if holding:
			ui_prompt.text = "[F]greet  [LMB]punch  [R]give your %s · %s" % [
				player.held_item.get_meta("takeable_label"), target_name]
		else:
			ui_prompt.text = "[F]greet  [LMB]punch  [R]compliment · %s" % target_name


# ----- Item events -----

func _on_item_taken(item: Node3D) -> void:
	var owner_name: String = item.get_meta("takeable_owner")
	if not villagers.has(owner_name):
		return
	var item_pos: Vector3 = item.global_position
	var witnesses: Array = []
	var owner_sees := false
	var ignore: Array = [item, player]
	for n in VILLAGER_NAMES:
		if not villagers.has(n):
			continue
		var v: VillagerBody = villagers[n]
		if v.is_busy():
			continue
		if v.global_position.distance_to(item_pos) > WITNESS_RADIUS:
			continue
		if v.has_los_to(item_pos, ignore):
			if n == owner_name:
				owner_sees = true
			else:
				witnesses.append(n)
	if owner_sees:
		Sim.dispatch(Sim.make_event("theft", "player", owner_name, witnesses))
	elif witnesses.size() > 0:
		Sim.dispatch(Sim.make_event("vandalize", "player", witnesses[0], witnesses.slice(1)))
	stats_save_pending = true


func _on_item_dropped(_item: Node3D) -> void:
	pass


func _on_interactable_used(kind: String, _node: Node3D) -> void:
	if kind == "sink":
		_log_line("• you drink from the sink")
	elif kind == "fridge":
		_log_line("• you grab something from the fridge")
	elif kind == "couch":
		_log_line("• you sit down on the couch")
	elif kind == "shower":
		_log_line("• you stand under the shower")


# ----- Brain → log -----

const SELF_EVENT_KINDS := ["eat", "drink", "sleep"]

func _on_event_dispatched(villager_name: String, event_kind: String, note: String, via: String) -> void:
	_log_line("%s ← %s [%s] %s" % [villager_name, event_kind, via, note])
	if event_kind in SELF_EVENT_KINDS:
		return
	var v: VillagerBody = villagers.get(villager_name, null)
	if v == null:
		return
	var weight: float = 0.5
	if via == "deep" and Sim.CONCEPTS.has(event_kind):
		weight = float(Sim.CONCEPTS[event_kind]["weight"])
	elif via == "ssr":
		weight = 6.0
	var brain = Sim.find(villager_name)
	if brain != null:
		weight *= 1.0 + Sim.paranoia_of(brain) * 0.5
	v.flash_memory(weight, _verb_color(event_kind))


func _on_gossip_propagated(teller: String, listener: String, subject: String) -> void:
	_log_line("• %s told %s about %s" % [teller, listener, subject])
	var t = villagers.get(teller, null)
	var l = villagers.get(listener, null)
	if t != null and l != null:
		_spawn_arc(t.global_position + Vector3.UP * 1.85,
			l.global_position + Vector3.UP * 1.85,
			Color(1.0, 0.82, 0.30), 3.0, 1.3)
		var brain_listener = Sim.find(listener)
		if brain_listener != null:
			var teller_brain = Sim.find(teller)
			if teller_brain != null:
				var traces: Array = teller_brain.history.recall_about(subject)
				var top_w: float = 0.0
				for tr in traces:
					if tr.weight > top_w:
						top_w = tr.weight
				if l != null:
					l.flash_memory(top_w * 0.5, Color(1.0, 0.82, 0.30))


func _verb_color(verb: String) -> Color:
	match verb:
		"punch", "teabag", "betray", "threaten", "yell", "vandalize":
			return Color(1.0, 0.32, 0.32)
		"gift", "compliment":
			return Color(0.45, 1.0, 0.55)
		"stare", "sneak", "intrude", "theft":
			return Color(1.0, 0.72, 0.32)
		_:
			return Color(0.72, 0.85, 1.0)


func _spawn_dust_burst(world_pos: Vector3) -> void:
	var burst := GPUParticles3D.new()
	add_child(burst)
	burst.global_position = world_pos
	burst.amount = 16
	burst.lifetime = 0.9
	burst.one_shot = true
	burst.explosiveness = 0.95
	burst.emitting = true
	var mesh := SphereMesh.new()
	mesh.radius = 0.07
	mesh.height = 0.14
	burst.draw_pass_1 = mesh
	var pmat := ParticleProcessMaterial.new()
	pmat.gravity = Vector3(0, -3.0, 0)
	pmat.direction = Vector3.UP
	pmat.spread = 80.0
	pmat.initial_velocity_min = 1.8
	pmat.initial_velocity_max = 3.6
	pmat.scale_min = 0.3
	pmat.scale_max = 0.9
	var ramp := Gradient.new()
	ramp.set_color(0, Color(0.85, 0.78, 0.65, 0.85))
	ramp.set_color(1, Color(0.60, 0.55, 0.45, 0.0))
	var rt := GradientTexture1D.new()
	rt.gradient = ramp
	pmat.color_ramp = rt
	burst.process_material = pmat
	var dmat := StandardMaterial3D.new()
	dmat.albedo_color = Color(0.80, 0.74, 0.62, 0.9)
	dmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mesh.material = dmat
	get_tree().create_timer(1.5).timeout.connect(burst.queue_free)


func _spawn_arc(from_pos: Vector3, to_pos: Vector3, color: Color, duration: float, arc_height: float) -> void:
	var arc := Node3D.new()
	add_child(arc)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.emission_enabled = true
	mat.emission = color
	mat.emission_energy_multiplier = 3.5
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.no_depth_test = true
	var segs := 14
	for i in segs:
		var t := i / float(segs - 1)
		var pos := from_pos.lerp(to_pos, t)
		pos.y += arc_height * sin(t * PI)
		var s := MeshInstance3D.new()
		var sph := SphereMesh.new()
		sph.radius = 0.06
		sph.height = 0.12
		s.mesh = sph
		s.material_override = mat
		s.position = pos
		arc.add_child(s)
	var tw := arc.create_tween()
	tw.set_parallel(true)
	tw.tween_property(mat, "albedo_color:a", 0.0, duration)
	tw.tween_property(mat, "emission_energy_multiplier", 0.0, duration)
	tw.set_parallel(false)
	tw.tween_callback(arc.queue_free)


# ----- Brain inspector -----

func _on_inspector_requested(target_name: String) -> void:
	if ui_inspector_open:
		_close_inspector()
	elif target_name != "":
		_open_inspector(target_name)


func _open_restart_dialog() -> void:
	restart_dialog_open = true
	ui_restart_dialog.visible = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _close_restart_dialog() -> void:
	restart_dialog_open = false
	ui_restart_dialog.visible = false
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _do_restart() -> void:
	Sim.reset_simulation()
	get_tree().reload_current_scene()


func _open_help() -> void:
	help_open = true
	ui_help_overlay.visible = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _close_help() -> void:
	help_open = false
	ui_help_overlay.visible = false
	if not top_down:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _toggle_top_down() -> void:
	# V key swap between first-person 3D and top-down 2D-style ortho camera.
	# The simulation, AI, and verb pipeline are identical in both modes —
	# only the camera + input mapping differ. Targeting falls back to
	# nearest-villager-in-radius (PlayerBody handles this internally).
	top_down = not top_down
	player.set_top_down(top_down)
	top_down_camera.current = top_down
	# Snap camera to player so the first frame doesn't flash from origin.
	if top_down:
		top_down_camera.position = player.global_position + Vector3(0.0, TOP_DOWN_HEIGHT, 0.0)


func _open_inspector(target_name: String) -> void:
	ui_inspector_target = target_name
	ui_inspector_open = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	ui_inspector.visible = true
	_refresh_inspector()


func _close_inspector() -> void:
	ui_inspector_open = false
	ui_inspector.visible = false
	ui_inspector_target = ""
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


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
	var s := "[b][color=#ffd]%s[/color][/b]\n\n" % v.villager_name
	s += "[i]mood[/i] %+.2f   [i]arousal[/i] %.2f\n" % [v.state.mood, v.state.arousal]
	s += "[i]attention[/i] %s\n" % (v.state.current_attention if v.state.current_attention != "" else "—")
	var on_edge := "  [color=#f88][b]on edge[/b][/color]" if paranoia > 0.55 else ""
	s += "[i]paranoia[/i] %.2f%s   [i]grief[/i] %.2f   [i]dread[/i] %.2f   [i]strangeness[/i] %d\n" % [
		paranoia, on_edge, grief, dread, v.strangeness_count]
	s += "[i]needs[/i]: food %.2f · water %.2f · sleep %.2f\n" % [
		v.state.needs.get("food", 0.0),
		v.state.needs.get("water", 0.0),
		v.state.needs.get("sleep", 0.0)]
	var body: VillagerBody = villagers.get(ui_inspector_target, null)
	if body != null and body.job != "":
		s += "[i]job[/i]: %s\n" % body.job
	s += "\n"

	s += "[b]wiring[/b]\n"
	var pathways: Dictionary = v.wiring.pathways
	if pathways.is_empty():
		s += "  (no pathways active)\n"
	else:
		var keys: Array = pathways.keys()
		keys.sort_custom(func(a, b): return float(pathways[a]) > float(pathways[b]))
		for k in keys:
			var w: float = float(pathways[k])
			var filled: int = int(w * 18.0)
			var bar: String = "█".repeat(filled) + "░".repeat(18 - filled)
			s += "  [color=#aef]%-12s[/color] %s %.2f\n" % [k, bar, w]
	s += "\n"

	s += "[b]suspicion[/b]\n"
	if v.state.suspicion_of.is_empty():
		s += "  (none)\n"
	else:
		var ks: Array = v.state.suspicion_of.keys()
		ks.sort_custom(func(a, b): return float(v.state.suspicion_of[a]) > float(v.state.suspicion_of[b]))
		for who in ks:
			var sus: float = float(v.state.suspicion_of[who])
			var filled2: int = int(sus * 18.0)
			var bar2: String = "█".repeat(filled2) + "░".repeat(18 - filled2)
			s += "  [color=#fbb]%-12s[/color] %s %.2f\n" % [who, bar2, sus]
	s += "\n"

	s += "[b]affection[/b]\n"
	if v.state.affection_of.is_empty():
		s += "  (none)\n"
	else:
		var aks: Array = v.state.affection_of.keys()
		aks.sort_custom(func(a, b): return float(v.state.affection_of[a]) > float(v.state.affection_of[b]))
		for who in aks:
			var aff: float = float(v.state.affection_of[who])
			var filled3: int = int(aff * 18.0)
			var bar3: String = "█".repeat(filled3) + "░".repeat(18 - filled3)
			s += "  [color=#bfb]%-12s[/color] %s %.2f\n" % [who, bar3, aff]
	s += "\n"

	s += "[b]top memories[/b] (%d total, sorted by weight)\n" % v.history.traces.size()
	var traces: Array = v.history.traces.duplicate()
	traces.sort_custom(func(a, b): return a.weight > b.weight)
	var n_show: int = min(10, traces.size())
	for i in n_show:
		var tr = traces[i]
		var desc: String = tr.event.description if tr.event.description != "" else "%s by %s" % [tr.event.kind, tr.event.actor]
		if desc.length() > 56:
			desc = desc.substr(0, 53) + "..."
		s += "  [color=#fc9][%5.2f][/color] %s\n" % [tr.weight, desc]

	s += "\n[i]B or ESC to close. live updates.[/i]"
	ui_inspector_text.text = s


func _log_day_summary() -> void:
	var avg_mood := 0.0
	var avg_susp := 0.0
	var total_mem := 0
	var fearful := 0
	for n in VILLAGER_NAMES:
		var v = Sim.find(n)
		if v == null:
			continue
		avg_mood += v.state.mood
		avg_susp += v.state.suspicion_of.get("player", 0.0)
		total_mem += v.history.traces.size()
		if v.state.suspicion_of.get("player", 0.0) > 0.7:
			fearful += 1
	avg_mood /= float(VILLAGER_NAMES.size())
	avg_susp /= float(VILLAGER_NAMES.size())
	var verdict := ""
	if avg_susp < 0.15:
		verdict = "the town trusts you"
	elif avg_susp < 0.4:
		verdict = "the town watches you with measured curiosity"
	elif avg_susp < 0.7:
		verdict = "the town is wary of you"
	else:
		verdict = "the town fears you"
	if fearful >= 6:
		verdict += " (most of them are afraid)"
	_log_line("=== Day %d ends.  avg mood %+.2f  avg susp %.2f  · %s ===" % [day_count - 1, avg_mood, avg_susp, verdict])


func _log_line(s: String) -> void:
	event_log.append(s)
	while event_log.size() > 12:
		event_log.pop_front()


# ----- Conversation system -----

func _update_conversations(delta: float) -> void:
	var now := Time.get_ticks_msec()

	for i in range(conversations.size() - 1, -1, -1):
		var conv: Dictionary = conversations[i]
		var va: VillagerBody = villagers.get(conv["a"], null)
		var vb: VillagerBody = villagers.get(conv["b"], null)
		if va == null or vb == null or va.is_busy() or vb.is_busy():
			_end_conversation(conv)
			conversations.remove_at(i)
			continue
		var d := va.global_position.distance_to(vb.global_position)
		if d > CONV_BREAK:
			_end_conversation(conv)
			conversations.remove_at(i)
			continue
		var midpoint := (va.global_position + vb.global_position) * 0.5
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
				# Speaker is done. Open the listener's response phase. The gossip
				# memory transfers HERE — only once the listener has audibly
				# acknowledged the story does the brain register that they
				# learned it (and their suspicion of the player ticks up).
				conv["telling"] = false
				conv["responding"] = true
				conv["respond_started_ms"] = now
				conv["respond_duration_ms"] = 3000
				var sv: VillagerBody = villagers.get(conv["tell_speaker"], null)
				var lv: VillagerBody = villagers.get(conv["tell_listener"], null)
				if sv != null:
					sv.clear_say()
				if lv != null:
					var resp: String = _listener_response_phrase(String(conv["tell_phrase_kind"]))
					lv.say(resp, 3.0)
				Sim.gossip(String(conv["tell_speaker"]),
						   String(conv["tell_listener"]),
						   String(conv["tell_subject"]))
			continue
		if conv.get("responding", false):
			if now - int(conv["respond_started_ms"]) >= int(conv["respond_duration_ms"]):
				conv["responding"] = false
				conv["shared"] = true
				var lv: VillagerBody = villagers.get(conv["tell_listener"], null)
				if lv != null:
					lv.clear_say()
			continue

		if not conv["shared"] and now - int(conv["started_ms"]) >= CONV_MIN_AGE_MS:
			if now - int(conv["last_share_check_ms"]) >= 1000:
				conv["last_share_check_ms"] = now
				if randf() < CONV_SHARE_PROB:
					_attempt_share(conv)

		var last_inter: int = int(conv.get("last_inter_ms", 0))
		if now - last_inter > 2500 and randf() < 0.20:
			conv["last_inter_ms"] = now
			var actor: String = conv["a"] if randf() < 0.5 else conv["b"]
			var recipient: String = conv["b"] if actor == conv["a"] else conv["a"]
			var verb: String = "compliment" if randf() < 0.35 else "greet"
			var rv: VillagerBody = villagers.get(recipient)
			var inter_witnesses: Array = []
			if rv != null:
				inter_witnesses = _scan_witnesses(rv.global_position + Vector3.UP * 1.0, recipient)
				inter_witnesses = inter_witnesses.filter(func(name): return name != actor)
			Sim.dispatch(Sim.make_event(verb, actor, recipient, inter_witnesses))
			var av: VillagerBody = villagers.get(actor)
			if av != null and rv != null:
				_spawn_arc(av.global_position + Vector3.UP * 1.85,
					rv.global_position + Vector3.UP * 1.85,
					_verb_color(verb), 1.1, 0.35)

	# Spawn new conversations.
	for i in VILLAGER_NAMES.size():
		for j in range(i + 1, VILLAGER_NAMES.size()):
			var na: String = VILLAGER_NAMES[i]
			var nb: String = VILLAGER_NAMES[j]
			var va: VillagerBody = villagers[na]
			var vb: VillagerBody = villagers[nb]
			if va.is_busy() or vb.is_busy():
				continue
			if va.global_position.distance_to(vb.global_position) > CONV_PROXIMITY:
				continue
			if va.conversation_partner != null or vb.conversation_partner != null:
				continue
			var mid := (va.global_position + vb.global_position) * 0.5
			if mid.distance_to(player.global_position) < CONV_NEAR_PLAYER:
				continue
			va.set_conversing(vb)
			vb.set_conversing(va)
			conversations.append({
				"a": na,
				"b": nb,
				"started_ms": now,
				"last_share_check_ms": now,
				"shared": false,
			})


func _end_conversation(conv: Dictionary) -> void:
	var va: VillagerBody = villagers.get(conv["a"], null)
	var vb: VillagerBody = villagers.get(conv["b"], null)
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
	var max_a := _max_player_memory_weight(ba)
	var max_b := _max_player_memory_weight(bb)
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
	var phrase := _gossip_phrase(String(pick.event.kind))
	conv["telling"] = true
	conv["tell_started_ms"] = Time.get_ticks_msec()
	conv["tell_duration_ms"] = 5500
	conv["tell_speaker"] = teller
	conv["tell_listener"] = listener
	conv["tell_subject"] = "player"
	conv["tell_phrase"] = phrase
	conv["tell_phrase_kind"] = String(pick.event.kind)
	var tv: VillagerBody = villagers.get(teller, null)
	if tv != null:
		tv.say(phrase, 5.5)


# What the listener says back when the speaker finishes telling. Kind here is
# the original event kind ("punch", "theft", etc.), and the gossip memory has
# already been transferred when this phrase begins — so the listener is
# reacting to an event they now (just) remember.
func _listener_response_phrase(kind: String) -> String:
	var k := kind
	if k.begins_with("gossip:"):
		k = k.substr(7, k.length() - 7)
	match k:
		"punch":     return "no — really? are you okay?"
		"theft":     return "they took it? that's awful"
		"vandalize": return "you have got to be kidding"
		"teabag":    return "what is wrong with them"
		"stare":     return "ugh, creepy"
		"sneak":     return "in your yard? at night?"
		"intrude":   return "in your house? christ"
		"threaten":  return "what an absolute asshole"
		"yell":      return "right in your face?"
		"betray":    return "didn't see that coming either"
		"gift":      return "huh — that's actually nice"
		"compliment":return "ha — okay, fair"
		_:           return "wow"


func _gossip_phrase(kind: String) -> String:
	match kind:
		"punch":     return "the player decked me right on the street"
		"theft":     return "they walked off with my things"
		"vandalize": return "they trashed the place"
		"teabag":    return "they… i can't even say it"
		"stare":     return "they just stood there staring"
		"sneak":     return "they were skulking around the house"
		"intrude":   return "they walked right into my place"
		"threaten":  return "they got in my face"
		"yell":      return "they screamed at me for nothing"
		"betray":    return "they turned on me when it counted"
		"gift":      return "they brought me something — kind of them"
		"compliment":return "they said something nice — surprised me"
		_:           return "they did something i won't soon forget"


func _max_player_memory_weight(brain) -> float:
	var traces: Array = brain.history.recall_about("player")
	var m := 0.0
	for t in traces:
		if t.weight > m:
			m = t.weight
	return m


# ----- Intrude detection -----

func _check_intrude() -> void:
	var now := Time.get_ticks_msec()
	for i in house_nodes.size():
		var house: Node3D = house_nodes[i]
		var local := house.global_transform.affine_inverse() * player.global_position
		# Outer house bounds: width ~7, depth ~6 — half are 3.5 / 3.0.
		var inside := absf(local.x) < 3.2 and absf(local.z) < 2.8 and local.y > -0.5 and local.y < 3.0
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
			var v: VillagerBody = villagers[n]
			if v.is_busy():
				continue
			if v.global_position.distance_to(player.global_position) > WITNESS_RADIUS:
				continue
			if v.has_los_to(player.global_position + Vector3.UP * 0.8, ignore):
				if n == owner_name:
					owner_sees = true
				else:
					any_witness.append(n)
		if owner_sees:
			last_intrude_at[owner_name] = now
			Sim.dispatch(Sim.make_event("intrude", "player", owner_name, any_witness))
		elif any_witness.size() > 0:
			# Owner didn't see it. Only the witnesses encode the event directly;
			# the owner has to learn about it later via gossip if at all. This is
			# what makes private violations actually private — the network only
			# updates when someone tells someone.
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


# ----- Status panel -----

func _refresh_status() -> void:
	var hours := int(time_of_day * 24.0)
	var minutes := int(fposmod(time_of_day * 24.0 * 60.0, 60.0))
	var insta := "  ⚡INSTABILITY" if Sim.instability_on else ""
	var speed_tag: String = ""
	if time_scale != 1.0:
		speed_tag = "  ×%dx" % int(time_scale)
	ui_clock.text = "Day %d   %02d:%02d %s%s%s" % [day_count, hours, minutes,
		("☼" if not _is_night() else "☾"), insta, speed_tag]

	if player != null:
		var verb_state := ""
		if player.crouching:
			verb_state += "  CROUCH"
		if player.sprinting:
			verb_state += "  SPRINT"
		if player.resting:
			verb_state += "  RESTING"
		var hold := ""
		if player.held_item != null:
			hold = "\n  holding: %s" % player.held_item.get_meta("takeable_label")
		ui_player_stats.text = "you%s\n  hunger %.0f%%   thirst %.0f%%   sleep %.0f%%%s" % [
			verb_state, player.hunger * 100.0, player.thirst * 100.0, player.fatigue * 100.0, hold]
		var max_need: float = max(player.hunger, max(player.thirst, player.fatigue))
		if max_need > 0.85:
			var t_red: float = (max_need - 0.85) / 0.15
			ui_player_stats.modulate = Color(1.0, lerp(0.95, 0.30, t_red), lerp(0.85, 0.30, t_red))
		else:
			ui_player_stats.modulate = Color(1.0, 1.0, 1.0)

	# Compact 12-villager status — name + susp + mood per line.
	var s := "town state\n"
	for n in VILLAGER_NAMES:
		var v = Sim.find(n)
		if v == null:
			continue
		var susp: float = v.state.suspicion_of.get("player", 0.0)
		var body: VillagerBody = villagers.get(n, null)
		var status_tag := ""
		if body != null:
			if body.is_downed():
				status_tag = " [downed]"
			elif body.ai_state == VillagerBody.AIState.SLEEPING:
				status_tag = " [sleep]"
			elif body.conversation_partner != null:
				status_tag = " [talking]"
		s += "%-7s%s  m %+.1f  s %.1f  mem %d\n" % [
			n, status_tag, v.state.mood, susp, v.history.traces.size()]
	ui_status.text = s
