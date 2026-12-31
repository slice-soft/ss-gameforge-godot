@tool
@icon("res://addons/ss-gameforge-save/icons/gf_saveable.svg")
## Saves every SaveKit node (group "saveable") under its parent as one entry of
## GFSave, so SaveKit scenes get slots, backups, autosave and migrations.
##
## Add it as a child of the level. SaveKit only turns nodes into data and back,
## in memory; the files belong to GFSave. The parent itself is not saved.
##
## SaveKit finds nodes by path and frees the ones that are not in the save, so a
## renamed parent makes it free live nodes. This node checks a save against the
## scene first and refuses one that does not fit, before anything changes. See
## restore_refused and renamed_paths.
class_name GFSaveKitSnapshot
extends GFSaveable

const SAVEKIT_MANAGER := "res://addons/savekit/save_manager.gd"
const Paths := preload("res://addons/ss-gameforge-save-savekit/core/gf_savekit_paths.gd")
const SERIALIZER := "res://addons/ss-gameforge-save-savekit/core/gf_savekit_serializer.gd"
const DESERIALIZER := "res://addons/ss-gameforge-save-savekit/core/gf_savekit_deserializer.gd"
# SaveKit works on a whole group. Only the nodes it may touch are put in this one.
const _WORK_GROUP := &"_gf_savekit_work"

## Emitted when a save does not fit the scene. Nothing was changed, and the
## refused data is kept in the save until accept_current_state() is called.
signal restore_refused(problems: PackedStringArray)

## The group whose nodes are saved.
@export var saveable_group: StringName = &"saveable"
## Old path -> new path of nodes renamed or moved since a save was made, e.g.
## "/root/World" -> "/root/Overworld". It also applies to everything below them.
## An empty new path means the node was removed on purpose.
@export var renamed_paths: Dictionary = {}

## Why the last restore was refused. Empty when it was not.
var problems := PackedStringArray()

var _manager: Node
var _moving := false
var _placed: Dictionary = {}  # path -> true: nodes that come in the scene file
var _placed_known := false
var _on_exit: Variant = null  # snapshot taken as the level starts to unload
var _refused: Variant = null
var _refused_in: GFSaveData  # the live save the refused entry belongs to


## Gives up on the refused save: from now on the scene is saved as it is.
func accept_current_state() -> void:
	_refused = null
	_refused_in = null
	problems = PackedStringArray()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and is_instance_valid(_manager):
		_manager.queue_free()


func _get_configuration_warnings() -> PackedStringArray:
	var out := super()
	if get_parent() != null and get_parent().is_in_group(saveable_group):
		out.append("The parent is in the group '%s', but only the nodes below it are saved." % saveable_group)
	return out


func _get_save_data() -> Dictionary:
	if _refused is Dictionary and is_instance_valid(_save) and _save.data == _refused_in:
		return _refused
	if _on_exit is Dictionary:
		return _on_exit
	return _snapshot()


func _load_save_data(data: Dictionary) -> void:
	accept_current_state()
	if not _ensure_manager():
		return
	var nodes: Dictionary = data.get("nodes", {})
	var placed: Dictionary = data.get("placed", {})
	var found := _find_problems(nodes, placed)
	if found.is_empty() and not _restore(nodes, placed, str(data.get("payload", ""))):
		found.append("SaveKit could not read the data")
	if found.is_empty():
		return
	problems = found
	_refused = data
	_refused_in = _save.data if is_instance_valid(_save) else null
	push_error("[GFSaveKit] %s: the save does not fit this scene, so nothing was restored:\n- %s\nList renamed nodes in renamed_paths, or call accept_current_state()." % [
		_label(), "\n- ".join(found)])
	restore_refused.emit(found)


# --- Save ---

func _snapshot() -> Dictionary:
	if not _ensure_manager():
		return {}
	var live := _saveable_nodes()
	if not _placed_known:
		_placed_known = true
		for n in live:
			if _comes_in_the_scene(n):
				_placed[str(n.get_path())] = true
	var nodes := {}
	for n in live:
		n.add_to_group(_WORK_GROUP)
		nodes[_saved_path(n)] = n.scene_file_path
	var bytes: PackedByteArray = _manager.save_scene_tree_in_memory()
	for n in live:
		n.remove_from_group(_WORK_GROUP)
	return {"nodes": nodes, "placed": _placed.duplicate(), "payload": bytes.get_string_from_utf8()}


# --- Restore ---

func _restore(nodes: Dictionary, placed: Dictionary, payload: String) -> bool:
	if payload == "":
		return false
	var live := _saveable_nodes()
	# A node freed this frame still answers to its path: take it out of the way.
	for n in get_tree().get_nodes_in_group(saveable_group):
		if n.is_queued_for_deletion() and get_target().is_ancestor_of(n):
			n.get_parent().remove_child(n)
	var saved := {}
	for p: String in nodes:
		saved[Paths.new_path(p, renamed_paths)] = true
	var known := {}
	for p: String in placed:
		known[Paths.new_path(p, renamed_paths)] = true
	for n in live:
		var path := str(n.get_path())
		# Added to the scene file after the save was made: SaveKit would free it.
		if _placed.has(path) and not saved.has(path) and not known.has(path):
			continue
		n.add_to_group(_WORK_GROUP)
	load(DESERIALIZER).renamed = renamed_paths
	var ok: bool = _manager.load_scene_tree_from_memory(payload.to_utf8_buffer())
	for n in get_tree().get_nodes_in_group(_WORK_GROUP):
		n.remove_from_group(_WORK_GROUP)
	return ok


