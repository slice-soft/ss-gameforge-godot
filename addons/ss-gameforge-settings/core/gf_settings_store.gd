## Holds setting definitions and current values. Validates every change and
## emits changed. No file access and no engine side effects.
class_name GFSettingsStore
extends RefCounted

## Emitted when a stored value actually changes.
signal changed(key: StringName, value: Variant)

var _defs: Dictionary = {}       # StringName -> GFSettingDef
var _values: Dictionary = {}     # StringName -> Variant
var _unknown: Dictionary = {}    # StringName -> Variant, stored values with no definition
var _snapshot: Dictionary = {}   # values when the preview began
var _previewing := false


## Adds a definition. Returns false for an invalid or duplicate one, or one
## not available on this platform. A value already loaded for the key is
## adopted.
func register(def: GFSettingDef) -> bool:
	if def == null:
		return false
	var errors := def.validate()
	if not errors.is_empty():
		push_error("[GFSettings] Invalid setting: " + "; ".join(errors))
		return false
	if _defs.has(def.key):
		push_error("[GFSettings] Setting already registered: " + def.key)
		return false
	if not def.is_available():
		return false
	_defs[def.key] = def
	_values[def.key] = def.default_value
	if _previewing:
		_snapshot[def.key] = def.default_value
	if _unknown.has(def.key):
		var stored: Variant = _unknown[def.key]
		_unknown.erase(def.key)
		_adopt_file_value(def.key, stored)
	return true


## Registers every setting of the schema.
func register_schema(schema: GFSettingsSchema) -> void:
	if schema == null:
		return
	for def in schema.settings:
		register(def)


func has(key: StringName) -> bool:
	return _defs.has(key)


## Current value, or null (with a warning) for an unknown key.
func get_value(key: StringName) -> Variant:
	if not _defs.has(key):
		push_warning("[GFSettings] Unknown setting: " + key)
		return null
	return _values[key]


func get_def(key: StringName) -> GFSettingDef:
	return _defs.get(key)


func keys() -> Array[StringName]:
	var result: Array[StringName] = []
	result.assign(_defs.keys())
	return result


## Stores a sanitized value. Returns true when the stored value equals the
## input; false when it was coerced or clamped, ignored as invalid (the
## current value stays), or the key is unknown.
func set_value(key: StringName, value: Variant) -> bool:
	if not _defs.has(key):
		push_warning("[GFSettings] Unknown setting: " + key)
		return false
	var r: Dictionary = (_defs[key] as GFSettingDef).sanitize(value)
	if not r.ok:
		push_warning("[GFSettings] Invalid value for %s: %s (kept %s)" % [key, str(value), str(_values[key])])
		return false
	_store(key, r.value)
	return GFSettingDef.values_equal(r.value, value)


func reset(key: StringName) -> void:
	if _defs.has(key):
		_store(key, (_defs[key] as GFSettingDef).default_value)


func reset_all() -> void:
	for key in _defs:
		reset(key)


## Remembers the current values so revert_preview() can restore them.
## Calling it again while previewing keeps the first snapshot.
func begin_preview() -> void:
	if _previewing:
		push_warning("[GFSettings] begin_preview() while already previewing; keeping the first snapshot")
		return
	_snapshot = _values.duplicate()
	_previewing = true


func is_previewing() -> bool:
	return _previewing


## Keeps the previewed values.
func confirm_preview() -> void:
	_previewing = false
	_snapshot.clear()


## Restores the values from begin_preview(); changed fires for each.
func revert_preview() -> void:
	if not _previewing:
		return
	var snap := _snapshot
	_previewing = false
	_snapshot = {}
	for key in snap:
		if _defs.has(key):
			_store(key, snap[key])


## The values to persist: the snapshot while previewing, else the current ones.
func get_confirmed_values() -> Dictionary:
	return (_snapshot if _previewing else _values).duplicate()


func _store(key: StringName, value: Variant) -> void:
	if GFSettingDef.values_equal(_values[key], value):
		return
	_values[key] = value
	changed.emit(key, value)


# A value read from a file: invalid or Object values fall back to the default.
func _adopt_file_value(key: StringName, value: Variant) -> void:
	var def: GFSettingDef = _defs[key]
	var v: Variant = def.default_value
	if typeof(value) != TYPE_OBJECT:
		var r := def.sanitize(value)
		if r.ok:
			v = r.value
		else:
			push_warning("[GFSettings] Stored value for %s is invalid; using the default" % key)
	_store(key, v)
	if _previewing:
		_snapshot[key] = v
