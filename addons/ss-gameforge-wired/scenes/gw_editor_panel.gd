@tool
extends VBoxContainer

const GWConfig = preload("res://addons/ss-gameforge-wired/core/gw_config.gd")
const GWActionConfig = preload("res://addons/ss-gameforge-wired/core/gw_action_config.gd")

const DEFAULT_CONFIG_PATH := "res://gw_config.tres"

var _config: GWConfig = null
var _current_action: GWActionConfig = null

# --- UI references ---
@onready var mode_option: OptionButton = $ModeRow/ModeOption
@onready var max_players_row: HBoxContainer = $MaxPlayersRow
@onready var max_players_spin: SpinBox = $MaxPlayersRow/MaxPlayersSpin
@onready var action_list: ItemList = $MainSplit/LeftPanel/ActionList
@onready var path_edit: LineEdit = $PathRow/PathEdit
@onready var status_label: Label = $StatusLabel

# Properties panel
@onready var prop_placeholder: Label = $MainSplit/RightScroll/RightPanel/PropPlaceholder
@onready var prop_grid: GridContainer = $MainSplit/RightScroll/RightPanel/PropGrid
@onready var action_id_value_label: Label = $MainSplit/RightScroll/RightPanel/PropGrid/ActionIdValueLabel
@onready var prop_name: LineEdit = $MainSplit/RightScroll/RightPanel/PropGrid/PropName
@onready var prop_desc_name: LineEdit = $MainSplit/RightScroll/RightPanel/PropGrid/PropDescName
@onready var prop_description: LineEdit = $MainSplit/RightScroll/RightPanel/PropGrid/PropDescription
@onready var prop_category: LineEdit = $MainSplit/RightScroll/RightPanel/PropGrid/PropCategory
@onready var prop_maps: LineEdit = $MainSplit/RightScroll/RightPanel/PropGrid/PropMaps
@onready var prop_type: OptionButton = $MainSplit/RightScroll/RightPanel/PropGrid/PropType
@onready var prop_allow_rebind: CheckBox = $MainSplit/RightScroll/RightPanel/PropGrid/PropAllowRebind

# Axis-only rows
@onready var positive_name_text_label: Label = $MainSplit/RightScroll/RightPanel/PropGrid/PositiveNameTextLabel
@onready var prop_positive_name: LineEdit = $MainSplit/RightScroll/RightPanel/PropGrid/PropPositiveName
@onready var negative_name_text_label: Label = $MainSplit/RightScroll/RightPanel/PropGrid/NegativeNameTextLabel
@onready var prop_negative_name: LineEdit = $MainSplit/RightScroll/RightPanel/PropGrid/PropNegativeName

@onready var add_action_button: Button = $MainSplit/LeftPanel/ActionButtonsRow/AddActionButton
@onready var remove_action_button: Button = $MainSplit/LeftPanel/ActionButtonsRow/RemoveActionButton
@onready var load_button: Button = $PathRow/LoadButton
@onready var save_button: Button = $SaveButton

var _axis_rows: Array[Control] = []

const _WARN_COLOR := Color(1.0, 0.75, 0.35)
const _MUTED_COLOR := Color(0.65, 0.65, 0.65)
# Pad inputs offered by "+ Pad", so bindings can be added with no pad connected.
const _PAD_BUTTON_CHOICES: Array[JoyButton] = [
	JOY_BUTTON_A, JOY_BUTTON_B, JOY_BUTTON_X, JOY_BUTTON_Y,
	JOY_BUTTON_LEFT_SHOULDER, JOY_BUTTON_RIGHT_SHOULDER,
	JOY_BUTTON_BACK, JOY_BUTTON_START, JOY_BUTTON_GUIDE,
	JOY_BUTTON_LEFT_STICK, JOY_BUTTON_RIGHT_STICK,
	JOY_BUTTON_DPAD_UP, JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_DPAD_RIGHT,
]
const _PAD_AXIS_CHOICES := [
	[JOY_AXIS_LEFT_X, 1.0], [JOY_AXIS_LEFT_X, -1.0], [JOY_AXIS_LEFT_Y, -1.0], [JOY_AXIS_LEFT_Y, 1.0],
	[JOY_AXIS_RIGHT_X, 1.0], [JOY_AXIS_RIGHT_X, -1.0], [JOY_AXIS_RIGHT_Y, -1.0], [JOY_AXIS_RIGHT_Y, 1.0],
	[JOY_AXIS_TRIGGER_LEFT, 1.0], [JOY_AXIS_TRIGGER_RIGHT, 1.0],
]

