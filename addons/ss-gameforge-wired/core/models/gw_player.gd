## A logical player with independent copies of all actions and its own device list.
## Uses RefCounted — not a Node — to avoid SceneTree coupling.
extends RefCounted
class_name GWPlayer

signal device_assigned(device_id: int)
signal device_unassigned(device_id: int)
signal action_rebound(action_name: String)
## The player pressed something on a different device than last time
## (-1 = keyboard/mouse). Use it to swap on-screen prompts.
signal active_device_changed(device_id: int)
## An action map was enabled or disabled for this player.
signal map_toggled(map_name: String, enabled: bool)
## The action has been held for its hold_time (once per press).
signal action_long_pressed(action_name: String)
## The action was released before its hold_time.
signal action_tapped(action_name: String)
## A tap started within double_tap_time of the previous tap's release.
signal action_double_tapped(action_name: String)

## Unique identifier for this player.
var player_id: int = 0
## Display name shown in the UI.
var player_name: String = ""
## IDs of gamepads exclusively assigned to this player.
var assigned_gamepads: Array[int] = []
## Whether this player processes keyboard and mouse events.
var accepts_keyboard: bool = false
## Whether this player also reads every connected gamepad that no other player
## has claimed with assign_gamepad(). Set for player 0 in SINGLE and ONLINE modes.
var accepts_any_gamepad: bool = false
## Private copies of all registered actions keyed by action_name.
var actions: Dictionary = {}
## Device this player last pressed something on (-1 = keyboard/mouse, -2 = none yet).
var last_device_id: int = -2

## Returns the gamepad ids an any-gamepad player may read. GWInputManager
## replaces it so pads owned by other players are left out.
var free_gamepads_source: Callable = func() -> Array: return Input.get_connected_joypads()

# Edge-detection state, fed by feed_event().
var _held: Dictionary = {}            # action_name -> bool
var _pressed_frames: Dictionary = {}  # action_name -> Vector2i(process_frame, physics_frame)
var _released_frames: Dictionary = {} # action_name -> Vector2i(process_frame, physics_frame)
var _last_event: InputEvent = null
var _last_event_pressed: Array[String] = []
var _last_event_released: Array[String] = []
var _warned_missing: Dictionary = {}
# Maps turned off for this player (map_name -> true). Every map starts enabled.
var _disabled_maps: Dictionary = {}
# Actions turned on (by a map) while their input was held: their release is
# not an edge, since their press never was one.
var _swallow_release: Dictionary = {}
# Hold and tap tracking, in Time.get_ticks_usec(). Only real presses (an edge)
# start a hold; an action turned on while held has none.
var _press_us: Dictionary = {}         # action_name -> press time
var _long_done: Dictionary = {}        # action_name -> true once long-pressed this press
var _tap_release_us: Dictionary = {}   # action_name -> release time of the last tap
var _long_frames: Dictionary = {}      # action_name -> Vector2i frames
var _tap_frames: Dictionary = {}
var _double_frames: Dictionary = {}
var _double_press: Dictionary = {}     # action_name -> true while the 2nd press of a double is held


# --- Device API ---

## Assigns the given gamepad to this player.
func assign_gamepad(device_id: int) -> void:
	if not assigned_gamepads.has(device_id):
		assigned_gamepads.append(device_id)
		device_assigned.emit(device_id)


## Removes the given gamepad from this player.
func unassign_gamepad(device_id: int) -> void:
	var idx := assigned_gamepads.find(device_id)
	if idx >= 0:
		assigned_gamepads.remove_at(idx)
		device_unassigned.emit(device_id)


## Removes all assigned gamepads from this player.
func unassign_all_gamepads() -> void:
	for dev_id in assigned_gamepads.duplicate():
		unassign_gamepad(dev_id)


## Returns true if this player has at least one device (keyboard or any gamepad).
func has_any_device() -> bool:
	return accepts_keyboard or accepts_any_gamepad or not assigned_gamepads.is_empty()


## Returns the array of active device IDs for this player.
## -1 is included when accepts_keyboard is true. With accepts_any_gamepad,
## every free connected pad is included as well.
func get_active_device_ids() -> Array:
	var ids: Array = []
	if accepts_keyboard:
		ids.append(-1)
	for dev_id in assigned_gamepads:
		ids.append(dev_id)
	if accepts_any_gamepad:
		for dev_id in free_gamepads_source.call():
			if not ids.has(dev_id):
				ids.append(dev_id)
	return ids


