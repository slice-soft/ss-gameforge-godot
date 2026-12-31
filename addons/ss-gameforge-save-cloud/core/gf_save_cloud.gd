## Keeps the slots of GFSave in sync with a cloud service, in the background.
## One instance, reached with GFSaveCloud.i.
##
##     GFSaveCloud.ensure(get_tree().root).connector = MyConnector.new()
##     await GFSaveCloud.i.sync()   # after the player signs in
##
## GFSave does not change: it always writes on the device, at once, and this
## node uploads the slot later. When the device and the cloud hold different
## progress nothing is overwritten: conflict_found is emitted and the slot waits
## for resolve().
class_name GFSaveCloud
extends SingletonNode

const Status := GFSaveCloudConnector.Status

enum Reason {
	BOTH_CHANGED,      ## The slot changed here and in the cloud.
	IN_USE,            ## The cloud has newer progress, but the slot is being played.
	DELETED_IN_CLOUD,  ## Another device deleted it.
	LOCAL_DAMAGED,     ## The save of this device was damaged and its older backup is in use.
	CLOUD_DAMAGED,     ## What the cloud holds cannot be read.
	OTHER_ACCOUNT,     ## The save of this device belongs to another account.
}

enum Keep {
	LOCAL,  ## The save of this device; it replaces the one in the cloud.
	CLOUD,  ## The save in the cloud; it replaces the one of this device.
}

static var i: GFSaveCloud:
	get:
		return SingletonNode.get_instance_for(GFSaveCloud) as GFSaveCloud


## Returns the instance, creating it under root when there is none. A created
## instance enters the tree at the end of the frame.
static func ensure(root: Node) -> GFSaveCloud:
	return SingletonNode.ensure_for(GFSaveCloud, root, "GFSaveCloud") as GFSaveCloud


signal sync_started()
## Emitted when there is nothing left to do, or it stopped because of status.
signal sync_finished(status: Status)
## The slot of this device is now in the cloud.
signal uploaded(slot: StringName)
## The slot of this device was replaced with the one in the cloud. Call
## GFSave.load_slot() if it is the one being played.
signal downloaded(slot: StringName)
## The slot needs a decision: see get_conflict() and resolve(). Emitted once.
signal conflict_found(slot: StringName, reason: Reason)
## This slot cannot be synced: TOO_BIG, DAMAGED or NEWER_VERSION.
signal failed(slot: StringName, status: Status)

## Upload slots a moment after they are saved, and sync when the app comes back
## to the front. When false, call sync() yourself.
@export var auto_sync: bool = true
## Seconds to wait after a save before uploading. Saves in between are one upload.
@export var upload_delay: float = 5.0
## Seconds a connector has to answer each call.
@export var call_timeout: float = 30.0
## Seconds before trying again without connection. It doubles up to retry_max.
@export var retry_delay: float = 15.0
@export var retry_max: float = 600.0
## Slots that stay on this device.
@export var excluded_slots: Array[StringName] = []
## What was last synced. Losing it loses no save: equal slots are matched again
## and different ones become conflicts.
@export var state_path: String = "user://gf_save_cloud.json"

## The service. Null means that nothing is synced.
var connector: GFSaveCloudConnector

const _AGAIN := -1
const _MAX_ROUNDS := 10
const _MAGIC := "GFCLOUD1"
const _SHA256_SIZE := 32

var _save: GFSave
var _state: Variant = null  # slot -> {"account", "revision", "hash", "deleted"}; null until read
var _conflicts: Dictionary = {}  # slot -> {"reason", "account", "revision", "local", "cloud"}
var _take_cloud: Dictionary = {}  # slot -> account the player chose the cloud save of
var _newer: Dictionary = {}  # slot -> revision that needs a newer game
var _queue: Dictionary = {}  # slot -> true
var _want_all := false
var _running := false
var _retries := 0
var _last_status: Status = Status.OK
var _upload_timer := Timer.new()
var _retry_timer := Timer.new()
var _slot_regex := RegEx.create_from_string("^[a-z0-9_]+$")
var _reserved_regex := RegEx.create_from_string("^(con|prn|aux|nul|com[1-9]|lpt[1-9])$")

signal _idle()


