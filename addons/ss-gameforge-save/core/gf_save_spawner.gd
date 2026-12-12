@tool
@icon("res://addons/ss-gameforge-save/icons/gf_save_spawner.svg")
## Remembers the objects it creates at runtime (drops, placed items, summons)
## and creates them again when their scene loads or a slot is loaded.
##
## Call spawn(scene) instead of instantiate() + add_child(): the object becomes a
## child of the spawner, gets a runtime id, and its scene file and transform
## (relative to the spawner) are saved. GFSaveables inside it save the rest.
## An object freed in any way (queue_free, remove_permanently) is not created
## again. Children added in the editor are never touched.
class_name GFSaveSpawner
extends GFSaveable

var _next := 1


## Creates scene as a child and tracks it. Set its position after this call.
## Scenes that are not saved to a file are created but not tracked.
func spawn(scene: PackedScene) -> Node:
	var n := scene.instantiate()
	if scene.resource_path == "":
		_warn_once("unsaved", "[GFSave] %s: spawned scenes must be saved to a file to be tracked" % _label())
	else:
		n.set_meta(META_SPAWN, "r%d" % _next)
		_next += 1
	add_child(n)
	mark_changed()
	return n


## Tracked objects that are alive and not being freed.
func get_spawned() -> Array[Node]:
	var out: Array[Node] = []
	for c in get_children():
		if c.has_meta(META_SPAWN) and not c.is_queued_for_deletion():
			out.append(c)
	return out


func collect(data: GFSaveData) -> void:
	if _removed:
		return
	var list := []
	var keep := PackedStringArray()
	for c in get_spawned():
		var rid := str(c.get_meta(META_SPAWN))
		var entry := {"scene": uid_text(c.scene_file_path), "runtime_id": rid}
		var t: Variant = _read_transform(c)
		if t != null:
			entry["transform"] = t
		list.append(entry)
		keep.append(rid)
	var sk := get_scope_key()
	var lid := get_local_id()
	data.set_spawned(sk, lid, list, _next)
	data.prune_spawned(sk, lid, keep)


func apply(data: GFSaveData, restore_initial: bool = true) -> void:
	if data.is_removed(get_scope_key(), get_local_id()):
		_despawn_all()
		detach()
		return
	var list: Variant = data.get_spawned(get_scope_key(), get_local_id())
	if list == null:
		if not restore_initial:
			return
		list = []
	var wanted := {}
	for e in list:
		if e is Dictionary and e.has("runtime_id"):
			wanted[str(e["runtime_id"])] = e
	var have := {}
	for c in get_spawned():
		var rid := str(c.get_meta(META_SPAWN))
		if wanted.has(rid) and uid_text(c.scene_file_path) == str(wanted[rid].get("scene", "")):
			have[rid] = c
			if wanted[rid].has("transform"):
				_write_transform(c, wanted[rid]["transform"])
		else:
			_despawn(c)
	var top := 0
	for rid in wanted:
		top = maxi(top, str(rid).trim_prefix("r").to_int())
		if have.has(rid):
			continue
		var e: Dictionary = wanted[rid]
		var path := str(e.get("scene", ""))
		var ps: PackedScene = null
		if ResourceLoader.exists(path):
			ps = load(path) as PackedScene
		if ps == null:
			_warn_once("missing_" + path, "[GFSave] %s: cannot load spawned scene %s; skipped" % [_label(), path])
			continue
		var n := ps.instantiate()
		n.set_meta(META_SPAWN, rid)
		if e.has("transform"):
			_write_transform(n, e["transform"])
		add_child(n)
	_next = maxi(_next, maxi(top + 1, data.get_spawned_next(get_scope_key(), get_local_id())))


## Frees every spawned object and forgets them for good. The spawner and its
## parent stay.
func remove_permanently() -> void:
	_despawn_all()
	if _registered and is_instance_valid(_save):
		_save.data.set_spawned(get_scope_key(), get_local_id(), [])
		_save.data.prune_spawned(get_scope_key(), get_local_id(), PackedStringArray())
		mark_changed()
	detach()


func _get_save_data() -> Dictionary:
	return {}


func _load_save_data(_data: Dictionary) -> void:
	pass


func _get_configuration_warnings() -> PackedStringArray:
	var out := PackedStringArray()
	if save_id == &"":
		out.append("save_id is empty: spawned objects are not saved.")
	return out


func _despawn_all() -> void:
	for c in get_spawned():
		_despawn(c)


# Frees a spawned object without letting its saveables write to the save.
func _despawn(n: Node) -> void:
	for sv in n.find_children("*", "GFSaveable", true, false):
		(sv as GFSaveable).detach()
	n.queue_free()


static func _read_transform(n: Node) -> Variant:
	if n is Node2D:
		return (n as Node2D).transform
	if n is Node3D:
		return (n as Node3D).transform
	if n is Control:
		return (n as Control).position
	return null


static func _write_transform(n: Node, t: Variant) -> void:
	if n is Node2D and t is Transform2D:
		(n as Node2D).transform = t
	elif n is Node3D and t is Transform3D:
		(n as Node3D).transform = t
	elif n is Control and t is Vector2:
		(n as Control).position = t
