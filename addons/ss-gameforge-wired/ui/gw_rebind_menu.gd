class_name GWRebindMenu extends PanelContainer
## Ready-made control remapping screen for one player.
##
## Lists the player's actions by category, one row per action (two for an axis:
## its positive and negative side) and one button per binding slot. Pressing a
## slot captures the player's next input as the new binding; right-click clears
## it. Conflicts are reported or swapped, "Reset to defaults" restores the
## templates, and every change can be saved straight away.
##
## Style it with a regular Godot Theme. Besides the stock types it uses the
## type variations GWRebindCategory (Label), GWRebindAction (Label),
## GWRebindColumn (Label), GWRebindSlot (Button) and GWRebindStatus (Label).
##
## With slot_devices each column takes one device type, for the usual
## "Keyboard / Mouse | Gamepad" layout: a column shows the bindings of its type
## (wherever they sit in the action's list) and only listens to that type.

## The player clicked "Back" or pressed ui_cancel while not listening.
signal closed
## A slot got a new binding, or was cleared.
signal binding_changed(action_name: String, slot: int, negative: bool)
## The new binding is also used by other actions of the same player.
signal conflict_detected(action_name: String, conflicting_actions: Array[String])

## What to do when the captured input is already bound to other actions.
## Covers other actions and the other slots or side of the same action.
enum ConflictPolicy {
	SWAP,    ## The clashing slot takes the binding this slot had before; extra clashes are cleared.
	REJECT,  ## The new input is refused; this slot keeps what it had.
	ALLOW,   ## Both keep the input (show a warning). For inputs shared across contexts.
}

## Player whose bindings are shown.
@export var player_id: int = 0:
	set(value):
		player_id = value
		if is_node_ready():
			refresh()
## One column per entry, each fixed to a device type, e.g.
## [KEYBOARD_MOUSE, GAMEPAD]. A column shows the bindings of its type wherever
## they sit in the list, and only listens to that type, however the slot was
## opened. Empty = the classic layout: `slots` columns by list position.
@export var slot_devices: Array[GWInputManager.RebindDevice] = []:
	set(value):
		slot_devices = value
		if is_node_ready():
			refresh()
## Binding slots shown per row. An action with a lower max_bindings shows fewer.
## Ignored when slot_devices is set.
@export_range(1, 4) var slots: int = 2:
	set(value):
		slots = value
		if is_node_ready():
			refresh()
## Only these categories, in this order. Empty = every category.
@export var categories: Array[String] = []
## Only actions in one of these action maps (actions with no map always show).
## Empty = every map.
@export var maps: Array[String] = []
## Show actions with allow_rebind = false, disabled.
@export var show_locked_actions: bool = false
@export var conflict_policy: ConflictPolicy = ConflictPolicy.SWAP
## Seconds to wait for an input before giving up. 0 = wait forever (Escape
## always cancels).
@export_range(0.0, 30.0, 0.5) var listen_timeout: float = 5.0
## Save every change with save_all_profiles().
@export var auto_save: bool = true
## File used by auto_save. Empty = the manager's default (user://gw_bindings.json).
@export var save_path: String = ""
## Focus the first slot whenever the menu is shown, for gamepad navigation.
@export var focus_on_show: bool = true

@export_group("Glyphs")
## Show icons in the slots. Uses glyph_set, or the bundled default set when
## glyph_set is empty. Off = text labels only.
@export var show_glyphs: bool = true:
	set(value):
		show_glyphs = value
		if is_node_ready():
			refresh()
## Your own icons. Empty = the bundled default set. Give it the default set as
## `fallback` to replace only some images.
@export var glyph_set: GWGlyphSet:
	set(value):
		glyph_set = value
		if is_node_ready():
			refresh()
## Pad family used for pad names and icons. Auto follows the pad the player is
## using, and the menu updates when they switch.
@export_enum("Auto:-1", "Generic:0", "Xbox:1", "PlayStation:2", "Switch:3") var pad_family: int = -1:
	set(value):
		pad_family = value
		if is_node_ready():
			refresh()
## Icon height in the slots, in pixels.
@export var glyph_size: int = 40

@export_group("Texts")
@export var title_text: String = "Controls"
@export var listening_text: String = "Press a key or button… (Esc to cancel)"
@export var empty_slot_text: String = "—"
## Column headers for slot_devices.
@export var keyboard_mouse_text: String = "Keyboard / Mouse"
@export var gamepad_text: String = "Gamepad"
@export var any_device_text: String = ""
## ALLOW. %s = the clashing rows.
@export var conflict_text: String = "Also used by: %s"
## SWAP. %s = the clashing rows.
@export var swapped_text: String = "Swapped with: %s"
## REJECT. %s = the clashing rows.
@export var rejected_text: String = "Already used by: %s"
@export var reset_text: String = "Reset to defaults"
@export var back_text: String = "Back"

