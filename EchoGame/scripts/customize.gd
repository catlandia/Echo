# Echo — character customizer. Lets the player pick from the 12 villagers,
# rename them, and recolor their skin, hair, and shirt. Changes persist to
# user://customization.json via CustomizationStore and are picked up by
# main.gd's _build_villagers on the next play.
extends Control


# Roster pulled from main.gd (kept in sync — if main.gd's roster changes, mirror here).
const VILLAGER_NAMES := [
	"Greta", "Bram",   "Astrid", "Aldric", "Nora",  "Mara",
	"Theo",  "Jude",   "Lila",   "Owen",   "Pia",   "Cal",
]
const VILLAGER_COLORS := [
	Color(0.85, 0.45, 0.45),
	Color(0.45, 0.65, 0.85),
	Color(0.65, 0.85, 0.55),
	Color(0.55, 0.50, 0.45),
	Color(0.92, 0.78, 0.45),
	Color(0.85, 0.55, 0.75),
	Color(0.40, 0.55, 0.60),
	Color(0.30, 0.32, 0.42),
	Color(0.78, 0.45, 0.32),
	Color(0.55, 0.65, 0.55),
	Color(0.95, 0.95, 0.97),
	Color(0.65, 0.55, 0.85),
]

# In-memory edits, indexed by villager_name. We only persist on Save.
var _edits: Dictionary = {}
# Pending alignment edits, indexed by villager_name. Saved separately to
# user://model_alignment.json so colour changes don't tangle with offsets.
var _align_edits: Dictionary = {}
var _selected_index: int = 0
var _selected_buttons: Array = []   # parallel to VILLAGER_NAMES

# UI references
var _name_field: LineEdit
var _skin_picker: ColorPickerButton
var _hair_picker: ColorPickerButton
var _shirt_picker: ColorPickerButton
var _save_label: Label
# Alignment widgets — slider + readout label per axis, stored in a dict keyed
# by axis name ("ox", "oy", "oz", "yaw", "scale") so we can iterate cleanly.
var _align_widgets: Dictionary = {}

# 3D preview
var _viewport: SubViewport
var _preview_root: Node3D
var _preview_body: VillagerBody
var _preview_yaw: float = 0.0


func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	# Seed in-memory state from disk so editing the same villager again shows
	# the colors they were last saved with.
	var disk: Dictionary = CustomizationStore.read_all()
	for n in VILLAGER_NAMES:
		var rec: Dictionary = disk.get(n, {})
		_edits[n] = rec.duplicate(true)
	# Same for alignment — read raw JSON so we round-trip user-typed records
	# without normalising in place.
	var align_disk: Dictionary = ModelAlignmentStore.read_all()
	for n in VILLAGER_NAMES:
		var rec: Dictionary = align_disk.get(n, {})
		_align_edits[n] = rec.duplicate(true)
	_build_layout()
	_select_villager(0)


# ----- Layout -----

