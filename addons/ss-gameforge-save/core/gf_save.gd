## The game's save: live data in memory, slots on disk, autosave and migrations.
## One instance, reached with GFSave.i.
##
## Place it in a scene (or an autoload scene), or create it in code:
##     GFSave.ensure(get_tree().root)
## Objects persist themselves with a GFSaveable child; GFSave does not need to
## know them. Loading a slot restores data; changing scene is the game's job.
class_name GFSave
extends SingletonNode

const LoadStatus := GFSaveBackend.LoadStatus

static var i: GFSave:
	get:
		return SingletonNode.get_instance_for(GFSave) as GFSave


## Returns the instance, creating it under root when there is none. A created
## instance enters the tree at the end of the frame.
static func ensure(root: Node) -> GFSave:
	return SingletonNode.ensure_for(GFSave, root, "GFSave") as GFSave


## Emitted after every write attempt to a slot.
signal saved(slot: StringName, error: Error)
## Emitted after a slot was read into memory.
signal loaded(slot: StringName, status: LoadStatus)
## Emitted when saving or loading a slot did not work.
signal failed(slot: StringName, error: Error)
## Emitted before each write with the slot's meta: add what slot screens show
## (playtime, place, percent...). Plain data only. timestamp, slot and
## save_version are set by GFSave.
signal collecting_meta(meta: Dictionary)

## Version of your save layout. Bump it when saved data changes meaning, and add
## a migration from the previous version with add_migration().
@export var save_version: int = 1
## Save to autosave_slot a short time after objects report changes.
@export var autosave_enabled: bool = true
## Seconds to wait after the last change before autosaving.
@export var autosave_delay: float = 2.0
## Slot written by the autosave.
@export var autosave_slot: StringName = &"autosave"
## Print saves, loads and registrations (debug builds only).
@export var enable_debug_logging: bool = false

## Where slots are stored. Replace it before the first save to store elsewhere.
var backend: GFSaveBackend = GFSaveFileBackend.new()
## The live save. Objects of scenes that are not loaded keep their data here.
var data := GFSaveData.new()
## Slot last saved or loaded (not the autosave slot when saving to it). Empty in a new game.
var current_slot: StringName = &""
## Unix time of the last successful save (any slot). 0 when nothing was saved yet.
var last_save_time: int = 0

var _registry: Dictionary = {}  # full id -> saveable Node
var _waiting: Dictionary = {}  # full id -> Array of saveables waiting for that id
var _migrations: Dictionary = {}  # int from_version -> Callable(Dictionary)
var _slot_regex := RegEx.create_from_string("^[a-z0-9_]+$")
var _reserved_regex := RegEx.create_from_string("^(con|prn|aux|nul|com[1-9]|lpt[1-9])$")  # Windows device names
var _autosave_timer: Timer


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS


# --- Slots ---

## Collects every live object and writes the save to slot.
func save_slot(slot: StringName) -> Error:
	if not _valid_slot(slot):
		return ERR_INVALID_PARAMETER
	for s in get_registered():
		s.collect(data)
	var meta := {}
	collecting_meta.emit(meta)
	meta.timestamp = int(Time.get_unix_time_from_system())
	meta.slot = slot
	meta.save_version = save_version
	data.meta = meta
	data.save_version = save_version
	var err := backend.write(slot, data.to_dict(), meta)
	if err == OK:
		last_save_time = meta.timestamp
		for s in get_registered():
			if s.has_method(&"_mark_saved"):
				s._mark_saved()
		if slot != autosave_slot:
			current_slot = slot
	_log("save %s: %s" % [slot, error_string(err)])
	saved.emit(slot, err)
	if err != OK:
		failed.emit(slot, err)
	return err