# Built in code: extra action rows, the bindings editor and the config option.
var _prop_max_bindings: SpinBox
var _prop_behavior_checks: Array[CheckBox] = []
var _prop_hold_time: SpinBox
var _prop_double_tap_time: SpinBox
var _bindings_box: VBoxContainer
var _labels_check: CheckBox
# Capture in progress: {"negative": bool, "index": int (-1 = append)}; empty = idle.
var _listen: Dictionary = {}
var _populating := false

func _ready() -> void:
	_axis_rows = [
		positive_name_text_label,
		prop_positive_name,
		negative_name_text_label,
		prop_negative_name
	]
	
	max_players_spin.min_value = 2
	max_players_spin.max_value = 8
	max_players_spin.step = 1
	
	mode_option.item_selected.connect(_on_mode_changed)
	max_players_spin.value_changed.connect(_on_max_players_changed)
	action_list.item_selected.connect(_on_action_selected)
	add_action_button.pressed.connect(_on_add_action_pressed)
	remove_action_button.pressed.connect(_on_remove_action_pressed)
	load_button.pressed.connect(_load_or_new)
	save_button.pressed.connect(_on_save_pressed)

	prop_name.text_changed.connect(_on_prop_name_changed)
	prop_desc_name.text_changed.connect(_on_prop_desc_name_changed)
	prop_description.text_changed.connect(_on_prop_description_changed)
	prop_category.text_changed.connect(_on_prop_category_changed)
	prop_maps.text_changed.connect(_on_prop_maps_changed)
	prop_type.item_selected.connect(_on_type_changed)
	prop_positive_name.text_changed.connect(_on_prop_positive_name_changed)
	prop_negative_name.text_changed.connect(_on_prop_negative_name_changed)
	prop_allow_rebind.toggled.connect(_on_prop_allow_rebind_toggled)
	_build_extra_ui()
	set_process_input(false)
	_load_or_new()


# callbacks

func _on_mode_changed(index: int) -> void:
	if _config == null:
		return
	_config.set("player_mode", mode_option.get_item_id(index))
	_update_max_players_visibility()

func _on_max_players_changed(value: float) -> void:
	if _config == null:
		return
	_config.set("max_local_players", int(value))

func _on_action_selected(index: int) -> void:
	if _config == null:
		return
	var actions: Array[GWActionConfig] = _config.get("actions")
	if index >= 0 and index < actions.size():
		_populate_properties(actions[index])

func _on_add_action_pressed() -> void:
	if _config == null:
		return
	var actions: Array[GWActionConfig] = _config.get("actions")
	var new_action := GWActionConfig.new()
	new_action.action_id = _generate_unique_action_id(actions)
	new_action.action_name = _generate_unique_action_name(actions)
	new_action.display_name = "Action " + str(actions.size())
	new_action.description = "Hold to charge, press to dash..."
	actions.append(new_action)
	action_list.add_item(new_action.action_name)
	action_list.select(actions.size() - 1)
	_populate_properties(new_action)

func _on_remove_action_pressed() -> void:
	if _current_action == null or _config == null:
		return
	var actions: Array[GWActionConfig] = _config.get("actions")
	var index := actions.find(_current_action)
	if index != -1:
		actions.remove_at(index)
		action_list.remove_item(index)
		_current_action = null
		_cancel_listen()
		prop_placeholder.visible = true
		prop_grid.visible = false
		_bindings_box.visible = false