## Returns true if input from the given device id belongs to this player.
## -1 is keyboard/mouse; ids >= 0 are gamepads.
func owns_device(device_id: int) -> bool:
	if device_id == -1:
		return accepts_keyboard
	if device_id < -1:
		return false
	if assigned_gamepads.has(device_id):
		return true
	return accepts_any_gamepad and free_gamepads_source.call().has(device_id)


# --- Action maps ---

## Enables or disables an action map (context) for this player. Actions only
## in disabled maps read as released: not pressed, strength and axis 0, no
## just_pressed / just_released. Toggling never fires edges by itself: an input
## held while its map turns on counts only once it is pressed again.
func set_map_enabled(map_name: String, enabled: bool) -> void:
	if is_map_enabled(map_name) == enabled:
		return
	if enabled:
		_disabled_maps.erase(map_name)
	else:
		_disabled_maps[map_name] = true
	_resync_held()
	map_toggled.emit(map_name, enabled)


## True unless map_name was disabled for this player.
func is_map_enabled(map_name: String) -> bool:
	return not _disabled_maps.has(map_name)


## Enables the given maps and disables every other map this player's actions
## use. Handy to switch context: enable_only_maps(["UI"]) while a menu is open.
func enable_only_maps(map_names: Array) -> void:
	for m in get_map_names():
		set_map_enabled(m, map_names.has(m))
	for m in map_names:
		set_map_enabled(m, true)


## Every map used by this player's actions, sorted.
func get_map_names() -> Array[String]:
	var found: Dictionary = {}
	for a_name in actions:
		for m in (actions[a_name] as GWAction).maps:
			found[m] = true
	var names: Array[String] = []
	names.assign(found.keys())
	names.sort()
	return names


## True if the named action is read right now: it belongs to no map, or to at
## least one enabled map.
func is_action_enabled(action_name: String) -> bool:
	var action: GWAction = actions.get(action_name)
	return action != null and _action_enabled(action)


# --- Gameplay API ---

## Returns true if the named action is currently held by this player.
func is_action_pressed(action_name: String) -> bool:
	var action := _get_enabled_action(action_name)
	if action == null:
		return false
	return action.is_pressed(get_active_device_ids())


## Returns the current strength [0.0, 1.0] of the named action for this player.
func get_action_strength(action_name: String) -> float:
	var action := _get_enabled_action(action_name)
	if action == null:
		return 0.0
	return action.get_strength(get_active_device_ids())


## For AXIS actions: returns net value in [-1.0, 1.0].
func get_action_axis(action_name: String) -> float:
	var action := _get_enabled_action(action_name)
	if action == null:
		return 0.0
	return action.get_axis(get_active_device_ids())


## Returns true if this event turned the action on (it was not held before).
## Only true when the event's device belongs to this player. Holding a stick,
## key repeat and pressing a second binding of an already held action do not count.
func is_action_just_pressed(action_name: String, event: InputEvent) -> bool:
	if _get_action(action_name) == null:
		return false
	feed_event(event)
	return _last_event_pressed.has(action_name)


## Returns true if this event turned the action off (no binding is held anymore).
## Only true when the event's device belongs to this player.
func is_action_just_released(action_name: String, event: InputEvent) -> bool:
	if _get_action(action_name) == null:
		return false
	feed_event(event)
	return _last_event_released.has(action_name)


## Returns true if the action turned on during the current process frame, or
## the current physics frame when called from _physics_process().
func is_action_just_pressed_this_frame(action_name: String) -> bool:
	return _is_current_frame(_pressed_frames.get(action_name, Vector2i(-1, -1)))


## Returns true if the action turned off during the current process frame, or
## the current physics frame when called from _physics_process().
func is_action_just_released_this_frame(action_name: String) -> bool:
	return _is_current_frame(_released_frames.get(action_name, Vector2i(-1, -1)))


## Updates edge state from an input event. GWInputManager calls it for every
## event; calling it again with the same event object is a no-op, so the
## event-based queries above are safe whichever node sees the event first.
func feed_event(event: InputEvent) -> void:
	if event == _last_event:
		return
	_last_event = event
	_last_event_pressed.clear()
	_last_event_released.clear()
	if not _event_belongs_to_player(event):
		return
	_track_active_device(event)
	var devs := get_active_device_ids()
	var frames := _frames_now()
	for a_name in actions:
		var action: GWAction = actions[a_name]
		if not _action_enabled(action) or not action.matches_event(event):
			continue
		var was: bool = _held.get(a_name, false)
		var now := action.is_active(devs)
		if now and not was:
			_mark_pressed(a_name, frames)
			_on_press(action, frames)
		elif was and not now:
			if not _swallow_release.erase(a_name):
				_mark_released(a_name, frames)
				_on_release(action, frames)
			_press_us.erase(a_name)
		elif not now and event is InputEventMouseButton and event.is_pressed():
			# Wheel "buttons" never read as held: count the press itself.
			_mark_pressed(a_name, frames)
		_held[a_name] = now