## The result of a call that may never end.
class _Pending:
	extends RefCounted
	signal done()
	var finished := false
	var result: Variant = null

	func run(call: Callable) -> void:
		var r: Variant = await call.call()
		finish(r)

	func finish(value: Variant = null) -> void:
		if finished:
			return
		finished = true
		result = value
		done.emit()


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for t: Timer in [_upload_timer, _retry_timer]:
		t.one_shot = true
		t.ignore_time_scale = true
		t.timeout.connect(_request)
		add_child(t, false, Node.INTERNAL_MODE_FRONT)


func _process(_delta: float) -> void:
	_attach()


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_PAUSED:
			# Deferred: GFSave writes its pending autosave in this same notification.
			_upload_now.call_deferred()
		NOTIFICATION_APPLICATION_RESUMED:
			if auto_sync and connector != null:
				sync()


# --- What games use ---

## Compares every slot with the cloud and uploads or downloads what changed.
## Call it when the game starts, after signing in, and before a slot screen.
func sync() -> Status:
	_want_all = true
	return await _request()


## True while a slot saved on this device waits to be uploaded.
func has_pending() -> bool:
	return _running or _want_all or not _queue.is_empty()


## Uploads what is pending, waiting at most timeout seconds. True when nothing is
## left. Call it before quitting; what is not uploaded is, the next time.
func flush(timeout: float = 5.0) -> bool:
	if not has_pending():
		return true
	return await _limit(_request, timeout) == Status.OK and not has_pending()


## Slots waiting for resolve().
func get_conflicts() -> Array[StringName]:
	var out: Array[StringName] = []
	out.assign(_conflicts.keys())
	return out


## {"reason": Reason, "local": meta, "cloud": meta} to show both saves to the
## player, or {}. A meta is {} when that save does not exist or cannot be read.
func get_conflict(slot: StringName) -> Dictionary:
	if not _conflicts.has(slot):
		return {}
	var c: Dictionary = _conflicts[slot]
	return {"reason": c.reason, "local": c.local.duplicate(true), "cloud": c.cloud.duplicate(true)}


## Ends a conflict with the save the player chose; the other one is replaced.
func resolve(slot: StringName, keep: Keep) -> Status:
	if not _conflicts.has(slot):
		return Status.OK
	var c: Dictionary = _conflicts[slot]
	_conflicts.erase(slot)
	if keep == Keep.CLOUD:
		_take_cloud[slot] = c.account
	else:
		_set_entry(slot, {"account": c.account, "revision": c.revision, "hash": ""})
	_queue[slot] = true
	return await _request()


## Deletes slot here and in the cloud (later, when there is no connection). A
## slot deleted with GFSave.delete_slot() only comes back from the cloud.
func delete_slot(slot: StringName) -> void:
	var save := _attach()
	if save == null or not _valid(slot):
		return
	save.delete_slot(slot)
	_conflicts.erase(slot)
	_take_cloud.erase(slot)
	var entry := _entry(slot)
	if entry.is_empty():
		entry = {"account": _account(), "revision": "", "hash": ""}
	entry.deleted = true
	_set_entry(slot, entry)
	_queue[slot] = true
	if auto_sync:
		_request()


# --- Sync ---

func _attach() -> GFSave:
	var save := GFSave.i
	if save != _save:
		if is_instance_valid(_save) and _save.saved.is_connected(_on_saved):
			_save.saved.disconnect(_on_saved)
		_save = save
		if save != null:
			save.saved.connect(_on_saved)
	return save


func _on_saved(slot: StringName, error: Error) -> void:
	if error != OK or slot in excluded_slots:
		return
	_queue[slot] = true
	# Not restarted: frequent saves must not postpone the upload forever.
	if auto_sync and connector != null and _upload_timer.is_stopped():
		_upload_timer.start(maxf(upload_delay, 0.01))


func _upload_now() -> void:
	if auto_sync and not _queue.is_empty():
		_request()


## Runs until there is nothing to do; a call while it runs joins it.
func _request() -> Status:
	if not is_inside_tree():
		await tree_entered  # ensure() adds the node at the end of the frame
	if not _running:
		_run()
	if _running:
		await _idle
	return _last_status


