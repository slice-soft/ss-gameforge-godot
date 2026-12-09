extends SingletonNode
class_name GWInputManager

static var i: GWInputManager:
	get:
		return SingletonNode.get_instance_for(GWInputManager) as GWInputManager


static func ensure(root: Node) -> GWInputManager:
	return SingletonNode.ensure_for(GWInputManager, root, "GWInputManager") as GWInputManager

signal player_created(player_id: int)
signal player_removed(player_id: int)
signal device_connected(device_id: int, device_name: String)
signal device_disconnected(device_id: int)
signal binding_remapped(player_id: int, action_name: String)
signal rebind_listening(player_id: int, action_name: String, binding_index: int)
signal rebind_cancelled(player_id: int)
## Emitted after a rebind when the new input is also bound to other actions of
## the same player. The rebind is kept; the game decides whether to swap or warn.
signal rebind_conflict(player_id: int, action_name: String, conflicting_actions: Array[String])
## Emitted when an unassigned device produces a press. Use this to drive "press to join" logic.
signal unassigned_device_pressed(device_id: int)
## A player switched device (e.g. from keyboard to a pad). -1 = keyboard/mouse.
signal active_device_changed(player_id: int, device_id: int)
## An action map was enabled or disabled for a player.
signal map_toggled(player_id: int, map_name: String, enabled: bool)
## A player held an action for its hold_time (once per press).
signal action_long_pressed(player_id: int, action_name: String)
## A player released an action before its hold_time.
signal action_tapped(player_id: int, action_name: String)
## A player tapped an action twice within its double_tap_time.
signal action_double_tapped(player_id: int, action_name: String)

# --- Constants ---
const DEFAULT_SAVE_PATH := "user://gw_bindings.json"
## Format of the files save_all_profiles() writes. Files with no version
## (wired 1.1.0 to 2.2.x) are read as version 0.
const PROFILE_FORMAT_VERSION := 1
## Pass as player_id to the map functions to act on every player.
const ALL_PLAYERS := -1

# --- Internal state ---
## Action templates (the blueprints copied to each new player).
var _action_templates: Dictionary = {}
## Registered players keyed by player_id.
var players: Dictionary = {}
## Connected devices keyed by device_id (-1 = keyboard/mouse).
var devices: Dictionary = {}
## Active rebind context. Empty when not listening.
var _rebind_ctx: Dictionary = {}
## Owner of each pad that disconnected while assigned, so it is handed back on
## reconnect. { device_id: player_id }
var _pad_owner_on_disconnect: Dictionary = {}

## Which device a rebind listens to (start_rebind_listen's device argument).
enum RebindDevice {
	ACTIVE,          ## The device the player is using when the listen starts (see rebind_from_active_device).
	KEYBOARD_MOUSE,  ## Keys and mouse buttons only.
	GAMEPAD,         ## Any pad the player owns; never keyboard or mouse.
	ANY,             ## Any device the player owns.
}

## When true (default), a rebind only listens to the device the player was
## using when the listen started: on a pad, only that pad's buttons and sticks;
## on keyboard/mouse, only keys and mouse buttons (so a stray trackpad scroll
## never lands on a pad player's action). A player who has not touched any
## device yet can rebind with any device they own. Escape always cancels.
var rebind_from_active_device := true

## When true, pad face buttons follow the printed letter, not the position:
## "X" is the button labeled X on any pad. Only Nintendo pads change (A/B and
## X/Y swap). Off by default. Names and glyphs follow the same rule.
var use_button_labels: bool:
	get: return GWBinding.use_button_labels
	set(value):
		if value == GWBinding.use_button_labels:
			return
		GWBinding.use_button_labels = value
		for p in players.values():
			(p as GWPlayer).clear_input_state()


# --- Lifecycle ---

func _ready() -> void:
	# Hold timers advance before game nodes read them in the same frame.
	process_priority = -1000
	Input.joy_connection_changed.connect(_on_joy_connection_changed)
	_scan_devices()


func _input(event: InputEvent) -> void:
	if _rebind_ctx.get("listening", false):
		_process_rebind_input(event)
		return

	for player_id in players:
		(players[player_id] as GWPlayer).feed_event(event)

	if _is_join_press(event):
		var dev_id := _get_event_device_id(event)
		if _is_device_unassigned(dev_id):
			unassigned_device_pressed.emit(dev_id)