@onready var _title: Label = %Title
@onready var _list: VBoxContainer = %List
@onready var _status: Label = %Status
@onready var _reset: Button = %Reset
@onready var _back: Button = %Back

# slot Button -> {"action", "slot" (binding index), "negative", "column", "device"}
var _slot_info: Dictionary = {}
var _listening_button: Button
var _previous: GWBinding
var _captured: GWBinding
var _shown_family := -2
var _timer: Timer
var _watched_player: GWPlayer
var _external_refresh_queued := false


func _ready() -> void:
	_timer = Timer.new()
	_timer.one_shot = true
	_timer.timeout.connect(_on_listen_timeout)
	add_child(_timer)
	_reset.pressed.connect(reset_to_defaults)
	_back.pressed.connect(func(): closed.emit())
	visibility_changed.connect(_on_visibility_changed)
	_connect_manager.call_deferred()
	refresh()


## Rebuilds the list from the player's current bindings.
func refresh() -> void:
	_title.text = tr(title_text)
	_reset.text = tr(reset_text)
	_back.text = tr(back_text)
	for child in _list.get_children():
		_list.remove_child(child)
		child.queue_free()
	_slot_info.clear()
	_listening_button = null
	_shown_family = _family()
	var player := _player()
	_watch_player(player)
	if player == null:
		_set_status("")
		return
	var groups := _grouped_actions(player)
	for category in groups:
		var header := Label.new()
		header.text = tr(category)
		header.theme_type_variation = &"GWRebindCategory"
		_list.add_child(header)
		var grid := GridContainer.new()
		grid.columns = 1 + _column_count()
		_list.add_child(grid)
		if not slot_devices.is_empty():
			_add_column_headers(grid)
		for action: GWAction in groups[category]:
			if action.action_type == GWAction.ActionType.AXIS:
				_add_row(grid, action, false)
				_add_row(grid, action, true)
			else:
				_add_row(grid, action, false)
	if focus_on_show and is_visible_in_tree():
		focus_first_slot()


## Restores the player's default bindings (and saves, with auto_save).
func reset_to_defaults() -> void:
	var manager := GWInputManager.i
	if manager == null:
		return
	if manager.is_listening_for_rebind():
		manager.cancel_rebind_listen()
	manager.reset_player_to_defaults(player_id)
	_save()
	refresh()
	_set_status("")


## Moves focus to the first slot button.
func focus_first_slot() -> void:
	for button in _slot_info:
		if not (button as Button).disabled:
			(button as Button).grab_focus()
			return


## True while the menu waits for the player's input.
func is_listening() -> bool:
	return _listening_button != null


func _unhandled_input(event: InputEvent) -> void:
	if not is_visible_in_tree() or is_listening():
		return
	if event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		closed.emit()


func _column_count() -> int:
	return slots if slot_devices.is_empty() else slot_devices.size()


func _add_column_headers(grid: GridContainer) -> void:
	grid.add_child(Control.new())
	for device in slot_devices:
		var header := Label.new()
		header.theme_type_variation = &"GWRebindColumn"
		header.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		header.text = tr({
			GWInputManager.RebindDevice.KEYBOARD_MOUSE: keyboard_mouse_text,
			GWInputManager.RebindDevice.GAMEPAD: gamepad_text,
		}.get(device, any_device_text))
		grid.add_child(header)


# Binding index shown in each column (-1 = empty). Classic layout: column i is
# index i. With slot_devices: typed columns take, in order, the bindings of
# their type; ANY/ACTIVE columns take what is left.
func _column_indices(list: Array[GWBinding]) -> Array[int]:
	var out: Array[int] = []
	if slot_devices.is_empty():
		for i in slots:
			out.append(i if i < list.size() else -1)
		return out
	out.resize(slot_devices.size())
	out.fill(-1)
	var taken := {}
	for pass_typed in [true, false]:
		for c in slot_devices.size():
			var device: int = slot_devices[c]
			var typed := device == GWInputManager.RebindDevice.KEYBOARD_MOUSE or device == GWInputManager.RebindDevice.GAMEPAD
			if typed != pass_typed:
				continue
			for i in list.size():
				if taken.has(i) or list[i] == null:
					continue
				if typed and list[i].is_gamepad() != (device == GWInputManager.RebindDevice.GAMEPAD):
					continue
				out[c] = i
				taken[i] = true
				break
	return out


