# Wired

`GWInputManager` is an input system built around **actions** and **players**.
Gameplay code asks for `"jump"`, never for `KEY_SPACE`. Each player owns a
private copy of every action, so two people on the same machine can rebind the
same action differently.

> Requires `ss-gameforge-singleton`: `GWInputManager` extends `SingletonNode`.

## When to use

- Players must be able to rebind controls at runtime.
- You need local co-op where each player has their own device and bindings.
- You want gamepads to be hot-pluggable, including "press any button to join".
- Godot's project-wide input map is not enough because it is global.

## The model

| Concept | What it is |
|---|---|
| `GWBinding` | One physical input: a key, a mouse button, a pad button, an axis side. |
| `GWAction` | A named group of 1..N bindings. What gameplay code refers to. |
| `GWPlayer` | A player with its own copy of every action and its own device list. |
| `GWDevice` | A connected device. `-1` is always keyboard/mouse. |

Actions are first registered as **templates** on the manager, then cloned into
each player as it is created. Rebinding a player's action never touches the
template or the other players.

## Key API

- `GWInputManager.i` returns the active instance; `GWInputManager.ensure(root)` creates it.
- `define_action(name, display_name, bindings, category, max_bindings, maps)` registers a template.
- `define_axis(name, display_name, positive, negative, category, max_bindings, positive_name, negative_name, maps)` registers an axis template.
- `set_map_enabled(map, enabled, player_id)` / `enable_only_maps(maps, player_id)` switch input contexts (Gameplay, UI, Vehicle).
- `is_action_long_pressed()`, `is_action_tapped()`, `is_action_double_tapped()`, `get_action_hold_time()`, `is_action_held_for()` read hold and tap behaviors.
- `use_button_labels = true` reads pad face buttons by printed letter instead of position (Nintendo pads swap A/B and X/Y).
- `create_player(player_id, player_name)` clones the templates into a new player.
- `is_action_pressed(name, player_id)`, `is_action_just_pressed(name, event, player_id)`,
  `is_action_just_released(name, event, player_id)`, `get_action_strength(name, player_id)`.
- `get_action_axis(name, player_id)` and `get_vector(neg_x, pos_x, neg_y, pos_y, player_id)`.
- `start_rebind_listen(player_id, action_name, binding_index)` captures the next input.
- `GWRebindMenu` (`scenes/gw_rebind_menu.tscn`) is a ready-made remapping screen built on that API.
- `reset_player_to_defaults(player_id)` restores one player; `GWPlayer.remove_binding(action, slot, negative)` clears a slot.
- `save_all_profiles(path)` / `load_all_profiles(path)` persist bindings as JSON.
- `GWBinding.from_key()`, `.from_joy_button()`, `.from_joy_axis()`, `.from_mouse_button()`.

> Key bindings are **physical**: `from_key(KEY_W)` means the key in the W
> position, which is Z on an AZERTY keyboard, so WASD works on every layout.
> `GWBinding.get_display_name()` shows the label of that key on the player's
> current layout (on desktop; headless, mobile and web fall back to the US QWERTY
> name). Gamepad inputs are prefixed — `Pad A`, `Pad LX +` — so they never read
> like keys.

## Usage: creating the manager

```gdscript
func _enter_tree() -> void:
	SingletonNode.ensure_for(GWInputManager, get_tree().root, "GWInputManager")
```

`GWInputManager.ensure(get_tree().root)` does the same thing in one call.

## Usage: defining actions and a player

Templates must exist **before** `create_player()`, because that is when they are
cloned. This is the showcase's setup:

```gdscript
func _setup_input() -> void:
	var wired := GWInputManager.i

	wired.define_action("next_pokemon", "Next Pokémon", [
		GWBinding.from_key(KEY_RIGHT),
		GWBinding.from_key(KEY_D),
	], "Navigation", 2)

	wired.define_action("open_pokedex", "Open Pokédex", [
		GWBinding.from_key(KEY_ENTER),
		GWBinding.from_key(KEY_SPACE),
	], "Navigation", 2)

	var player := wired.create_player(0, "Player 1")
	player.accepts_keyboard = true
```