## Forgets all held/edge state. Called when bindings or devices change under it.
func clear_input_state() -> void:
	_held.clear()
	_swallow_release.clear()
	_clear_timing()
	_pressed_frames.clear()
	_released_frames.clear()
	_last_event = null
	_last_event_pressed.clear()
	_last_event_released.clear()


# --- Hold and tap ---

## Seconds the action has been held in the current press (0 when released, or
## when it was already held as its map turned on).
func get_action_hold_time(action_name: String) -> float:
	if not _held.get(action_name, false) or not _press_us.has(action_name):
		return 0.0
	return float(Time.get_ticks_usec() - int(_press_us[action_name])) / 1000000.0


## True while the action has been held for at least `seconds`.
func is_action_held_for(action_name: String, seconds: float) -> bool:
	return _held.get(action_name, false) and _press_us.has(action_name) \
		and get_action_hold_time(action_name) >= seconds


## True in the frame the action reaches its hold_time while held (once per press).
func is_action_long_pressed(action_name: String) -> bool:
	# Catch up first, so the answer is right whenever in the frame it is asked.
	tick()
	return _is_current_frame(_long_frames.get(action_name, Vector2i(-1, -1)))


## True in the frame the action is released before its hold_time. Both taps of
## a double tap count as taps too.
func is_action_tapped(action_name: String) -> bool:
	return _is_current_frame(_tap_frames.get(action_name, Vector2i(-1, -1)))


## True in the frame of the second press of a double tap: it starts within
## double_tap_time of the release of a tap.
func is_action_double_tapped(action_name: String) -> bool:
	return _is_current_frame(_double_frames.get(action_name, Vector2i(-1, -1)))


## Advances hold timers. GWInputManager calls it every frame; call it yourself
## only for a player you drive without the manager.
func tick() -> void:
	if _press_us.is_empty():
		return
	var now := Time.get_ticks_usec()
	var frames := _frames_now()
	for a_name in _press_us.keys():
		if _long_done.has(a_name) or not _held.get(a_name, false):
			continue
		var action: GWAction = actions.get(a_name)
		if action == null or not (action.behaviors & GWAction.HOLD):
			continue
		if now - int(_press_us[a_name]) >= int(action.hold_time * 1000000.0):
			_long_done[a_name] = true
			_long_frames[a_name] = frames
			action_long_pressed.emit(a_name)


## Returns a movement vector from four directional action names.
## Clamped to unit length when the raw magnitude exceeds 1.0.
func get_vector(neg_x: String, pos_x: String, neg_y: String, pos_y: String) -> Vector2:
	var x := get_action_strength(pos_x) - get_action_strength(neg_x)
	var y := get_action_strength(pos_y) - get_action_strength(neg_y)
	var v := Vector2(x, y)
	return v if v.length_squared() <= 1.0 else v.normalized()


# --- Rebinding API ---

## Sets or replaces the binding at slot index for the named action.
## With negative = true it writes the negative side of an AXIS action.
## Returns false if the action does not exist or the slot cannot be filled.
func set_binding(action_name: String, index: int, binding: GWBinding, negative: bool = false) -> bool:
	var action := _get_action(action_name)
	if action == null:
		return false
	if not action.set_binding(index, binding, negative):
		return false
	_held.erase(action_name)
	action_rebound.emit(action_name)
	return true


## Removes the binding at slot index for the named action; later slots move up.
## With negative = true it removes from the negative side of an AXIS action.
func remove_binding(action_name: String, index: int, negative: bool = false) -> void:
	var action := _get_action(action_name)
	if action == null:
		return
	action.remove_binding(index, negative)
	_held.erase(action_name)
	action_rebound.emit(action_name)


## Clears all bindings for the named action.
func clear_action_bindings(action_name: String) -> void:
	var action := _get_action(action_name)
	if action == null:
		return
	action.clear_bindings()
	_held.erase(action_name)
	action_rebound.emit(action_name)