func _add_row(grid: GridContainer, action: GWAction, negative: bool) -> void:
	var label := Label.new()
	label.text = _row_name(action, negative)
	label.theme_type_variation = &"GWRebindAction"
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if action.description != "":
		label.tooltip_text = tr(action.description)
		label.mouse_filter = Control.MOUSE_FILTER_PASS
	grid.add_child(label)
	var list := action.negative_bindings if negative else action.bindings
	var columns := _column_count()
	var typed := not slot_devices.is_empty()
	var usable := columns if action.max_bindings <= 0 or typed else mini(columns, action.max_bindings)
	var full := action.max_bindings > 0 and list.size() >= action.max_bindings
	var indices := _column_indices(list)
	for c in columns:
		var index: int = indices[c]
		var button := Button.new()
		button.theme_type_variation = &"GWRebindSlot"
		button.custom_minimum_size.x = 120
		button.clip_text = true
		if c >= usable:
			button.visible = false
			button.disabled = true
		elif typed:
			# An empty typed column appends, unless the action is already full.
			button.disabled = not action.allow_rebind or (index < 0 and full)
		else:
			# A slot past the filled ones appends, so only the first empty one is usable.
			button.disabled = not action.allow_rebind or c > list.size()
		_dress_slot(button, list, index if typed else c)
		button.pressed.connect(_on_slot_pressed.bind(button))
		button.gui_input.connect(_on_slot_gui_input.bind(button))
		grid.add_child(button)
		var device: int = slot_devices[c] if typed else GWInputManager.RebindDevice.ACTIVE
		var slot := (index if index >= 0 else list.size()) if typed else c
		_slot_info[button] = {"action": action.action_name, "slot": slot, "negative": negative, "column": c, "device": device}


func _row_name(action: GWAction, negative: bool) -> String:
	var base := tr(action.display_name if action.display_name != "" else action.action_name)
	if action.action_type != GWAction.ActionType.AXIS:
		return base
	var side := action.negative_name if negative else action.positive_name
	if side == "":
		side = "−" if negative else "+"
	return "%s (%s)" % [base, tr(side)]


# Icon when the glyph set has one (the label goes to the tooltip), else the
# label for the current pad family.
func _dress_slot(button: Button, list: Array[GWBinding], i: int) -> void:
	if i < 0 or i >= list.size() or list[i] == null:
		button.text = tr(empty_slot_text)
		return
	var family := _family()
	var label := list[i].get_display_name(family)
	var glyphs := _glyphs()
	var tex := glyphs.texture_for(list[i], family) if glyphs != null else null
	if tex == null:
		button.text = label
		return
	button.icon = tex
	button.expand_icon = true
	button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	button.custom_minimum_size.y = glyph_size + 8
	button.tooltip_text = label


func _glyphs() -> GWGlyphSet:
	if not show_glyphs:
		return null
	return glyph_set if glyph_set != null else GWGlyphSet.get_default()


## Pad family the menu is showing: pad_family, or the player's own in Auto.
func _family() -> int:
	if pad_family >= 0:
		return pad_family
	return GWInputManager.i.get_pad_family(player_id) if GWInputManager.i != null else 0


func _grouped_actions(player: GWPlayer) -> Dictionary:
	var groups: Dictionary = {}
	for category in categories:
		groups[category] = []
	for action_name in player.actions:
		var action: GWAction = player.actions[action_name]
		if not action.allow_rebind and not show_locked_actions:
			continue
		if not categories.is_empty() and not categories.has(action.category):
			continue
		if not _in_shown_maps(action):
			continue
		if not groups.has(action.category):
			groups[action.category] = []
		groups[action.category].append(action)
	for category in groups.keys():
		if (groups[category] as Array).is_empty():
			groups.erase(category)
	return groups


func _on_slot_pressed(button: Button) -> void:
	var manager := GWInputManager.i
	if manager == null or is_listening() or manager.is_listening_for_rebind():
		return
	var info: Dictionary = _slot_info[button]
	var action := _action(info["action"])
	if action == null:
		return
	var list := action.negative_bindings if info["negative"] else action.bindings
	_previous = list[info["slot"]].duplicate() if info["slot"] < list.size() else null
	if not manager.start_rebind_listen(player_id, info["action"], info["slot"], info["negative"], info["device"]):
		return
	_listening_button = button
	button.text = "…"
	_set_status(tr(listening_text))
	if listen_timeout > 0.0:
		_timer.start(listen_timeout)