`display_name` and `category` are what a rebind screen shows and groups by;
`max_bindings` caps how many alternates the action accepts (`0` = unlimited).

> A player created before an action was defined will not have it. Define every
> action first, or call `create_player()` again after adding more.

## Usage: reading input

Player `0` is the default, so single-player code stays short:

```gdscript
func _process(_delta: float) -> void:
	if GWInputManager.i.is_action_just_pressed("open_pokedex"):
		open_pokedex()

	if GWInputManager.i.is_action_pressed("run"):
		speed = run_speed
```

Called without an event, `is_action_just_pressed()` and
`is_action_just_released()` use per-frame tracking, so they are safe in
`_process()` and `_physics_process()`. A press counts once: holding a stick, key
repeat, or pressing a second binding of an action that is already held does not
fire it again, and the release fires only when no binding is held anymore. Pass
the event when you are inside `_input()` and want to react to that exact event:

```gdscript
func _input(event: InputEvent) -> void:
	if GWInputManager.i.is_action_just_pressed("jump", event):
		jump()
```

For movement, `get_vector()` builds the vector from four actions:

```gdscript
var direction := GWInputManager.i.get_vector(
	"move_left", "move_right", "move_up", "move_down"
)
```

## Usage: hold, tap and double tap

These behaviors are **opt-in per action**: turn on the ones an action needs
with its `behaviors` flags. An action without them never fires a long press, a
tap or a double tap, and stays quiet on the signals.

| Flag | Enables |
|---|---|
| `GWAction.HOLD` | `is_action_long_pressed()`, `action_long_pressed` |
| `GWAction.TAP` | `is_action_tapped()`, `action_tapped` |
| `GWAction.DOUBLE_TAP` | `is_action_double_tapped()`, `action_double_tapped` |

Two settings tune them: `hold_time` (default 0.5 s) and `double_tap_time`
(default 0.3 s). `get_action_hold_time()` and `is_action_held_for()` work on
every action, flags or not.

| Query | True |
|---|---|
| `is_action_long_pressed(action)` | In the frame the action reaches `hold_time` while held. Once per press. |
| `is_action_tapped(action)` | In the frame it is released before `hold_time`. |
| `is_action_double_tapped(action)` | In the frame of a second tap that starts within `double_tap_time` of the first tap's release. |
| `get_action_hold_time(action)` | Seconds held in the current press (0 when released). |
| `is_action_held_for(action, seconds)` | While held for at least `seconds`. |

```gdscript
var fire := GWInputManager.i.define_action("fire", "Fire", [GWBinding.from_key(KEY_L)])
fire.behaviors = GWAction.HOLD | GWAction.TAP | GWAction.DOUBLE_TAP
fire.hold_time = 0.6   # before create_player(), or on player.actions["fire"]

func _process(_delta: float) -> void:
	var w := GWInputManager.i
	charge_bar.value = minf(w.get_action_hold_time("fire") / 0.6, 1.0)
	if w.is_action_long_pressed("fire"):
		shoot_charged()
	elif w.is_action_double_tapped("fire"):
		dodge()
	elif w.is_action_tapped("fire"):
		shoot()
```

- They read like `is_action_just_pressed()`: true in one frame, from
  `_process()` or `_physics_process()`. All take a `player_id` (default 0).
- Signals for event-driven code: `action_long_pressed(player_id, action)`,
  `action_tapped(player_id, action)`, `action_double_tapped(player_id, action)`.
- A long press is not a tap: releasing after `hold_time` fires nothing. Both
  presses of a double tap are taps too, so a double tap fires tap, double tap,
  tap. If a single tap must not also run when a double tap follows, act on the
  tap after `double_tap_time` has passed without a double.
- Three quick taps make one double tap; a fourth makes the second.
- They follow action maps: nothing is measured while the action's maps are
  off, and an input already held when its map turns on starts no hold.
- In a `GWConfig`, `behaviors` (checkboxes in the inspector), `hold_time` and
  `double_tap_time` are on each `GWActionConfig`.

## Usage: action maps (contexts)

