## Holds setting definitions and current values. Validates every change and
## emits changed. No file access and no engine side effects.
class_name GFSettingsStore
extends RefCounted

## Emitted when a stored value actually changes.
signal changed(key: StringName, value: Variant)

const META_SECTION := "meta"
const VERSION_KEY := "schema_version"

var _defs: Dictionary = {}       # StringName -> GFSettingDef
var _values: Dictionary = {}     # StringName -> Variant
var _unknown: Dictionary = {}    # StringName -> Variant, stored values with no definition
var _snapshot: Dictionary = {}   # values of the previewed keys when the preview began
var _preview_all := false        # true when the preview covers every key
var _previewing := false
var _migrations: Dictionary = {}  # int from_version -> Callable(ConfigFile)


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
	if _previewing and _preview_all:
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


## Remembers the current values so revert_preview() can restore them. With
## keys, only those are previewed: changes to other keys are confirmed at once.
## Calling it again while previewing keeps the first snapshot.
func begin_preview(keys: Array[StringName] = []) -> void:
	if _previewing:
		push_warning("[GFSettings] begin_preview() while already previewing; keeping the first snapshot")
		return
	_preview_all = keys.is_empty()
	_snapshot = {}
	for key in (_values.keys() if _preview_all else keys):
		if _defs.has(key):
			_snapshot[key] = _values[key]
	_previewing = true


## Adds a key to the running preview, remembering its current value. Does
## nothing when no preview runs or the key is already in it.
func add_to_preview(key: StringName) -> void:
	if _previewing and _defs.has(key) and not _snapshot.has(key):
		_snapshot[key] = _values[key]


func is_previewing() -> bool:
	return _previewing


## True when a preview runs and covers key.
func is_in_preview(key: StringName) -> bool:
	return _previewing and _snapshot.has(key)


## The keys the running preview covers.
func preview_keys() -> Array[StringName]:
	var result: Array[StringName] = []
	if _previewing:
		result.assign(_snapshot.keys())
	return result


## Keeps the previewed values.
func confirm_preview() -> void:
	_previewing = false
	_preview_all = false
	_snapshot.clear()


## Restores the previewed keys to their values from begin_preview(); changed
## fires for each.
func revert_preview() -> void:
	if not _previewing:
		return
	var snap := _snapshot
	_previewing = false
	_preview_all = false
	_snapshot = {}
	for key in snap:
		if _defs.has(key):
			_store(key, snap[key])


## The values to persist: the current ones, with the previewed keys at their
## values from before the preview.
func get_confirmed_values() -> Dictionary:
	var result := _values.duplicate()
	if _previewing:
		result.merge(_snapshot, true)
	return result


## Registers a migration that turns a file of from_version into
## from_version + 1. fn receives the raw ConfigFile and edits it in place.
func add_migration(from_version: int, fn: Callable) -> void:
	_migrations[from_version] = fn


## Builds the file content. values defaults to the current values; pass
## get_confirmed_values() to leave a preview out. Stored values with no
## definition are written back unchanged.
func to_config(schema_version: int, values: Dictionary = {}) -> ConfigFile:
	var source := values if not values.is_empty() else _values
	var cf := ConfigFile.new()
	cf.set_value(META_SECTION, VERSION_KEY, schema_version)
	for key in _unknown:
		var parts := GFSettingDef.split_key(key)
		cf.set_value(parts[0], parts[1], _unknown[key])
	for key in _defs:
		var parts := GFSettingDef.split_key(key)
		cf.set_value(parts[0], parts[1], source.get(key, _values[key]))
	return cf


## Replaces the values with the file's. Migrations run in order from the
## file's version (missing = 0) up to schema_version. Keys absent from the file
## take their default; invalid or Object values take their default; keys with
## no definition are kept for to_config() and a later register().
## Returns OK, or ERR_FILE_UNRECOGNIZED when the file is newer than
## schema_version or a migration is missing: the known keys are then read
## best-effort, with no migration run past the gap.
func from_config(cf: ConfigFile, schema_version: int) -> Error:
	var result := OK
	var version: Variant = cf.get_value(META_SECTION, VERSION_KEY, 0)
	var v: int = version if typeof(version) == TYPE_INT else 0
	if v > schema_version:
		result = ERR_FILE_UNRECOGNIZED
	else:
		while v < schema_version:
			if not _migrations.has(v):
				push_warning("[GFSettings] No migration from schema version %d; reading the file best-effort" % v)
				result = ERR_FILE_UNRECOGNIZED
				break
			(_migrations[v] as Callable).call(cf)
			v += 1
	_unknown.clear()
	var seen := {}
	for section in cf.get_sections():
		if section == META_SECTION:
			continue
		for name in cf.get_section_keys(section):
			var key := StringName(section + "/" + name)
			var value: Variant = cf.get_value(section, name)
			if _defs.has(key):
				seen[key] = true
				_adopt_file_value(key, value)
			elif not _contains_object(value):
				_unknown[key] = value
	for key in _defs:
		if not seen.has(key):
			_store(key, (_defs[key] as GFSettingDef).default_value)
			if _previewing:
				_snapshot[key] = _values[key]
	return result


# True when value is an Object or an Array/Dictionary holding one at any depth.
static func _contains_object(value: Variant) -> bool:
	match typeof(value):
		TYPE_OBJECT:
			return true
		TYPE_ARRAY:
			for item in value:
				if _contains_object(item):
					return true
		TYPE_DICTIONARY:
			for k in value:
				if _contains_object(k) or _contains_object(value[k]):
					return true
	return false


func _store(key: StringName, value: Variant) -> void:
	if GFSettingDef.values_equal(_values[key], value):
		return
	_values[key] = value
	changed.emit(key, value)


# A value read from a file: invalid or Object values fall back to the default.
func _adopt_file_value(key: StringName, value: Variant) -> void:
	var def: GFSettingDef = _defs[key]
	var v: Variant = def.default_value
	if not _contains_object(value):
		var r := def.sanitize(value)
		if r.ok:
			v = r.value
		else:
			push_warning("[GFSettings] Stored value for %s is invalid; using the default" % key)
	_store(key, v)
	if _previewing:
		_snapshot[key] = v
