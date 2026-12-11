@tool
extends EditorPlugin
## Keeps save ids consistent in the edited scene: fills empty save_ids, gives
## each saveable-holding scene instance its own instance id, and renews ids
## copied by Ctrl+D or copy/paste. Changes mark the scene as unsaved.

const IdTool := preload("res://addons/ss-gameforge-save/editor/gf_save_id_tool.gd")

var _scan_queued := false


func _enter_tree() -> void:
	get_tree().node_added.connect(_on_node_added)
	scene_changed.connect(_on_scene_changed)


func _exit_tree() -> void:
	if get_tree().node_added.is_connected(_on_node_added):
		get_tree().node_added.disconnect(_on_node_added)
	if scene_changed.is_connected(_on_scene_changed):
		scene_changed.disconnect(_on_scene_changed)


func _on_scene_changed(_root: Node) -> void:
	_queue_scan()


func _on_node_added(node: Node) -> void:
	var root := EditorInterface.get_edited_scene_root()
	if root == null or (node != root and not root.is_ancestor_of(node)):
		return
	_queue_scan()


func _queue_scan() -> void:
	if _scan_queued:
		return
	_scan_queued = true
	_scan.call_deferred()


func _scan() -> void:
	_scan_queued = false
	var root := EditorInterface.get_edited_scene_root()
	if root == null:
		return
	if IdTool.assign_ids(root) > 0:
		EditorInterface.mark_scene_as_unsaved()