An action map is a context in which a group of actions makes sense:
`Gameplay`, `UI`, `Vehicle`, `Dialogue`. Put actions in maps, then turn maps
on and off per player as the game changes context. A pause menu, for example,
turns `Gameplay` off so the character does not jump while the player picks
options with the same buttons.

```gdscript
var w := GWInputManager.i
w.define_action("jump", "Jump", [GWBinding.from_key(KEY_SPACE)], "Move", 2, ["Gameplay"])
w.define_action("accept", "Accept", [GWBinding.from_key(KEY_SPACE)], "Menu", 2, ["UI"])
w.define_action("pause", "Pause", [GWBinding.from_key(KEY_ESCAPE)], "System", 2, ["Gameplay", "UI"])
w.define_action("screenshot", "Screenshot", [GWBinding.from_key(KEY_F12)])  # no map: always on

func open_menu() -> void:
	GWInputManager.i.enable_only_maps(["UI"])

func close_menu() -> void:
	GWInputManager.i.enable_only_maps(["Gameplay"])
```

- An action can be in several maps and is read while **any** of them is on.
  An action with no map is always read.
- Every map starts on. `set_map_enabled(map, enabled, player_id)` turns one
  map on or off; `enable_only_maps(maps, player_id)` turns on exactly those.
  Both default to player 0; pass `GWInputManager.ALL_PLAYERS` for everyone,
  or call them on a `GWPlayer` directly.
- An action whose maps are all off reads as released: `is_action_pressed()` is
  false, strength and axis are 0, and it fires no `just_pressed` /
  `just_released`.
- Switching maps never fires edges by itself. If Space closes the menu and
  turns `Gameplay` on while it is still held, `jump` does not fire; it fires
  on the next press.
- Conflicts only count between actions that can be on at the same time. Space
  on `jump` (Gameplay) and `accept` (UI) is fine; Escape on `back` (UI) and
  `pause` (Gameplay + UI) is a conflict. `rebind_conflict` and the rebind menu's
  conflict policy follow this rule.
- Rebinding works whatever maps are on, and saved profiles keep every
  action's bindings. Which maps are on is game state, so it is not saved.
- `is_map_enabled(map, player_id)`, `is_action_enabled(action, player_id)`,
  `get_map_names()` and the `map_toggled(player_id, map, enabled)` signal
  tell you where things stand.
- In a `GWConfig`, each action has a `maps` list (the editor panel's **Maps**
  field, comma separated).

## Usage: local co-op

Give each player its own device. Keyboard is opt-in per player; gamepads are
assigned exclusively:

```gdscript
var p1 := wired.create_player(0, "Player 1")
p1.accepts_keyboard = true

var p2 := wired.create_player(1, "Player 2")
p2.assign_gamepad(0)
```

Assigning a pad takes it away from whoever had it before. For a single player
who should pick up any pad that gets plugged in, set `accepts_any_gamepad`
instead — it reads every connected pad no other player has claimed. Loading a
`SINGLE` or `ONLINE` config does this for player 0.

```gdscript
var p1 := wired.create_player(0, "Player 1")
p1.accepts_keyboard = true
p1.accepts_any_gamepad = true
```

Then pass the player id when reading:

```gdscript
if GWInputManager.i.is_action_pressed("attack", 1):
	players[1].attack()
```

### Press to join

`unassigned_device_pressed` fires when a device nobody owns produces a press —
which is exactly the signal a join screen needs:

```gdscript
func _ready() -> void:
	GWInputManager.i.unassigned_device_pressed.connect(_on_device_pressed)

func _on_device_pressed(device_id: int) -> void:
	var slot := next_free_slot()
	var player := GWInputManager.i.create_player(slot, "Player %d" % (slot + 1))
	player.assign_gamepad(device_id)
```

`get_unassigned_gamepads()` lists the pads still free, and
`device_connected` / `device_disconnected` cover hot-plugging. A pad that
disconnects is handed back to the same player when it reconnects.

> Calling `create_player()` with an id that already exists replaces that player
> (`player_removed` fires first) and frees its pads.