func _build_layout() -> void:
	custom_minimum_size = Vector2(1200, 720)
	# Background
	var bg := Panel.new()
	bg.anchor_right = 1.0
	bg.anchor_bottom = 1.0
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.06, 0.07, 0.10, 1.0)
	bg.add_theme_stylebox_override("panel", sb)
	add_child(bg)

	# Top bar
	var top := HBoxContainer.new()
	top.anchor_left = 0.0
	top.anchor_right = 1.0
	top.offset_left = 18
	top.offset_top = 14
	top.offset_right = -18
	top.offset_bottom = 60
	top.add_theme_constant_override("separation", 14)
	add_child(top)
	var title := Label.new()
	title.text = "Customize villagers"
	title.add_theme_font_size_override("font_size", 28)
	title.add_theme_color_override("font_color", Color(1.0, 0.85, 0.55))
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(title)
	var btn_help := Button.new()
	btn_help.text = "Import a custom model…"
	btn_help.pressed.connect(_on_show_import_help)
	top.add_child(btn_help)
	var btn_rig := Button.new()
	btn_rig.text = "Retarget rig…"
	btn_rig.pressed.connect(_on_show_rig_dialog)
	top.add_child(btn_rig)
	var btn_reset := Button.new()
	btn_reset.text = "Reset all to defaults"
	btn_reset.pressed.connect(_on_reset)
	top.add_child(btn_reset)
	var btn_save := Button.new()
	btn_save.text = "Save"
	btn_save.add_theme_font_size_override("font_size", 16)
	btn_save.pressed.connect(_on_save)
	top.add_child(btn_save)
	var btn_back := Button.new()
	btn_back.text = "Back"
	btn_back.pressed.connect(_on_back)
	top.add_child(btn_back)

	# Body — 3 columns: roster | preview | form
	var cols := HBoxContainer.new()
	cols.anchor_left = 0.0
	cols.anchor_right = 1.0
	cols.anchor_top = 0.0
	cols.anchor_bottom = 1.0
	cols.offset_left = 18
	cols.offset_top = 70
	cols.offset_right = -18
	cols.offset_bottom = -50
	cols.add_theme_constant_override("separation", 16)
	add_child(cols)

	# --- Roster column ---
	var roster_panel := PanelContainer.new()
	roster_panel.custom_minimum_size = Vector2(200, 0)
	var rosters_sb := StyleBoxFlat.new()
	rosters_sb.bg_color = Color(0.10, 0.11, 0.14, 1.0)
	rosters_sb.content_margin_left = 10
	rosters_sb.content_margin_right = 10
	rosters_sb.content_margin_top = 10
	rosters_sb.content_margin_bottom = 10
	roster_panel.add_theme_stylebox_override("panel", rosters_sb)
	cols.add_child(roster_panel)
	var roster_vb := VBoxContainer.new()
	roster_vb.add_theme_constant_override("separation", 4)
	roster_panel.add_child(roster_vb)
	var roster_title := Label.new()
	roster_title.text = "Villagers"
	roster_title.add_theme_font_size_override("font_size", 16)
	roster_title.add_theme_color_override("font_color", Color(0.85, 0.85, 0.78))
	roster_vb.add_child(roster_title)
	for i in VILLAGER_NAMES.size():
		var b := Button.new()
		b.text = VILLAGER_NAMES[i]
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.toggle_mode = true
		b.pressed.connect(_on_roster_clicked.bind(i))
		roster_vb.add_child(b)
		_selected_buttons.append(b)

	# --- Preview column ---
	var preview_panel := PanelContainer.new()
	preview_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var preview_sb := StyleBoxFlat.new()
	preview_sb.bg_color = Color(0.08, 0.09, 0.12, 1.0)
	preview_panel.add_theme_stylebox_override("panel", preview_sb)
	cols.add_child(preview_panel)
	var svc := SubViewportContainer.new()
	svc.stretch = true
	preview_panel.add_child(svc)
	_viewport = SubViewport.new()
	_viewport.size = Vector2i(560, 600)
	_viewport.transparent_bg = false
	_viewport.own_world_3d = true
	_viewport.handle_input_locally = false
	# Enable physics-object picking so our bone-marker Area3Ds can fire
	# input_event when clicked. The preview body has its own physics process
	# disabled so it won't actually fall.
	_viewport.physics_object_picking = true
	svc.add_child(_viewport)
	_build_preview_world()

	# --- Form column ---
	var form_panel := PanelContainer.new()
	form_panel.custom_minimum_size = Vector2(360, 0)
	var form_sb := StyleBoxFlat.new()
	form_sb.bg_color = Color(0.10, 0.11, 0.14, 1.0)
	form_sb.content_margin_left = 18
	form_sb.content_margin_right = 18
	form_sb.content_margin_top = 18
	form_sb.content_margin_bottom = 18
	form_panel.add_theme_stylebox_override("panel", form_sb)
	cols.add_child(form_panel)
	var form_vb := VBoxContainer.new()
	form_vb.add_theme_constant_override("separation", 14)
	form_panel.add_child(form_vb)

	var lbl_name := Label.new()
	lbl_name.text = "Display name"
	lbl_name.add_theme_color_override("font_color", Color(0.85, 0.85, 0.78))
	form_vb.add_child(lbl_name)
	_name_field = LineEdit.new()
	_name_field.placeholder_text = "(default)"
	_name_field.text_changed.connect(_on_name_changed)
	form_vb.add_child(_name_field)

	form_vb.add_child(_form_separator())
	form_vb.add_child(_color_row("Skin", "_skin_picker"))
	form_vb.add_child(_color_row("Hair", "_hair_picker"))
	form_vb.add_child(_color_row("Shirt", "_shirt_picker"))

	form_vb.add_child(_form_separator())
	var align_title := Label.new()
	align_title.text = "Imported model alignment"
	align_title.add_theme_color_override("font_color", Color(0.85, 0.85, 0.78))
	align_title.add_theme_font_size_override("font_size", 14)
	form_vb.add_child(align_title)
	var align_hint := Label.new()
	align_hint.text = "moves only the visual mesh — collider stays put"
	align_hint.add_theme_color_override("font_color", Color(0.65, 0.65, 0.62))
	align_hint.add_theme_font_size_override("font_size", 11)
	form_vb.add_child(align_hint)
	form_vb.add_child(_align_row("Offset X", "ox", -3.0, 3.0, 0.0, " m"))
	form_vb.add_child(_align_row("Offset Y", "oy", -3.0, 3.0, 0.0, " m"))
	form_vb.add_child(_align_row("Offset Z", "oz", -3.0, 3.0, 0.0, " m"))
	form_vb.add_child(_align_row("Yaw",      "yaw", -180.0, 180.0, 0.0, "°"))
	form_vb.add_child(_align_row("Scale",    "scale", 0.20, 3.00, 1.0, "×"))

	var btn_align_row := HBoxContainer.new()
	btn_align_row.add_theme_constant_override("separation", 8)
	var btn_reset_align := Button.new()
	btn_reset_align.text = "Reset alignment"
	btn_reset_align.pressed.connect(_on_reset_alignment)
	btn_align_row.add_child(btn_reset_align)
	var btn_apply_all := Button.new()
	btn_apply_all.text = "Apply to all"
	btn_apply_all.pressed.connect(_on_alignment_apply_to_all)
	btn_align_row.add_child(btn_apply_all)
	form_vb.add_child(btn_align_row)

	form_vb.add_child(_form_separator())
	var btn_reset_one := Button.new()
	btn_reset_one.text = "Reset this villager"
	btn_reset_one.pressed.connect(_on_reset_selected)
	form_vb.add_child(btn_reset_one)

	# Save status line at the bottom of the screen.
	_save_label = Label.new()
	_save_label.text = ""
	_save_label.anchor_left = 0.0
	_save_label.anchor_right = 1.0
	_save_label.anchor_top = 1.0
	_save_label.anchor_bottom = 1.0
	_save_label.offset_left = 18
	_save_label.offset_top = -38
	_save_label.offset_right = -18
	_save_label.offset_bottom = -16
	_save_label.add_theme_color_override("font_color", Color(0.65, 1.0, 0.70, 0.0))
	add_child(_save_label)


func _form_separator() -> HSeparator:
	var s := HSeparator.new()
	s.custom_minimum_size = Vector2(0, 6)
	return s