func _load_or_new() -> void:
	var file_path := path_edit.text.strip_edges()
	if file_path == "":
		file_path = DEFAULT_CONFIG_PATH
	path_edit.text = file_path

	if ResourceLoader.exists(file_path):
		var res := ResourceLoader.load(file_path, "", ResourceLoader.CACHE_MODE_IGNORE)
		if res is GWConfig:
			_config = res
			_populate_ui_from_config()
			status_label.text = "Config loaded from: " + file_path
			return
		else:
			status_label.text = "Error: Resource is not a valid GWConfig."

	_config = GWConfig.new()
	_populate_ui_from_config()
	if not ResourceLoader.exists(file_path):
		status_label.text = "New config created."

func _on_save_pressed() -> void:
	if _config == null:
		status_label.text = "Error: No config to save."
		return
	var file_path := path_edit.text.strip_edges()
	if file_path.is_empty():
		file_path = DEFAULT_CONFIG_PATH
	var err := ResourceSaver.save(_config, file_path)
	if err == OK:
		status_label.text = "Config saved to: " + file_path
	else:
		status_label.text = "Error saving config: " + str(err)

func _on_prop_name_changed(new_text: String) -> void:
	if _current_action == null:
		return
	_current_action.set("action_name", new_text)
	var actions: Array[GWActionConfig] = _config.get("actions")
	var index := actions.find(_current_action)
	if index != -1:
		action_list.set_item_text(index, new_text)

func _on_prop_desc_name_changed(new_text: String) -> void:
	if _current_action == null:
		return
	_current_action.set("display_name", new_text)

func _on_prop_description_changed(new_text: String) -> void:
	if _current_action == null:
		return
	_current_action.set("description", new_text)

func _on_prop_category_changed(new_text: String) -> void:
	if _current_action == null:
		return
	_current_action.set("category", new_text)

func _on_prop_maps_changed(new_text: String) -> void:
	if _current_action == null:
		return
	var maps := PackedStringArray()
	for part in new_text.split(",", false):
		var m := part.strip_edges()
		if m != "" and not maps.has(m):
			maps.append(m)
	_current_action.set("maps", maps)
	_refresh_bindings()

func _on_type_changed(index: int) -> void:
	if _current_action == null:
		return
	_current_action.set("action_type", prop_type.get_item_id(index))
	_update_axis_rows_visibility(_current_action.action_type)
	_refresh_bindings()

func _on_prop_positive_name_changed(new_text: String) -> void:
	if _current_action == null:
		return
	_current_action.set("positive_name", new_text)
	_refresh_bindings()

func _on_prop_negative_name_changed(new_text: String) -> void:
	if _current_action == null:
		return
	_current_action.set("negative_name", new_text)
	_refresh_bindings()

func _on_prop_allow_rebind_toggled(pressed: bool) -> void:
	if _current_action == null:
		return
	_current_action.set("allow_rebind", pressed)

# helpers

func _update_max_players_visibility() -> void:
	if _config == null:
		return
	max_players_row.visible = _config.get("player_mode") == GWConfig.PlayerMode.LOCAL_COOP

func _update_axis_rows_visibility(action_type: int) -> void:
	var is_axis := action_type == GWActionConfig.ActionType.AXIS
	for control in _axis_rows:
		control.visible = is_axis

func _populate_properties(action: GWActionConfig) -> void:
	_current_action = action
	prop_placeholder.visible = false
	prop_grid.visible = true
	
	action_id_value_label.text = action.action_id
	prop_name.text = action.action_name
	prop_desc_name.text = action.display_name
	prop_description.text = action.description
	prop_category.text = action.category
	prop_maps.text = ", ".join(action.maps)
	var type_index := prop_type.get_item_index(action.action_type)
	if type_index == -1:
		type_index = 0
	prop_type.select(type_index)
	prop_allow_rebind.button_pressed = action.allow_rebind
	_update_axis_rows_visibility(action.action_type)
	
	if action.action_type == GWActionConfig.ActionType.AXIS:
		prop_positive_name.text = action.positive_name
		prop_negative_name.text = action.negative_name

	_populating = true
	_prop_max_bindings.value = action.max_bindings
	for i in _prop_behavior_checks.size():
		_prop_behavior_checks[i].button_pressed = action.behaviors & (1 << i) != 0
	_prop_hold_time.value = action.hold_time
	_prop_double_tap_time.value = action.double_tap_time
	_populating = false
	_cancel_listen()
	_refresh_bindings()

