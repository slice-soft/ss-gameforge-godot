# Timers

`GFTimerWindow` is one short gameplay time window: coyote time, jump buffer, dash
duration and cooldown, invulnerability frames, combo windows. Each window has **one
source of truth**: you ask it directly instead of keeping a bool flag in sync with a
`Timer` and a callback.

`GFTimers` groups the windows of one entity. Designers select a window in the scene
tree to tune it; code says **which** window, never **how long**.

## When to use

- Input windows: coyote time, jump buffer, double tap, combo windows.
- Cooldowns and durations: dash, abilities, invulnerability after a hit.
- Any "is this still allowed right now?" check in gameplay code.

For repeating timers (spawn every N seconds) or one-off delays, Godot's `Timer` and
`get_tree().create_timer()` are still the right tool.

## Setup

1. Add a `GFTimers` node to your character.
2. Add one `GFTimerWindow` child per window and name it. Set its `duration` (seconds)
   and a `note` for the team.
3. In your character script, export one reference per window and assign them in the
   inspector.

```
Hero
└─ Timers          (GFTimers)
   ├─ Coyote       (GFTimerWindow)  duration 0.12
   ├─ JumpBuffer   (GFTimerWindow)  duration 0.15
   ├─ Dash         (GFTimerWindow)  duration 0.18
   └─ DashCooldown (GFTimerWindow)  duration 0.6
```

```gdscript
@export var timers: GFTimers
@export var coyote: GFTimerWindow
@export var jump_buffer: GFTimerWindow
@export var dash: GFTimerWindow
@export var dash_cooldown: GFTimerWindow

func _ready() -> void:
	timers.require([coyote, jump_buffer, dash, dash_cooldown])
```

Exported references are kept in sync by the editor: renaming or moving a window does
not break the code. `require()` makes an unassigned reference fail when the scene
loads, with one error listing every problem, instead of on the first jump.

## GFTimerWindow

- `start(duration = -1)` opens or restarts the window. `-1` uses `duration`; another
  value is used for this run only.
- `is_active() -> bool` is `true` while the window is open.
- `consume() -> bool` closes an open window and returns `true`; `false` if it was
  closed. Made for buffers and one-use windows.
- `stop() -> bool` closes without emitting `timed_out`.
- `time_left() -> float`, and `duration` / `note` as exported properties.
- `add_time(seconds) -> bool` extends an open window; negative values shorten it, and
  reaching 0 times it out at once.
- `signal timed_out` fires when the window runs out (by time or `add_time`), never on
  `stop` or `consume`. The window is already closed, so the handler may restart it.

A window counts down in physics frames, so input windows are frame-exact, and only
while it is open: idle windows cost nothing. It stops while the tree is paused
(follows its `process_mode`). A window started during a physics frame does not lose
time in that same frame. A window also works on its own, without `GFTimers`.

## GFTimers

- `require(entries) -> bool` checks window references and ids (see Setup).
- `signal timeout(id)` fires for any child window that runs out, with its node name.
- `stop_all()`, `get_active() -> Dictionary[StringName, float]` (for debug overlays).
- `enable_debug_logging` prints every start, consume, stop and timeout.
- `get_timer_window(id) -> GFTimerWindow`: the child with that node name.
- The window operations by node name, for dynamic cases: `start(id, duration = -1)`,
  `is_active(id)`, `consume(id)`, `stop(id)`, `time_left(id)`, `add_time(id, s)`,
  `get_duration(id)`. `start(id, duration)` with no child of that name creates one.
  An unknown id is simply inactive.

Ids are node names, exactly (case included), and are not updated by renames. Prefer
references; when you use ids, list them in `require()`.

## Usage

```gdscript
func _physics_process(delta: float) -> void:
	# Walked off a ledge without jumping: open coyote time.
	if was_on_floor and not is_on_floor() and not jumped:
		coyote.start()

	# Remember the press for a moment, in case we land right after.
	if Input.is_action_just_pressed("jump"):
		jump_buffer.start()

	if (is_on_floor() or coyote.is_active()) and jump_buffer.consume():
		coyote.consume()
		jump()

	if Input.is_action_just_pressed("dash") \
			and not dash.is_active() and not dash_cooldown.is_active():
		dash.start()
```

React to the end of a window only when something must happen then:

```gdscript
func _ready() -> void:
	dash.timed_out.connect(dash_cooldown.start)
```

With a state machine, a `Dash` state can call `dash_cooldown.start()` in its `end()`.

## Designers

Everything a designer tunes is in the scene tree: select a window, change `duration`,
save. No script changes, and Ctrl+Z works. An inherited scene (a faster enemy, say) can
override a single window. A power-up can use `add_time()` at runtime (for example a
longer invulnerability). Children of `GFTimers` that are not a `GFTimerWindow` show an
editor warning and are ignored.
