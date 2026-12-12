# ss-gameforge-timers: design

Issue: #167, #170, #173, #176 · Status: approved 2026-12-09 (short design)

## Intent

Gameplay is full of short time windows: coyote time, jump buffer, dash duration and
cooldown, invulnerability frames, combo windows, ability cooldowns. The usual pattern
(a `Timer` node per window, a bool flag mirroring it, and a `_on_timer_x_timeout`
callback that clears the flag) works, but the state of one window ends up in three
places. With a handful of timers it is fine; with dozens it is hard to follow and to
maintain.

The addon makes each window one id with one source of truth, queried directly, with
durations owned by designers in the scene tree.

## Goals

- One node per entity (`GFTimers`) holds all its windows, one `GFTimerWindow` child per
  window (node name = id; `duration`, `note`). Designers tune them in the scene tree.
  No `Timer` nodes, no flags.
- Code says which window, not how long: `start(id)`, `is_active(id)`, `consume(id)`.
- Runtime tuning: `add_time(id, seconds)` (negative subtracts; reaching 0 times out).
- `timeout(id)` signal for reacting to the end of a window.
- Debug: `get_active()` and optional logging of start/consume/timeout.

## Non-goals

- No repeating timers, no autostart, no per-timer process mode. One-shot windows only.
- No `Timer` node compatibility layer and no name-convention callbacks.

## Decisions

- Countdown lives in each `GFTimerWindow` (`_physics_process`, enabled only while open:
  frame-exact for input windows, idle windows cost nothing, respects tree pause).
- #173: code holds exported `GFTimerWindow` references (rename/move-safe) and calls
  `start/consume/is_active/stop/time_left/add_time` on them; `timed_out` signal per
  window. The by-name API on `GFTimers` stays for dynamic cases (`start(id, d)` creates
  a missing child). `GFTimers.require(entries)` checks refs and ids at load time and
  reports all problems in one error. A window works without `GFTimers`.
- A window started during a physics frame is not decremented in that same frame, so it
  lasts its full duration regardless of node order.
- `start(id, duration = -1)`: -1 reads the child window. Unknown id without explicit duration is
  an error (`push_error`, returns false). Explicit duration always wins.
- Queries on an id that never started return inactive / 0, no error.
- Ids are node names (`StringName`) and do not follow renames; references are the
  recommended path, ids go in `require()`.
- Timeouts are collected, removed, then emitted, so a handler may restart the window.
- Naming follows newer addons: `GFTimers`, `GFTimerWindow`. The lookup is
  `get_timer_window()` (`get_window()` is taken by `Node`).
- `GFTimers` is `@tool` only for editor warnings (non-window children, no children);
  nothing counts in the editor.

## Designer tools (#176)

Split of work, decided 2026-12-10: the programmer places windows and wires them in code;
the designer tunes `duration` in the inspector. To support that:

- `GFTimers.require_exports(node, optional = [])`, static: reads the node's exported
  properties whose hint string is `GFTimerWindow` (script variables shown in the
  editor) and reports unassigned ones in one `push_error`. Replaces listing every
  export again in `require()`. No window exports at all is a warning, not an error.
- `GFTimerWindow.enable_debug_logging`: a standalone window logs on its own, labelled
  `Host/Window`. Under `GFTimers`, either flag turns logging on.
- `GFTimerOverlay` (`CanvasLayer`, layer 128): lists windows from the runtime group
  `gf_timer_windows` (every window joins it in `_ready`). Shows the current run's
  duration (start() may override it). Debug builds only unless `show_in_release`.
- Not done: editor warnings for unassigned exports (they live on the user's script,
  usually not `@tool`) or for unused windows (uses by id, `$Path` or other scenes would
  be false positives).

## Approaches considered

1. `Timer` children + name-convention callbacks (the original game code): inspector per
   timer, but state spread over timer, flag and callback; one node per timer.
2. Internal counters + a `GFTimerSet` resource of `GFTimerDef` (built first, dropped
   2026-12-09 after trying it in a game): nested array rows show only the class name,
   every edit is one level deeper, and a deleted row is easy to miss.
3. Internal counters + `GFTimerWindow` child nodes (chosen): windows visible by name in
   the scene tree, inspector shows only duration and note, undo and inherited scenes
   work, code API unchanged.

## Release

New addon: `initial-version` 0.1.0-rc.1 (rc) / 0.1.0 (stable), manifests at 0.0.0,
empty CHANGELOGs. Landing and docs sites before stable.