# Every reason why SaveKit could not put a saved node back where it was.
func _find_problems(nodes: Dictionary, placed: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	var root := get_tree().root
	var created := {}  # path of a node SaveKit will create -> an instance to look into
	var paths := nodes.keys()
	paths.sort_custom(func(a: String, b: String) -> bool: return a.count("/") < b.count("/"))
	for old: String in paths:
		var path := Paths.new_path(old, renamed_paths)
		if path == "":
			continue
		if placed.has(old) and not _placed.has(path):
			out.append("%s was in the scene and is not there now (renamed, moved or removed)" % old)
			continue
		var node := root.get_node_or_null(path)
		if node != null and node.is_queued_for_deletion():
			node = null
		if node == null:
			node = _inside_created(path, created)
		if node != null:
			if not node.is_in_group(saveable_group):
				out.append("%s is no longer in the group '%s'" % [path, saveable_group])
			continue
		var parent := path.get_base_dir()
		if root.get_node_or_null(parent) == null and _inside_created(parent, created) == null:
			out.append("%s has no parent: %s does not exist" % [path, parent])
			continue
		var scene := str(nodes[old])
		if scene == "":
			# Added by code, not from a scene: nobody can create it again, and
			# leaving it out harms nothing else.
			push_warning("[GFSaveKit] %s: %s was added by code and is not from a scene, so it cannot come back" % [_label(), path])
			continue
		if not scene.begins_with("res://") or not ResourceLoader.exists(scene, "PackedScene"):
			out.append("%s cannot be created: there is no scene %s" % [path, scene])
			continue
		created[path] = (load(scene) as PackedScene).instantiate()
	for p: String in created:
		created[p].free()
	return out


func _inside_created(path: String, created: Dictionary) -> Node:
	for base: String in created:
		if path == base:
			return created[base]
		if path.begins_with(base + "/"):
			var n: Node = (created[base] as Node).get_node_or_null(path.substr(base.length() + 1))
			if n != null:
				return n
	return null


# --- SaveKit ---

func _ensure_manager() -> bool:
	if is_instance_valid(_manager):
		return true
	if not ResourceLoader.exists(SAVEKIT_MANAGER):
		_warn_once("nosavekit", "[GFSaveKit] SaveKit is not installed in res://addons/savekit; %s is not saved" % _label())
		return false
	_manager = load(SAVEKIT_MANAGER).new()
	_manager.name = "GFSaveKitManager"
	_manager.saveable_node_group = _WORK_GROUP
	_manager.serializer_script = load(SERIALIZER)
	_manager.deserializer_script = load(DESERIALIZER)
	_manager.node_created.connect(_on_node_created)
	_manager.tree_exiting.connect(_on_manager_exiting)
	_manager.tree_entered.connect(_on_manager_entered)
	get_target().add_child(_manager, false, Node.INTERNAL_MODE_BACK)
	get_target().child_entered_tree.connect(_on_sibling_entered)
	return true


func _on_manager_entered() -> void:
	_on_exit = null


func _on_sibling_entered(node: Node) -> void:
	if node != _manager:
		_keep_manager_last.call_deferred()


# When a level unloads its children leave the tree from the last added to the
# first. The manager must leave first, while every node is still there to save.
func _keep_manager_last() -> void:
	var target := get_target()
	if _moving or not is_instance_valid(_manager) or target == null or not target.is_inside_tree() or _manager.get_parent() != target:
		return
	_moving = true
	target.remove_child(_manager)
	target.add_child(_manager, false, Node.INTERNAL_MODE_BACK)
	_moving = false


func _on_manager_exiting() -> void:
	if not _moving and _registered:
		_on_exit = _snapshot()


# A created scene brings its own saveable nodes.
func _on_node_created(node: Node) -> void:
	node.add_to_group(saveable_group)
	for n in node.find_children("*", "", true, false):
		if n.is_in_group(saveable_group):
			n.add_to_group(_WORK_GROUP)


func _saveable_nodes() -> Array[Node]:
	var out: Array[Node] = []
	var target := get_target()
	for n in get_tree().get_nodes_in_group(saveable_group):
		if target.is_ancestor_of(n) and not n.is_queued_for_deletion():
			out.append(n)
	return out


# True for nodes of the scene file, false for the ones code added while playing.
func _comes_in_the_scene(n: Node) -> bool:
	while n.owner != null:
		n = n.owner
	return n == get_target() or n.is_ancestor_of(get_target())


# The path SaveKit files the node under.
static func _saved_path(n: Node) -> String:
	var custom: Variant = n.get(&"save_path_override")
	return str(custom) if custom else str(n.get_path())