## Usage: rebinding at runtime

Rebinding is a listen mode: the manager captures the next valid input from a
device **the player owns** and writes it into the slot you named. Input from
other players' devices is ignored, so P1 cannot rebind with P2's pad.

```gdscript
func _on_rebind_button_pressed(action_name: String) -> void:
	GWInputManager.i.rebind_listening.connect(_on_listening, CONNECT_ONE_SHOT)
	GWInputManager.i.binding_remapped.connect(_on_remapped, CONNECT_ONE_SHOT)
	GWInputManager.i.start_rebind_listen(0, action_name, 0)

func _on_listening(player_id: int, action_name: String, binding_index: int) -> void:
	label.text = "Press any input for %s..." % action_name

func _on_remapped(player_id: int, action_name: String) -> void:
	refresh_rebind_list()
```

`binding_index` is which slot to overwrite — `0` is the primary binding, `1` the
first alternate, and so on. A slot past `max_bindings` cannot be filled: the
rebind is cancelled and `rebind_cancelled` fires instead of `binding_remapped`.

`start_rebind_listen()` returns `false` and does not listen when the player or
action does not exist, or the action has `allow_rebind = false`.

While listening, `is_listening_for_rebind()` returns true and gameplay queries
receive no input, so the key being captured does not also trigger whatever it is
bound to today. `cancel_rebind_listen()` aborts and emits `rebind_cancelled`.

Only the device the player is using when the listen starts can provide the new
binding. A player on a pad rebinds only with that pad's buttons and sticks, so a
keyboard key or a stray trackpad scroll is ignored. A player on keyboard/mouse
rebinds only with keys and mouse buttons. A player who has not pressed anything
yet can use any device they own. Escape always cancels. Set
`GWInputManager.i.rebind_from_active_device = false` to accept any owned device.

To fix the device type yourself, pass it as the fifth argument:

```gdscript
# Wait for a pad button even if the player opened this with the mouse.
GWInputManager.i.start_rebind_listen(0, "jump", 1, false, GWInputManager.RebindDevice.GAMEPAD)
```

| `RebindDevice` | Listens to |
|---|---|
| `ACTIVE` (default) | The device in use when the listen starts. |
| `KEYBOARD_MOUSE` | Keys and mouse buttons only. |
| `GAMEPAD` | Any pad the player owns, never the keyboard or the mouse. |
| `ANY` | Any device the player owns. |

Captured gamepad bindings are stored with `device_id = -1`, meaning "any pad
this player owns", so they keep working after a reconnect or on another machine.

To rebind the negative side of an axis action, pass `negative = true`:

```gdscript
GWInputManager.i.start_rebind_listen(0, "steer", 0, true)   # "steer left"
```

If the new input is already bound to other actions of the same player, the
rebind is kept and `rebind_conflict(player_id, action_name, conflicting_actions)`
fires so the screen can warn or swap:

```gdscript
GWInputManager.i.rebind_conflict.connect(func(pid, action, others):
	warning.text = "%s is also used by %s" % [action, ", ".join(others)]
)
```

## Usage: the ready-made rebind menu

`GWRebindMenu` is a controls screen you can drop into any options menu.
Instance `res://addons/ss-gameforge-wired/scenes/gw_rebind_menu.tscn` and show
it:

```gdscript
const REBIND_MENU := preload("res://addons/ss-gameforge-wired/scenes/gw_rebind_menu.tscn")

func open_controls() -> void:
	var menu: GWRebindMenu = REBIND_MENU.instantiate()
	menu.player_id = 0
	menu.closed.connect(menu.queue_free)
	$UI.add_child(menu)
```

It lists the player's actions by category, one row per action (two for an
axis: its positive and negative side, named by `positive_name` /
`negative_name`) and one button per binding slot:

- **Press a slot** (click, or `ui_accept` with keyboard or pad focus) and the
  player's next input becomes that binding. Escape or `listen_timeout` seconds
  cancel it.
- **Right-click a slot** to clear it.
- **Reset to defaults** restores this player's template bindings.
- **Back**, or `ui_cancel`, emits `closed`. What happens next is up to you.

