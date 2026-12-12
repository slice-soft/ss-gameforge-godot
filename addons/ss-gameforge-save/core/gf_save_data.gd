## The live save: plain data grouped by scope, with no file access.
##
## A scope is "global" or a scene key (a level's uid:// text). Each scope holds
## the data of its objects, the objects removed for good, and which of them belong
## to a reset group. Scopes of scenes that are not loaded stay untouched.
class_name GFSaveData
extends RefCounted

## Scope key of objects saved with Scope.GLOBAL.
const GLOBAL := "global"
## Value of the "format" key in to_dict(), checked by from_dict().
const FORMAT := "gf_save"

## Version of the game's save layout when this data was written.
var save_version: int = 1
## Slot information (timestamp, slot, game-defined values).
var meta: Dictionary = {}
## scope key -> {"objects": {}, "removed": [], "reset": {group: [local_id]},
## "spawned": {spawner_id: {"next": int, "list": [entry]}}}.
## All keys are Strings.
var scopes: Dictionary = {}


## Stores an object's data. A reset_group lists it for reset_group().
func set_object(scope: String, local_id: String, data: Dictionary, reset_group: StringName = &"") -> void:
	var s := _scope(scope)
	s["objects"][local_id] = data
	_track_reset(s, local_id, reset_group)


## Returns the object's data, or null when there is none.
func get_object(scope: String, local_id: String) -> Variant:
	if not scopes.has(scope):
		return null
	return (scopes[scope]["objects"] as Dictionary).get(local_id)


## Removes an object for good: its data is erased and it is listed as removed.
func remove(scope: String, local_id: String, reset_group: StringName = &"") -> void:
	var s := _scope(scope)
	(s["objects"] as Dictionary).erase(local_id)
	var removed: Array = s["removed"]
	if not removed.has(local_id):
		removed.append(local_id)
	_track_reset(s, local_id, reset_group)


## True when the object was removed for good.
func is_removed(scope: String, local_id: String) -> bool:
	return scopes.has(scope) and (scopes[scope]["removed"] as Array).has(local_id)


## Forgets the data and removals of every object in the group, in every scope.
func reset_group(group: StringName) -> void:
	for key in scopes:
		var s: Dictionary = scopes[key]
		var reset: Dictionary = s["reset"]
		var g := String(group)
		if not reset.has(g):
			continue
		for local_id in reset[g]:
			(s["objects"] as Dictionary).erase(local_id)
			(s["removed"] as Array).erase(local_id)
		reset.erase(g)


## Stores the list of objects a GFSaveSpawner created at runtime, and the next
## runtime id it hands out (so ids of freed objects are never reused).
func set_spawned(scope: String, spawner_id: String, list: Array, next_id: int = 0) -> void:
	_scope(scope)["spawned"][spawner_id] = {"next": next_id, "list": list}


## Returns a spawner's list, or null when there is none.
func get_spawned(scope: String, spawner_id: String) -> Variant:
	var e: Variant = _spawned_entry(scope, spawner_id)
	if e is Dictionary and e.get("list") is Array:
		return e["list"]
	return null


## The next runtime id number stored for a spawner (0 when unknown).
func get_spawned_next(scope: String, spawner_id: String) -> int:
	var e: Variant = _spawned_entry(scope, spawner_id)
	return int(e.get("next", 0)) if e is Dictionary else 0


## Forgets data, removals and reset entries of a spawner's objects whose runtime
## id is not in keep (spawned objects that were freed).
func prune_spawned(scope: String, spawner_id: String, keep: PackedStringArray) -> void:
	if not scopes.has(scope):
		return
	var s: Dictionary = scopes[scope]
	var prefix := spawner_id + "/"
	var gone := func(local_id: Variant) -> bool:
		var id := str(local_id)
		if not id.begins_with(prefix):
			return false
		var rest := id.substr(prefix.length())
		var slash := rest.find("/")
		if slash < 0:
			return false
		return not keep.has(rest.substr(0, slash))
	var objects: Dictionary = s["objects"]
	for id in objects.keys():
		if gone.call(id):
			objects.erase(id)
	s["removed"] = (s["removed"] as Array).filter(func(id): return not gone.call(id))
	var reset: Dictionary = s["reset"]
	for grp in reset.keys():
		reset[grp] = (reset[grp] as Array).filter(func(id): return not gone.call(id))
	var spawned: Dictionary = s["spawned"]  # lists of spawners nested in freed objects
	for id in spawned.keys():
		if gone.call(id):
			spawned.erase(id)


## Forgets everything.
func clear() -> void:
	meta = {}
	scopes = {}


func to_dict() -> Dictionary:
	return {
		"format": FORMAT,
		"save_version": save_version,
		"meta": meta,
		"scopes": scopes,
	}


## Builds data from to_dict() output. Returns null when the dictionary is not a save.
static func from_dict(d: Dictionary) -> GFSaveData:
	if d.get("format") != FORMAT:
		return null
	var out := GFSaveData.new()
	out.save_version = int(d.get("save_version", 1))
	var m: Variant = d.get("meta", {})
	out.meta = m if m is Dictionary else {}
	var sc: Variant = d.get("scopes", {})
	if sc is Dictionary:
		for key in sc:
			var entry: Variant = sc[key]
			if entry is Dictionary:
				out.scopes[str(key)] = _normalize(entry)
	return out


func _spawned_entry(scope: String, spawner_id: String) -> Variant:
	if not scopes.has(scope):
		return null
	return (scopes[scope]["spawned"] as Dictionary).get(spawner_id)


func _scope(scope: String) -> Dictionary:
	if not scopes.has(scope):
		scopes[scope] = _normalize({})
	return scopes[scope]


func _track_reset(s: Dictionary, local_id: String, group: StringName) -> void:
	if group == &"":
		return
	var reset: Dictionary = s["reset"]
	var g := String(group)  # String keys: they survive JSON and binary encodings alike
	if not reset.has(g):
		reset[g] = []
	if not (reset[g] as Array).has(local_id):
		(reset[g] as Array).append(local_id)


static func _normalize(entry: Dictionary) -> Dictionary:
	var out := {"objects": {}, "removed": [], "reset": {}, "spawned": {}}
	for k in out:
		var v: Variant = entry.get(k)
		if typeof(v) == typeof(out[k]):
			out[k] = v
	return out
