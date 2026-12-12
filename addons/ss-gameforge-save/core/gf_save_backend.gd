## Where saves are stored. Extend it to save somewhere else (a platform API, the
## cloud); GFSaveFileBackend and GFSaveMemoryBackend are the built-in ones.
##
## Slots hold two Dictionaries: the save data and a small meta Dictionary that
## slot screens read without loading the save.
class_name GFSaveBackend
extends RefCounted

enum LoadStatus {
	OK,                     ## The save was read.
	MISSING,                ## There is no save in that slot.
	RECOVERED_FROM_BACKUP,  ## The save was missing or unreadable; its backup was read.
	CORRUPT,                ## The save was unreadable and there was no usable backup.
}

const _UNSAVABLE := [TYPE_OBJECT, TYPE_CALLABLE, TYPE_SIGNAL, TYPE_RID]


## Stores data and meta in slot. Returns OK or the error that stopped it.
func write(_slot: StringName, _data: Dictionary, _meta: Dictionary) -> Error:
	return ERR_UNAVAILABLE


## Returns {"status": LoadStatus, "data": Dictionary}. data is {} unless read.
func read(_slot: StringName) -> Dictionary:
	return {"status": LoadStatus.MISSING, "data": {}}


## Returns the slot's meta, or {} when there is none.
func read_meta(_slot: StringName) -> Dictionary:
	return {}


func exists(_slot: StringName) -> bool:
	return false


## Deletes the slot and everything stored with it.
func remove(_slot: StringName) -> void:
	pass


## The slots that hold a save, sorted.
func list() -> Array[StringName]:
	return []


## Returns a deep copy of value without Objects, Callables, Signals or RIDs
## (dropped from Dictionaries and Arrays). dropped collects their key paths.
static func sanitize(value: Variant, dropped: PackedStringArray = PackedStringArray(), path: String = "") -> Variant:
	match typeof(value):
		TYPE_DICTIONARY:
			var out := {}
			for k in value:
				var v: Variant = value[k]
				var p := "%s/%s" % [path, k]
				if typeof(k) in _UNSAVABLE or typeof(v) in _UNSAVABLE:
					dropped.append(p)
					continue
				out[k] = sanitize(v, dropped, p)
			var src: Dictionary = value
			if src.is_typed() and src.get_typed_key_builtin() != TYPE_OBJECT and src.get_typed_value_builtin() != TYPE_OBJECT:
				return Dictionary(out, src.get_typed_key_builtin(), src.get_typed_key_class_name(), src.get_typed_key_script(),
					src.get_typed_value_builtin(), src.get_typed_value_class_name(), src.get_typed_value_script())
			return out
		TYPE_ARRAY:
			var out := []
			for i in (value as Array).size():
				var v: Variant = value[i]
				if typeof(v) in _UNSAVABLE:
					dropped.append("%s[%d]" % [path, i])
					continue
				out.append(sanitize(v, dropped, "%s[%d]" % [path, i]))
			var src: Array = value
			if src.is_typed() and src.get_typed_builtin() != TYPE_OBJECT:
				return Array(out, src.get_typed_builtin(), src.get_typed_class_name(), src.get_typed_script())
			return out
	if typeof(value) in _UNSAVABLE:
		dropped.append(path)
		return null
	return value


static func _sanitized(value: Dictionary, what: String) -> Dictionary:
	var dropped := PackedStringArray()
	var out: Dictionary = sanitize(value, dropped)
	if not dropped.is_empty():
		push_warning("[GFSave] Objects cannot be saved; dropped from %s: %s" % [what, ", ".join(dropped)])
	return out