func _align_row(label_text: String, key: String, min_v: float, max_v: float,
		default_v: float, unit: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var l := Label.new()
	l.text = label_text
	l.custom_minimum_size = Vector2(70, 0)
	l.add_theme_color_override("font_color", Color(0.85, 0.85, 0.78))
	row.add_child(l)
	var sl := HSlider.new()
	sl.custom_minimum_size = Vector2(170, 24)
	sl.min_value = min_v
	sl.max_value = max_v
	sl.step = 0.01
	sl.value = default_v
	sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sl.value_changed.connect(_on_alignment_slider_changed.bind(key, unit))
	row.add_child(sl)
	var val := Label.new()
	val.text = "%+.2f%s" % [default_v, unit]
	val.custom_minimum_size = Vector2(56, 0)
	val.add_theme_color_override("font_color", Color(0.85, 0.85, 0.78))
	val.add_theme_font_size_override("font_size", 12)
	row.add_child(val)
	_align_widgets[key] = {"slider": sl, "label": val, "unit": unit}
	return row


func _color_row(label_text: String, member_name: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	var l := Label.new()
	l.text = label_text
	l.custom_minimum_size = Vector2(80, 0)
	l.add_theme_color_override("font_color", Color(0.85, 0.85, 0.78))
	row.add_child(l)
	var picker := ColorPickerButton.new()
	picker.custom_minimum_size = Vector2(180, 32)
	picker.color_changed.connect(_on_color_changed.bind(member_name))
	row.add_child(picker)
	set(member_name, picker)
	return row


# ----- Preview world -----

func _build_preview_world() -> void:
	_preview_root = Node3D.new()
	_viewport.add_child(_preview_root)
	# A WorldEnvironment so the preview doesn't render pitch black.
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.10, 0.12, 0.16)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.55, 0.60, 0.70)
	env.ambient_light_energy = 0.6
	var we := WorldEnvironment.new()
	we.environment = env
	_preview_root.add_child(we)
	# A directional light from above-front so colors read.
	var dl := DirectionalLight3D.new()
	dl.rotation_degrees = Vector3(-45, 30, 0)
	dl.light_energy = 1.1
	_preview_root.add_child(dl)
	# Camera centred on the body, slight downward tilt.
	var cam := Camera3D.new()
	cam.position = Vector3(0.0, 1.4, 3.4)
	cam.rotation_degrees = Vector3(-12, 0, 0)
	cam.current = true
	_preview_root.add_child(cam)
	# A subtle ground disc beneath the body.
	var disc := MeshInstance3D.new()
	var dbm := CylinderMesh.new()
	dbm.top_radius = 1.2
	dbm.bottom_radius = 1.2
	dbm.height = 0.04
	disc.mesh = dbm
	var dmat := StandardMaterial3D.new()
	dmat.albedo_color = Color(0.20, 0.22, 0.26)
	dmat.roughness = 1.0
	disc.material_override = dmat
	disc.position.y = -0.02
	_preview_root.add_child(disc)
	_rebuild_preview_body()


func _rebuild_preview_body() -> void:
	# Clear any prior body before spawning a new one with current edits.
	if _preview_body != null and is_instance_valid(_preview_body):
		_preview_body.queue_free()
		_preview_body = null
	var n: String = VILLAGER_NAMES[_selected_index]
	var color: Color = VILLAGER_COLORS[_selected_index]
	var body := VillagerBody.new()
	body.set_physics_process(false)   # no falling, no gravity, no AI tick
	body.set_process(false)
	_preview_root.add_child(body)
	body.setup(n, color, Vector3.ZERO, Vector3.ZERO)
	body.global_position = Vector3.ZERO
	# Apply the current pending edits so the preview always matches the form.
	var rec: Dictionary = _edits.get(n, {})
	var skin: Variant = null
	var hair: Variant = null
	var shirt: Variant = null
	var disp: String = ""
	if rec.has("skin")  and typeof(rec["skin"])  == TYPE_ARRAY: skin  = _decode(rec["skin"])
	if rec.has("hair")  and typeof(rec["hair"])  == TYPE_ARRAY: hair  = _decode(rec["hair"])
	if rec.has("shirt") and typeof(rec["shirt"]) == TYPE_ARRAY: shirt = _decode(rec["shirt"])
	if rec.has("display_name"): disp = String(rec["display_name"])
	body.apply_customization(skin, hair, shirt, disp)
	# Apply the pending alignment so the preview matches the sliders too.
	var align_rec: Dictionary = _align_edits.get(n, {})
	if not align_rec.is_empty():
		var off: Array = align_rec.get("offset", [0.0, 0.0, 0.0])
		if typeof(off) == TYPE_ARRAY and off.size() >= 3:
			body.apply_model_alignment(
				Vector3(float(off[0]), float(off[1]), float(off[2])),
				float(align_rec.get("yaw_deg", 0.0)),
				float(align_rec.get("scale", 1.0)))
	# Forward-direction arrow — parented directly under the body so it shares
	# the body's transform (and rotates with the auto-yaw spin) but stays
	# OUTSIDE visual_root, so the alignment yaw slider does not move it. The
	# user dials the model's yaw until its face lines up with the green arrow.
	_attach_forward_arrow(body)
	_preview_body = body
	# Build clickable markers on every bone of the imported skeleton (if any).
	# They start hidden — only the rig dialog turns them on.
	_attach_bone_markers(body)


func _attach_forward_arrow(body: Node3D) -> void:
	var arrow := Node3D.new()
	arrow.name = "ForwardArrow"
	body.add_child(arrow)
	arrow.position = Vector3(0.0, 0.04, 0.0)
	var arrow_mat := StandardMaterial3D.new()
	arrow_mat.albedo_color = Color(0.25, 1.0, 0.55)
	arrow_mat.emission_enabled = true
	arrow_mat.emission = Color(0.25, 1.0, 0.55)
	arrow_mat.emission_energy_multiplier = 1.4
	arrow_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	arrow_mat.no_depth_test = true   # always visible, even through the body
	# Shaft — extends from just in front of the feet to ~0.7m forward.
	var shaft := MeshInstance3D.new()
	var sbm := BoxMesh.new()
	sbm.size = Vector3(0.06, 0.06, 0.60)
	shaft.mesh = sbm
	shaft.material_override = arrow_mat
	shaft.position = Vector3(0.0, 0.0, -0.45)   # body-local -Z = forward
	arrow.add_child(shaft)
	# Cone arrowhead — CylinderMesh with top_radius=0 makes a cone aligned to
	# +Y by default; rotate -90° around X so the tip points body-local -Z.
	var head := MeshInstance3D.new()
	var hbm := CylinderMesh.new()
	hbm.top_radius = 0.0
	hbm.bottom_radius = 0.16
	hbm.height = 0.30
	head.mesh = hbm
	head.material_override = arrow_mat
	head.rotation = Vector3(-PI / 2.0, 0.0, 0.0)
	head.position = Vector3(0.0, 0.0, -0.90)
	arrow.add_child(head)
	# Caption above the arrow head.
	var lbl := Label3D.new()
	lbl.text = "forward"
	lbl.position = Vector3(0.0, 0.32, -0.90)
	lbl.font_size = 22
	lbl.outline_size = 4
	lbl.modulate = Color(0.25, 1.0, 0.55)
	lbl.no_depth_test = true
	lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	arrow.add_child(lbl)


