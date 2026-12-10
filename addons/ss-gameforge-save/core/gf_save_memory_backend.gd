## Keeps saves in memory only. For tests and for games that never write to disk.
class_name GFSaveMemoryBackend
extends GFSaveBackend

var _slots: Dictionary = {}  # StringName -> {"data": Dictionary, "meta": Dictionary}


func write(slot: StringName, data: Dictionary, meta: Dictionary) -> Error:
	_slots[slot] = {
		"data": _sanitized(data, "slot " + slot),
		"meta": _sanitized(meta, "meta of " + slot),
	}
	return OK


func read(slot: StringName) -> Dictionary:
	if not _slots.has(slot):
		return {"status": LoadStatus.MISSING, "data": {}}
	return {"status": LoadStatus.OK, "data": (_slots[slot].data as Dictionary).duplicate(true)}


func read_meta(slot: StringName) -> Dictionary:
	return (_slots[slot].meta as Dictionary).duplicate(true) if _slots.has(slot) else {}


func exists(slot: StringName) -> bool:
	return _slots.has(slot)


func remove(slot: StringName) -> void:
	_slots.erase(slot)


func list() -> Array[StringName]:
	var out: Array[StringName] = []
	for s in _slots:
		out.append(s)
	out.sort()
	return out