# Right-click clears a slot.
func _on_slot_gui_input(event: InputEvent, button: Button) -> void:
	var mb := event as InputEventMouseButton
	if mb == null or not mb.pressed or mb.button_index != MOUSE_BUTTON_RIGHT or is_listening():
		return
	var info: Dictionary = _slot_info[button]
	var player := _player()
	var action := _action(info["action"])
	if player == null or action == null or not action.allow_rebind:
		return
	var list := action.negative_bindings if info["negative"] else action.bindings
	if info["slot"] >= list.size():
		return
	player.remove_binding(info["action"], info["slot"], info["negative"])
	button.accept_event()
	_save()
	binding_changed.emit(info["action"], info["slot"], info["negative"])
	refresh()


func _connect_manager() -> void:
	var manager := GWInputManager.i
	if manager == null:
		push_warning("GWRebindMenu: no GWInputManager; create it before showing the menu.")
		return
	if not manager.binding_remapped.is_connected(_on_binding_remapped):
		manager.binding_remapped.connect(_on_binding_remapped)
		manager.rebind_cancelled.connect(_on_rebind_cancelled)
		manager.player_created.connect(func(pid): if pid == player_id: refresh())
		manager.active_device_changed.connect(_on_active_device_changed)
		manager.device_connected.connect(func(_id, _n): _refresh_family())
		manager.device_disconnected.connect(func(_id): _refresh_family())
	refresh()


# Only rebuild when the family on screen changes, not on every device switch.
func _on_active_device_changed(pid: int, _device_id: int) -> void:
	if pid == player_id:
		_refresh_family()


func _refresh_family() -> void:
	if pad_family >= 0 or is_listening() or not is_visible_in_tree():
		return
	if _family() != _shown_family:
		var focused := get_viewport().gui_get_focus_owner()
		var info: Dictionary = _slot_info.get(focused, {})
		refresh()
		if not info.is_empty():
			_focus_slot(info)


func _on_binding_remapped(pid: int, action_name: String) -> void:
	if pid != player_id:
		return
	if not is_listening():
		_queue_external_refresh()
		return
	var info: Dictionary = _slot_info[_listening_button]
	if info["action"] != action_name:
		return
	var action := _action(action_name)
	var list := action.negative_bindings if info["negative"] else action.bindings
	_captured = list[info["slot"]] if info["slot"] < list.size() else null
	_end_listen()
	var clashes := _clashes(info)
	var rejected := not clashes.is_empty() and conflict_policy == ConflictPolicy.REJECT
	if not clashes.is_empty():
		match conflict_policy:
			ConflictPolicy.SWAP:
				_swap(clashes)
			ConflictPolicy.REJECT:
				_restore_slot(info)
	_save()
	if not rejected:
		binding_changed.emit(action_name, info["slot"], info["negative"])
	refresh()
	_focus_slot(info)
	if not clashes.is_empty():
		var names: Array[String] = []
		var actions: Array[String] = []
		for c in clashes:
			var label := _row_name(_action(c["action"]), c["negative"])
			if not names.has(label):
				names.append(label)
			if not actions.has(c["action"]):
				actions.append(c["action"])
		conflict_detected.emit(action_name, actions)
		var text: String = {
			ConflictPolicy.SWAP: swapped_text,
			ConflictPolicy.REJECT: rejected_text,
			ConflictPolicy.ALLOW: conflict_text,
		}[conflict_policy]
		_set_status(tr(text) % ", ".join(names))


# Bindings changed outside a listen started here (load_all_profiles, a reset or
# set_binding called by the game, apply_dict): show them. A load remaps every
# action, so the rebuild is deferred and coalesced to one per frame.
func _queue_external_refresh() -> void:
	if _external_refresh_queued or not is_node_ready():
		return
	_external_refresh_queued = true
	_external_refresh.call_deferred()


func _external_refresh() -> void:
	_external_refresh_queued = false
	if is_listening() or not is_inside_tree():
		return
	var focused := get_viewport().gui_get_focus_owner()
	var info: Dictionary = _slot_info.get(focused, {})
	refresh()
	if not info.is_empty():
		_focus_slot(info)
	elif focused != null and is_instance_valid(focused) and focused.is_inside_tree():
		focused.grab_focus()


