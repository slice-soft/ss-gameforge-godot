## A pretend cloud, kept in memory, to try a game's sync screens and for tests.
## Give two connectors the same store to act as two devices.
class_name GFSaveCloudMemoryConnector
extends GFSaveCloudConnector

## account -> {slot: {"bytes": PackedByteArray, "revision": String}}
var store: Dictionary = {}
## The signed-in player; "" acts as signed out.
var account: String = "player"
## Seconds that every call takes.
var latency: float = 0.0
## Every call fails with this status while it is not OK (for example OFFLINE).
var fail_with: Status = Status.OK
## The next upload is stored but answered with OFFLINE, like a connection that
## drops halfway.
var lose_next_answer: bool = false
var max_bytes: int = 0
var checks_revision: bool = true
## The name of every call made, in order.
var calls: PackedStringArray = []


func get_id() -> String:
	return "memory"


func get_account() -> String:
	return account


func get_capabilities() -> Dictionary:
	return {"max_bytes": max_bytes, "checks_revision": checks_revision}


func list_slots() -> Dictionary:
	var mine := _mine()
	if not await _answers("list_slots"):
		return {"status": fail_with}
	var slots := {}
	for s in mine:
		slots[s] = mine[s].revision
	return {"status": Status.OK, "slots": slots}


func download(slot: String) -> Dictionary:
	var mine := _mine()
	if not await _answers("download"):
		return {"status": fail_with}
	if not mine.has(slot):
		return {"status": Status.MISSING}
	return {"status": Status.OK, "bytes": mine[slot].bytes, "revision": mine[slot].revision}


func upload(slot: String, bytes: PackedByteArray, expected_revision: String, _meta: Dictionary) -> Dictionary:
	var mine := _mine()
	if not await _answers("upload"):
		return {"status": fail_with}
	if checks_revision and _revision(mine, slot) != expected_revision:
		return {"status": Status.CHANGED}
	store["_count"] = int(store.get("_count", 0)) + 1
	mine[slot] = {"bytes": bytes, "revision": "r%d" % store["_count"]}
	if lose_next_answer:
		lose_next_answer = false
		return {"status": Status.OFFLINE}
	return {"status": Status.OK, "revision": mine[slot].revision}


func remove(slot: String, expected_revision: String) -> Dictionary:
	var mine := _mine()
	if not await _answers("remove"):
		return {"status": fail_with}
	if not mine.has(slot):
		return {"status": Status.MISSING}
	if _revision(mine, slot) != expected_revision:
		return {"status": Status.CHANGED}
	mine.erase(slot)
	return {"status": Status.OK}


func _mine() -> Dictionary:
	if not store.has(account):
		store[account] = {}
	return store[account]


func _revision(mine: Dictionary, slot: String) -> String:
	return mine[slot].revision if mine.has(slot) else ""


func _answers(what: String) -> bool:
	calls.append(what)
	if latency > 0.0:
		await (Engine.get_main_loop() as SceneTree).create_timer(latency, true, false, true).timeout
	return fail_with == Status.OK
