# ss-gameforge-state-machine: rename-safe references and designer tools

Issue: #179 · Status: approved 2026-12-10 (short design)

## Intent

Bring the timers improvements (rc.3–rc.4) to the state machine. Transitions named
states by string (`change_to("Dash")`), a second copy of the node name that renames
do not update and that only fails when the transition runs.

## Decisions

- Additive only: the addon is stable (1.0.2). `change_to(String)` and
  `state_changed(from: String, to: String)` keep working; class names stay
  `StateMachine` / `StateBase` (no `GF` prefix rename).
- `change_to(state: Variant)`: a `StateBase` reference, or a `String` / `StringName`
  node name. A reference must be a direct child of the machine; anything else
  (another machine's state, null, wrong type) is a `push_error` and the current
  state keeps running. Queued transitions keep the value as given.
- `change_to_previous()` passes the reference, so it survives renames too.
- `StateMachine.require_exports(node, optional = [])`, static: script-variable,
  editor-visible exports whose class is `StateBase` or any global subclass
  (walks `ProjectSettings.get_global_class_list()` bases). Unassigned ones in one
  `push_error`; none found is a warning. Same rule will be applied to
  `GFTimers.require_exports` (#180).
- Editor warnings on `StateMachine`: no `default_state`, `default_state` not a
  child, children that are not a `StateBase`. Needs `@tool`; in the editor
  `_ready` disables every process/input callback and returns before the deferred
  default start, and `_process` / `_physics_process` return early. A child is a
  state if `is StateBase` or its script chain reaches the `StateBase` global
  class (non-tool state scripts are placeholders in the editor).
- `get_time_in_state()` (msec ticks at `_enter`).
- `GFStateMachineOverlay` (`CanvasLayer`, layer 128): machines join the runtime
  group `gf_state_machines`; one row per machine: host, state, time in state,
  previous. Debug builds only unless `show_in_release`; `toggle_action`.
- Icons for `StateMachine`, `StateBase` and the overlay.

## Approaches considered

1. Keep strings + constants resource (previous docs): two copies of each name.
2. Exported references + `require_exports` (chosen): same pattern as timers; the
   editor keeps references in sync and load-time validation covers unassigned ones.

## Not done

- Renaming classes or changing the signal signature (breaking on a stable addon).
- `note` on `StateBase`.

## Release

`feat` on `release` → next rc of 1.1.0, then promote to stable after testing in a game.
