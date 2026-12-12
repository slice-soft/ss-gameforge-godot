@tool
@icon("res://addons/ss-gameforge-save/icons/gf_saveable.svg")
## Persists its parent (the target). Add it as a child of a chest, a coin, a door,
## the player... and list the target's properties to save, or override
## _get_save_data() and _load_save_data() in a script.
##
## It registers itself with GFSave, restores its data after the target's _ready,
## and hands its data back to memory when its scene unloads. Call mark_changed()
## after a meaningful change (for autosave), and remove_permanently() instead of
## queue_free() for things that must not come back (a collected coin, a boss).
class_name GFSaveable
extends Node

enum Scope {
	GLOBAL,  ## One entry for the whole game (the player, the inventory). Id: save_id.
	SCENE,   ## One entry per level and per instance (a chest in level 2).
}

## Node metadata holding a scene instance's id. Written by the editor plugin on
## instanced scenes, so two copies of chest.tscn in one level are told apart.
const META_IID := &"gf_save_iid"
## Node metadata holding the runtime id of an object a GFSaveSpawner created.
const META_SPAWN := &"gf_save_spawn"

## Emitted after saved data was applied to the target.
signal loaded(data: Dictionary)

## Id of this object. Generated in the editor; edit it for a readable name.
@export var save_id: StringName = &"":
	set(value):
		save_id = value
		if Engine.is_editor_hint():
			update_configuration_warnings()
## GLOBAL for game-wide objects, SCENE for objects that belong to a level.
@export var scope: Scope = Scope.SCENE
## Properties of the target to save (hp, opened, global_position...).
## Not used when _get_save_data() is overridden.
@export var properties: Array[StringName] = []:
	set(value):
		properties = value
		if Engine.is_editor_hint():
			update_configuration_warnings()
## Optional: GFSave.reset_group(group) forgets this object's data and removal,
## e.g. enemies that come back when the player rests.
@export var reset_group: StringName = &""

var _save: GFSave
var _scope_key := ""
var _local_id := ""
var _registered := false
var _removed := false
var _warned: Dictionary = {}
var _changed := false
var _initial: Variant = null  # target state before any saved data was applied


func _ready() -> void:
	if Engine.is_editor_hint():
		set_process(false)
		set_physics_process(false)
		return
	_register()
	if not _registered:
		return
	_apply_when_target_ready()


func _enter_tree() -> void:
	# Re-entering after a reparent registers again; the first time is in _ready.
	if not Engine.is_editor_hint() and is_node_ready() and not _registered and not _removed:
		_register()


func _exit_tree() -> void:
	if Engine.is_editor_hint():
		return
	if not _registered:
		if is_instance_valid(_save):
			_save.unregister(self)  # drops it from the waiting list, if it waits
		return
	if is_instance_valid(_save):
		collect(_save.data)
		_save.unregister(self)
	_registered = false
	_scope_key = ""
	_local_id = ""


## The object this node saves: its parent.
func get_target() -> Node:
	return get_parent()


## "global", a GFSaveScope key, or the uid:// of the outermost scene file above.
func get_scope_key() -> String:
	if _scope_key != "":
		return _scope_key
	if scope == Scope.GLOBAL:
		return GFSaveData.GLOBAL
	var spawned := _spawn_root()
	if spawned != null:
		return (spawned.get_parent() as GFSaveable).get_scope_key()
	var sc := _find_scope_node()
	if sc != null:
		return sc.get_key()
	var top := _top_scene_node()
	if top == null:
		_warn_once("noscene", "[GFSave] %s is not inside a saved scene; add a GFSaveScope with a key" % _label())
		return "scope:none"
	return uid_text(top.scene_file_path)


## Id inside the scope: the instance ids of the scenes it sits in, then save_id.
func get_local_id() -> String:
	if _local_id != "":
		return _local_id
	if scope == Scope.GLOBAL:
		return String(save_id)
	var spawned := _spawn_root()
	var stop: Node = null
	var sc := _find_scope_node()
	if sc != null:
		stop = sc.get_scope_root()
	else:
		stop = _top_scene_node()
	var parts: PackedStringArray = []
	var n := get_target()
	while n != null and n != stop:
		if n == spawned:
			parts.insert(0, (n.get_parent() as GFSaveable).get_local_id() + "/" + str(n.get_meta(META_SPAWN)))
			break
		if n.has_meta(META_IID):
			parts.insert(0, str(n.get_meta(META_IID)))
		n = n.get_parent()
	parts.append(String(save_id))
	return "/".join(parts)


## scope key + "/" + local id.
func get_full_id() -> String:
	return get_scope_key() + "/" + get_local_id()


## Writes the target's current data into data (GFSave does it on save and unload).
func collect(data: GFSaveData) -> void:
	if _removed or get_target() == null or _in_freed_spawn():
		return
	var raw := _get_save_data()
	var dropped := PackedStringArray()
	var clean: Dictionary = GFSaveBackend.sanitize(raw, dropped)
	if not dropped.is_empty():
		_warn_once("obj", "[GFSave] %s: Objects cannot be saved; dropped %s" % [_label(), ", ".join(dropped)])
	data.set_object(get_scope_key(), get_local_id(), clean, reset_group)


## Applies saved data to the target, or frees the target if it was removed for good.
## When data has no entry for this object, the target goes back to the state it
## had before any saved data was applied (restore_initial), so loading a slot
## never keeps state from the previous session.
func apply(data: GFSaveData, restore_initial: bool = true) -> void:
	var target := get_target()
	if target == null or _removed:
		return
	if data.is_removed(get_scope_key(), get_local_id()):
		_removed = true
		if is_instance_valid(_save):
			_save.unregister(self)
		_registered = false
		target.queue_free()
		return
	var d: Variant = data.get_object(get_scope_key(), get_local_id())
	if d is Dictionary:
		_load_save_data(d)
		loaded.emit(d)
	elif restore_initial and _initial is Dictionary:
		_load_save_data((_initial as Dictionary).duplicate(true))


