# ss-gameforge-settings: design

Issue: #141 (GF-001, CP002.1 §3.1) · Status: draft 2026-12-05 (builder check done)

## Intent

Every game needs user settings (volume, window mode, language, ...) that survive restarts,
do not break when the game updates its settings layout, and do not leave the game in a
half-loaded state when the file is damaged. Godot's native pieces (`ConfigFile`,
`AudioServer`, `DisplayServer`, `TranslationServer`) save and apply values, but have no
schema, validation, migrations, safe writes or corruption recovery. Measured in the CP002.1
PoC: `ConfigFile.load()` on a corrupt file returns an error but keeps the sections parsed
before the error.

The addon is a thin, genre-agnostic settings layer: declared settings, validated values,
safe persistence in `user://`, migrations, and optional appliers that push values into the
engine. It ships no UI.

## Goals

- Declare settings in a `.tres` schema resource edited in the inspector (primary path), and
  add settings at runtime with `register()` (dynamic path, e.g. one entry per detected monitor).
- Each setting has key, type, default, optional min/max, optional allowed options, optional
  platform feature tags.
- Validation: type coercion between numeric types, range clamping, rejection of values not in
  options, safe comparison of mixed types (fixes the PoC's `float == String` script error).
- Changes apply **immediately** and autosave after a short delay.
- **Preview/revert** for risky changes (the "Keep these display settings? 10s" flow).
- Schema versioning with code-registered migrations.
- Safe persistence: write to `.tmp`, back up the previous file to `.bak`, swap by rename.
  On load, a file that cannot be parsed is moved to `.corrupt` and `.bak` is tried; with no
  usable file the game runs on defaults. A file is never loaded partially.
- Optional appliers for audio, display and locale, separate from storage.
- Public API documented in EN/ES.

## Non-goals

- Settings UI (a future `ss-gameforge-settings-ui` package may come later).
- Input rebinding and input profiles. Wired owns them.
- Cloud sync, multiple settings profiles/slots, encryption.
- Built-in EventBus or Wired integration code (see "Integrations").

## Anti-goals

- A store that silently loads half of a corrupt file.
- A hard dependency on another peer addon (Wired, Save, EventBus).
- Appliers that crash or misbehave in headless runs, on the Web, or on mobile.

## Constraints

- Godot 4.5+ (dev project on 4.7). Pure GDScript, no native binaries.
- Depends only on `ss-gameforge-singleton` (`^1.0.2`), declared in `plugin.cfg [dependencies]`,
  same as toast, wired and event-bus. See the dependency clarification comment on #141.
- Standard addon layout: `addons/ss-gameforge-settings/` with `plugin.cfg` (release-please
  version markers), `plugin.gd`, empty `CHANGELOG.md`, and core scripts.
- Supported setting types: `bool`, `int`, `float`, `String`, `StringName`, `Vector2`,
  `Vector2i`, `Vector3`, `Vector3i`, `Color`. Object values are never accepted, even if
  `ConfigFile` can parse `Object(...)` entries: a loaded value of `TYPE_OBJECT` is discarded.
- `DirAccess.rename_absolute` over an existing file on Windows is **not verified** (REPORT
  §2). The code must tolerate a failed rename without losing data; cross-platform
  validation belongs to GF-005.

## Approaches considered

- **A. Layered (chosen):** pure data resources, a `RefCounted` store, a static file helper,
  applier resources, and a thin `SingletonNode` that wires them together. Store and file
  helper are testable headless without a scene; appliers are pluggable; matches the issue's
  "separate storage from appliers and UI". Costs about five files instead of the PoC's two.
- **B. One node does everything:** fewer files, but persistence tests need a SceneTree and
  extending appliers means subclassing the node.
- **C. Each setting applies itself (GGS style):** convenient, but mixes data with engine side
  effects and prevents applying one setting in two ways. Rejected.

Declaration: **resource + `register()`** (chosen by the user) over resource-only or code-only.
Change semantics: **immediate + preview/revert** (chosen by the user) over immediate-only or
transactional "Apply/Cancel".

## Design

### Files

```
addons/ss-gameforge-settings/
  plugin.cfg, plugin.gd, CHANGELOG.md, CHANGELOG-rc.md
  core/gf_setting_def.gd        GFSettingDef        Resource
  core/gf_settings_schema.gd    GFSettingsSchema    Resource
  core/gf_settings_store.gd     GFSettingsStore     RefCounted
  core/gf_settings_file.gd      GFSettingsFile      static helper
  core/gf_settings.gd           GFSettings          SingletonNode
  appliers/gf_settings_applier.gd  GFSettingsApplier  Resource base
  appliers/gf_audio_applier.gd     GFAudioApplier
  appliers/gf_display_applier.gd   GFDisplayApplier
  appliers/gf_locale_applier.gd    GFLocaleApplier
```

### GFSettingDef (Resource)

`key: StringName`, `type: Variant.Type`, `default_value: Variant`, `min_value`/`max_value`
(float, default ±INF, numeric types only), `options: Array` (empty = any),
`platforms: PackedStringArray` (`OS.has_feature` tags, empty = all).

- `is_available() -> bool`.
- `sanitize(value) -> Dictionary` `{ok: bool, value: Variant}`. Numeric ↔ numeric/bool
  coercion, `String` ↔ `StringName` coercion, then clamp (still `ok`). A value that cannot be
  coerced, or is not in `options`, returns `ok = false`.
- `validate() -> PackedStringArray`: configuration errors (empty key, key with no `/`,
  default of the wrong type, unsupported type, default outside range/options).

Keys have the form `section/name`. The text before the **first** `/` is the `ConfigFile`
section; the rest (which may contain more `/`) is the key. This fixes the PoC's `split`.

### GFSettingsSchema (Resource)

`schema_version: int = 1`, `settings: Array[GFSettingDef]`, `appliers: Array[GFSettingsApplier]`.

### GFSettingsStore (RefCounted)

Holds definitions and current values. No file access and no engine side effects.

- Signals: `changed(key: StringName, value: Variant)`.
- `register(def) -> bool`: rejects invalid or duplicate defs with an error; skips
  unavailable ones (platform). If a stored value for the key was loaded earlier (kept as an
  unknown entry), it is sanitized and adopted, and `changed` is emitted.
- `get_value(key)`, `has(key)`, `get_def(key)`, `keys()`.
- `set_value(key, value) -> bool`: sanitizes, stores, emits `changed` only when the stored
  value actually changes. An invalid value (`ok = false`) is **ignored**: the current value
  stays, with a warning. Returns true when the stored value equals the input (same type
  and value), false when it was coerced, clamped, ignored, or the key is unknown. All
  equality checks compare `typeof` first. When reading a file, an invalid stored value
  falls back to the default instead.
- `reset(key)`, `reset_all()`.
- Preview: `begin_preview()` snapshots all values; `is_previewing()`; `confirm_preview()`
  drops the snapshot; `revert_preview()` restores the snapshot through `set_value` (so
  `changed` fires and appliers re-run). `begin_preview()` while already previewing is a
  warning and a no-op.
- Migrations: `add_migration(from_version: int, fn: Callable)`; `fn` receives the raw
  `ConfigFile` and mutates it to `from_version + 1`.
- Serialization: `to_config(schema_version) -> ConfigFile` and
  `from_config(cf, schema_version) -> Error`. `from_config` runs migrations in order from the
  file's `meta/schema_version` (missing = 0) up to the current version, then reads each known
  key through `set_value`. Unknown keys (including unavailable-platform settings) are kept in
  an internal dictionary and written back by `to_config`, so data is not lost across
  platforms or before a dynamic `register()`. A file version **newer** than the schema
  version, or a gap with no migration, is read best-effort: no migrations run, known keys
  are read through the file-value path (invalid → default), unknown keys are preserved,
  and the store reports `ERR_FILE_UNRECOGNIZED` so the caller knows the file was newer
  (status `NEWER_VERSION`, below).

### GFSettingsFile (static)

- `write(cf: ConfigFile, path) -> Error`: `cf.save(path.tmp)`; on failure remove `.tmp` and
  return the error. If `path` exists, copy it to `path.bak` (warning on failure). Rename
  `.tmp` → `path`; if the rename fails **and** the backup succeeded, remove `path` and retry
  once. If the backup failed, never remove `path`: return the error and leave `.tmp`.
  (Wired's `save_all_profiles` has the gap this closes; tracked as a separate Wired issue.)
- `read(path) -> Dictionary` `{status, config}`. Status enum `LoadStatus`:
  `LOADED`, `NO_FILE`, `RESTORED_FROM_BACKUP`, `CORRUPT_USING_DEFAULTS`, `NEWER_VERSION`. A parse error moves
  `path` to `path.corrupt` (replacing an older one) and tries `path.bak`. A parsed file is
  used whole or not at all. When `path` is missing but `path.bak` exists (a crash between
  remove and rename), `.bak` is loaded and the status is `RESTORED_FROM_BACKUP`. `.tmp` is
  never loaded; it is deleted on the next successful write.
- `delete(path)`: removes the file and its `.tmp/.bak/.corrupt` siblings (`.v<N>` copies are
  kept).

### GFSettings (SingletonNode)

Accessor `GFSettings.i` (same pattern as `ToastService.i`), created with
`SingletonNode.ensure_for` or placed in a scene.

- Exports: `schema: GFSettingsSchema`, `path := "user://settings.cfg"`,
  `autosave_delay := 0.5` (seconds; 0 = save on every change), `load_on_ready := true`.
- Signals: `changed(key, value)` (re-emitted from the store), `loaded(status)`,
  `saved(error)`.
- Forwards the store API (`get_value`, `set_value`, `reset`, `register`, `add_migration`,
  preview methods). `store` is exposed for advanced use.
- `load_settings() -> LoadStatus`, `save_now() -> Error`, `apply_all()`.
- Newer file (chosen by the user): when the load status is `NEWER_VERSION`, the first save
  of the session first copies the original file to `<path>.v<N>` (N = the file's
  `schema_version`; an existing copy is not overwritten). The new file is written with the
  current schema version. The newer data stays safe for when the player updates again.
- Load order on ready: register schema defs → read file → migrate → apply all values through
  every applier once → emit `loaded`. Migrations added in code must be registered before
  load: either set `load_on_ready = false` and call `load_settings()` after
  `add_migration(...)`, or add migrations before the node enters the tree.
- Autosave: each `changed` restarts a timer of `autosave_delay`; while previewing, autosave is
  suspended, `confirm_preview()` saves, `revert_preview()` does not. Pending saves are
  flushed on `NOTIFICATION_WM_CLOSE_REQUEST` and on `_exit_tree`. **Previewed values are
  never written:** a flush during a preview writes the snapshot values, and a crash during
  a preview leaves the last confirmed file on disk.
- Preview timeout: `begin_preview(timeout_sec := 0.0)`. With a timeout > 0 the node reverts
  automatically when it runs out and emits `preview_expired`. `preview_time_left()` lets a
  UI show the countdown. 0 = no timer, the game confirms or reverts itself.
- Appliers: schema appliers plus `add_applier()` at runtime. On every `changed`, each
  applier whose `handles(key)` is true gets `apply(key, value)`.

### Appliers

`GFSettingsApplier` (Resource): `handles(key) -> bool`, `apply(key, value) -> void`. Games
write their own by extending it (this is how a game ties a setting to Wired, for example).

Expected value types are public API (changing them later forces a migration):

| Applier | Key | Type and range |
|---|---|---|
| Audio | one per bus | `float` 0..1 linear volume |
| Display | `window_mode` | `int`, `DisplayServer.WindowMode` |
| Display | `vsync` | `int`, `DisplayServer.VSyncMode` |
| Display | `window_size` | `Vector2i` |
| Display | `scale_3d` | `float`, 0.25..2.0 |
| Locale | `key` | `String` locale code |

- `GFAudioApplier`: `buses: Dictionary` key → bus name. Sets linear volume; missing bus is a
  warning.
- `GFDisplayApplier`: optional keys for `window_mode`, `vsync`, `window_size`, `scale_3d`
  (empty key = not handled). Skips everything when `DisplayServer.get_name() == "headless"`;
  skips window size/mode where the platform cannot change them (Web, mobile). Applies to the
  main window and the root viewport.
- `GFLocaleApplier`: `key` → `TranslationServer.set_locale`.

### Integrations

No integration code in v1. The docs show (1) connecting `GFSettings.i.changed` to an
EventBus signal, and (2) a custom applier that stores the active Wired profile name as a
`String` setting and calls `GWProfileManager.load_profile`. Bindings stay in Wired's files.

## Deliverables

1. The addon (files above), version starting at `0.1.0`.
2. Release-please registration in both configs and both manifests, with per-channel
   `initial-version` (`0.1.0-rc.1` rc, `0.1.0` stable), manifests at `0.0.0`.
3. Docs `docs/en/settings.md` and `docs/es/settings.md`; README (en/es) addons table.
4. Local headless test harness under `tests/` (never committed): mixed types, invalid values,
   clamping/options, platform-gated defs, unknown-key preservation, dynamic register after
   load, migrations (including a gap with no migration), corrupt file → backup,
   corrupt with no backup → defaults, newer-version file → best-effort load and `.v<N>` copy, interrupted write (`.tmp` left behind), preview
   confirm/revert with autosave, clean install with no file. Run on Godot 4.5 and 4.7.
5. Before stable (not in the first rc PR): landing and docs-site entries per the new-addon
   checklist.

## Left to the builder

- Internal storage layout of the store (dictionaries) and the unknown-entry structure.
- Exact warning/error message wording (prefix `[GFSettings]`).
- Timer mechanism for autosave (`SceneTreeTimer` or a child `Timer`).
- Whether `plugin.gd` does anything beyond the default empty hooks.

## Calls made by Claude (not discussed)

- Node is `GFSettings` (not `GameSettings`) to avoid clashing with game class names.
- `ConfigFile` as the file format; migrations registered in code, not in the resource.
- Unknown keys are preserved on save.
- Applier set, display keys and value types listed above; no EventBus/Wired code in v1.
- Invalid `set_value` input is ignored (current value kept); invalid file values fall back
  to the default.
- The addon owns an optional preview timeout; previewed values are never persisted.
- Rename fallback never deletes the only good copy; a missing main file with a `.bak`
  present loads the backup.

## Addendum: confirm settings (requested after the demo review)

The user found that a full preview also reverts unrelated changes (a colour picked during
the display countdown was lost) and asked to mark which settings ask "keep this?".

- `GFSettingDef.confirm_timeout: float = 0.0`. Above 0, a real change through
  `GFSettings.set_value()` starts a preview of that key only, with that countdown, and emits
  `confirm_requested(keys, time_left)`. Another confirm key changed during the countdown
  joins the same preview (the countdown takes the larger of the two).
- The store's preview can be scoped: `begin_preview(keys := [])` (empty = every key, the
  old behaviour), `add_to_preview(key)`, `is_in_preview(key)`, `preview_keys()`.
  `get_confirmed_values()` returns the current values with the previewed keys at their
  snapshot. Autosave is suspended only for changes to previewed keys.
- `load_settings()` closes a running preview (it replaces every value), which also fixes
  the stale-snapshot minor deferred in the final review.
- `reset()`, `reset_all()` and `GFSettingsStore.set_value()` never ask for confirmation.
