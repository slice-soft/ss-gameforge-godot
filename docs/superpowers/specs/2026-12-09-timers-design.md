# ss-gameforge-timers: design

Issue: #167, #170 · Status: approved 2026-12-09 (short design)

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

- Internal countdown: `Dictionary[StringName, float]` decremented in `_physics_process`
  (frame-exact for input windows, cheap with hundreds of ids, respects tree pause).
- A window started during a physics frame is not decremented in that same frame, so it
  lasts its full duration regardless of node order.
- `start(id, duration = -1)`: -1 reads the child window. Unknown id without explicit duration is
  an error (`push_error`, returns false). Explicit duration always wins.
- Queries on an id that never started return inactive / 0, no error.
- Ids are `StringName`; recommended pattern is a constants class per entity
  (`HeroTimers.COYOTE`) mirroring the child node names.
- Timeouts are collected, removed, then emitted, so a handler may restart the window.
- Naming follows newer addons: `GFTimers`, `GFTimerWindow`. The lookup is
  `get_timer_window()` (`get_window()` is taken by `Node`).
- Both scripts are `@tool` only for editor warnings (non-window children, window outside
  `GFTimers`); nothing counts in the editor.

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