func _populate_ui_from_config() -> void:
	if _config == null:
		return
	_current_action = null
	_cancel_listen()
	action_list.deselect_all()
	prop_placeholder.visible = true
	prop_grid.visible = false
	_bindings_box.visible = false
	_labels_check.set_pressed_no_signal(_config.use_button_labels)

	var mode_index := mode_option.get_item_index(_config.get("player_mode"))
	if mode_index == -1:
		mode_index = 0
	mode_option.select(mode_index)
	max_players_spin.value = int(_config.get("max_local_players")) if _config.get("player_mode") == GWConfig.PlayerMode.LOCAL_COOP else 2
	action_list.clear()
	var actions: Array[GWActionConfig] = _config.get("actions")
	_ensure_unique_action_ids(actions)
	for action in actions:
		action_list.add_item(action.action_name)
	_update_max_players_visibility()

func _generate_unique_action_id(actions: Array[GWActionConfig]) -> String:
	var used_ids := {}
	for action in actions:
		used_ids[str(action.action_id)] = true
	while true:
		var candidate := "act_%d_%x" % [Time.get_ticks_usec(), randi() & 0xfffff]
		if not used_ids.has(candidate):
			return candidate
	return ""

func _generate_unique_action_name(actions: Array[GWActionConfig]) -> String:
	var used_names := {}
	for action in actions:
		used_names[str(action.action_name)] = true
	var idx := actions.size()
	while true:
		var candidate := "action_%d" % idx
		if not used_names.has(candidate):
			return candidate
		idx += 1
	return ""

func _ensure_unique_action_ids(actions: Array[GWActionConfig]) -> void:
	var used_ids := {}
	for action in actions:
		var current_id := str(action.action_id).strip_edges()
		if current_id.is_empty() or used_ids.has(current_id):
			current_id = _generate_unique_action_id(actions)
			action.action_id = current_id
		used_ids[current_id] = true


# --- Extra properties and the bindings editor ---

func _build_extra_ui() -> void:
	_prop_max_bindings = _spin(0, 8, 1, "")
	_prop_max_bindings.tooltip_text = "Binding slots per side. 0 = unlimited."
	_prop_max_bindings.value_changed.connect(func(v):
		if _current_action and not _populating:
			_current_action.max_bindings = int(v)
			_refresh_bindings())
	_grid_row("Max Bindings", _prop_max_bindings)

	var flags := HBoxContainer.new()
	for i in 3:
		var c := CheckBox.new()
		c.text = ["Hold", "Tap", "Double tap"][i]
		c.toggled.connect(func(on):
			if _current_action and not _populating:
				_current_action.behaviors = (_current_action.behaviors | (1 << i)) if on else (_current_action.behaviors & ~(1 << i)))
		flags.add_child(c)
		_prop_behavior_checks.append(c)
	flags.tooltip_text = "Timing behaviors this action detects (long press, tap, double tap). None by default."
	_grid_row("Behaviors", flags)

	_prop_hold_time = _spin(0.05, 5.0, 0.05, " s")
	_prop_hold_time.value_changed.connect(func(v):
		if _current_action and not _populating:
			_current_action.hold_time = v)
	_grid_row("Hold Time", _prop_hold_time)
	_prop_double_tap_time = _spin(0.05, 2.0, 0.05, " s")
	_prop_double_tap_time.value_changed.connect(func(v):
		if _current_action and not _populating:
			_current_action.double_tap_time = v)
	_grid_row("Double Tap Time", _prop_double_tap_time)

	_bindings_box = VBoxContainer.new()
	_bindings_box.name = "BindingsBox"
	_bindings_box.visible = false
	prop_grid.add_sibling(_bindings_box)

	var labels_row := HBoxContainer.new()
	var labels_title := Label.new()
	labels_title.text = "Pad Buttons"
	labels_title.custom_minimum_size = Vector2(90, 0)
	labels_row.add_child(labels_title)
	_labels_check = CheckBox.new()
	_labels_check.text = "Read face buttons by printed letter (use_button_labels)"
	_labels_check.tooltip_text = "Off: by position (Nintendo pads name the left button Y). On: X is the button printed X on every pad."
	_labels_check.toggled.connect(func(on):
		if _config:
			_config.use_button_labels = on)
	labels_row.add_child(_labels_check)
	max_players_row.add_sibling(labels_row)