func _process(delta: float) -> void:
	# Pause auto-rotation while the user is picking a bone in 3D — they need
	# a steady target to click.
	if _preview_body != null and _picking_for_mixamo == "":
		_preview_yaw += delta * 0.5
		_preview_body.rotation.y = _preview_yaw
	# tick() is disabled on the preview body (no AI / physics in customize)
	# so procedural skeletal animation never runs through the normal path.
	# Drive it here when the user has the "preview walk" toggle on, so they
	# get immediate visual feedback when editing the rig.
	if _preview_body != null and is_instance_valid(_preview_body):
		if _preview_walking:
			_preview_body.preview_drive_walk(delta)
		else:
			_preview_body._drive_procedural_idle()


# ----- Bone marker helpers (3D bone picker) -----

# Spawn a small clickable sphere on every bone of the imported skeleton.
# Markers are children of BoneAttachment3D so they ride with the bone if the
# skeleton ever animates. Hidden until the rig dialog opens.
func _attach_bone_markers(body: VillagerBody) -> void:
	# Clean any prior markers attached to a previous body.
	for m in _bone_markers:
		if is_instance_valid(m):
			m.queue_free()
	_bone_markers.clear()

	var skel: Skeleton3D = ModelLoader._find_skeleton(body)
	if skel == null:
		return

	for i in skel.get_bone_count():
		var bone_name: String = skel.get_bone_name(i)
		var attach := BoneAttachment3D.new()
		attach.bone_idx = i
		skel.add_child(attach)

		var marker := Area3D.new()
		marker.input_ray_pickable = true
		marker.set_meta("bone_name", bone_name)
		attach.add_child(marker)

		var mesh := MeshInstance3D.new()
		var sphere := SphereMesh.new()
		sphere.radius = 0.045
		sphere.height = 0.090
		mesh.mesh = sphere
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(1.0, 0.85, 0.30, 0.95)
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.no_depth_test = true   # always visible, even through the body
		mesh.material_override = mat
		marker.add_child(mesh)

		var collider := CollisionShape3D.new()
		var shape := SphereShape3D.new()
		shape.radius = 0.060
		collider.shape = shape
		marker.add_child(collider)

		# Connect the per-marker pick callback. The bone name is bound so the
		# handler knows which bone fired without having to look it up.
		marker.input_event.connect(_on_bone_marker_clicked.bind(bone_name, marker))
		marker.mouse_entered.connect(_on_bone_marker_hover.bind(marker, true))
		marker.mouse_exited.connect(_on_bone_marker_hover.bind(marker, false))
		marker.visible = false   # rig dialog turns this on
		_bone_markers.append(marker)


func _set_bone_markers_visible(v: bool) -> void:
	for m in _bone_markers:
		if is_instance_valid(m):
			m.visible = v


func _on_bone_marker_hover(marker: Area3D, hovered: bool) -> void:
	if not is_instance_valid(marker):
		return
	var mesh: MeshInstance3D = marker.get_child(0)
	if mesh == null:
		return
	var mat: StandardMaterial3D = mesh.material_override
	if mat == null:
		return
	# Brighten on hover so the user knows what's under the cursor.
	mat.albedo_color = Color(0.45, 1.0, 0.55, 1.0) if hovered else Color(1.0, 0.85, 0.30, 0.95)


func _on_bone_marker_clicked(_camera, event: InputEvent, _position, _normal,
		_shape_idx, bone_name: String, _marker: Area3D) -> void:
	if _picking_for_mixamo == "":
		return  # not in pick mode; ignore clicks
	if not (event is InputEventMouseButton):
		return
	if not event.pressed:
		return
	if event.button_index != MOUSE_BUTTON_LEFT:
		return
	# Resolve which dropdown to update. Find the bone in the dropdown items
	# (skip the (none) entry at index 0).
	if _rig_dropdowns.has(_picking_for_mixamo):
		var opt: OptionButton = _rig_dropdowns[_picking_for_mixamo]
		for i in opt.item_count:
			if opt.get_item_text(i) == bone_name:
				opt.select(i)
				break
	_picking_for_mixamo = ""
	if _pick_status != null:
		_pick_status.text = "✓ assigned " + bone_name
		_pick_status.modulate = Color(0.65, 1.0, 0.70, 1.0)


# ----- Selection / form sync -----

func _select_villager(idx: int) -> void:
	_selected_index = idx
	for i in _selected_buttons.size():
		_selected_buttons[i].button_pressed = (i == idx)
	# Sync the form to this villager's pending edits (or defaults).
	var n: String = VILLAGER_NAMES[idx]
	var rec: Dictionary = _edits.get(n, {})
	_name_field.text = String(rec.get("display_name", ""))
	_skin_picker.color  = _color_or_default(rec, "skin",  _default_skin_for(n))
	_hair_picker.color  = _color_or_default(rec, "hair",  _default_hair_for(n))
	_shirt_picker.color = _color_or_default(rec, "shirt", VILLAGER_COLORS[idx])
	# Sync alignment sliders. Defaults are zero offset / yaw / scale=1.
	var align_rec: Dictionary = _align_edits.get(n, {})
	var off: Array = align_rec.get("offset", [0.0, 0.0, 0.0])
	if typeof(off) != TYPE_ARRAY or off.size() < 3:
		off = [0.0, 0.0, 0.0]
	_set_slider_silent("ox", float(off[0]))
	_set_slider_silent("oy", float(off[1]))
	_set_slider_silent("oz", float(off[2]))
	_set_slider_silent("yaw", float(align_rec.get("yaw_deg", 0.0)))
	_set_slider_silent("scale", float(align_rec.get("scale", 1.0)))
	_rebuild_preview_body()


func _on_roster_clicked(idx: int) -> void:
	_select_villager(idx)


func _on_name_changed(new_text: String) -> void:
	var n: String = VILLAGER_NAMES[_selected_index]
	var rec: Dictionary = _edits.get(n, {}).duplicate(true)
	if new_text.strip_edges() == "":
		rec.erase("display_name")
	else:
		rec["display_name"] = new_text
	_edits[n] = rec
	if _preview_body != null:
		_preview_body.apply_customization(null, null, null, new_text)


func _on_color_changed(c: Color, member_name: String) -> void:
	# Map member name → which key to update in the record.
	var key := ""
	match member_name:
		"_skin_picker":  key = "skin"
		"_hair_picker":  key = "hair"
		"_shirt_picker": key = "shirt"
	if key == "":
		return
	var n: String = VILLAGER_NAMES[_selected_index]
	var rec: Dictionary = _edits.get(n, {}).duplicate(true)
	rec[key] = [c.r, c.g, c.b]
	_edits[n] = rec
	# Live update preview.
	if _preview_body != null:
		var skin: Variant = c if key == "skin"  else null
		var hair: Variant = c if key == "hair"  else null
		var shirt: Variant = c if key == "shirt" else null
		_preview_body.apply_customization(skin, hair, shirt, "")