func _run() -> void:
	_running = true
	_upload_timer.stop()
	_retry_timer.stop()
	_last_status = Status.OK
	sync_started.emit()
	var rounds := 0
	while _last_status == Status.OK and (_want_all or not _queue.is_empty()):
		rounds += 1
		_last_status = Status.FAILED if rounds > _MAX_ROUNDS else await _pass()
	_running = false
	if _last_status in [Status.OFFLINE, Status.FAILED]:
		if auto_sync:
			_retry_timer.start(clampf(retry_delay * pow(2.0, _retries), 0.01, maxf(retry_max, 0.01)))
			_retries = mini(_retries + 1, 16)
	else:
		_retries = 0
	sync_finished.emit(_last_status)
	_idle.emit()


func _pass() -> Status:
	var service := connector
	var account := _account()
	var save := _attach()
	if service == null or account == "":
		return Status.SIGNED_OUT
	if save == null:
		push_error("[GFSaveCloud] There is no GFSave in the scene tree.")
		return Status.FAILED
	var listing := await _ask(service.list_slots)
	if listing.status != Status.OK:
		return listing.status
	if _moved(service, account):
		return Status.OK  # another round, with the new account
	var remote: Dictionary = listing.get("slots", {})
	var todo := _queue.duplicate()
	if _want_all:
		_want_all = false
		for group: Array in [save.backend.list(), remote.keys(), _all_state().keys()]:
			for s in group:
				todo[StringName(s)] = true
	var worst := Status.OK
	for s in todo:
		_queue.erase(s)
	for s: StringName in todo:
		if not _valid(s) or s in excluded_slots:
			continue
		if worst == Status.OFFLINE or worst == Status.SIGNED_OUT:
			_queue[s] = true
			continue
		var r := await _sync_slot(service, account, s, str(remote.get(String(s), "")))
		if r == Status.OK:
			continue
		_queue[s] = true
		if r != _AGAIN:
			worst = r as Status
	return worst


## Brings one slot up to date. remote is its revision in the cloud, "" when it is
## not there. Returns a Status, or _AGAIN when something changed meanwhile.
func _sync_slot(service: GFSaveCloudConnector, account: String, slot: StringName, remote: String) -> int:
	var local := _read_local(slot)
	var entry := _entry(slot)
	var base: Dictionary = entry if entry.get("account", "") == account else {}
	if not local.present:
		_conflicts.erase(slot)
		if base.get("deleted", false) and remote != "" and remote == base.revision:
			var r := await _ask(service.remove.bind(String(slot), remote))
			if _moved(service, account) or r.status == Status.CHANGED:
				return _AGAIN
			if r.status == Status.OK or r.status == Status.MISSING:
				_set_entry(slot, {})
				return Status.OK
			return r.status
		if remote == "":
			if not base.is_empty():
				_set_entry(slot, {})
			return Status.OK
		return await _download(service, account, slot, remote, local, entry)
	if _take_cloud.get(slot, "") == account:
		if remote != "":
			return await _download(service, account, slot, remote, local, entry)
		_take_cloud.erase(slot)
		_attach().delete_slot(slot)
		_set_entry(slot, {})
		return Status.OK
	if _conflicts.has(slot):
		var c: Dictionary = _conflicts[slot]
		if c.account == account and c.revision == remote and (c.reason != Reason.IN_USE or _in_use(slot)):
			c.local = local.meta
			return Status.OK
		_conflicts.erase(slot)
	if remote == "":
		if entry.is_empty() or (not base.is_empty() and (base.revision == "" or base.get("deleted", false))):
			return await _upload(service, account, slot, "", local)
		_add_conflict(slot, Reason.OTHER_ACCOUNT if base.is_empty() else Reason.DELETED_IN_CLOUD, account, "", local.meta, {})
		return Status.OK
	if not base.is_empty() and remote == base.revision:
		if local.hash == base.hash:
			return Status.OK
		# After resolve(LOCAL) the hash is "": the player already chose the backup.
		if not local.damaged or base.hash == "":
			return await _upload(service, account, slot, remote, local)
	return await _download(service, account, slot, remote, local, entry)


