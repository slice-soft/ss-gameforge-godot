# Settings

`GFSettings` keeps your game's user settings: volume, window mode, language, and
anything else you declare. Values are validated, saved safely in `user://`, migrated
when your settings layout changes, and recovered when the file is damaged. Optional
appliers push values into Godot's audio, display, and translation servers.

The addon ships no UI: build your options menu with your own controls and bind them
to `GFSettings`.

> Requires `ss-gameforge-singleton`: `GFSettings` extends `SingletonNode`.
> With addonkit, it is installed automatically.

## When to use

- Your game has an options menu and the choices must survive restarts.
- You change a setting's name or meaning between versions and players must not lose
  their values.
- A risky change (fullscreen, resolution) needs a "Keep these settings? 10s" prompt.

Input bindings are not settings here: rebinding and input profiles belong to
[Wired](wired.md). See [Wired integration](#wired-integration).

## Key API

| Member | What it does |
|---|---|
| `GFSettings.i` | The active instance. |
| `GFSettings.ensure(root)` | Returns the instance, creating it under `root` when there is none. |
| `schema: GFSettingsSchema` | Settings layout and appliers (a `.tres`). |
| `path` | Settings file. Default `user://settings.cfg`. |
| `autosave_delay` | Seconds after the last change before saving. Default `0.5`; `0` saves at once. |
| `load_on_ready` | Load when the node is ready. Default `true`. |
| `get_value(key)` / `set_value(key, value) -> bool` | Read and change a value. |
| `reset(key)` / `reset_all()` | Back to the default. |
| `register(def) -> bool` | Adds a setting at runtime. |
| `add_migration(from_version, fn)` | Converts files from an older schema version. |
| `begin_preview(timeout_sec = 0)` / `confirm_preview()` / `revert_preview()` | Try values before keeping them. |
| `preview_keys() -> Array[StringName]` | Keys the running preview covers. |
| `preview_time_left() -> float` | Seconds left before an automatic revert. |
| `load_settings() -> LoadStatus` / `save_now() -> Error` | Manual load and save. |
| `add_applier(applier)` / `apply_all()` | Applier control. |
| `last_load_status` | How the file was read the last time. |

Signals: `changed(key, value)`, `loaded(status)`, `saved(error)`, `preview_expired`,
`confirm_requested(keys, time_left)`.

## Declaring settings

Create a `GFSettingsSchema` resource (**New Resource → GFSettingsSchema**) and add one
`GFSettingDef` per setting:

| Field | Meaning |
|---|---|
| `key` | `section/name`, e.g. `audio/master`. Text before the first `/` is the file section; the rest is the name and may contain more `/`. |
| `type` | `bool`, `int`, `float`, `String`, `StringName`, `Vector2`, `Vector2i`, `Vector3`, `Vector3i` or `Color`. Objects are never accepted. |
| `default_value` | Value when nothing valid is stored. Must match `type`. |
| `min_value` / `max_value` | Range for `int` and `float`. |
| `options` | Allowed values. Empty means any value of the right type. |
| `platforms` | `OS.has_feature()` tags, e.g. `mobile`. Empty means every platform. |
| `confirm_timeout` | Seconds the player has to keep a change. Above `0` the setting asks for confirmation (see [Confirm settings](#confirm-settings)). Default `0`. |

Add a `GFSettings` node to your main scene (or an autoload scene) and assign the schema.
Or create it in code, before the end of the first frame:

```gdscript
func _enter_tree() -> void:
	var settings := GFSettings.ensure(get_tree().root)
	settings.schema = preload("res://settings/settings_schema.tres")
```

### Settings created at runtime

For settings you only know at runtime, such as one per detected monitor, use
`register()`. If the file already holds a value for that key, it is used:

```gdscript
var def := GFSettingDef.make(&"display/monitor_%d_scale" % idx, TYPE_FLOAT, 1.0)
def.min_value = 0.5
def.max_value = 2.0
GFSettings.i.register(def)
```

Stored values whose key is not registered (yet) are kept in the file, never dropped.

## Reading and changing values

```gdscript
var volume: float = GFSettings.i.get_value(&"audio/master")
GFSettings.i.set_value(&"audio/master", slider.value)
```

`set_value` validates first:

- `int` and `float` settings accept `int`, `float` and `bool` values, then clamp to the
  range. `bool` settings only accept `bool`.
  `String` and `StringName` are interchangeable.
- A value that cannot be converted, or is not one of the `options`, is **ignored**:
  the current value stays, and a warning is printed.
- It returns `true` when the stored value equals what you passed, `false` when it was
  converted, clamped, ignored, or the key is unknown.

Each real change runs the appliers, emits `changed`, and saves after `autosave_delay`.

## Preview and revert

For changes that can leave the player with a broken screen:

```gdscript
func _on_apply_display_pressed() -> void:
	GFSettings.i.begin_preview(10.0)
	GFSettings.i.set_value(&"video/window_mode", mode_option.get_selected_id())
	GFSettings.i.set_value(&"video/window_size", sizes[size_option.selected])
	confirm_dialog.popup_centered()

func _process(_delta: float) -> void:
	if GFSettings.i.is_previewing():
		confirm_dialog.dialog_text = "Keep these settings? %d" % ceili(GFSettings.i.preview_time_left())

func _on_confirm_dialog_confirmed() -> void:
	GFSettings.i.confirm_preview()   # keeps and saves

func _on_confirm_dialog_canceled() -> void:
	GFSettings.i.revert_preview()    # restores, nothing saved
```

With a timeout, the node reverts by itself and emits `preview_expired`. Previewed values
are **never written to disk**: if the game closes or crashes during a preview, the file
holds the values from before it. The countdown also runs while the game is paused.

`begin_preview()` covers **every** setting: anything changed during the countdown is
reverted with it. Loading the file (`load_settings()`) closes a running preview.

### Confirm settings

Mark only the settings that need it, and the rest of the menu keeps working normally.
Set `confirm_timeout` on their definitions:

```gdscript
var mode := GFSettingDef.make(&"video/window_mode", TYPE_INT, DisplayServer.WINDOW_MODE_WINDOWED)
mode.confirm_timeout = 10.0
```

A real change to it through `GFSettings.set_value()` starts a preview of **that key
only**, with that countdown, and emits `confirm_requested(keys, time_left)`. Changing
another confirm setting during the countdown adds it to the same preview. Every other
setting is applied and saved as usual, and is never reverted.

```gdscript
func _ready() -> void:
	GFSettings.i.confirm_requested.connect(func(_keys, _t): confirm_dialog.popup_centered())
	GFSettings.i.preview_expired.connect(confirm_dialog.hide)
```

The dialog calls `confirm_preview()` or `revert_preview()`, as above. Setting the same
value or an invalid one does not start a preview. `reset()`, `reset_all()` and
`GFSettingsStore.set_value()` never ask for confirmation.

## Migrations

When you rename a key or change its meaning, increase `schema_version` in the schema and
add a migration from the old version. A migration edits the raw `ConfigFile`:

```gdscript
# Version 1 stored sound/volume as 0..100. Version 2 uses audio/master 0..1.
settings.add_migration(1, func(cf: ConfigFile) -> void:
	cf.set_value("audio", "master", cf.get_value("sound", "volume", 100) / 100.0)
	cf.erase_section("sound"))
```

Migrations must be added before the file loads. Either add them before the node enters
the tree, or turn off `load_on_ready` and load yourself:

```gdscript
settings.load_on_ready = false
settings.add_migration(1, _migrate_v1)
settings.load_settings()
```

A file without a version counts as version 0.

## File safety

- Saves go to `settings.cfg.tmp` first; the previous file is kept as `settings.cfg.bak`;
  then the temporary file replaces the real one. A crash mid-save never leaves a
  half-written file.
- A file that cannot be parsed, or is empty, is moved to `settings.cfg.corrupt` and the
  backup is loaded. A file is used whole or not at all.
- Pending changes are saved when the window closes, and on mobile when the app goes to
  the background or the back button is pressed.
- Values of the wrong type or out of the options fall back to their default.
- A file from a **newer** version of your game (the player went back to an older build)
  is read best-effort: known keys load, unknown ones are kept. Before the first save,
  the original is copied to `settings.cfg.v<N>`, so the newer data is safe.

`last_load_status` and the `loaded` signal tell you what happened:

| `GFSettingsFile.LoadStatus` | Meaning |
|---|---|
| `LOADED` | The file was read. |
| `NO_FILE` | First run: defaults. |
| `RESTORED_FROM_BACKUP` | The file was missing or damaged; the backup was used. |
| `CORRUPT_USING_DEFAULTS` | The file was damaged and there was no backup: defaults. |
| `NEWER_VERSION` | The file came from a newer schema version, or a migration was missing. Either way it is read best-effort and copied to `.v<N>` before the first save. |

> On the Web, Godot copies files to the browser's storage a moment after each write. A
> change made just before the tab closes, or still pending when the game quits, is lost.
> Call `save_now()` when the player leaves the options menu.

> Platform note: replacing the file by rename is verified on macOS and on the Web
> (Chromium and WebKit), on the Android emulator and on the iOS simulator. Windows,
> Linux and real phones are not verified yet; if the rename fails, the old file is removed and
> the rename is retried only when the backup copy succeeded.

## Appliers

Appliers push values into the engine. Add them to the schema's `appliers` list or with
`add_applier()`. They run once for every setting after loading, and on every change.

| Applier | Setting | Type |
|---|---|---|
| `GFAudioApplier` | one per bus, mapped in `buses` (`{&"audio/master": "Master"}`) | `float` 0..1, linear volume |
| `GFDisplayApplier` | `window_mode_key` | `int`, `DisplayServer.WindowMode` |
| `GFDisplayApplier` | `vsync_key` | `int`, `DisplayServer.VSyncMode` |
| `GFDisplayApplier` | `window_size_key` | `Vector2i` |
| `GFDisplayApplier` | `scale_3d_key` | `float`, 0.25..2.0 |
| `GFLocaleApplier` | `key` (default `i18n/locale`) | `String` locale code |

Declare the settings with these types. `GFDisplayApplier` does nothing in headless runs
and skips window mode and size on the Web and on mobile. Leave a key empty to not handle it.

### Your own applier

```gdscript
class_name DifficultyApplier
extends GFSettingsApplier

func handles(key: StringName) -> bool:
	return key == &"game/difficulty"

func apply(_key: StringName, value: Variant) -> void:
	GameRules.difficulty = value
```

## Wired integration

Bindings stay in Wired's own files. Settings can remember which Wired profile is active,
with a custom applier:

```gdscript
class_name InputProfileApplier
extends GFSettingsApplier

func handles(key: StringName) -> bool:
	return key == &"input/profile"

func apply(_key: StringName, value: Variant) -> void:
	if GWProfileManager.profile_exists(value):
		GWProfileManager.load_profile(GWInputManager.i, value)
```

## Event Bus integration

Forward changes to your game's bus so other systems do not need `GFSettings`:

```gdscript
GFSettings.i.changed.connect(func(key, value): GameEvents.i.setting_changed.emit(key, value))
```