func _process(_delta: float) -> void:
	for player_id in players:
		(players[player_id] as GWPlayer).tick()


# --- Config API ---

## Initializes the system from a GWConfig resource created in the editor panel.
## Clears all existing templates and players before applying the new config.
func load_config(config: GWConfig) -> void:
	for player_id in players.keys():
		remove_player(player_id)
	_action_templates.clear()
	use_button_labels = config.use_button_labels

	for action_cfg in config.actions:
		var a: GWAction
		if action_cfg.action_type == GWActionConfig.ActionType.AXIS:
			a = define_axis(
				action_cfg.action_name,
				action_cfg.display_name,
				action_cfg.default_bindings,
				action_cfg.default_negative_bindings,
				action_cfg.category,
				action_cfg.max_bindings,
				action_cfg.positive_name,
				action_cfg.negative_name,
				action_cfg.maps
			)
		else:
			a = define_action(
				action_cfg.action_name,
				action_cfg.display_name,
				action_cfg.default_bindings,
				action_cfg.category,
				action_cfg.max_bindings,
				action_cfg.maps
			)
		a.allow_rebind = action_cfg.allow_rebind
		a.behaviors = action_cfg.behaviors
		a.hold_time = action_cfg.hold_time
		a.double_tap_time = action_cfg.double_tap_time
		a.description = action_cfg.description

	match config.player_mode:
		GWConfig.PlayerMode.SINGLE:
			var p := create_player(0)
			p.accepts_keyboard = true
			p.accepts_any_gamepad = true
		GWConfig.PlayerMode.LOCAL_COOP:
			# Players are created but devices are assigned separately (e.g. lobby).
			for i in config.max_local_players:
				create_player(i)
		GWConfig.PlayerMode.ONLINE:
			# One local player. Remote players are the game's responsibility.
			var p := create_player(0)
			p.accepts_keyboard = true
			p.accepts_any_gamepad = true


# --- Action template API ---

## Registers a new action template. Must be called before create_player().
## maps lists the action maps (contexts) it belongs to; empty = always read.
func define_action(
	action_name: String,
	display_name: String = "",
	default_bindings: Array = [],
	category: String = "General",
	max_bindings: int = 2,
	maps: PackedStringArray = []
) -> GWAction:
	var action := GWAction.new()
	action.action_name = action_name
	action.display_name = display_name if not display_name.is_empty() else action_name
	action.category = category
	action.max_bindings = max_bindings
	action.maps = maps.duplicate()
	for b in default_bindings:
		action.add_binding((b as GWBinding).duplicate() as GWBinding)
	_action_templates[action_name] = action
	return action


## Registers an AXIS action template that reads back in [-1.0, 1.0] through
## get_action_axis(). positive_bindings push toward +1.0, negative_bindings
## toward -1.0. max_bindings caps each side separately.
func define_axis(
	action_name: String,
	display_name: String = "",
	positive_bindings: Array = [],
	negative_bindings: Array = [],
	category: String = "General",
	max_bindings: int = 2,
	positive_name: String = "",
	negative_name: String = "",
	maps: PackedStringArray = []
) -> GWAction:
	var action := define_action(action_name, display_name, positive_bindings, category, max_bindings, maps)
	action.action_type = GWAction.ActionType.AXIS
	action.positive_name = positive_name
	action.negative_name = negative_name
	for b in negative_bindings:
		action.set_binding(action.negative_bindings.size(), (b as GWBinding).duplicate() as GWBinding, true)
	return action


## Removes an action template. Does not affect existing players.
func undefine_action(action_name: String) -> void:
	_action_templates.erase(action_name)


## Returns the template GWAction for the given name, or null.
func get_action_template(action_name: String) -> GWAction:
	return _action_templates.get(action_name) as GWAction


## Returns all registered action names.
func get_action_names() -> Array:
	return _action_templates.keys()


## Every action map used by the registered actions, sorted.
func get_map_names() -> Array[String]:
	var found: Dictionary = {}
	for action_name in _action_templates:
		for m in (_action_templates[action_name] as GWAction).maps:
			found[m] = true
	var names: Array[String] = []
	names.assign(found.keys())
	names.sort()
	return names