## Returns all actions whose bindings conflict with the given event.
## exclude_action is excluded from the search (typically the action being
## rebound), and so are actions that never share a map with it: Space can be
## "jump" in Gameplay and "accept" in UI at the same time.
func find_conflicts(event: InputEvent, exclude_action: String = "") -> Array[GWAction]:
	var conflicts: Array[GWAction] = []
	var excluded: GWAction = actions.get(exclude_action)
	for a_name in actions:
		if a_name == exclude_action:
			continue
		var action: GWAction = actions[a_name]
		if excluded != null and not excluded.shares_map_with(action):
			continue
		if action.conflicts_with_event(event):
			conflicts.append(action)
	return conflicts


# --- Serialization ---

## Serializes this player's bindings and device config to a plain Dictionary.
func to_dict() -> Dictionary:
	var action_dicts: Dictionary = {}
	for a_name in actions:
		var action: GWAction = actions[a_name]
		var binding_list: Array = []
		for b in action.bindings:
			binding_list.append(b.to_dict())
		var neg_list: Array = []
		for b in action.negative_bindings:
			neg_list.append(b.to_dict())
		action_dicts[a_name] = {
			"action_name": action.action_name,
			"bindings": binding_list,
			"negative_bindings": neg_list,
		}
	return {
		"player_id": player_id,
		"player_name": player_name,
		"accepts_keyboard": accepts_keyboard,
		"accepts_any_gamepad": accepts_any_gamepad,
		"actions": action_dicts,
	}


## Applies serialized bindings and keyboard/any-gamepad flags from a Dictionary
## without recreating the player. Gamepad assignments are not restored: device
## ids change between sessions. Emits action_rebound for each restored action.
## Each action is checked whole before it replaces anything: an action whose
## saved data is malformed keeps its current bindings, and so does a field of
## the wrong type. Returns the names of the actions that were skipped.
func apply_dict(d: Dictionary) -> Array[String]:
	var skipped: Array[String] = []
	if typeof(d.get("accepts_keyboard")) == TYPE_BOOL:
		accepts_keyboard = d["accepts_keyboard"]
	if typeof(d.get("accepts_any_gamepad")) == TYPE_BOOL:
		accepts_any_gamepad = d["accepts_any_gamepad"]
	var saved_actions: Variant = d.get("actions", {})
	if not saved_actions is Dictionary:
		skipped.assign(actions.keys())
		return skipped
	for a_name in saved_actions:
		if not actions.has(a_name):
			continue
		var parsed := _parse_saved_action(saved_actions[a_name])
		if parsed.is_empty():
			skipped.append(a_name)
			continue
		var action: GWAction = actions[a_name]
		action.clear_bindings()
		action.negative_bindings.clear()
		for b in parsed["bindings"]:
			action.add_binding(b)
		for b in parsed["negative_bindings"]:
			action.set_binding(action.negative_bindings.size(), b, true)
		_held.erase(a_name)
		action_rebound.emit(a_name)
	return skipped


# --- Private ---

# Saved action data -> {"bindings": [...], "negative_bindings": [...]} of
# GWBinding, or {} when any part of it is malformed.
static func _parse_saved_action(saved: Variant) -> Dictionary:
	# to_dict() always writes "bindings": without it the entry is not ours.
	if not saved is Dictionary or not (saved as Dictionary).has("bindings"):
		return {}
	var result := {}
	for key in ["bindings", "negative_bindings"]:
		var list: Variant = (saved as Dictionary).get(key, [])
		if not list is Array:
			return {}
		var parsed: Array[GWBinding] = []
		for b_dict in list:
			if not GWBinding.is_valid_dict(b_dict):
				return {}
			parsed.append(GWBinding.from_dict(b_dict))
		result[key] = parsed
	return result


func _action_enabled(action: GWAction) -> bool:
	if action.maps.is_empty():
		return true
	for m in action.maps:
		if not _disabled_maps.has(m):
			return true
	return false


# The action if it exists and its map is on; null (no warning) when it is off.
func _get_enabled_action(action_name: String) -> GWAction:
	var action := _get_action(action_name)
	if action == null or not _action_enabled(action):
		return null
	return action