The menu follows changes made elsewhere while it is open: `load_all_profiles()`,
a reset called by your code, or `set_binding()` / `remove_binding()` /
`apply_dict()` on its player. It rebuilds once per frame and keeps focus on
the same slot.

Hiding the menu cancels a capture in progress. It only offers the first empty
slot of an action (bindings fill in order) and hides actions with
`allow_rebind = false` unless `show_locked_actions` is on.

| Property | Default | Does |
|---|---|---|
| `player_id` | `0` | Whose bindings are shown. Changing it rebuilds the list. |
| `slots` | `2` | Slot columns. An action with a lower `max_bindings` shows fewer. Ignored with `slot_devices`. |
| `slot_devices` | empty | One column per device type, e.g. `[KEYBOARD_MOUSE, GAMEPAD]` (see below). |
| `categories` | all | Only these categories, in this order. |
| `maps` | all | Only actions in these action maps (actions with no map always show). |
| `conflict_policy` | `SWAP` | What happens when the new input is already bound (see below). |
| `listen_timeout` | `5.0` | Seconds before a capture gives up (`0` = never). |
| `auto_save` / `save_path` | `true` / default file | Save every change with `save_all_profiles()`. |
| `focus_on_show` | `true` | Focus the first slot when shown, for gamepad navigation. |
| `show_glyphs` | `true` | Show icons in the slots; off = text labels only. |
| `glyph_set` | default set | Your own icons (see *pad families and button glyphs*). A slot without an icon shows its text label. |
| `pad_family` | Auto | Names and icons for this pad family. Auto follows the pad the player is using and updates when they switch. |
| `glyph_size` | `40` | Icon height in pixels. |
| Texts group | English | Title, prompts and buttons; each goes through `tr()`. |

A clash is the new input already sitting in another slot of the same player:
another action, or another slot or the other side of the same action.
`conflict_policy` decides what happens. With Q on "Jump" and the player putting
Q on "Dash":

| Policy | Result |
|---|---|
| `SWAP` (default) | Dash gets Q, and Jump gets Dash's old key. Any extra clash is cleared. |
| `REJECT` | Refused: Dash keeps what it had and the menu says Q is already used. |
| `ALLOW` | Both keep Q, with a warning. For inputs shared across contexts. |

With `SWAP` and `REJECT` one input never ends up doing two things, and no
action is left without a binding. Each policy shows its own status line
(`swapped_text`, `rejected_text`, `conflict_text`).

Signals: `closed`, `binding_changed(action_name, slot, negative)` (not emitted
when `REJECT` refuses) and `conflict_detected(action_name, conflicting_actions)`.

The menu ships with a small default `Theme`. Replace the root's `theme` with
your own to restyle it. Besides the stock types it uses the type variations
`GWRebindCategory`, `GWRebindAction` and `GWRebindColumn` (Labels),
`GWRebindSlot` (Buttons) and `GWRebindStatus` (the prompt and conflict line).

### A column per device: `slot_devices`

Most games split the controls screen into a keyboard column and a gamepad
column. Set `slot_devices` and each column takes one device type:

```gdscript
menu.slot_devices = [GWInputManager.RebindDevice.KEYBOARD_MOUSE, GWInputManager.RebindDevice.GAMEPAD]
```

```
Action     Keyboard / Mouse    Gamepad
Jump       [ Space ]           [ ✕ ]
Dash       [ K ]               [ ○ ]
```

- A column shows the first binding of its type, **wherever it sits in the
  action's list**. A saved profile with a pad button first and a key second
  still shows each one in its own column. Two columns of the same type show the
  first and second binding of that type.
- A column **only listens to its type**, however the slot was opened. Clicking
  the gamepad column with the mouse still waits for a pad button.
- An empty column appends a new binding. If the action is already at
  `max_bindings`, the column is disabled.
- `SWAP` and `REJECT` work as usual. A key can never clash with a pad button,
  so a swap always stays within the column.
- Headers come from `keyboard_mouse_text` and `gamepad_text`, and go through
  `tr()`. An `ANY` or `ACTIVE` entry makes a column that takes whatever binding
  is left, with `any_device_text` as its header.