func _on_reset_selected() -> void:
	var n: String = VILLAGER_NAMES[_selected_index]
	_edits[n] = {}
	_align_edits[n] = {}
	_select_villager(_selected_index)


# ----- Alignment editing -----

func _set_slider_silent(key: String, value: float) -> void:
	# Update slider value + readout without firing the value_changed callback
	# (to avoid feedback loops while we're populating from disk).
	if not _align_widgets.has(key):
		return
	var w: Dictionary = _align_widgets[key]
	var sl: HSlider = w["slider"]
	var lbl: Label = w["label"]
	var unit: String = w["unit"]
	sl.set_block_signals(true)
	sl.value = value
	sl.set_block_signals(false)
	lbl.text = "%+.2f%s" % [value, unit]


func _current_alignment() -> Dictionary:
	# Pull the current slider values into a normalised record.
	var ox: float = _align_widgets["ox"]["slider"].value
	var oy: float = _align_widgets["oy"]["slider"].value
	var oz: float = _align_widgets["oz"]["slider"].value
	var yaw: float = _align_widgets["yaw"]["slider"].value
	var scl: float = _align_widgets["scale"]["slider"].value
	return ModelAlignmentStore.encode(Vector3(ox, oy, oz), yaw, scl)


func _on_alignment_slider_changed(value: float, key: String, unit: String) -> void:
	if _align_widgets.has(key):
		_align_widgets[key]["label"].text = "%+.2f%s" % [value, unit]
	# Stash the new record + apply live to the preview body.
	var n: String = VILLAGER_NAMES[_selected_index]
	_align_edits[n] = _current_alignment()
	_apply_alignment_to_preview()


func _apply_alignment_to_preview() -> void:
	if _preview_body == null or not is_instance_valid(_preview_body):
		return
	if _preview_body.imported_model_root == null:
		return
	var ox: float = _align_widgets["ox"]["slider"].value
	var oy: float = _align_widgets["oy"]["slider"].value
	var oz: float = _align_widgets["oz"]["slider"].value
	var yaw: float = _align_widgets["yaw"]["slider"].value
	var scl: float = _align_widgets["scale"]["slider"].value
	_preview_body.apply_model_alignment(Vector3(ox, oy, oz), yaw, scl)


func _on_reset_alignment() -> void:
	var n: String = VILLAGER_NAMES[_selected_index]
	_align_edits[n] = {}
	_set_slider_silent("ox", 0.0)
	_set_slider_silent("oy", 0.0)
	_set_slider_silent("oz", 0.0)
	_set_slider_silent("yaw", 0.0)
	_set_slider_silent("scale", 1.0)
	_apply_alignment_to_preview()


func _on_alignment_apply_to_all() -> void:
	# Copy this villager's current alignment record onto every other villager
	# AND persist immediately to disk — the rig dialog's "Save → all" works
	# this way too, so the two flows match. With one shared villager_default
	# .glb in models/, fix Greta once and the other 11 line up next play.
	var rec: Dictionary = _current_alignment()
	for n in VILLAGER_NAMES:
		_align_edits[n] = rec.duplicate(true)
	var to_save: Dictionary = {}
	for k in _align_edits.keys():
		var r: Dictionary = _align_edits[k]
		if not r.is_empty():
			to_save[k] = r
	if ModelAlignmentStore.write_all(to_save):
		_flash_save_label("alignment applied + saved to all villagers", Color(0.65, 1.0, 0.70))
	else:
		_flash_save_label("could not save alignment", Color(1.0, 0.55, 0.55))


# ----- Top-bar actions -----

func _on_save() -> void:
	# Strip empty records so we don't bloat the file with {}.
	var to_save: Dictionary = {}
	for k in _edits.keys():
		var rec: Dictionary = _edits[k]
		if not rec.is_empty():
			to_save[k] = rec
	var ok: bool = CustomizationStore.write_all(to_save)
	# Save alignment on the same button press. Empty records are stripped so
	# the file only carries villagers whose mesh actually got tweaked.
	var to_save_align: Dictionary = {}
	for k in _align_edits.keys():
		var rec: Dictionary = _align_edits[k]
		if rec.is_empty():
			continue
		# Strip default values so a round-trip doesn't litter the file.
		var off_v: Array = rec.get("offset", [0.0, 0.0, 0.0])
		var yaw_v: float = float(rec.get("yaw_deg", 0.0))
		var scl_v: float = float(rec.get("scale", 1.0))
		var is_default: bool = (
			absf(float(off_v[0])) < 0.001 and
			absf(float(off_v[1])) < 0.001 and
			absf(float(off_v[2])) < 0.001 and
			absf(yaw_v) < 0.01 and
			absf(scl_v - 1.0) < 0.001
		)
		if is_default:
			continue
		to_save_align[k] = rec
	var ok2: bool = ModelAlignmentStore.write_all(to_save_align)
	if ok and ok2:
		_flash_save_label("saved", Color(0.65, 1.0, 0.70))
	else:
		_flash_save_label("could not save", Color(1.0, 0.55, 0.55))


func _on_reset() -> void:
	for n in VILLAGER_NAMES:
		_edits[n] = {}
		_align_edits[n] = {}
	CustomizationStore.erase_all()
	ModelAlignmentStore.erase_all()
	RigStore.erase_all()
	_select_villager(_selected_index)
	_flash_save_label("reset (colors, alignment, rig)", Color(1.0, 0.85, 0.55))


func _on_back() -> void:
	get_tree().change_scene_to_file("res://scenes/menu.tscn")


# ----- Import help dialog -----

# ----- Rig retarget dialog -----
#
# Lets the user wire each Mixamo bone (the source of truth in our anim files)
# to one of the bones present on their imported skeleton. Saves to user://rig.json
# via RigStore. After saving, the preview is rebuilt so the user immediately
# sees the result of their mapping.

