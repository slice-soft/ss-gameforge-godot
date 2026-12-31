extends "res://addons/savekit/json_deserializer.gd"
## SaveKit's JSON reader, able to find nodes whose path changed since the save.

const Paths := preload("res://addons/ss-gameforge-save-savekit/core/gf_savekit_paths.gd")

## Set by GFSaveKitSnapshot right before each load (SaveKit creates this object).
static var renamed: Dictionary = {}

# Godot changes some names when a node is added ("@Enemy@2", a repeated name).
var _landed: Dictionary = {}


func find_or_instantiate_node(node_path: NodePath, scene_file_path: String, fail_on_missing_group: bool = true) -> Node:
	var path := Paths.new_path(str(node_path), renamed)
	if path == "":
		return null
	path = Paths.new_path(path, _landed)
	var node := super(NodePath(path), scene_file_path, fail_on_missing_group)
	if node != null and str(node.get_path()) != path:
		_landed[path] = str(node.get_path())
	return node