- The gamepad column uses the icons of the player's pad family, even while the
  player is on the keyboard.

Without `slot_devices`, the menu keeps the classic layout: column *i* is the
action's binding *i*.

For local co-op, show one menu per player with a different `player_id`: each
captures only from its own player's devices.

## Usage: saving bindings

```gdscript
GWInputManager.i.save_all_profiles()                  # user://gw_bindings.json
GWInputManager.i.load_all_profiles()
GWInputManager.i.reset_all_to_defaults()
```

`load_all_profiles()` changes nothing if the file is missing, and only applies
bindings to players that **already exist** — so create the players first, then
load. Besides bindings it restores each player's `accepts_keyboard` and
`accepts_any_gamepad`. Gamepad assignments are not saved, since device ids
change between sessions.

For several named profiles, `GWProfileManager` wraps the same thing in slots:

```gdscript
GWProfileManager.save(GWInputManager.i, "southpaw")
GWProfileManager.load_profile(GWInputManager.i, "southpaw")
GWProfileManager.list_profiles()      # ["southpaw", "default"]
GWProfileManager.delete_profile("southpaw")
```

Each profile is its own file, `user://gw_profile_<name>.json`. A profile name
must be a plain file name: names with `/`, `\` or `..` are refused with
`ERR_INVALID_PARAMETER`. `delete_profile()` also removes the profile's backup
files.

### Safe saves and corrupt files

Saving and loading both return an `Error`, so you can tell the player when
something went wrong:

```gdscript
if GWInputManager.i.save_all_profiles() != OK:
	show_warning("Could not save your controls")
```

- **Saves never leave a half-written file.** The data goes to `<file>.tmp`
  first and replaces the file only once it is fully written. The previous file
  is kept as `<file>.bak` (an unreadable file never overwrites a good backup).
  Where the platform refuses to rename over the old file, it is removed and the
  rename retried, but only once the backup exists. If the file is missing,
  `load_all_profiles()` loads `<file>.bak`.
- **A corrupt file is recovered from the backup.** If the file cannot be read
  (the game crashed mid-save, or it was edited by hand), it is renamed to
  `<file>.corrupt` and `<file>.bak` is loaded instead. With no usable backup the
  bindings stay as they are and `load_all_profiles()` returns
  `ERR_FILE_CORRUPT`.
- **Bad entries never wipe an action.** Each saved action is checked whole
  before it replaces anything. An action with malformed data keeps its current
  bindings, the rest of the file still loads, and a warning names what was
  skipped.
- `load_all_profiles()` returns `ERR_FILE_NOT_FOUND` when there is no file yet
  (the first run), and changes nothing.

The file records its format version (`"version": 1`). Files saved by wired
2.2 and earlier have no version and still load.

## Usage: the editor panel

Enabling the plugin adds a **GodotWired** main-screen tab next to 2D, 3D and
Script. Use it to build a `GWConfig` resource — the project's action list, its
player mode (`SINGLE`, `LOCAL_COOP`, `ONLINE`) and the default bindings — and
load it at startup instead of calling `define_action()` by hand:

```gdscript
const CONFIG := preload("res://input/game_input.tres")

func _enter_tree() -> void:
	SingletonNode.ensure_for(GWInputManager, get_tree().root, "GWInputManager")
	GWInputManager.i.load_config(CONFIG)