## Returns action names grouped by category: { "Movement": ["move_left", ...], ... }
func get_actions_by_category() -> Dictionary:
	var result: Dictionary = {}
	for action_name in _action_templates:
		var action: GWAction = _action_templates[action_name]
		if not result.has(action.category):
			result[action.category] = []
		result[action.category].append(action_name)
	return result


# --- Player management ---

## Creates and registers a player, cloning all current action templates into it.
## If a player with this id already exists it is removed first (player_removed fires).
func create_player(player_id: int, player_name: String = "") -> GWPlayer:
	if players.has(player_id):
		remove_player(player_id)
	var player := GWPlayer.new()
	player.player_id = player_id
	player.player_name = player_name if not player_name.is_empty() else "Player %d" % (player_id + 1)
	for action_name in _action_templates:
		var template: GWAction = _action_templates[action_name]
		player.actions[action_name] = template.duplicate_full()
	player.free_gamepads_source = _free_gamepads_for.bind(player_id)
	player.device_assigned.connect(_on_player_device_assigned.bind(player_id))
	player.device_unassigned.connect(_on_player_device_unassigned.bind(player_id))
	player.active_device_changed.connect(func(device_id): active_device_changed.emit(player_id, device_id))
	player.map_toggled.connect(func(map_name, enabled): map_toggled.emit(player_id, map_name, enabled))
	player.action_long_pressed.connect(func(a): action_long_pressed.emit(player_id, a))
	player.action_tapped.connect(func(a): action_tapped.emit(player_id, a))
	player.action_double_tapped.connect(func(a): action_double_tapped.emit(player_id, a))
	players[player_id] = player
	player_created.emit(player_id)
	return player


## Returns the GWPlayer with the given ID, or null.
func get_player(player_id: int) -> GWPlayer:
	return players.get(player_id) as GWPlayer


## Shorthand for get_player(0).
func get_default_player() -> GWPlayer:
	return get_player(0)


## Removes a player from the registry and frees its gamepads.
func remove_player(player_id: int) -> void:
	if not players.has(player_id):
		return
	var player: GWPlayer = players[player_id]
	player.unassign_all_gamepads()
	for dev_id in _pad_owner_on_disconnect.keys():
		if _pad_owner_on_disconnect[dev_id] == player_id:
			_pad_owner_on_disconnect.erase(dev_id)
	players.erase(player_id)
	player_removed.emit(player_id)


# --- Gameplay shorthand API ---

## Returns true if the named action is pressed for the given player.
func is_action_pressed(action_name: String, player_id: int = 0) -> bool:
	var player := get_player(player_id)
	if player == null:
		return false
	return player.is_action_pressed(action_name)


## Returns the current strength [0.0, 1.0] of the named action for the given player.
func get_action_strength(action_name: String, player_id: int = 0) -> float:
	var player := get_player(player_id)
	if player == null:
		return 0.0
	return player.get_action_strength(action_name)


## Returns true if the action was just pressed this frame (or in a specific event) for the given player.
## When event is null, uses frame-state tracking — safe to call from _process() and _physics_process().
func is_action_just_pressed(action_name: String, event: InputEvent = null, player_id: int = 0) -> bool:
	var player := get_player(player_id)
	if player == null:
		return false
	if event == null:
		return player.is_action_just_pressed_this_frame(action_name)
	return player.is_action_just_pressed(action_name, event)


## Returns true if the action was just released this frame (or in a specific event) for the given player.
## When event is null, uses frame-state tracking — safe to call from _process() and _physics_process().
func is_action_just_released(action_name: String, event: InputEvent = null, player_id: int = 0) -> bool:
	var player := get_player(player_id)
	if player == null:
		return false
	if event == null:
		return player.is_action_just_released_this_frame(action_name)
	return player.is_action_just_released(action_name, event)


## For AXIS actions: returns net value in [-1.0, 1.0] for the given player.
func get_action_axis(action_name: String, player_id: int = 0) -> float:
	var player := get_player(player_id)
	if player == null:
		return 0.0
	return player.get_action_axis(action_name)