## Reads slot into memory (running migrations) and restores every live object.
func load_slot(slot: StringName) -> Error:
	if not _valid_slot(slot):
		return ERR_INVALID_PARAMETER
	var r := backend.read(slot)
	var status: LoadStatus = r.status
	if status == LoadStatus.MISSING:
		return _fail(slot, ERR_FILE_NOT_FOUND)
	if status == LoadStatus.CORRUPT:
		return _fail(slot, ERR_FILE_CORRUPT)
	var raw: Dictionary = r.data
	if raw.get("format") != GFSaveData.FORMAT:
		return _fail(slot, ERR_FILE_CORRUPT)
	var version := int(raw.get("save_version", 1))
	if version > save_version:
		push_error("[GFSave] Slot %s comes from a newer save version (%d > %d)" % [slot, version, save_version])
		return _fail(slot, ERR_FILE_UNRECOGNIZED)
	_migrate(raw, version)
	var parsed := GFSaveData.from_dict(raw)
	if parsed == null:
		return _fail(slot, ERR_FILE_CORRUPT)
	parsed.save_version = save_version
	data = parsed
	current_slot = slot
	for s in get_registered():
		s.apply(data)
	_log("load %s (%s)" % [slot, LoadStatus.keys()[status]])
	loaded.emit(slot, status)
	return OK


## Deletes slot from storage.
func delete_slot(slot: StringName) -> void:
	if not _valid_slot(slot):
		return
	backend.remove(slot)
	if current_slot == slot:
		current_slot = &""


func has_slot(slot: StringName) -> bool:
	return _valid_slot(slot, false) and backend.exists(slot)


## Meta of slot (what collecting_meta added, plus timestamp, slot, save_version),
## read without loading the save. {} when there is none.
func read_slot_meta(slot: StringName) -> Dictionary:
	if not _valid_slot(slot):
		return {}
	return backend.read_meta(slot)


## Meta of every slot, newest first. For slot screens.
func list_slots() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for s in backend.list():
		var m := backend.read_meta(s)
		m.slot = s
		out.append(m)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ta := int(a.get("timestamp", 0))
		var tb := int(b.get("timestamp", 0))
		return ta > tb if ta != tb else String(a.slot) < String(b.slot))
	return out


## Forgets the live save. Objects already in the tree keep their state.
func new_game() -> void:
	if _autosave_timer != null:
		_autosave_timer.stop()
	data = GFSaveData.new()
	data.save_version = save_version
	current_slot = &""


## Copies the autosave into slot (e.g. "continue" then "save to slot 2").
func adopt_autosave(slot: StringName) -> Error:
	if not _valid_slot(slot):
		return ERR_INVALID_PARAMETER
	var r := backend.read(autosave_slot)
	if r.status == LoadStatus.MISSING or r.status == LoadStatus.CORRUPT:
		return _fail(slot, ERR_FILE_NOT_FOUND if r.status == LoadStatus.MISSING else ERR_FILE_CORRUPT)
	var raw: Dictionary = r.data
	var meta := backend.read_meta(autosave_slot)
	meta.slot = slot
	if raw.get("meta") is Dictionary:
		raw.meta.slot = slot
	var err := backend.write(slot, raw, meta)
	if err == OK:
		current_slot = slot
	saved.emit(slot, err)
	if err != OK:
		failed.emit(slot, err)
	return err


# --- Autosave ---

## True while an autosave is waiting for its countdown.
var autosave_pending: bool:
	get:
		return _autosave_timer != null and not _autosave_timer.is_stopped()


## Starts (or restarts) the autosave countdown. GFSaveable.mark_changed() calls it.
func request_autosave() -> void:
	if not autosave_enabled:
		return
	if autosave_delay <= 0.0:
		autosave()
		return
	_ensure_timer()
	_autosave_timer.start(autosave_delay)


## Writes autosave_slot now and cancels a pending countdown.
func autosave() -> Error:
	if _autosave_timer != null:
		_autosave_timer.stop()
	return save_slot(autosave_slot)


func _ensure_timer() -> void:
	if _autosave_timer != null:
		return
	_autosave_timer = Timer.new()
	_autosave_timer.name = "AutosaveTimer"
	_autosave_timer.one_shot = true
	_autosave_timer.process_mode = Node.PROCESS_MODE_ALWAYS
	_autosave_timer.timeout.connect(autosave)
	add_child(_autosave_timer, false, Node.INTERNAL_MODE_FRONT)


