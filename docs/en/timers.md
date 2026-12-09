# Timers

`GFTimers` holds the short gameplay time windows of one entity: coyote time, jump
buffer, dash duration and cooldown, invulnerability frames, combo windows. Each window
is an id with **one source of truth**: you ask it directly instead of keeping a bool
flag in sync with a `Timer` and a callback.

Durations live in a `GFTimerSet` resource (`.tres`) that a designer edits in the
inspector. Code says **which** window, never **how long**.

## When to use

- Input windows: coyote time, jump buffer, double tap, combo windows.
- Cooldowns and durations: dash, abilities, invulnerability after a hit.
- Any "is this still allowed right now?" check in gameplay code.

For repeating timers (spawn every N seconds) or one-off delays, Godot's `Timer` and
`get_tree().create_timer()` are still the right tool.

## Setup

1. Create a `GFTimerSet` resource (`New Resource → GFTimerSet`), add one `GFTimerDef`
   per window: `id`, `duration` (seconds) and a `note` for the team.
2. Add a `GFTimers` node to your character and assign the set to `timer_set`.
3. Optional but recommended: a constants class with the same ids, so code gets
   autocomplete and typos fail at parse time.

```gdscript
# hero_timers.gd
class_name HeroTimers
const COYOTE := &"coyote"
const JUMP_BUFFER := &"jump_buffer"
const DASH := &"dash"
const DASH_COOLDOWN := &"dash_cooldown"
```

## Key API

- `start(id, duration = -1) -> bool` opens or restarts a window. `-1` uses the set's
  duration; an explicit duration always wins. Fails (`false` + error) only when the id
  has no duration anywhere.
- `is_active(id) -> bool` is `true` while the window is open. An id that never started
  is simply inactive.
- `consume(id) -> bool` closes an open window and returns `true`; `false` if it was
  closed. Made for buffers and one-use windows.
- `stop(id) -> bool` closes without emitting `timeout`.
- `time_left(id) -> float`, `get_duration(id) -> float` (`-1` if not in the set).
- `add_time(id, seconds) -> bool` extends an open window; negative values shorten it,
  and reaching 0 times it out at once.
- `stop_all()`, `get_active() -> Dictionary[StringName, float]` (for debug overlays).
- `signal timeout(id)` fires when a window runs out (by time or `add_time`), never on
  `stop` or `consume`. The window is already closed, so the handler may restart it.
- `enable_debug_logging` prints every start, consume, stop and timeout.

Windows count down in physics frames, so input windows are frame-exact, and they stop
while the tree is paused (they follow the node's `process_mode`). A window started
during a physics frame does not lose time in that same frame.

## Usage

```gdscript
@onready var timers: GFTimers = $Timers

func _physics_process(delta: float) -> void:
	# Walked off a ledge without jumping: open coyote time.
	if was_on_floor and not is_on_floor() and not jumped:
		timers.start(HeroTimers.COYOTE)

	# Remember the press for a moment, in case we land right after.
	if Input.is_action_just_pressed("jump"):
		timers.start(HeroTimers.JUMP_BUFFER)

	if (is_on_floor() or timers.is_active(HeroTimers.COYOTE)) \
			and timers.consume(HeroTimers.JUMP_BUFFER):
		timers.consume(HeroTimers.COYOTE)
		jump()

	if Input.is_action_just_pressed("dash") \
			and not timers.is_active(HeroTimers.DASH) \
			and not timers.is_active(HeroTimers.DASH_COOLDOWN):
		timers.start(HeroTimers.DASH)
```

React to the end of a window only when something must happen then:

```gdscript
func _ready() -> void:
	timers.timeout.connect(_on_timer_timeout)

func _on_timer_timeout(id: StringName) -> void:
	if id == HeroTimers.DASH:
		timers.start(HeroTimers.DASH_COOLDOWN)
```

With a state machine, a `Dash` state can call `timers.start(HeroTimers.DASH_COOLDOWN)`
in its `end()`.

## Designers

Everything a designer tunes is in the `.tres`: open it, change `duration`, save. No
script changes. A power-up can use `add_time()` at runtime (for example a longer
invulnerability), without touching the set. Duplicated or empty ids in a set print a
warning when the node is ready.
