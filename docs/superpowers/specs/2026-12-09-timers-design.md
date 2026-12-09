# ss-gameforge-timers: design

Issue: #167 · Status: approved 2026-12-09 (short design)

## Intent

Gameplay is full of short time windows: coyote time, jump buffer, dash duration and
cooldown, invulnerability frames, combo windows, ability cooldowns. The usual pattern
(a `Timer` node per window, a bool flag mirroring it, and a `_on_timer_x_timeout`
callback that clears the flag) works, but the state of one window ends up in three
places. With a handful of timers it is fine; with dozens it is hard to follow and to
maintain.

The addon makes each window one id with one source of truth, queried directly, with
durations owned by designers in a resource.

## Goals

- One node per entity (`GFTimers`) holds all its windows. No `Timer` children, no flags.
- Durations live in a `GFTimerSet` `.tres` (list of `GFTimerDef`: id, duration, note),
  edited in the inspector by a designer without touching code.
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
- `start(id, duration = -1)`: -1 reads the set. Unknown id without explicit duration is
  an error (`push_error`, returns false). Explicit duration always wins.
- Queries on an id that never started return inactive / 0, no error.
- Ids are `StringName`; recommended pattern is a constants class per entity
  (`HeroTimers.COYOTE`) mirroring the set.
- Timeouts are collected, removed, then emitted, so a handler may restart the window.
- Naming follows newer addons: `GFTimers`, `GFTimerDef`, `GFTimerSet`.

## Approaches considered

1. `Timer` children + name-convention callbacks (the original game code): inspector per
   timer, but state spread over timer, flag and callback; one node per timer.
2. Internal counters + designer resource (chosen): single source of truth, scales,
   designers keep control through the `.tres`.

## Release

New addon: `initial-version` 0.1.0-rc.1 (rc) / 0.1.0 (stable), manifests at 0.0.0,
empty CHANGELOGs. Landing and docs sites before stable.