## Call after a meaningful change: it starts the autosave countdown.
func mark_changed() -> void:
	if is_instance_valid(_save) and _registered:
		_changed = true
		_save.request_autosave()


## True after mark_changed() until the next successful save.
func is_changed() -> bool:
	return _changed


## Frees the target and makes sure it does not come back when its scene loads
## again (collected items, defeated bosses). Use it instead of queue_free().
func remove_permanently() -> void:
	var target := get_target()
	if _registered and is_instance_valid(_save):
		_save.data.remove(get_scope_key(), get_local_id(), reset_group)
		mark_changed()
		_save.unregister(self)
	_registered = false
	_removed = true
	if target != null:
		target.queue_free()


## Stops saving this object without writing its data: it unregisters and its
## exit from the tree changes nothing (used by GFSaveSpawner on objects it frees).
func detach() -> void:
	if is_instance_valid(_save):
		_save.unregister(self)
	_registered = false
	_removed = true


## Override to choose what to save. Default: the listed properties.
func _get_save_data() -> Dictionary:
	var out := {}
	var target := get_target()
	for p in properties:
		if p in target:
			out[String(p)] = target.get(p)
		else:
			_warn_once("prop_" + p, "[GFSave] %s: the target has no property '%s'" % [_label(), p])
	return out


## Override to apply what _get_save_data() returned. Default: sets the listed properties.
func _load_save_data(data: Dictionary) -> void:
	var target := get_target()
	for p in properties:
		var k := String(p)
		if data.has(k) and k in target:
			target.set(p, _fit(target.get(p), data[k]))


func _get_configuration_warnings() -> PackedStringArray:
	var out := PackedStringArray()
	if save_id == &"":
		out.append("save_id is empty: this object is not saved.")
	var target := get_parent()
	if target == null:
		return out
	if get_script() == GFSaveable or not _overrides_data():
		for p in properties:
			if not (p in target):
				out.append("The parent has no property '%s'." % p)
	return out


## uid:// text of a resource path, or the path itself when it has no uid.
static func uid_text(path: String) -> String:
	var id := ResourceLoader.get_resource_uid(path)
	if id == ResourceUID.INVALID_ID:
		return path
	return ResourceUID.id_to_text(id)


func _register() -> void:
	if save_id == &"":
		_warn_once("noid", "[GFSave] %s has no save_id; it is not saved" % _label())
		return
	if get_target() == null:
		return
	_save = GFSave.i
	if _save == null:
		_warn_once("nosave", "[GFSave] No GFSave in the tree; %s is not saved. Add one with GFSave.ensure(get_tree().root)" % _label())
		return
	_scope_key = ""
	_local_id = ""
	_scope_key = get_scope_key()
	_local_id = get_local_id()
	_save.register(self)
	_registered = _save.get_registered().has(self)


func _apply_when_target_ready() -> void:
	var target := get_target()
	if target.is_node_ready():
		_first_apply()
	else:
		target.ready.connect(_first_apply, CONNECT_ONE_SHOT)


func _first_apply() -> void:
	if not _registered or not is_instance_valid(_save):
		return
	if _initial == null:
		_initial = GFSaveBackend.sanitize(_get_save_data())
	apply(_save.data, false)


# Called by GFSave after a successful save.
func _mark_saved() -> void:
	_changed = false


# Called by GFSave when another saveable with the same id left the tree and this
# one, which was waiting, takes its place.
func _promote() -> void:
	_registered = true
	_apply_when_target_ready()


# Typed Arrays and Dictionaries reject untyped values on set(): fill a typed copy.
static func _fit(current: Variant, value: Variant) -> Variant:
	if current is Array and value is Array and (current as Array).is_typed():
		var a: Array = (current as Array).duplicate()
		a.assign(value)
		return a
	if current is Dictionary and value is Dictionary and (current as Dictionary).is_typed():
		var d: Dictionary = (current as Dictionary).duplicate()
		d.assign(value)
		return d
	return value


# The nearest object (the target or above) created by a GFSaveSpawner, or null.
func _spawn_root() -> Node:
	var n := get_target()
	while n != null:
		if n.has_meta(META_SPAWN) and n.get_parent() is GFSaveSpawner:
			return n
		n = n.get_parent()
	return null


# True inside an object a GFSaveSpawner created that is being freed: its data
# must not be written (the spawner drops it).
func _in_freed_spawn() -> bool:
	var n := get_target()
	while n != null:
		if n.has_meta(META_SPAWN) and n.get_parent() is GFSaveSpawner and n.is_queued_for_deletion():
			return true
		n = n.get_parent()
	return false


func _find_scope_node() -> GFSaveScope:
	var n := get_parent()
	while n != null:
		for c in n.get_children():
			if c is GFSaveScope:
				return c
		n = n.get_parent()
	return null


func _top_scene_node() -> Node:
	var top: Node = null
	var n := get_parent()
	while n != null:
		if n.scene_file_path != "":
			top = n
		n = n.get_parent()
	return top


func _overrides_data() -> bool:
	var s: Script = get_script()
	while s != null and s != GFSaveable:
		for m in s.get_script_method_list():
			if m.name == "_get_save_data":
				return true
		s = s.get_base_script()
	return false


func _label() -> String:
	var t := get_parent()
	return "%s/%s" % [t.name if t != null else "?", name]


func _warn_once(key: String, msg: String) -> void:
	if _warned.has(key):
		return
	_warned[key] = true
	push_warning(msg)
