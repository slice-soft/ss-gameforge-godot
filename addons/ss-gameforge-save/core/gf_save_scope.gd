@tool
@icon("res://addons/ss-gameforge-save/icons/gf_save_scope.svg")
## Makes its parent scene a save scope of its own. Use it in rooms or chunks loaded
## inside a bigger scene, or in scenes added by code: set key when the same scene
## can be added more than once (e.g. key = &"room_3").
##
## Without it, a saveable's scope is the outermost scene file it belongs to.
class_name GFSaveScope
extends Node

## Scope key. Empty: the uid:// of the scene this node belongs to.
@export var key: StringName = &""


## The scope key used by the saveables below this node's parent.
func get_key() -> String:
	if key != &"":
		return String(key)
	var scene_root: Node = owner if owner != null else get_parent()
	if scene_root == null or scene_root.scene_file_path == "":
		push_warning("[GFSave] GFSaveScope %s has no key and is not in a saved scene" % name)
		return "scope:" + str(get_path())
	return GFSaveable.uid_text(scene_root.scene_file_path)


## The node whose descendants share this scope.
func get_scope_root() -> Node:
	return get_parent()
