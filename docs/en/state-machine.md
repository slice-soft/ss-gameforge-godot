# State Machine

`StateMachine` is a `Node` whose children are the states. Each state is a
`StateBase` node that receives `start()` when entered and `end()` when left, and
can opt into the process and input callbacks it actually needs.

## When to use

- A character, enemy or UI screen has behaviour that changes in clear phases.
- You want the flow of a scene (boot → loading → viewing) expressed as nodes.
- You want to see, in the remote scene tree, which state is currently running.

## Key API

- `change_to(state)` transitions to a child state, given as a `StateBase`
  reference (rename-safe) or by node name.
- `StateMachine.require_exports(node, optional = [])` (static) checks that every
  exported `StateBase` property of `node`, subclasses included, is assigned.
- `change_to_previous()` returns to the state left last.
- `current_state` and `previous_state` hold the `StateBase` instances.
- `signal state_changed(from, to)` fires after the new state has started.
- `@export default_state: StateBase` is the state entered on `_ready()`.
- `@export enable_debug_logging: bool` prints transitions in debug builds.
- `get_state_history()` returns the last 10 state names.
- `get_time_in_state()` returns the seconds since the current state started.
- `GFStateMachineOverlay` shows every running machine in-game (see below).

On `StateBase`:

- `start()` and `end()`, overridden by each state.
- `controlled_node` is the node the machine acts on.
- `state_machine` is a reference back to the machine.

## Usage: laying out the scene

Add a `StateMachine` node and make each state a child of it:

```
Player
└── StateMachine        (default_state → Idle)
    ├── Idle
    ├── Running
    └── Jumping
```

Set `default_state` in the inspector to the state that should run first. The
`StateMachine` node shows an editor warning when `default_state` is empty or not
one of its children, and for children that are not a `StateBase`.

> `controlled_node` is resolved as the machine's `owner` — the root of the scene
> the machine was saved in — or as its parent when the machine is itself the
> scene root. Each state receives it before `start()` is called.

## Usage: writing a state

```gdscript
extends StateBase
class_name RunningState

func start() -> void:
	controlled_node.play_animation("run")

func end() -> void:
	controlled_node.stop_animation()

func on_physics_process(delta: float) -> void:
	if controlled_node.velocity.is_zero_approx():
		state_machine.change_to("Idle")
```

Prefer references over names, see
[Referring to states](#usage-referring-to-states-rename-safe).

The machine only forwards a callback if the state defines it, so a state that
does not need physics simply omits `on_physics_process`. The available hooks are
`on_process(delta)`, `on_physics_process(delta)`, `on_input(event)`,
`on_unhandled_input(event)` and `on_unhandled_key_input(event)`.

## Usage: typing `controlled_node`

`controlled_node` is a plain `Node`. A small base class per machine buys you
autocompletion and type checks in every state — the showcase does this:

```gdscript
extends StateBase
class_name GameManagerStateBase

var game_manager: GameManager:
	set(value): controlled_node = value
	get: return controlled_node as GameManager
```

States then extend `GameManagerStateBase` and use `game_manager` directly.

## Usage: referring to states (rename-safe)

A state name passed as a string is a second copy of the node's name: renaming the
node does not update it, and nothing fails until that transition runs. Export a
reference instead; the editor keeps it in sync when the node is renamed or moved.

```gdscript
extends StateBase
class_name RunningState

@export var idle: StateBase
@export var jump: JumpState      # a StateBase subclass works too

func _ready() -> void:
	StateMachine.require_exports(self)

func on_physics_process(delta: float) -> void:
	if Input.is_action_just_pressed("jump"):
		state_machine.change_to(jump)
	elif controlled_node.velocity.is_zero_approx():
		state_machine.change_to(idle)
```

Assign each export in the inspector: select the `Running` node and drag the target
state from the scene tree onto the field, or use *Assign…*. Only nodes of the
exported type can be picked.

`require_exports(self)` reports every unassigned `StateBase` export of the script
in one error when the scene loads, instead of on the first jump. New exports are
checked without touching that line; `optional` lists exports that may stay empty.

Names still work (`change_to("Idle")`, or constants in a resource), for dynamic
cases such as a state name read from data.

## Usage: reacting to transitions

```gdscript
func _ready() -> void:
	$StateMachine.state_changed.connect(_on_state_changed)

func _on_state_changed(from: String, to: String) -> void:
	print("%s -> %s" % [from, to])
```

The default state fires it too, with `from` as an empty string, since nothing
was running before it. It also appears first in `get_state_history()`.

## Seeing it in-game: GFStateMachineOverlay

A `CanvasLayer` that lists every running machine while the game runs: host, current
state, time in that state and previous state. Add it to the main scene, or a test
scene, and run; it needs no code.

- `toggle_action`: an input action that shows and hides it (empty: always visible).
- `show_in_release`: keep it in release exports (off by default: debug builds only).
- `screen_offset`, `font_size`.

It draws on top (`layer` 128) and ignores the mouse.

## Behaviour worth knowing

- **Re-entering the current state is ignored.** `change_to()` returns early when
  the target is already active, so a state cannot restart itself this way.
- **A missing state is an error, not a crash.** An unknown name, a child that is
  not a `StateBase`, or a reference to a state of another machine calls
  `push_error()` and leaves the current state running.
- **Transitions requested during a transition wait their turn.** A `change_to()`
  called from `start()` or `end()` runs right after the current transition has
  finished and emitted `state_changed`, so listeners always see `A -> B` before
  `B -> C`.
- **The default state starts deferred.** `_ready()` defers the first transition,
  so the whole tree is available by the time `start()` runs. A `change_to()`
  made before that wins: the default state is then skipped.
- **`change_to_previous()` only remembers one step back.** It is a swap, not a
  stack: use it for pause screens, not for deep navigation history.