const _MIXAMO_LABEL_OF := {
	"mixamorig_Hips": "Hips (root)",
	"mixamorig_Spine": "Spine (lower back)",
	"mixamorig_Spine1": "Spine 1 (mid back)",
	"mixamorig_Neck": "Neck",
	"mixamorig_Head": "Head",
	"mixamorig_LeftShoulder": "Left shoulder",
	"mixamorig_LeftArm": "Left upper arm",
	"mixamorig_LeftForeArm": "Left forearm",
	"mixamorig_RightShoulder": "Right shoulder",
	"mixamorig_RightArm": "Right upper arm",
	"mixamorig_RightForeArm": "Right forearm",
	"mixamorig_LeftUpLeg": "Left upper leg",
	"mixamorig_LeftLeg": "Left lower leg",
	"mixamorig_LeftFoot": "Left foot",
	"mixamorig_RightUpLeg": "Right upper leg",
	"mixamorig_RightLeg": "Right lower leg",
	"mixamorig_RightFoot": "Right foot",
}

# Substring heuristics used to auto-suggest a target bone given a Mixamo bone.
# Lowercase. First match wins. Picks up Spanish names too.
const _AUTO_SUGGEST := {
	"mixamorig_Hips": ["hip", "pelvis", "root"],
	"mixamorig_Spine": ["spine", "spine1", "espalda", "torso"],
	"mixamorig_Spine1": ["spine1", "spine2", "chest", "pecho"],
	"mixamorig_Neck": ["neck", "cuello"],
	"mixamorig_Head": ["head", "cabeza"],
	"mixamorig_LeftShoulder": ["leftshoulder", "lshoulder", "hombro_izq", "shoulder_izq"],
	"mixamorig_LeftArm": ["leftarm", "larm", "brazo_izq", "upper_l", "uparm_l"],
	"mixamorig_LeftForeArm": ["forearm_l", "leftforearm", "antebrazo_izq", "forearm_izq"],
	"mixamorig_RightShoulder": ["rightshoulder", "rshoulder", "hombro_der", "shoulder_der"],
	"mixamorig_RightArm": ["rightarm", "rarm", "brazo_der", "upper_r", "uparm_r"],
	"mixamorig_RightForeArm": ["forearm_r", "rightforearm", "antebrazo_der", "forearm_der"],
	"mixamorig_LeftUpLeg": ["leftupleg", "upleg_l", "pierna_izq", "muslo_izq"],
	"mixamorig_LeftLeg": ["leftleg", "leg_l", "espinilla_izq", "calf_izq"],
	"mixamorig_LeftFoot": ["leftfoot", "foot_l", "pie_izq"],
	"mixamorig_RightUpLeg": ["rightupleg", "upleg_r", "pierna_der", "muslo_der"],
	"mixamorig_RightLeg": ["rightleg", "leg_r", "espinilla_der", "calf_der"],
	"mixamorig_RightFoot": ["rightfoot", "foot_r", "pie_der"],
}

var _rig_panel: PanelContainer = null
var _rig_dropdowns: Dictionary = {}     # mixamo bone name -> OptionButton
# 3D bone-picker state.
var _bone_markers: Array = []           # Array[Area3D]
var _picking_for_mixamo: String = ""    # "" means not picking
var _pick_status: Label = null          # banner shown while picking
var _preview_walking: bool = false      # when true, drive procedural walk
                                        # on the preview so user can see it