## Returns a movement vector from four action names for the given player.
func get_vector(neg_x: String, pos_x: String, neg_y: String, pos_y: String, player_id: int = 0) -> Vector2:
	var player := get_player(player_id)
	if player == null:
		return Vector2.ZERO
	return player.get_vector(neg_x, pos_x, neg_y, pos_y)


# --- Hold and tap ---

## True in the frame the action reaches its hold_time while held (once per press).
func is_action_long_pressed(action_name: String, player_id: int = 0) -> bool:
	var player := get_player(player_id)
	return player != null and player.is_action_long_pressed(action_name)


## True in the frame the action is released before its hold_time.
func is_action_tapped(action_name: String, player_id: int = 0) -> bool:
	var player := get_player(player_id)
	return player != null and player.is_action_tapped(action_name)


## True in the frame of the second press of a double tap.
func is_action_double_tapped(action_name: String, player_id: int = 0) -> bool:
	var player := get_player(player_id)
	return player != null and player.is_action_double_tapped(action_name)


## Seconds the action has been held in the current press (0 when released).
func get_action_hold_time(action_name: String, player_id: int = 0) -> float:
	var player := get_player(player_id)
	return player.get_action_hold_time(action_name) if player != null else 0.0


## True while the action has been held for at least `seconds`.
func is_action_held_for(action_name: String, seconds: float, player_id: int = 0) -> bool:
	var player := get_player(player_id)
	return player != null and player.is_action_held_for(action_name, seconds)


# --- Action maps ---

## Enables or disables an action map for a player, or for every player with
## ALL_PLAYERS. See GWPlayer.set_map_enabled().
func set_map_enabled(map_name: String, enabled: bool, player_id: int = 0) -> void:
	for player in _players_for(player_id):
		player.set_map_enabled(map_name, enabled)


## True unless the map is disabled for the player.
func is_map_enabled(map_name: String, player_id: int = 0) -> bool:
	var player := get_player(player_id)
	return player != null and player.is_map_enabled(map_name)


## Enables only the given maps for a player (or ALL_PLAYERS) and disables the
## rest: enable_only_maps(["UI"]) when a menu opens, (["Gameplay"]) when it closes.
func enable_only_maps(map_names: Array, player_id: int = 0) -> void:
	for player in _players_for(player_id):
		player.enable_only_maps(map_names)


## True if the action is read right now for the player (its map is on).
func is_action_enabled(action_name: String, player_id: int = 0) -> bool:
	var player := get_player(player_id)
	return player != null and player.is_action_enabled(action_name)


func _players_for(player_id: int) -> Array[GWPlayer]:
	var list: Array[GWPlayer] = []
	if player_id == ALL_PLAYERS:
		for pid in players:
			list.append(players[pid])
	elif players.has(player_id):
		list.append(players[player_id])
	return list


# --- Rebinding API ---

## Enters listen mode: the next input from a device the player owns becomes the
## new binding. device narrows it further: ACTIVE (default) is the device the
## player is using right now (when rebind_from_active_device is on),
## KEYBOARD_MOUSE or GAMEPAD a fixed type (for menus with a column per device),
## ANY every owned device. Set negative = true to capture the negative side of an AXIS action.
## Returns false (and does not listen) if the player or action does not exist or
## the action has allow_rebind = false.
## While listening, is_listening_for_rebind() returns true — gameplay queries
## receive no input until the rebind ends.
func start_rebind_listen(player_id: int, action_name: String, binding_index: int = 0, negative: bool = false, device: RebindDevice = RebindDevice.ACTIVE) -> bool:
	var player := get_player(player_id)
	if player == null or not player.actions.has(action_name):
		push_warning("[GWInputManager] Cannot rebind '%s' for player %d: not found." % [action_name, player_id])
		return false
	if not (player.actions[action_name] as GWAction).allow_rebind:
		push_warning("[GWInputManager] Action '%s' does not allow rebinding." % action_name)
		return false
	_rebind_ctx = {
		"player_id": player_id,
		"action_name": action_name,
		"binding_index": binding_index,
		"negative": negative,
		"device": player.last_device_id,
		"device_mode": device,
		"listening": true,
	}
	rebind_listening.emit(player_id, action_name, binding_index)
	return true


