@tool
## Editor helpers that keep save ids unique in a scene. The editor plugin runs
## assign_ids() on the edited scene; it works on any node tree, in or out of the
## SceneTree, so it is also usable from tools and tests.
class_name GFSaveIdTool
extends RefCounted

## A short random id: 4 hex characters.
static func new_id() -> String:
	return Crypto.new().generate_random_bytes(2).hex_encode()


## Fills empty save_ids, gives every saveable-holding scene instance an instance
## id (GFSaveable.META_IID), and renews ids copied by duplication. Returns the
## number of changes (0 when the scene was already consistent).
static func assign_ids(scene_root: Node) -> int:
	var changes := 0
	# Instance ids: one per instanced scene that holds saveables, unique in the scene.
	var used_iids := {}
	for n in _walk(scene_root):
		if n == scene_root or n.owner != scene_root or n.scene_file_path == "" or not _holds_saveable(n):
			continue
		var iid := str(n.get_meta(GFSaveable.META_IID, ""))
		if iid == "" or used_iids.has(iid):
			iid = _unique(used_iids, new_id)
			n.set_meta(GFSaveable.META_IID, iid)
			changes += 1
		used_iids[iid] = true
	# save_ids of saveables placed in this scene: filled, and unique per scope.
	var taken := {}
	for sv in _saveables(scene_root):
		var bucket := _bucket(sv, scene_root)
		if not taken.has(bucket):
			taken[bucket] = {}
		var local := _local(sv, scene_root)
		var owned := sv.owner == scene_root
		if owned and (sv.save_id == &"" or taken[bucket].has(local)):
			var base := _base_name(sv)
			var candidate := base
			if taken[bucket].has(_with_id(sv, scene_root, candidate)):
				candidate = _unique_with(taken[bucket], func(): return base + "_" + new_id(), func(c): return _with_id(sv, scene_root, c))
			sv.save_id = StringName(candidate)
			local = _local(sv, scene_root)
			changes += 1
		taken[bucket][local] = true
	return changes


## Human-readable problems: empty save_ids and ids that collide in a scope.
static func find_problems(scene_root: Node) -> PackedStringArray:
	var out := PackedStringArray()
	var seen := {}
	for sv in _saveables(scene_root):
		var label := str(scene_root.get_path_to(sv)) if sv.is_inside_tree() or sv.get_parent() != null else sv.name
		if sv.save_id == &"":
			out.append("%s: empty save_id" % label)
			continue
		var key := _bucket(sv, scene_root) + "|" + _local(sv, scene_root)
		if seen.has(key):
			out.append("%s: same save id as %s" % [label, seen[key]])
		else:
			seen[key] = label
	return out


static func _walk(n: Node, out: Array[Node] = []) -> Array[Node]:
	out.append(n)
	for c in n.get_children():
		_walk(c, out)
	return out


static func _saveables(scene_root: Node) -> Array[GFSaveable]:
	var out: Array[GFSaveable] = []
	for n in _walk(scene_root):
		if n is GFSaveable:
			out.append(n)
	return out


static func _holds_saveable(n: Node) -> bool:
	for c in _walk(n):
		if c is GFSaveable:
			return true
	return false


# Scope of a saveable inside the edited scene: "global", the path of the nearest
# GFSaveScope's parent, or "" for the scene itself.
static func _bucket(sv: GFSaveable, scene_root: Node) -> String:
	if sv.scope == GFSaveable.Scope.GLOBAL:
		return "global"
	var sc := _scope_root(sv, scene_root)
	return "" if sc == null else "scope:" + str(scene_root.get_path_to(sc))


static func _scope_root(sv: GFSaveable, scene_root: Node) -> Node:
	var n := sv.get_parent()
	while n != null:
		for c in n.get_children():
			if c is GFSaveScope:
				return n
		if n == scene_root:
			break
		n = n.get_parent()
	return null


static func _local(sv: GFSaveable, scene_root: Node) -> String:
	return _with_id(sv, scene_root, String(sv.save_id))


static func _with_id(sv: GFSaveable, scene_root: Node, id: String) -> String:
	if sv.scope == GFSaveable.Scope.GLOBAL:
		return id
	var stop := _scope_root(sv, scene_root)
	var parts: PackedStringArray = []
	var n := sv.get_parent()
	while n != null and n != stop:
		if n.has_meta(GFSaveable.META_IID):
			parts.insert(0, str(n.get_meta(GFSaveable.META_IID)))
		if n == scene_root:
			break
		n = n.get_parent()
	parts.append(id)
	return "/".join(parts)


static func _base_name(sv: GFSaveable) -> String:
	var t: Node = sv if sv is GFSaveSpawner else sv.get_parent()
	var raw := String(t.name if t != null else sv.name).to_snake_case().to_lower()
	var s := RegEx.create_from_string("[^a-z0-9]+").sub(raw, "_", true).strip_edges().trim_prefix("_").trim_suffix("_")
	return s if s != "" else "object"


static func _unique(used: Dictionary, make: Callable) -> String:
	var id: String = make.call()
	while used.has(id):
		id = make.call()
	return id


static func _unique_with(used: Dictionary, make: Callable, key: Callable) -> String:
	var id: String = make.call()
	while used.has(key.call(id)):
		id = make.call()
	return id