func _upload(service: GFSaveCloudConnector, account: String, slot: StringName, expected: String, local: Dictionary) -> int:
	var caps := service.get_capabilities()
	var limit := int(caps.get("max_bytes", 0))
	if limit > 0 and local.bytes.size() > limit:
		failed.emit(slot, Status.TOO_BIG)
		return Status.OK
	if not caps.get("checks_revision", false):
		var listing := await _ask(service.list_slots)
		if listing.status != Status.OK:
			return listing.status
		if _moved(service, account) or str(listing.get("slots", {}).get(String(slot), "")) != expected:
			return _AGAIN
	var before := _entry(slot)
	if before.has("deleted"):
		before.erase("deleted")  # saved again after being deleted
		_set_entry(slot, before)
	var r := await _ask(service.upload.bind(String(slot), local.bytes, expected, local.meta))
	if _moved(service, account) or r.status == Status.CHANGED:
		return _AGAIN
	if r.status == Status.TOO_BIG:
		failed.emit(slot, Status.TOO_BIG)
		return Status.OK
	if r.status != Status.OK:
		return r.status
	var revision := str(r.get("revision", ""))
	if revision == "":
		push_error("[GFSaveCloud] %s returned no revision for an upload." % service.get_id())
		return Status.FAILED
	var entry := {"account": account, "revision": revision, "hash": local.hash}
	var deleted: bool = _entry(slot).get("deleted", false)
	if deleted:
		entry.deleted = true  # deleted while it was uploading: remove it next
	_set_entry(slot, entry)
	if deleted:
		return _AGAIN
	uploaded.emit(slot)
	return Status.OK


func _download(service: GFSaveCloudConnector, account: String, slot: StringName, remote: String, local: Dictionary, entry: Dictionary) -> int:
	if _newer.get(slot, "") == remote:
		return Status.OK
	var forced: bool = _take_cloud.get(slot, "") == account
	var r := await _ask(service.download.bind(String(slot)))
	if _moved(service, account) or r.status == Status.MISSING:
		return _AGAIN
	if r.status != Status.OK:
		return r.status
	# The game kept running: never replace something that was not compared.
	var now := _read_local(slot)
	if now.present != local.present or now.hash != local.hash or _entry(slot) != entry:
		return _AGAIN
	remote = str(r.get("revision", remote))
	var cloud := _unpack(r.get("bytes"))
	if cloud.is_empty():
		_take_cloud.erase(slot)
		if local.present:
			_add_conflict(slot, Reason.CLOUD_DAMAGED, account, remote, local.meta, {})
		else:
			failed.emit(slot, Status.DAMAGED)
		return Status.OK
	if int(cloud.data.get("save_version", 1)) > _attach().save_version:
		_take_cloud.erase(slot)
		_newer[slot] = remote
		failed.emit(slot, Status.NEWER_VERSION)
		return Status.OK
	if local.present:
		if cloud.hash == local.hash:
			_take_cloud.erase(slot)
			_set_entry(slot, {"account": account, "revision": remote, "hash": local.hash})
			return Status.OK
		if not forced:
			var reason := -1
			if local.damaged:
				reason = Reason.LOCAL_DAMAGED
			elif not entry.is_empty() and entry.account != account:
				reason = Reason.OTHER_ACCOUNT
			elif entry.is_empty() or entry.hash != local.hash:
				reason = Reason.BOTH_CHANGED
			elif _in_use(slot):
				reason = Reason.IN_USE
			if reason != -1:
				_add_conflict(slot, reason as Reason, account, remote, local.meta, cloud.meta)
				return Status.OK
	_take_cloud.erase(slot)
	if _attach().backend.write(slot, cloud.data, cloud.meta) != OK:
		return Status.FAILED
	_set_entry(slot, {"account": account, "revision": remote, "hash": _read_local(slot).hash})
	downloaded.emit(slot)
	return Status.OK


func _add_conflict(slot: StringName, reason: Reason, account: String, revision: String, local: Dictionary, cloud: Dictionary) -> void:
	_conflicts[slot] = {"reason": reason, "account": account, "revision": revision, "local": local, "cloud": cloud}
	conflict_found.emit(slot, reason)


## True when the live game would write over what is downloaded to slot.
func _in_use(slot: StringName) -> bool:
	var save := _attach()
	if slot == save.autosave_slot:
		return save.current_slot != &"" or save.last_save_time > 0
	return slot == save.current_slot