## Cancels an active listen mode without applying any binding.
func cancel_rebind_listen() -> void:
	if not _rebind_ctx.get("listening", false):
		return
	var pid: int = _rebind_ctx.get("player_id", 0)
	_end_rebind()
	rebind_cancelled.emit(pid)


## Returns true while the system is waiting for the next input to rebind.
func is_listening_for_rebind() -> bool:
	return _rebind_ctx.get("listening", false)


# --- Device API ---

## Returns all connected devices (including keyboard/mouse).
func get_connected_devices() -> Array:
	return devices.values()


## Family of the pad a player is using: the one they last pressed something
## on, else their first owned pad. GENERIC when they have none.
func get_pad_family(player_id: int = 0) -> GWDevice.PadFamily:
	var player := get_player(player_id)
	if player == null:
		return GWDevice.PadFamily.GENERIC
	var pad := player.last_device_id
	if pad < 0:
		var owned := player.get_active_device_ids().filter(func(d): return d >= 0)
		pad = owned[0] if not owned.is_empty() else -1
	if pad >= 0 and devices.has(pad):
		return (devices[pad] as GWDevice).pad_family
	return GWDevice.PadFamily.GENERIC


## The device a player is using: the one they last pressed something on, else
## their first owned device (keyboard first). null when they have none.
func get_active_device(player_id: int = 0) -> GWDevice:
	var player := get_player(player_id)
	if player == null:
		return null
	var id := player.last_device_id
	if id == -2:
		var owned := player.get_active_device_ids()
		if owned.is_empty():
			return null
		id = owned[0]
	return devices.get(id) as GWDevice


## Model of the pad a player is using (UNKNOWN when on keyboard or not told).
func get_pad_model(player_id: int = 0) -> GWDevice.PadModel:
	var device := get_active_device(player_id)
	if device == null or not device.is_gamepad():
		var player := get_player(player_id)
		if player == null:
			return GWDevice.PadModel.UNKNOWN
		var owned := player.get_active_device_ids().filter(func(d): return d >= 0)
		device = devices.get(owned[0]) as GWDevice if not owned.is_empty() else null
	return device.pad_model if device != null else GWDevice.PadModel.UNKNOWN


## The binding of an action a player would press right now: their first pad
## binding when they are on a gamepad, else their first keyboard/mouse binding.
## Falls back to any binding. negative = the negative side of an AXIS action.
func get_action_binding(action_name: String, player_id: int = 0, negative: bool = false) -> GWBinding:
	var player := get_player(player_id)
	if player == null or not player.actions.has(action_name):
		return null
	var action: GWAction = player.actions[action_name]
	var list := action.negative_bindings if negative else action.bindings
	var want_pad := player.is_using_gamepad() or (player.last_device_id == -2 and not player.accepts_keyboard)
	for b in list:
		if b == null:
			continue
		var is_pad := b.type == GWBinding.BindingType.JOY_BUTTON or b.type == GWBinding.BindingType.JOY_AXIS
		if is_pad == want_pad:
			return b
	for b in list:
		if b != null:
			return b
	return null


## Icon for an action, for the device a player is using right now (see
## get_action_binding()). Uses glyph_set, or the bundled default set.
func get_action_glyph(action_name: String, player_id: int = 0, negative: bool = false, glyph_set: GWGlyphSet = null) -> Texture2D:
	var b := get_action_binding(action_name, player_id, negative)
	var set := glyph_set if glyph_set != null else GWGlyphSet.get_default()
	return set.texture_for(b, get_pad_family(player_id)) if b != null and set != null else null


## Text label for an action, for the device a player is using right now.
func get_action_label(action_name: String, player_id: int = 0, negative: bool = false) -> String:
	var b := get_action_binding(action_name, player_id, negative)
	return b.get_display_name(get_pad_family(player_id)) if b != null else ""


## True when the player last pressed something on a gamepad (not keyboard/mouse).
func is_using_gamepad(player_id: int = 0) -> bool:
	var player := get_player(player_id)
	return player != null and player.is_using_gamepad()


## Returns connected gamepads that no player reads yet — neither assigned with
## assign_gamepad() nor picked up by an accepts_any_gamepad player.
func get_unassigned_gamepads() -> Array:
	var result: Array = []
	for dev_id in devices:
		if (dev_id as int) < 0:
			continue
		if _is_device_unassigned(dev_id):
			result.append(devices[dev_id])
	return result