func _spin(lo: float, hi: float, step: float, suffix: String) -> SpinBox:
	var sp := SpinBox.new()
	sp.min_value = lo
	sp.max_value = hi
	sp.step = step
	sp.suffix = suffix
	return sp


func _grid_row(title: String, control: Control) -> void:
	var l := Label.new()
	l.text = title
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	prop_grid.add_child(l)
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	prop_grid.add_child(control)


func _bindings_of(negative: bool) -> Array[GWBinding]:
	return _current_action.default_negative_bindings if negative else _current_action.default_bindings


func _side_full(negative: bool) -> bool:
	return _current_action.max_bindings > 0 and _bindings_of(negative).size() >= _current_action.max_bindings


func _refresh_bindings() -> void:
	for c in _bindings_box.get_children():
		_bindings_box.remove_child(c)
		c.queue_free()
	_bindings_box.visible = _current_action != null
	if _current_action == null:
		return
	_bindings_box.add_child(HSeparator.new())
	var title := Label.new()
	title.text = "Default Bindings"
	title.add_theme_color_override("font_color", Color(0.76737565, 0.8808251, 1, 1))
	title.add_theme_font_size_override("font_size", 11)
	_bindings_box.add_child(title)
	if _current_action.action_type == GWActionConfig.ActionType.AXIS:
		_build_side(false, "Positive (+1)%s" % _suffix(_current_action.positive_name))
		_build_side(true, "Negative (-1)%s" % _suffix(_current_action.negative_name))
	else:
		_build_side(false, "")
	var warnings := _conflicts()
	for w in warnings:
		var l := Label.new()
		l.text = "⚠ " + w
		l.add_theme_color_override("font_color", _WARN_COLOR)
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_bindings_box.add_child(l)


func _suffix(n: String) -> String:
	return "" if n.strip_edges() == "" else " — " + n


func _build_side(negative: bool, heading: String) -> void:
	if heading != "":
		var h := Label.new()
		h.text = heading
		_bindings_box.add_child(h)
	var list := _bindings_of(negative)
	if list.is_empty():
		var none := Label.new()
		none.text = "No bindings."
		none.add_theme_color_override("font_color", _MUTED_COLOR)
		_bindings_box.add_child(none)
	for i in list.size():
		_bindings_box.add_child(_binding_row(list[i], negative, i))
	var add_row := HBoxContainer.new()
	var capture := Button.new()
	var listening_here: bool = not _listen.is_empty() and _listen.negative == negative and _listen.index == -1
	capture.text = "Press any input… (Esc cancels)" if listening_here else "+ Capture"
	capture.tooltip_text = "Then press a key, mouse button or pad input."
	capture.disabled = _side_full(negative) and not listening_here
	capture.pressed.connect(func(): _toggle_listen(negative, -1))
	add_row.add_child(capture)
	var pad := MenuButton.new()
	pad.text = "+ Pad"
	pad.flat = false
	pad.tooltip_text = "Pick a pad input without a pad connected."
	pad.disabled = _side_full(negative)
	var popup := pad.get_popup()
	var choices: Array[GWBinding] = []
	for b in _PAD_BUTTON_CHOICES:
		choices.append(GWBinding.from_joy_button(b))
	for a in _PAD_AXIS_CHOICES:
		choices.append(GWBinding.from_joy_axis(a[0], a[1]))
	for i in choices.size():
		popup.add_item(_pad_name(choices[i]), i)
	popup.id_pressed.connect(func(id): _add_binding(choices[id], negative, -1))
	add_row.add_child(pad)
	if _side_full(negative):
		var full := Label.new()
		full.text = "Max %d" % _current_action.max_bindings
		full.add_theme_color_override("font_color", _MUTED_COLOR)
		add_row.add_child(full)
	_bindings_box.add_child(add_row)