func _valid(slot: StringName) -> bool:
	# Names also come from the cloud, and a backend turns them into file paths.
	return _slot_regex.search(String(slot)) != null and _reserved_regex.search(String(slot)) == null


# --- Calls to the connector ---

## The account and the service, as one text that does not tell the player's id.
func _account() -> String:
	if connector == null or connector.get_account() == "":
		return ""
	return (connector.get_id() + ":" + connector.get_account()).sha256_text()


func _moved(service: GFSaveCloudConnector, account: String) -> bool:
	return connector != service or _account() != account


func _ask(call: Callable) -> Dictionary:
	var r: Variant = await _limit(call, call_timeout)
	if r == null:
		return {"status": Status.OFFLINE}
	if not (r is Dictionary) or not (r.get("status") is int):
		push_error("[GFSaveCloud] A connector must return a Dictionary with a status.")
		return {"status": Status.FAILED}
	return r


## The result of call, or null when it takes longer than seconds.
func _limit(call: Callable, seconds: float) -> Variant:
	var pending := _Pending.new()
	pending.run(call)
	if not pending.finished:
		var timer := get_tree().create_timer(seconds, true, false, true)
		timer.timeout.connect(pending.finish)
		await pending.done
	return pending.result


# --- Data ---

func _read_local(slot: StringName) -> Dictionary:
	var backend := _attach().backend
	var none := {"present": false, "damaged": false, "hash": "", "meta": {}, "bytes": PackedByteArray()}
	if not backend.exists(slot):
		return none
	var r := backend.read(slot)
	if r.status != GFSaveBackend.LoadStatus.OK and r.status != GFSaveBackend.LoadStatus.RECOVERED_FROM_BACKUP:
		return none
	var meta := backend.read_meta(slot)
	var content := var_to_bytes({"data": r.data, "meta": meta})
	var sha := _sha256(content)
	return {
		"present": true,
		"damaged": r.status == GFSaveBackend.LoadStatus.RECOVERED_FROM_BACKUP,
		"hash": sha.hex_encode(),
		"meta": meta,
		"bytes": _MAGIC.to_ascii_buffer() + sha + content,
	}


## {"data", "meta", "hash"}, or {} when bytes are not a whole save. Never creates Objects.
func _unpack(bytes: Variant) -> Dictionary:
	var start := _MAGIC.length() + _SHA256_SIZE
	if not (bytes is PackedByteArray) or bytes.size() <= start or bytes.slice(0, _MAGIC.length()) != _MAGIC.to_ascii_buffer():
		return {}
	var content: PackedByteArray = bytes.slice(start)
	var sha := _sha256(content)
	if bytes.slice(_MAGIC.length(), start) != sha:
		return {}
	var d: Variant = bytes_to_var(content)
	if not (d is Dictionary) or not (d.get("data") is Dictionary) or not (d.get("meta") is Dictionary):
		return {}
	if d.data.get("format") != GFSaveData.FORMAT:
		return {}
	return {"data": d.data, "meta": d.meta, "hash": sha.hex_encode()}


static func _sha256(bytes: PackedByteArray) -> PackedByteArray:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(bytes)
	return ctx.finish()


func _all_state() -> Dictionary:
	if _state == null:
		_state = {}
		if FileAccess.file_exists(state_path):
			var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(state_path))
			if d is Dictionary:
				for s in d:
					var e: Variant = d[s]
					if e is Dictionary and e.get("account") is String and e.get("revision") is String and e.get("hash") is String:
						_state[s] = e
	return _state


## A copy of what was last synced for slot, or {}.
func _entry(slot: StringName) -> Dictionary:
	return (_all_state().get(String(slot), {}) as Dictionary).duplicate()


func _set_entry(slot: StringName, entry: Dictionary) -> void:
	var state := _all_state()
	if entry.is_empty():
		state.erase(String(slot))
	else:
		state[String(slot)] = entry
	var tmp := state_path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		push_error("[GFSaveCloud] Could not write %s (%s)" % [tmp, error_string(FileAccess.get_open_error())])
		return
	f.store_string(JSON.stringify(state, "\t"))
	f.close()
	DirAccess.rename_absolute(tmp, state_path)