# --- Persistence ---

## Saves all player binding profiles to a JSON file. The data goes to
## <path>.tmp first and replaces the file only once it is fully written; the
## previous file is kept as <path>.bak. A crash mid-save never leaves a
## half-written profile. Where renaming over an existing file fails, the old
## file is removed and the rename retried, but only once the backup exists.
## A file missing after a crash at that point is loaded from <path>.bak (see
## load_all_profiles()). Returns OK, or the error that stopped the save.
func save_all_profiles(path: String = DEFAULT_SAVE_PATH) -> Error:
	var players_data: Dictionary = {}
	for player_id in players:
		players_data[str(player_id)] = (players[player_id] as GWPlayer).to_dict()
	var data := {"version": PROFILE_FORMAT_VERSION, "players": players_data}
	var tmp := path + ".tmp"
	var file := FileAccess.open(tmp, FileAccess.WRITE)
	if file == null:
		var open_err := FileAccess.get_open_error()
		push_error("[GWInputManager] Cannot write to: %s (%s)" % [tmp, error_string(open_err)])
		return open_err
	var stored := file.store_string(JSON.stringify(data, "\t"))
	var write_err := file.get_error()
	file.close()
	if not stored or write_err != OK:
		DirAccess.remove_absolute(tmp)
		write_err = write_err if write_err != OK else ERR_FILE_CANT_WRITE
		push_error("[GWInputManager] Could not finish writing: %s (%s)" % [tmp, error_string(write_err)])
		return write_err
	var backed_up := true  # nothing to lose when there is no file yet
	if FileAccess.file_exists(path):
		if _read_profiles(path) == null:
			# Never copy an unreadable file over a good backup.
			backed_up = false
		else:
			var bak_err := DirAccess.copy_absolute(path, path + ".bak")
			backed_up = bak_err == OK
			if not backed_up:
				push_warning("[GWInputManager] Could not back up %s (%s)" % [path, error_string(bak_err)])
	var swap_err := _rename_file(tmp, path)
	if swap_err != OK and backed_up and FileAccess.file_exists(path):
		# Some platforms refuse to rename over an existing file. The old content
		# is safe in .bak, so remove it and try once more. Without a backup the
		# current file may be the only good copy, so it is never removed.
		DirAccess.remove_absolute(path)
		swap_err = _rename_file(tmp, path)
	if swap_err != OK:
		DirAccess.remove_absolute(tmp)
		push_error("[GWInputManager] Could not replace %s (%s)" % [path, error_string(swap_err)])
	return swap_err


# The rename step of save_all_profiles(), separate so tests can make it fail.
func _rename_file(from: String, to: String) -> Error:
	return DirAccess.rename_absolute(from, to)


## Loads player binding profiles from a JSON file. Only applies bindings to
## players that already exist. Returns ERR_FILE_NOT_FOUND, and changes
## nothing, when there is no file. A file that cannot be read as a profile is
## renamed to <path>.corrupt and <path>.bak is loaded in its place; with no
## usable backup the bindings stay as they are and ERR_FILE_CORRUPT is
## returned. Malformed entries inside a readable file are skipped with a
## warning and keep their current bindings.
func load_all_profiles(path: String = DEFAULT_SAVE_PATH) -> Error:
	var main_exists := FileAccess.file_exists(path)
	if main_exists:
		var data: Variant = _read_profiles(path)
		if data != null:
			_apply_profiles(data, path)
			return OK
		var corrupt := path + ".corrupt"
		push_error("[GWInputManager] Unreadable profile file, moved to: %s" % corrupt)
		DirAccess.rename_absolute(path, corrupt)
	var bak := path + ".bak"
	if FileAccess.file_exists(bak):
		var data: Variant = _read_profiles(bak)
		if data != null:
			push_warning("[GWInputManager] Bindings restored from backup: %s" % bak)
			_apply_profiles(data, bak)
			return OK
	return ERR_FILE_CORRUPT if main_exists else ERR_FILE_NOT_FOUND


## Restores all players to the default bindings defined in action templates.
func reset_all_to_defaults() -> void:
	for player_id in players:
		reset_player_to_defaults(player_id)