func _on_show_rig_dialog() -> void:
	if _preview_body == null or not is_instance_valid(_preview_body):
		return
	var available_bones: Array = ModelLoader.get_villager_bone_names(_preview_body)
	if available_bones.size() == 0:
		_flash_save_label(
			"no skeleton found — drop a rigged .glb into models/ first",
			Color(1.0, 0.55, 0.55))
		return
	var n: String = VILLAGER_NAMES[_selected_index]
	var current: Dictionary = RigStore.entry_for(n)

	if _rig_panel != null and is_instance_valid(_rig_panel):
		_rig_panel.queue_free()
	_rig_dropdowns.clear()

	# A non-modal side panel docked to the right of the screen. Crucial: it
	# does NOT cover the 3D preview, so the 📌 / click-marker workflow works.
	# An AcceptDialog (popup Window) was eating clicks meant for the markers.
	var panel := PanelContainer.new()
	panel.anchor_top = 0.0
	panel.anchor_bottom = 1.0
	panel.anchor_left = 1.0
	panel.anchor_right = 1.0
	panel.offset_left = -380
	panel.offset_right = -16
	panel.offset_top = 70
	panel.offset_bottom = -50
	# Don't capture clicks except inside this panel itself.
	panel.mouse_filter = Control.MOUSE_FILTER_PASS
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.08, 0.09, 0.12, 0.97)
	sb.border_color = Color(1.0, 0.85, 0.55)
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.content_margin_left = 12
	sb.content_margin_right = 12
	sb.content_margin_top = 12
	sb.content_margin_bottom = 12
	panel.add_theme_stylebox_override("panel", sb)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 8)
	panel.add_child(root)

	# Title + close (✕) row.
	var title_row := HBoxContainer.new()
	var title := Label.new()
	title.text = "Retarget rig — %s" % n
	title.add_theme_font_size_override("font_size", 16)
	title.add_theme_color_override("font_color", Color(1.0, 0.85, 0.55))
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_row.add_child(title)
	var btn_x := Button.new()
	btn_x.text = "✕"
	btn_x.custom_minimum_size = Vector2(32, 0)
	btn_x.pressed.connect(_on_rig_panel_closed)
	title_row.add_child(btn_x)
	root.add_child(title_row)

	var blurb := Label.new()
	blurb.text = ("Click 📌 next to a row, then click a yellow marker in the 3D "
		+ "preview to bind that bone. (none) means the track is dropped.")
	blurb.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	blurb.add_theme_color_override("font_color", Color(0.85, 0.85, 0.78))
	blurb.add_theme_font_size_override("font_size", 11)
	root.add_child(blurb)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(scroll)
	var vb := VBoxContainer.new()
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.add_theme_constant_override("separation", 3)
	scroll.add_child(vb)

	for mixamo in RigStore.MIXAMO_BONES:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 4)
		var lbl := Label.new()
		lbl.text = _MIXAMO_LABEL_OF.get(mixamo, mixamo)
		lbl.custom_minimum_size = Vector2(108, 0)
		lbl.add_theme_color_override("font_color", Color(0.85, 0.85, 0.78))
		lbl.add_theme_font_size_override("font_size", 11)
		row.add_child(lbl)
		var opt := OptionButton.new()
		opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		opt.add_theme_font_size_override("font_size", 11)
		opt.add_item("(none)", 0)
		for i in available_bones.size():
			opt.add_item(available_bones[i], i + 1)
		var preset: String = String(current.get(mixamo, ""))
		if preset == "":
			preset = _auto_suggest_bone(mixamo, available_bones)
		var sel_idx: int = 0
		if preset != "":
			var b_idx: int = available_bones.find(preset)
			if b_idx >= 0:
				sel_idx = b_idx + 1
		opt.select(sel_idx)
		row.add_child(opt)
		var btn_pin := Button.new()
		btn_pin.text = "📌"
		btn_pin.tooltip_text = ("Click, then click a yellow marker in the 3D "
			+ "preview to assign that bone to this slot.")
		btn_pin.custom_minimum_size = Vector2(32, 0)
		btn_pin.pressed.connect(_on_pick_in_3d.bind(mixamo))
		row.add_child(btn_pin)
		vb.add_child(row)
		_rig_dropdowns[mixamo] = opt

	# Two compact rows of action buttons so they fit in the narrow panel.
	var actions1 := HBoxContainer.new()
	actions1.add_theme_constant_override("separation", 6)
	var btn_auto := Button.new()
	btn_auto.text = "Auto-suggest"
	btn_auto.tooltip_text = ("Best-guess from bone names + positions. NOT applied "
		+ "until you Save — review and fix wrong rows first.")
	btn_auto.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn_auto.pressed.connect(_on_rig_auto_detect.bind(available_bones))
	actions1.add_child(btn_auto)
	var btn_clear := Button.new()
	btn_clear.text = "Clear"
	btn_clear.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn_clear.pressed.connect(_on_rig_clear_all)
	actions1.add_child(btn_clear)
	var btn_wipe := Button.new()
	btn_wipe.text = "Wipe saved"
	btn_wipe.tooltip_text = ("Erase any rig.json on disk and rebuild the preview "
		+ "with no animations. Use when a saved rig is deforming the body.")
	btn_wipe.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn_wipe.pressed.connect(_on_rig_wipe_saved)
	actions1.add_child(btn_wipe)
	root.add_child(actions1)

	# Preview-walk toggle — drives the saved rig's leg/arm bones in a sin
	# pattern so the user can verify their bone picks animate correctly
	# WITHOUT having to leave the customizer and run the full game.
	var btn_preview := CheckButton.new()
	btn_preview.text = "▶  Preview walk"
	btn_preview.tooltip_text = ("Toggle on to make the preview body walk "
		+ "using whatever rig is currently selected (saved or in-progress).")
	btn_preview.button_pressed = _preview_walking
	btn_preview.toggled.connect(_on_preview_walk_toggled)
	root.add_child(btn_preview)

	var actions2 := HBoxContainer.new()
	actions2.add_theme_constant_override("separation", 6)
	var btn_save := Button.new()
	btn_save.text = "Save (this villager)"
	btn_save.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn_save.pressed.connect(_on_rig_save.bind(null, n, available_bones, false))
	actions2.add_child(btn_save)
	var btn_save_all := Button.new()
	btn_save_all.text = "Save → all"
	btn_save_all.tooltip_text = ("Save under _default. Every villager without "
		+ "their own rig falls back to this one.")
	btn_save_all.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn_save_all.pressed.connect(_on_rig_save.bind(null, n, available_bones, true))
	actions2.add_child(btn_save_all)
	root.add_child(actions2)

	# Pick-mode status banner. Appears at the TOP of the customize Control,
	# clear of both the panel and the viewport, so the user always sees it.
	if _pick_status == null:
		_pick_status = Label.new()
		_pick_status.anchor_left = 0.0
		_pick_status.anchor_right = 1.0
		_pick_status.offset_left = 220
		_pick_status.offset_right = -400
		_pick_status.offset_top = 70
		_pick_status.offset_bottom = 96
		_pick_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_pick_status.add_theme_font_size_override("font_size", 14)
		add_child(_pick_status)
	_pick_status.text = "click 📌 then click a marker"
	_pick_status.modulate = Color(1.0, 0.92, 0.55, 0.85)

	# Markers on; the body keeps slowly rotating until pick mode arms.
	_set_bone_markers_visible(true)
	add_child(panel)
	_rig_panel = panel


func _on_rig_panel_closed() -> void:
	_picking_for_mixamo = ""
	_preview_walking = false
	_set_bone_markers_visible(false)
	if _pick_status != null:
		_pick_status.text = ""
	if _rig_panel != null and is_instance_valid(_rig_panel):
		_rig_panel.queue_free()
		_rig_panel = null


func _on_preview_walk_toggled(on: bool) -> void:
	_preview_walking = on
	if not on and _preview_body != null and is_instance_valid(_preview_body):
		_preview_body._drive_procedural_idle()


func _on_pick_in_3d(mixamo: String) -> void:
	_picking_for_mixamo = mixamo
	if _pick_status != null:
		var label_text: String = _MIXAMO_LABEL_OF.get(mixamo, mixamo)
		_pick_status.text = "click a yellow marker in the preview to assign → %s" % label_text
		_pick_status.modulate = Color(1.0, 0.92, 0.55, 1.0)


func _auto_suggest_bone(mixamo_bone: String, source_bones: Array) -> String:
	var hints: Array = _AUTO_SUGGEST.get(mixamo_bone, [])
	for hint in hints:
		var lower_hint: String = String(hint).to_lower()
		for src in source_bones:
			if String(src).to_lower().find(lower_hint) >= 0:
				return src
	return ""


func _on_rig_clear_all() -> void:
	for mixamo in _rig_dropdowns:
		_rig_dropdowns[mixamo].select(0)


func _on_rig_wipe_saved() -> void:
	# Nuclear option: delete rig.json from disk and rebuild the preview with
	# no animations applied. The body returns to its rest pose. Useful when
	# a saved rig is deforming the character beyond recognition.
	RigStore.erase_all()
	_on_rig_clear_all()
	_rebuild_preview_body()
	if _pick_status != null:
		_pick_status.text = "saved rig wiped — body restored to rest pose"
		_pick_status.modulate = Color(0.65, 1.0, 0.70)