```

> `load_config()` clears every existing template **and player** before applying
> the config. Call it during startup, not mid-game.

### Default bindings in the panel

Select an action and its **Default Bindings** list appears under the
properties (two lists, positive and negative, for an axis):

| Control | What it does |
|---|---|
| **+ Capture** | Listens for the next key, mouse button or pad input and adds it. Esc cancels. |
| **+ Pad** | Picks a pad button or stick/trigger direction from a list, no pad needed. |
| **Capture** on a row | Replaces that binding with the next input (a stick keeps its deadzone). |
| **✕** | Removes the binding. |
| **Deadzone** | Pad axes only: values below it read as 0. |

Each row shows the device type, and its tooltip how Xbox, PlayStation and
Nintendo pads print that input. **Max Bindings** caps each list (0 =
unlimited), the same input is never added twice, and a warning lists inputs
that another action sharing a map already uses. **Behaviors**, **Hold Time**
and **Double Tap Time** set hold, tap and double tap; **Pad Buttons** sets
`use_button_labels`. Everything is written to the `GWConfig` when you press
**Save Config**.

Pad bindings captured here read any pad the player owns, by position, like
`from_joy_button()` in code.

## Usage: pad families and button glyphs

Wired tells which kind of pad a player holds and which device they are using
right now, so prompts can read "Press Ⓐ", "Press ✕" or "Press E" as the player
switches.

```gdscript
var family := GWInputManager.i.get_pad_family(0)       # GWDevice.PadFamily
var on_pad := GWInputManager.i.is_using_gamepad(0)

GWInputManager.i.active_device_changed.connect(func(player_id, device_id):
	refresh_prompts()   # device_id -1 = keyboard/mouse
)
```

- **Family** (`GENERIC`, `XBOX`, `PLAYSTATION`, `SWITCH`) comes from the pad's
  USB vendor id when the platform reports it, else from its name.
  `get_pad_family()` uses the pad the player last pressed something on, or
  their first owned pad.
- **Active device** changes on presses only: releases, small stick drift and
  mouse motion never flip it.
- **Model** (`GWDevice.PadModel`: `XBOX_360`, `XBOX_ONE`, `XBOX_SERIES`,
  `DUALSHOCK_3`, `DUALSHOCK_4`, `DUALSENSE`, `SWITCH_PRO`, `JOY_CON`,
  `GAMECUBE`, or `UNKNOWN`) from the USB product id or the name:
  `get_pad_model(player_id)`. Third-party pads report the model they emulate
  (an 8BitDo in X mode is an Xbox pad, in Switch mode a Pro Controller).
  `GWDevice.vendor_id` / `product_id` hold the raw ids.

### Prompts per player

Ask for an action and a player and get what that player would press **right
now**: the key while they are on the keyboard, the pad button (named and drawn
for their pad) while they are on a gamepad. One player: leave the id out. Two or
more: pass each player's id.

```gdscript
prompt_icon.texture = GWInputManager.i.get_action_glyph("jump")       # player 0
p2_icon.texture = GWInputManager.i.get_action_glyph("jump", 1)         # player 1
prompt_text.text = GWInputManager.i.get_action_label("interact", 0)    # "E" or "Pad Cross"
GWInputManager.i.get_action_glyph("move_x", 0, true)                   # an axis's negative side
GWInputManager.i.get_active_device(0)                                  # the GWDevice in use
```

Refresh them on `active_device_changed`. `get_action_binding()` returns the
binding itself, and `get_action_glyph()` takes your own `GWGlyphSet` as its last
argument.

### Labels per family

`get_display_name(family)` names pad inputs the way that pad prints them.
Without a family it is unchanged (`Pad A`):

| Binding | `XBOX` | `PLAYSTATION` | `SWITCH` |
|---|---|---|---|
| `JOY_BUTTON_A` (bottom) | `Pad A` | `Pad Cross` | `Pad B` |
| `JOY_BUTTON_Y` (top) | `Pad Y` | `Pad Triangle` | `Pad X` |
| Left shoulder / trigger | `Pad LB` / `Pad LT` | `Pad L1` / `Pad L2` | `Pad L` / `Pad ZL` |
| Left stick up | `Pad LS ↑` | `Pad L3 ↑` | `Pad LS ↑` |

Switch names follow the button's **position**: Godot's `JOY_BUTTON_A` is the
bottom button, which Nintendo labels B.

### Position or printed letter: `use_button_labels`

By default pad buttons are read by **position**, like SDL, Steam and most
games: `JOY_BUTTON_X` is the left face button on every pad, and on a Nintendo
pad it is named `Pad Y` because that is what is printed there.

Turn on `use_button_labels` to read them by the **printed letter** instead: a
`JOY_BUTTON_X` binding then fires with the button labeled X on any pad. Only
Nintendo-family pads change (A/B and X/Y swap); names, glyphs and rebinding
follow the same rule.

```gdscript
GWInputManager.i.use_button_labels = true
# or in the resource: GWConfig.use_button_labels = true
```

| `JOY_BUTTON_X` on a Nintendo pad | Button that fires | Name |
|---|---|---|
| `use_button_labels = false` (default) | left (printed Y) | `Pad Y` |
| `use_button_labels = true` | top (printed X) | `Pad X` |

### Glyph textures: `GWGlyphSet`

Wired ships a default set: Xbox, PlayStation, Switch and generic pads, keyboard
keys and mouse buttons, drawn for the addon (no third-party license).
`GWGlyphSet.get_default()` returns it:

```gdscript
var family := GWInputManager.i.get_pad_family(0)
icon.texture = GWGlyphSet.get_default().texture_for(binding, family)
```

To use your own art, a `GWGlyphSet` maps **glyph ids** to textures, so any
prompt pack works (for example Kenney's free *Input Prompts*, CC0). Name the
files after the ids and point `folder` at them. Give it the default set as
`fallback` to replace only some images:

```gdscript
var glyphs := GWGlyphSet.new()
glyphs.folder = "res://ui/prompts"            # xbox_a.png, ps_cross.png, key_space.png...
glyphs.fallback = GWGlyphSet.get_default()   # anything missing comes from the default set