## Restores one player's actions to the default bindings of the templates.
func reset_player_to_defaults(player_id: int) -> void:
	var player := get_player(player_id)
	if player == null:
		return
	for action_name in _action_templates:
		var template: GWAction = _action_templates[action_name]
		player.actions[action_name] = template.duplicate_full()
		binding_remapped.emit(player_id, action_name)
	player.clear_input_state()


# --- Private: persistence ---

# A profile file -> {player_id: player Dictionary}, or null when the file is
# not a profile at all (unreadable, not JSON, wrong root shape).
func _read_profiles(path: String) -> Variant:
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		return null
	var json := JSON.new()
	if json.parse(text) != OK or not json.data is Dictionary:
		return null
	var root: Dictionary = json.data
	var players_data: Variant = root
	if root.has("players"):
		var version: Variant = root.get("version", 0)
		if typeof(version) != TYPE_INT and typeof(version) != TYPE_FLOAT:
			return null
		if int(version) > PROFILE_FORMAT_VERSION:
			push_warning("[GWInputManager] %s uses a newer format (%d); reading what this version knows." % [path, int(version)])
		players_data = root["players"]
		if not players_data is Dictionary:
			return null
	var result: Dictionary = {}
	for key in (players_data as Dictionary):
		var entry: Variant = (players_data as Dictionary)[key]
		if typeof(key) != TYPE_STRING or not (key as String).is_valid_int() or not entry is Dictionary:
			push_warning("[GWInputManager] Skipping malformed player entry '%s' in %s" % [key, path])
			continue
		result[(key as String).to_int()] = entry
	return result


func _apply_profiles(players_data: Dictionary, source: String) -> void:
	for pid in players_data:
		if not players.has(pid):
			continue
		var player: GWPlayer = players[pid]
		var skipped := player.apply_dict(players_data[pid])
		if not skipped.is_empty():
			push_warning("[GWInputManager] Kept current bindings for malformed actions %s of player %d in %s" % [skipped, pid, source])
		for action_name in player.actions:
			binding_remapped.emit(pid, action_name)


# --- Private: device scanning ---

func _scan_devices() -> void:
	devices[-1] = GWDevice.create_keyboard_mouse()
	for idx in Input.get_connected_joypads():
		devices[idx] = GWDevice.create_gamepad(idx)
		GWBinding.set_pad_family(idx, devices[idx].pad_family)


func _on_joy_connection_changed(device_id: int, connected: bool) -> void:
	if connected:
		var d := GWDevice.create_gamepad(device_id)
		devices[device_id] = d
		GWBinding.set_pad_family(device_id, d.pad_family)
		# Hand the pad back to whoever owned it before it dropped.
		var owner_id: int = _pad_owner_on_disconnect.get(device_id, -1)
		_pad_owner_on_disconnect.erase(device_id)
		if players.has(owner_id):
			(players[owner_id] as GWPlayer).assign_gamepad(device_id)
		device_connected.emit(device_id, d.device_name)
	else:
		for player_id in players:
			var player: GWPlayer = players[player_id]
			if player.assigned_gamepads.has(device_id):
				_pad_owner_on_disconnect[device_id] = player_id
				player.unassign_gamepad(device_id)
			player.clear_input_state()
		if devices.has(device_id):
			(devices[device_id] as GWDevice).is_connected = false
			devices.erase(device_id)
		device_disconnected.emit(device_id)


func _on_player_device_assigned(device_id: int, player_id: int) -> void:
	# Exclusive assignment: take the pad away from any other player.
	for other_id in players:
		if other_id != player_id:
			(players[other_id] as GWPlayer).unassign_gamepad(device_id)
	if devices.has(device_id):
		(devices[device_id] as GWDevice).assigned_player = player_id


func _on_player_device_unassigned(device_id: int, player_id: int) -> void:
	if devices.has(device_id) and (devices[device_id] as GWDevice).assigned_player == player_id:
		(devices[device_id] as GWDevice).assigned_player = -1


## Connected pads an any-gamepad player may read: everything not assigned to
## another player.
func _free_gamepads_for(player_id: int) -> Array:
	var result: Array = []
	for dev_id in devices:
		if (dev_id as int) < 0:
			continue
		var owner_id := (devices[dev_id] as GWDevice).assigned_player
		if owner_id == -1 or owner_id == player_id:
			result.append(dev_id)
	return result