# GWPlayer.set_binding/remove_binding/apply_dict emit action_rebound on the
# player, not binding_remapped on the manager, so the shown player is watched too.
func _watch_player(player: GWPlayer) -> void:
	if player == _watched_player:
		return
	if _watched_player != null and is_instance_valid(_watched_player) and _watched_player.action_rebound.is_connected(_on_player_action_rebound):
		_watched_player.action_rebound.disconnect(_on_player_action_rebound)
	_watched_player = player
	if player != null:
		player.action_rebound.connect(_on_player_action_rebound)


func _on_player_action_rebound(_action_name: String) -> void:
	if not is_listening():
		_queue_external_refresh()


func _in_shown_maps(action: GWAction) -> bool:
	if maps.is_empty() or action.maps.is_empty():
		return true
	for m in action.maps:
		if maps.has(m):
			return true
	return false


# Every other slot of this player (other actions that can be in use at the same
# time, or another slot or side of the same action) holding the input just
# captured. Actions in maps that never overlap may share an input.
func _clashes(info: Dictionary) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	var player := _player()
	if player == null or _captured == null:
		return found
	var mine: GWAction = player.actions.get(info["action"])
	for other_name in player.actions:
		var other: GWAction = player.actions[other_name]
		if mine != null and other != mine and not mine.shares_map_with(other):
			continue
		for negative in [false, true]:
			var list := other.negative_bindings if negative else other.bindings
			for i in list.size():
				if other_name == info["action"] and negative == info["negative"] and i == info["slot"]:
					continue
				if list[i] != null and _captured.same_input(list[i]):
					found.append({"action": other_name, "negative": negative, "slot": i})
	return found


func _on_rebind_cancelled(pid: int) -> void:
	if pid != player_id or not is_listening():
		return
	var info: Dictionary = _slot_info[_listening_button]
	_end_listen()
	refresh()
	_set_status("")
	_focus_slot(info)


func _on_listen_timeout() -> void:
	if is_listening() and GWInputManager.i != null:
		GWInputManager.i.cancel_rebind_listen()


func _end_listen() -> void:
	_timer.stop()
	_listening_button = null
	_set_status("")


# Hands the slot's previous binding to every other action that had the new input.
# The first clashing slot takes the captured slot's previous binding; any other
# clash (or all of them, when the slot was empty) is cleared, so the input ends
# up doing one thing. Removal runs from the last slot so earlier indices stay valid.
func _swap(clashes: Array[Dictionary]) -> void:
	var player := _player()
	if player == null:
		return
	var give_back := _previous != null and not _previous.same_input(_captured)
	for k in range(clashes.size() - 1, -1, -1):
		var c: Dictionary = clashes[k]
		if k == 0 and give_back:
			player.set_binding(c["action"], c["slot"], _previous.duplicate(), c["negative"])
		else:
			player.remove_binding(c["action"], c["slot"], c["negative"])


# Puts back what the captured slot had before (or empties it).
func _restore_slot(info: Dictionary) -> void:
	var player := _player()
	if player == null:
		return
	if _previous != null:
		player.set_binding(info["action"], info["slot"], _previous.duplicate(), info["negative"])
	else:
		player.remove_binding(info["action"], info["slot"], info["negative"])


func _focus_slot(info: Dictionary) -> void:
	if not is_visible_in_tree():
		return
	for button in _slot_info:
		var other: Dictionary = _slot_info[button]
		if other["action"] == info["action"] and other["column"] == info["column"] and other["negative"] == info["negative"]:
			(button as Button).grab_focus()
			return


func _on_visibility_changed() -> void:
	if not is_visible_in_tree() and is_listening() and GWInputManager.i != null:
		GWInputManager.i.cancel_rebind_listen()
	elif is_visible_in_tree() and is_node_ready():
		refresh()


func _save() -> void:
	if not auto_save or GWInputManager.i == null:
		return
	if save_path == "":
		GWInputManager.i.save_all_profiles()
	else:
		GWInputManager.i.save_all_profiles(save_path)


func _set_status(text: String) -> void:
	_status.text = text
	_status.visible = text != ""


func _display(action_name: String) -> String:
	var action := _action(action_name)
	if action == null or action.display_name == "":
		return action_name
	return tr(action.display_name)


func _player() -> GWPlayer:
	var manager := GWInputManager.i
	return manager.get_player(player_id) if manager != null else null


func _action(action_name: String) -> GWAction:
	var player := _player()
	if player == null or not player.actions.has(action_name):
		return null
	return player.actions[action_name]