# After a map toggle: disabled actions read as released, enabled ones take the
# state their inputs are in now. Pending edges are dropped either way, so a
# toggle never reads as a press or a release.
func _resync_held() -> void:
	var devs := get_active_device_ids()
	for a_name in actions:
		var action: GWAction = actions[a_name]
		var was: bool = _held.get(a_name, false)
		var now := _action_enabled(action) and action.is_active(devs)
		if now and not was:
			_swallow_release[a_name] = true
		elif not now:
			_swallow_release.erase(a_name)
			_press_us.erase(a_name)
			_tap_release_us.erase(a_name)
			_double_press.erase(a_name)
		_held[a_name] = now
		_pressed_frames.erase(a_name)
		_released_frames.erase(a_name)
		_long_frames.erase(a_name)
		_tap_frames.erase(a_name)
		_double_frames.erase(a_name)
	_last_event = null
	_last_event_pressed.clear()
	_last_event_released.clear()


func _get_action(action_name: String) -> GWAction:
	if not actions.has(action_name):
		if not _warned_missing.has(action_name):
			_warned_missing[action_name] = true
			push_warning("[GWPlayer] Action not found: %s" % action_name)
		return null
	return actions[action_name] as GWAction


# Presses (not releases, small stick drift or mouse motion) mark the device the
# player is using.
func _track_active_device(event: InputEvent) -> void:
	var device := -2
	if event is InputEventKey:
		if event.is_pressed() and not event.is_echo():
			device = -1
	elif event is InputEventMouseButton:
		if event.is_pressed():
			device = -1
	elif event is InputEventJoypadButton:
		if event.is_pressed():
			device = event.device
	elif event is InputEventJoypadMotion:
		if absf(event.axis_value) > 0.5:
			device = event.device
	if device == -2 or device == last_device_id:
		return
	last_device_id = device
	active_device_changed.emit(device)


## True when the last device this player pressed something on is a gamepad.
func is_using_gamepad() -> bool:
	return last_device_id >= 0


func _event_belongs_to_player(event: InputEvent) -> bool:
	if event is InputEventKey or event is InputEventMouseButton:
		return accepts_keyboard
	if event is InputEventJoypadButton or event is InputEventJoypadMotion:
		return owns_device(event.device)
	return false


func _on_press(action: GWAction, frames: Vector2i) -> void:
	var a_name := action.action_name
	var now := Time.get_ticks_usec()
	_press_us[a_name] = now
	_long_done.erase(a_name)
	if _tap_release_us.has(a_name) and action.behaviors & GWAction.DOUBLE_TAP:
		if now - int(_tap_release_us[a_name]) <= int(action.double_tap_time * 1000000.0):
			_double_frames[a_name] = frames
			# A third quick tap starts a new pair instead of another double.
			_tap_release_us.erase(a_name)
			_double_press[a_name] = true
			action_double_tapped.emit(a_name)
			return
		_tap_release_us.erase(a_name)


func _on_release(action: GWAction, frames: Vector2i) -> void:
	var a_name := action.action_name
	var was_double := _double_press.erase(a_name)
	if not _press_us.has(a_name) or _long_done.has(a_name):
		_tap_release_us.erase(a_name)
		return
	var now := Time.get_ticks_usec()
	if now - int(_press_us[a_name]) < int(action.hold_time * 1000000.0):
		if not was_double and action.behaviors & GWAction.DOUBLE_TAP:
			_tap_release_us[a_name] = now
		if action.behaviors & GWAction.TAP:
			_tap_frames[a_name] = frames
			action_tapped.emit(a_name)
	else:
		_tap_release_us.erase(a_name)


func _clear_timing() -> void:
	_press_us.clear()
	_long_done.clear()
	_tap_release_us.clear()
	_long_frames.clear()
	_tap_frames.clear()
	_double_frames.clear()
	_double_press.clear()


# Frame stamp for edges. Physics frames advance at the start of each step, so
# something handled outside a step belongs to the next one.
static func _frames_now() -> Vector2i:
	var physics := Engine.get_physics_frames() + (0 if Engine.is_in_physics_frame() else 1)
	return Vector2i(Engine.get_process_frames(), physics)


func _mark_pressed(a_name: String, frames: Vector2i) -> void:
	_pressed_frames[a_name] = frames
	_last_event_pressed.append(a_name)


func _mark_released(a_name: String, frames: Vector2i) -> void:
	_released_frames[a_name] = frames
	_last_event_released.append(a_name)


static func _is_current_frame(frames: Vector2i) -> bool:
	if Engine.is_in_physics_frame():
		return frames.y == Engine.get_physics_frames()
	return frames.x == Engine.get_process_frames()