func _binding_row(b: GWBinding, negative: bool, index: int) -> Control:
	var row := HBoxContainer.new()
	var listening_here: bool = not _listen.is_empty() and _listen.negative == negative and _listen.index == index
	var name_label := Label.new()
	name_label.text = "Press any input… (Esc cancels)" if listening_here else _pad_name(b)
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.tooltip_text = _family_names(b)
	name_label.mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_child(name_label)
	var kind := Label.new()
	kind.text = _device_kind(b)
	kind.add_theme_color_override("font_color", _MUTED_COLOR)
	row.add_child(kind)
	if b.type == GWBinding.BindingType.JOY_AXIS:
		var dz_label := Label.new()
		dz_label.text = "Deadzone"
		dz_label.add_theme_color_override("font_color", _MUTED_COLOR)
		row.add_child(dz_label)
		var dz := _spin(0.0, 0.95, 0.05, "")
		dz.custom_minimum_size.x = 80
		dz.value = b.deadzone
		dz.tooltip_text = "Axis values below this read as 0."
		dz.value_changed.connect(func(v): b.deadzone = v)
		row.add_child(dz)
	var replace := Button.new()
	replace.text = "Cancel" if listening_here else "Capture"
	replace.tooltip_text = "Replace with the next input you press."
	replace.pressed.connect(func(): _toggle_listen(negative, index))
	row.add_child(replace)
	var remove := Button.new()
	remove.text = "✕"
	remove.tooltip_text = "Remove this binding."
	remove.pressed.connect(func(): _remove_binding(negative, index))
	row.add_child(remove)
	return row


const _FACE_POSITION := {
	JOY_BUTTON_A: "bottom", JOY_BUTTON_B: "right", JOY_BUTTON_X: "left", JOY_BUTTON_Y: "top",
}


# Pad inputs by their Xbox name (LS ↓, LT), face buttons with their position,
# since that is what a binding reads: "Pad A (bottom)".
func _pad_name(b: GWBinding) -> String:
	if b.type == GWBinding.BindingType.JOY_BUTTON or b.type == GWBinding.BindingType.JOY_AXIS:
		var n := b.get_display_name(GWDevice.PadFamily.XBOX)
		if b.type == GWBinding.BindingType.JOY_BUTTON and _FACE_POSITION.has(b.joy_button):
			n += " (%s)" % _FACE_POSITION[b.joy_button]
		return n
	return b.get_display_name()


# Tooltip: how each pad family prints this input.
func _family_names(b: GWBinding) -> String:
	if b.type != GWBinding.BindingType.JOY_BUTTON and b.type != GWBinding.BindingType.JOY_AXIS:
		return b.get_display_name()
	var parts := []
	for fam in [1, 2, 3]:
		parts.append("%s: %s" % [["", "Xbox", "PlayStation", "Nintendo"][fam], b.get_display_name(fam).trim_prefix("Pad ")])
	return "  ·  ".join(parts)


func _device_kind(b: GWBinding) -> String:
	match b.type:
		GWBinding.BindingType.KEY: return "Keyboard"
		GWBinding.BindingType.MOUSE_BUTTON: return "Mouse"
		GWBinding.BindingType.JOY_BUTTON: return "Pad button"
		GWBinding.BindingType.JOY_AXIS: return "Pad axis"
	return ""