func _on_rig_auto_detect(available_bones: Array) -> void:
	# Run the position-based heuristic and push results into the dropdowns.
	if _preview_body == null or not is_instance_valid(_preview_body):
		return
	var detected: Dictionary = ModelLoader.auto_detect_rig(_preview_body)
	for mixamo in _rig_dropdowns:
		var opt: OptionButton = _rig_dropdowns[mixamo]
		var target: String = String(detected.get(mixamo, ""))
		var idx: int = 0  # (none)
		if target != "":
			var b_idx: int = available_bones.find(target)
			if b_idx >= 0:
				idx = b_idx + 1
		opt.select(idx)
	_flash_save_label("auto-detected — verify before saving", Color(1.0, 0.85, 0.55))


func _on_rig_save(_unused_dialog, villager_name: String,
		available_bones: Array, apply_to_all: bool) -> void:
	var data: Dictionary = RigStore.read_all()
	var record: Dictionary = {}
	for mixamo in _rig_dropdowns:
		var opt: OptionButton = _rig_dropdowns[mixamo]
		var idx: int = opt.selected
		if idx <= 0:
			record[mixamo] = ""
		else:
			record[mixamo] = available_bones[idx - 1]
	# When "Save → all" is chosen, write under the magic _default key —
	# RigStore.entry_for() falls back to it for any villager without a
	# specific entry.
	var key: String = "_default" if apply_to_all else villager_name
	data[key] = record
	if RigStore.write_all(data):
		var msg: String = ("rig saved → all villagers" if apply_to_all
			else "rig saved — rebuilding preview")
		_flash_save_label(msg, Color(0.65, 1.0, 0.70))
		_rebuild_preview_body()
	else:
		_flash_save_label("could not save rig", Color(1.0, 0.55, 0.55))


func _on_show_import_help() -> void:
	# A modal explaining where to drop custom GLBs. Built on demand and freed
	# on close. Shows the actual on-disk folder path so the user can paste it
	# into Explorer directly.
	var n: String = VILLAGER_NAMES[_selected_index]
	var lower: String = n.to_lower()
	var folder: String = ModelLoader.absolute_models_path()
	var dialog := AcceptDialog.new()
	dialog.title = "Import a custom character"
	dialog.dialog_autowrap = true
	dialog.size = Vector2i(680, 540)
	dialog.dialog_text = (
		"Drop a .glb or .gltf into:\n"
		+ "    " + folder + "\n\n"
		+ "Pick the right file name for the slot you want to replace:\n"
		+ "    villager_" + lower + ".glb       — replaces just %s\n" % n
		+ "    villager_default.glb       — replaces every villager\n"
		+ "    house_<index>.glb          — replaces a specific house (0..11)\n"
		+ "    car.glb / tree.glb / streetlight.glb\n\n"
		+ "After dropping the file:\n"
		+ "    1. Open the project in the Godot editor (run play.bat /play.ps1)\n"
		+ "    2. Wait for it to import the asset (a one-off operation per file)\n"
		+ "    3. Press Play. Watch the console — it prints a line\n"
		+ "       \"[Echo/ModelLoader] villager:%s ← loaded res://models/...\"\n" % n
		+ "       when your file is found.\n\n"
		+ "Authoring tips:\n"
		+ "    • origin at the floor between the feet, ~1.7m tall\n"
		+ "    • forward = -Z — green arrow in this preview shows it\n"
		+ "    • include an AnimationPlayer with clips named:\n"
		+ "          idle, walk, sleep_loop, downed_loop, recoil,\n"
		+ "          sit_idle, phone_idle, shower_idle,\n"
		+ "          at_register, at_desk, pour\n"
		+ "    • missing clips fall back to idle silently\n"
		+ "    • full Blender + Mixamo step-by-step in EchoGame/models/README.md\n\n"
		+ "Color customization (this menu) only repaints the procedural body.\n"
		+ "Imported meshes use their own materials — expose colors as material\n"
		+ "parameters in your DCC tool if you want them recolorable.\n\n"
		+ "Full reference: EchoGame/models/README.md"
	)
	add_child(dialog)
	dialog.popup_centered()
	dialog.confirmed.connect(dialog.queue_free)
	dialog.canceled.connect(dialog.queue_free)


func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_ESCAPE:
				_on_back()


# ----- helpers -----

func _decode(arr: Array) -> Color:
	if arr.size() < 3:
		return Color.WHITE
	return Color(float(arr[0]), float(arr[1]), float(arr[2]))


func _color_or_default(rec: Dictionary, key: String, default: Color) -> Color:
	if rec.has(key) and typeof(rec[key]) == TYPE_ARRAY:
		return _decode(rec[key])
	return default


func _default_skin_for(n: String) -> Color:
	# Match villager_body.gd's deterministic per-name skin tone so the picker
	# starts at the body's current color when no override exists.
	var rng := RandomNumberGenerator.new()
	rng.seed = abs(n.hash())
	# burn the head_scale roll so we land on the same skin values
	rng.randf_range(0.92, 1.10)
	return Color(rng.randf_range(0.70, 0.94),
		rng.randf_range(0.55, 0.78),
		rng.randf_range(0.45, 0.65))


func _default_hair_for(n: String) -> Color:
	var rng := RandomNumberGenerator.new()
	rng.seed = abs(n.hash())
	# Burn rolls in the same order the body uses: head_scale, skin r/g/b.
	rng.randf_range(0.92, 1.10)
	rng.randf_range(0.70, 0.94)
	rng.randf_range(0.55, 0.78)
	rng.randf_range(0.45, 0.65)
	var hair_options := [
		Color(0.18, 0.12, 0.08),
		Color(0.42, 0.28, 0.16),
		Color(0.62, 0.50, 0.30),
		Color(0.30, 0.20, 0.16),
		Color(0.55, 0.40, 0.22),
	]
	return hair_options[rng.randi() % hair_options.size()]


func _flash_save_label(text: String, color: Color) -> void:
	if _save_label == null:
		return
	_save_label.text = text
	color.a = 1.0
	_save_label.add_theme_color_override("font_color", color)
	var tw := _save_label.create_tween()
	tw.tween_property(_save_label, "theme_override_colors/font_color:a", 0.0, 1.6)