func _exit_tree() -> void:
	# get_tree().quit() sends no close request: write a pending autosave here.
	if autosave_pending:
		autosave()
	super()


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_WM_CLOSE_REQUEST, NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_WM_GO_BACK_REQUEST:
			if autosave_pending:
				autosave()


# --- Migrations and reset ---

## Registers fn to turn a save of from_version into from_version + 1. fn gets
## the raw save Dictionary (keys "meta" and "scopes") and edits it in place.
func add_migration(from_version: int, fn: Callable) -> void:
	_migrations[from_version] = fn


## Forgets the data and removals of every object in group, in every scene.
## Live objects of the group are restored the next time their scene loads.
func reset_group(group: StringName) -> void:
	data.reset_group(group)
	_log("reset group %s" % group)


# --- Registry (used by GFSaveable) ---

## Adds a live saveable. When another live saveable already has its full id (a
## new scene added before the old one is freed), it waits and takes over when
## the other one leaves the tree, with the other one's latest data.
func register(saveable: Node) -> void:
	var id: String = saveable.get_full_id()
	var other: Variant = _registry.get(id)  # may be a freed instance
	if is_instance_valid(other) and other != saveable:
		if not _waiting.has(id):
			_waiting[id] = []
		if not (_waiting[id] as Array).has(saveable):
			(_waiting[id] as Array).append(saveable)
		_report_shared_id.call_deferred(id)
		return
	_registry[id] = saveable
	_log("register %s" % id)


## Removes a live saveable. A saveable waiting for the same id takes its place.
func unregister(saveable: Node) -> void:
	var id: String = saveable.get_full_id()
	if _waiting.has(id):
		(_waiting[id] as Array).erase(saveable)
	if _registry.get(id) != saveable:
		return
	_registry.erase(id)
	var queue: Array = _waiting.get(id, [])
	while not queue.is_empty():
		var next: Variant = queue.pop_front()
		if is_instance_valid(next) and (next as Node).is_inside_tree():
			_registry[id] = next
			_log("register %s (took over)" % id)
			next._promote()
			break
	if queue.is_empty():
		_waiting.erase(id)


func _report_shared_id(id: String) -> void:
	var other: Variant = _registry.get(id)
	var queue: Array = _waiting.get(id, [])
	if not is_instance_valid(other) or not (other as Node).is_inside_tree() or queue.is_empty():
		return
	var labels := PackedStringArray()
	for n in queue:
		if is_instance_valid(n):
			labels.append(_node_label(n))
	push_warning("[GFSave] Saveables share the id '%s': %s is saved; %s wait until it leaves the tree." % [
		id, _node_label(other), ", ".join(labels)])


## Live saveables.
func get_registered() -> Array[Node]:
	var out: Array[Node] = []
	for id in _registry.keys():
		var n: Variant = _registry[id]
		if is_instance_valid(n):
			out.append(n)
		else:
			_registry.erase(id)
	return out


# --- Internals ---

func _migrate(raw: Dictionary, version: int) -> void:
	if not (raw.get("meta") is Dictionary):
		raw.meta = {}
	if not (raw.get("scopes") is Dictionary):
		raw.scopes = {}
	var v := version
	while v < save_version:
		if not _migrations.has(v):
			push_warning("[GFSave] No migration from save version %d; reading the save best-effort" % v)
			break
		(_migrations[v] as Callable).call(raw)
		v += 1
	raw.save_version = save_version


func _fail(slot: StringName, err: Error) -> Error:
	_log("failed %s: %s" % [slot, error_string(err)])
	failed.emit(slot, err)
	return err


func _valid_slot(slot: StringName, report := true) -> bool:
	if _slot_regex.search(String(slot)) != null and _reserved_regex.search(String(slot)) == null:
		return true
	if report:
		push_error("[GFSave] Invalid slot id '%s': use lowercase letters, digits and _, not a reserved name (con, nul, com1...)" % slot)
	return false


func _node_label(n: Node) -> String:
	return str(n.get_path()) if n.is_inside_tree() else n.name


func _log(msg: String) -> void:
	if enable_debug_logging and OS.is_debug_build():
		print("[GFSave] " + msg)