func _toggle_listen(negative: bool, index: int) -> void:
	if not _listen.is_empty() and _listen.negative == negative and _listen.index == index:
		_cancel_listen()
	else:
		_listen = {"negative": negative, "index": index}
		set_process_input(true)
		status_label.text = "Press a key, mouse button or pad input for '%s'. Esc cancels." % _current_action.action_name
	_refresh_bindings.call_deferred()


func _cancel_listen() -> void:
	if _listen.is_empty():
		return
	_listen = {}
	set_process_input(false)
	if is_inside_tree():
		_refresh_bindings.call_deferred()


func _input(event: InputEvent) -> void:
	if _listen.is_empty() or _current_action == null:
		return
	if event is InputEventKey and (event as InputEventKey).keycode == KEY_ESCAPE and event.is_pressed():
		get_viewport().set_input_as_handled()
		status_label.text = "Capture cancelled."
		_cancel_listen()
		return
	# Clicks on the panel's own buttons (Cancel, Capture) stay with the GUI.
	if event is InputEventMouseButton and _over_own_button():
		return
	var b := GWBinding.from_event(event)
	if b == null:
		return
	get_viewport().set_input_as_handled()
	var ctx := _listen
	_listen = {}
	set_process_input(false)
	_add_binding(b, ctx.negative, ctx.index)


func _over_own_button() -> bool:
	var hovered := get_viewport().gui_get_hovered_control()
	return hovered is BaseButton and is_ancestor_of(hovered)


## Adds (index -1) or replaces a default binding of the selected action. A
## binding already on that side is not added twice.
func _add_binding(b: GWBinding, negative: bool, index: int) -> void:
	if _current_action == null:
		return
	var list := _bindings_of(negative)
	# Not twice on one action: an axis can't push both ways with one input.
	for side in [false, true]:
		var other := _bindings_of(side)
		for i in other.size():
			if (side != negative or i != index) and other[i].same_input(b):
				status_label.text = "%s is already bound to '%s'." % [_pad_name(b), _current_action.action_name]
				_refresh_bindings.call_deferred()
				return
	if index >= 0 and index < list.size():
		if b.type == GWBinding.BindingType.JOY_AXIS and list[index].type == b.type:
			b.deadzone = list[index].deadzone  # keep the tuned deadzone
		list[index] = b
	elif _side_full(negative):
		status_label.text = "'%s' is at max bindings (%d)." % [_current_action.action_name, _current_action.max_bindings]
		_refresh_bindings.call_deferred()
		return
	else:
		list.append(b)
	status_label.text = "Bound %s to '%s'. Save Config to keep it." % [_pad_name(b), _current_action.action_name]
	_refresh_bindings.call_deferred()


func _remove_binding(negative: bool, index: int) -> void:
	var list := _bindings_of(negative)
	if index >= 0 and index < list.size():
		list.remove_at(index)
	_cancel_listen()
	_refresh_bindings.call_deferred()


func _maps_overlap(a: PackedStringArray, b: PackedStringArray) -> bool:
	if a.is_empty() or b.is_empty():
		return true
	for m in a:
		if b.has(m):
			return true
	return false


## Inputs of the selected action that another action sharing a map also uses.
func _conflicts() -> Array[String]:
	var out: Array[String] = []
	if _config == null or _current_action == null:
		return out
	var mine: Array[GWBinding] = []
	mine.append_array(_current_action.default_bindings)
	mine.append_array(_current_action.default_negative_bindings)
	for b in mine:
		var users: Array[String] = []
		for other in _config.actions:
			if other == _current_action or not _maps_overlap(_current_action.maps, other.maps):
				continue
			for ob in other.default_bindings + other.default_negative_bindings:
				if ob.same_input(b):
					users.append(other.display_name if other.display_name != "" else other.action_name)
					break
		if not users.is_empty():
			out.append("%s is also bound to %s." % [_pad_name(b), ", ".join(users)])
	return out
