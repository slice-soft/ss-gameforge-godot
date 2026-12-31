extends SceneTree
## Checks ss-gameforge-save-savekit against the real SaveKit. See ../README.md.

const Item := preload("res://item.gd")
const ENEMY := "res://made/enemy.tscn"

var failures := 0
var save: GFSave


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://made"))
	var enemy := _item("Enemy")
	_add(enemy, _item("Sword"), enemy)
	_pack(enemy, ENEMY)
	for m in get_method_list():
		if str(m.name).begins_with("test_"):
			print("- ", m.name)
			save = GFSave.new()
			save.backend = GFSaveMemoryBackend.new()
			save.autosave_enabled = false
			root.add_child(save)
			await call(m.name)
			for n in root.get_children():
				n.free()
			await process_frame
	print("RESULT: %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(1 if failures else 0)


func check(ok: bool, what: String) -> void:
	print("  %s %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		failures += 1


func _item(id: String) -> Node2D:
	var n := Item.new()
	n.name = id
	n.add_to_group("saveable", true)
	return n


func _add(parent: Node, n: Node, own: Node) -> Node:
	parent.add_child(n)
	n.owner = own
	return n


func _pack(n: Node, path: String) -> void:
	var p := PackedScene.new()
	p.pack(n)
	ResourceSaver.save(p, path)
	n.free()


## Level/World/{Player, Chest, Guard (an enemy.tscn)} and the snapshot node.
## change edits the scene before it is packed, as an update of the game would.
func _level(change := Callable(), file := "level") -> Node:
	var lvl := Node2D.new()
	lvl.name = "Level"
	var snap := GFSaveKitSnapshot.new()
	snap.name = "Snap"
	snap.save_id = &"level"
	snap.scope = GFSaveable.Scope.GLOBAL
	_add(lvl, snap, lvl)
	var world := _add(lvl, Node2D.new(), lvl)
	world.name = "World"
	_add(world, _item("Player"), lvl)
	_add(world, _item("Chest"), lvl)
	var guard: Node = (load(ENEMY) as PackedScene).instantiate()
	guard.name = "Guard"
	_add(world, guard, lvl)
	if change.is_valid():
		change.call(lvl)
	var path := "res://made/%s_%d.tscn" % [file, Time.get_ticks_usec()]
	_pack(lvl, path)
	var out: Node = (load(path) as PackedScene).instantiate()
	root.add_child(out)
	await process_frame
	return out


func _spawn(lvl: Node, id := "Spawned") -> Node:
	var e: Node = (load(ENEMY) as PackedScene).instantiate()
	if id != "":
		e.name = id
	lvl.get_node("World").add_child(e)
	return e


func _names(lvl: Node) -> Array:
	return lvl.get_node("World").get_children().map(func(n: Node) -> String: return str(n.name))


func _leave(lvl: Node) -> void:
	root.remove_child(lvl)
	lvl.free()


# --- What must work ---

func test_round_trip() -> void:
	var lvl := await _level()
	var player := lvl.get_node("World/Player")
	player.value = 7
	player.ratio = 0.1 + 0.2
	player.tags.assign(["key", "ñandú"])
	_spawn(lvl).get_node("Sword").value = 3
	await process_frame
	check(save.save_slot(&"a") == OK, "saved")
	player.value = 1
	lvl.get_node("World/Spawned").queue_free()
	_spawn(lvl, "Later")
	await process_frame
	check(save.load_slot(&"a") == OK, "loaded")
	await process_frame
	check(player.value == 7 and is_equal_approx(player.ratio, 0.1 + 0.2) and player.tags == ["key", "ñandú"], "values restored: " + var_to_str([player.value, player.ratio, player.tags]))
	check(lvl.get_node_or_null("World/Spawned/Sword") != null and lvl.get_node("World/Spawned/Sword").value == 3, "spawned object created again, with its inner node")
	check(not lvl.has_node("World/Later"), "object spawned after the save is gone")
	check(lvl.get_node("Snap").problems.is_empty(), "nothing refused")
	check(get_nodes_in_group(&"_gf_savekit_work").is_empty(), "no leftover group")


func test_collected_object_stays_gone() -> void:
	var lvl := await _level()
	lvl.get_node("World/Chest").queue_free()
	await process_frame
	save.save_slot(&"a")
	_leave(lvl)
	save.new_game()
	lvl = await _level()
	save.load_slot(&"a")
	await process_frame
	check(not lvl.has_node("World/Chest") and lvl.has_node("World/Player"), "collected chest does not come back")


func test_load_twice_in_one_frame() -> void:
	var lvl := await _level()
	_spawn(lvl)
	save.save_slot(&"with")
	lvl.get_node("World/Spawned").queue_free()
	await process_frame
	save.save_slot(&"without")
	save.load_slot(&"with")
	save.load_slot(&"without")
	save.load_slot(&"with")
	await process_frame
	check(_names(lvl).count("Spawned") == 1, "one spawned object: " + str(_names(lvl)))


func test_unnamed_spawns() -> void:
	var lvl := await _level()
	for v in [1, 2, 3]:
		_spawn(lvl, "").get_node("Sword").value = v
	save.save_slot(&"a")
	_leave(lvl)
	save.new_game()
	lvl = await _level()
	save.load_slot(&"a")
	await process_frame
	var got := []
	for n in lvl.get_node("World").get_children():
		if n.has_node("Sword") and n.name != "Guard":
			got.append(n.get_node("Sword").value)
	got.sort()
	check(got == [1, 2, 3], "objects with automatic names keep their inner data: " + str(got))


func test_state_kept_between_levels() -> void:
	var lvl := await _level()
	lvl.get_node("World/Player").value = 5
	# Added last: they leave the tree first when the level unloads.
	lvl.add_child(_item("Late"))
	_spawn(lvl).value = 9
	await process_frame
	_leave(lvl)
	var entry: Dictionary = save.data.get_object("global", "level")
	check(entry.nodes.size() == 7, "the whole level is kept on unload: %d nodes" % entry.nodes.size())
	lvl = await _level()
	await process_frame
	check(lvl.get_node("World/Player").value == 5 and lvl.has_node("World/Spawned"), "state is back without a load")
	check(lvl.get_node("Snap").problems.is_empty(), "a node made by code, which cannot come back, does not block the rest")


func test_two_levels_at_once() -> void:
	var a := await _level()
	save.save_slot(&"a")
	var other := Node2D.new()
	other.name = "Other"
	other.add_child(_item("Boss"))
	root.add_child(other)
	save.load_slot(&"a")
	await process_frame
	check(is_instance_valid(other) and other.has_node("Boss"), "nodes outside the level are not touched")
	check(a.has_node("World/Player"), "the level is intact")


# --- What used to destroy data ---

func _saved_level() -> void:
	var lvl := await _level()
	lvl.get_node("World/Player").value = 42
	save.save_slot(&"a")
	_leave(lvl)
	save.new_game()


func _rename(lvl: Node) -> void:
	lvl.get_node("World").name = "Overworld"


func test_savekit_alone_frees_live_nodes() -> void:
	var lvl := await _level()
	var mgr: Node = load("res://addons/savekit/save_manager.gd").new()
	root.add_child(mgr)
	var bytes: PackedByteArray = mgr.save_scene_tree_in_memory()
	lvl.get_node("World").name = "Overworld"
	mgr.load_scene_tree_from_memory(bytes)
	await process_frame
	check(not lvl.has_node("Overworld/Player"), "the upstream problem is still there (if this fails, SaveKit fixed it)")


func test_renamed_parent_is_refused() -> void:
	await _saved_level()
	var lvl := await _level(_rename)
	var seen := []
	lvl.get_node("Snap").restore_refused.connect(func(p: PackedStringArray) -> void: seen.append(p))
	save.load_slot(&"a")
	await process_frame
	check(seen.size() == 1 and seen[0].size() == 4, "refused, naming the 4 nodes: " + str(seen))
	check(lvl.get_node("Overworld").get_child_count() == 3, "no live node was freed")
	check(lvl.get_node("Overworld/Player").value == 0, "nothing half restored")
	save.save_slot(&"a")
	_leave(lvl)
	save.new_game()
	var old := await _level()
	save.load_slot(&"a")
	check(old.get_node("World/Player").value == 42, "saving after a refusal keeps the player's data")


func test_accept_current_state() -> void:
	await _saved_level()
	var lvl := await _level(_rename)
	save.load_slot(&"a")
	lvl.get_node("Snap").accept_current_state()
	lvl.get_node("Overworld/Player").value = 8
	save.save_slot(&"a")
	lvl.get_node("Overworld/Player").value = 0
	save.load_slot(&"a")
	check(lvl.get_node("Overworld/Player").value == 8, "saves the new layout after accepting")


func test_refused_data_does_not_reach_a_new_game() -> void:
	await _saved_level()
	var lvl := await _level(_rename)
	save.load_slot(&"a")
	save.new_game()
	save.save_slot(&"b")
	check(not save.data.get_object("global", "level").nodes.has("/root/Level/World/Player"), "a new game starts clean")


func test_renamed_paths() -> void:
	await _saved_level()
	var lvl := await _level(func(l: Node) -> void:
		_rename(l)
		l.get_node("Overworld/Chest").free()
		l.get_node("Snap").renamed_paths = {"/root/Level/World": "/root/Level/Overworld", "/root/Level/World/Chest": ""})
	save.load_slot(&"a")
	await process_frame
	check(lvl.get_node("Snap").problems.is_empty(), "accepted: " + str(lvl.get_node("Snap").problems))
	check(lvl.get_node("Overworld/Player").value == 42, "data follows the renamed parent")
	check(lvl.get_node("Overworld").get_child_count() == 2, "nothing lost or duplicated: " + str(lvl.get_node("Overworld").get_children()))


func test_renamed_instance_is_refused() -> void:
	await _saved_level()
	var lvl := await _level(func(l: Node) -> void: l.get_node("World/Guard").name = "Sentinel")
	save.load_slot(&"a")
	await process_frame
	check(lvl.get_node("Snap").problems.size() == 2 and lvl.has_node("World/Sentinel") and not lvl.has_node("World/Guard"), "not replaced by a copy")


func test_object_added_by_an_update_is_kept() -> void:
	await _saved_level()
	var lvl := await _level(func(l: Node) -> void: _add(l.get_node("World"), _item("NewChest"), l))
	save.load_slot(&"a")
	await process_frame
	check(lvl.has_node("World/NewChest"), "an old save does not delete it")
	check(lvl.get_node("World/Player").value == 42, "and the rest is restored")


func test_missing_scene_is_refused() -> void:
	var lvl := await _level()
	_spawn(lvl)
	save.save_slot(&"a")
	lvl.get_node("World/Spawned").queue_free()
	await process_frame
	var raw: Dictionary = save.data.get_object("global", "level").duplicate(true)
	raw.nodes["/root/Level/World/Spawned"] = "res://made/deleted.tscn"
	lvl.get_node("World/Player").value = 3
	lvl.get_node("Snap")._load_save_data(raw)
	await process_frame
	check(lvl.get_node("Snap").problems.size() == 2 and lvl.get_node("World/Player").value == 3, "refused and untouched: " + str(lvl.get_node("Snap").problems))


func test_bad_payload_is_refused() -> void:
	var lvl := await _level()
	save.save_slot(&"a")
	for payload in ["", "{}", '{"version": 99, "nodes": {}}']:
		var raw: Dictionary = save.data.get_object("global", "level").duplicate(true)
		raw.payload = payload
		lvl.get_node("Snap")._load_save_data(raw)
		await process_frame
		check(lvl.get_node("Snap").problems.size() == 1 and lvl.get_node("World").get_child_count() == 3, "refused and untouched: '%s'" % payload)


func test_payload_migration() -> void:
	await _saved_level()
	var lvl := await _level()
	save.save_version = 2
	save.add_migration(1, func(raw: Dictionary) -> void:
		var entry: Dictionary = raw.scopes.global.objects.level
		var payload: Dictionary = JSON.parse_string(entry.payload)
		payload.nodes["/root/Level/World/Player"].value = JSON.from_native(43)
		entry.payload = JSON.stringify(payload))
	save.load_slot(&"a")
	check(lvl.get_node("World/Player").value == 43, "a GFSave migration can change it")


func test_files_on_disk() -> void:
	for encoding in [GFSaveFileBackend.Encoding.BINARY, GFSaveFileBackend.Encoding.TEXT]:
		var files := GFSaveFileBackend.new()
		files.directory = "user://savekit_validation"
		files.encoding = encoding
		save.backend = files
		var lvl := await _level()
		lvl.get_node("World/Player").value = 6
		save.save_slot(&"disk")
		save.save_slot(&"disk")
		var f := FileAccess.open("user://savekit_validation/disk.save", FileAccess.WRITE)
		f.store_string("broken")
		f.close()
		lvl.get_node("World/Player").value = 0
		check(save.load_slot(&"disk") == OK and lvl.get_node("World/Player").value == 6, "a damaged file is recovered from its backup")
		save.delete_slot(&"disk")
		_leave(lvl)