var binding: GWBinding = player.actions["jump"].bindings[1]
icon.texture = glyphs.texture_for(binding, GWInputManager.i.get_pad_family(0))
```

`textures` (a dictionary id → `Texture2D`) overrides single files, and
`fallback` is another set to look in. When no texture is found,
`texture_for()` returns `null` and you show the text label instead.

Glyph ids (`GWBinding.get_glyph_ids(family)` lists them, most specific first):

| Input | Ids |
|---|---|
| Keys | `key_` + the key's label on the player's layout, then its US-QWERTY name, lowercase: `key_w`, `key_space`, `key_escape` |
| Mouse | `mouse_left`, `mouse_right`, `mouse_middle`, `mouse_wheel_up`, `mouse_wheel_down` |
| Xbox | `xbox_a`, `xbox_b`, `xbox_x`, `xbox_y`, `xbox_lb`, `xbox_rb`, `xbox_lt`, `xbox_rt`, `xbox_view`, `xbox_menu`, `xbox_ls`, `xbox_rs` |
| PlayStation | `ps_cross`, `ps_circle`, `ps_square`, `ps_triangle`, `ps_l1`, `ps_r1`, `ps_l2`, `ps_r2`, `ps_share`, `ps_options`, `ps_l3`, `ps_r3` |
| Switch | `switch_b`, `switch_a`, `switch_y`, `switch_x`, `switch_l`, `switch_r`, `switch_zl`, `switch_zr`, `switch_minus`, `switch_plus` |
| Any family | `<family>_dpad_up/down/left/right`, `<family>_ls_up/down/left/right`, `<family>_rs_…` |
| Generic | `pad_a`, `pad_b`, `pad_lb`, `pad_lt`, `pad_back`, `pad_start`… (also tried after the family's id) |

## Axis actions

An action can be an axis instead of a button. It then holds bindings for the
positive direction and a second list for the negative one, and reads back as a
single value in `[-1.0, 1.0]`:

```gdscript
wired.define_axis("steer", "Steer",
	[GWBinding.from_key(KEY_D), GWBinding.from_joy_axis(JOY_AXIS_LEFT_X, 1.0)],
	[GWBinding.from_key(KEY_A), GWBinding.from_joy_axis(JOY_AXIS_LEFT_X, -1.0)],
	"Driving", 2, "right", "left")

var steer := GWInputManager.i.get_action_axis("steer")
```

In a `GWConfig`, set `action_type` to `AXIS` and fill `default_bindings`
(positive side) and `default_negative_bindings` (negative side).

`positive_name` and `negative_name` on the action are the labels a rebind screen
shows for each side ("accelerate" / "brake").