# --- Private: device join detection ---

func _get_event_device_id(event: InputEvent) -> int:
	if event is InputEventKey or event is InputEventMouseButton:
		return -1
	if event is InputEventJoypadButton:
		return (event as InputEventJoypadButton).device
	if event is InputEventJoypadMotion:
		return (event as InputEventJoypadMotion).device
	return -99


func _is_join_press(event: InputEvent) -> bool:
	if event is InputEventKey:
		var ev := event as InputEventKey
		return ev.is_pressed() and not ev.is_echo()
	if event is InputEventMouseButton:
		return (event as InputEventMouseButton).is_pressed()
	if event is InputEventJoypadButton:
		return (event as InputEventJoypadButton).is_pressed()
	if event is InputEventJoypadMotion:
		return absf((event as InputEventJoypadMotion).axis_value) > 0.5
	return false


func _is_device_unassigned(device_id: int) -> bool:
	if device_id == -99:
		return false
	for player_id in players:
		if (players[player_id] as GWPlayer).owns_device(device_id):
			return false
	return true


# --- Private: rebind processing ---

func _process_rebind_input(event: InputEvent) -> void:
	# Ignore mouse motion — it fires constantly and must never trigger a rebind.
	if event is InputEventMouseMotion:
		return

	# Escape cancels the active rebind.
	if event is InputEventKey:
		var ev := event as InputEventKey
		if ev.keycode == KEY_ESCAPE and ev.is_pressed() and not ev.is_echo():
			cancel_rebind_listen()
			get_viewport().set_input_as_handled()
			return

	var pid: int = _rebind_ctx["player_id"]
	var action_name: String = _rebind_ctx["action_name"]
	var binding_index: int = _rebind_ctx["binding_index"]
	var negative: bool = _rebind_ctx.get("negative", false)
	var player := get_player(pid)
	if player == null:
		cancel_rebind_listen()
		return

	# Only the rebinding player's own devices can provide the new input.
	var dev_id := _get_event_device_id(event)
	if dev_id == -99 or not player.owns_device(dev_id):
		return
	if not _rebind_accepts_device(dev_id):
		return

	# Build the new binding from the first valid event. Pad bindings are stored
	# with device_id = -1 ("any pad this player owns") so they survive
	# reconnects and other machines.
	var new_binding := GWBinding.from_event(event)
	if new_binding != null and new_binding.type == GWBinding.BindingType.JOY_BUTTON:
		new_binding.joy_button = GWBinding.label_button(new_binding.joy_button, (event as InputEventJoypadButton).device)

	if new_binding == null:
		return

	get_viewport().set_input_as_handled()
	if not player.set_binding(action_name, binding_index, new_binding, negative):
		push_warning("[GWInputManager] Slot %d of '%s' cannot be filled (max_bindings)." % [binding_index, action_name])
		cancel_rebind_listen()
		return

	var conflicts: Array[String] = []
	for other in player.find_conflicts(event, action_name):
		conflicts.append(other.action_name)
	_end_rebind()
	binding_remapped.emit(pid, action_name)
	if not conflicts.is_empty():
		rebind_conflict.emit(pid, action_name, conflicts)


## Device filter for the active listen: ACTIVE keeps to the device the player
## was using when it started (#132); KEYBOARD_MOUSE and GAMEPAD to one type (#135).
func _rebind_accepts_device(dev_id: int) -> bool:
	match _rebind_ctx.get("device_mode", RebindDevice.ACTIVE):
		RebindDevice.KEYBOARD_MOUSE:
			return dev_id == -1
		RebindDevice.GAMEPAD:
			return dev_id >= 0
		RebindDevice.ANY:
			return true
	var listen_dev: int = _rebind_ctx.get("device", -2)
	return not rebind_from_active_device or listen_dev == -2 or dev_id == listen_dev


## Leaves listen mode. Held state is reset because players received no input
## while listening, so a release may have been missed.
func _end_rebind() -> void:
	_rebind_ctx = {}
	for player_id in players:
		(players[player_id] as GWPlayer).clear_input_state()
