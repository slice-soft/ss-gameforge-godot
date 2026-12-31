extends SceneTree
## Checks ss-gameforge-save-cloud with two pretend devices and one pretend cloud.
## See ../README.md.

const Status := GFSaveCloudConnector.Status
const Reason := GFSaveCloud.Reason
const Keep := GFSaveCloud.Keep

var failures := 0
var state := OS.get_environment("STATE_DIR")
var store := {}
var disks := {}  # device name -> backend, so a device can be restarted
var events: Array = []
var save: GFSave
var cloud: GFSaveCloud
var net: GFSaveCloudMemoryConnector
var player: Node


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	for m in get_method_list():
		if str(m.name).begins_with("test_"):
			print("- ", m.name)
			store = {}
			disks = {}
			DirAccess.make_dir_recursive_absolute(state)
			for f in DirAccess.get_files_at(state):
				DirAccess.remove_absolute(state + "/" + f)
			await call(m.name)
			await _off()
	print("RESULT: %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(1 if failures else 0)


func check(ok: bool, what: String) -> void:
	print("  %s %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		failures += 1


func eq(got: Variant, want: Variant, what: String) -> void:
	check(got == want, what if got == want else "%s (got %s, expected %s)" % [what, got, want])


func _off() -> void:
	await process_frame  # leave the call of the node that is freed
	for n in root.get_children():
		n.free()
	await process_frame


## Starts the game on a device: new nodes, the same disk.
func on(device: String, account := "player") -> void:
	await _off()
	events = []
	if not disks.has(device):
		disks[device] = GFSaveMemoryBackend.new()
	save = GFSave.new()
	save.backend = disks[device]
	save.autosave_enabled = false
	root.add_child(save)
	net = GFSaveCloudMemoryConnector.new()
	net.store = store
	net.account = account
	cloud = GFSaveCloud.new()
	cloud.connector = net
	cloud.auto_sync = false
	cloud.state_path = state + "/%s.json" % device
	cloud.uploaded.connect(func(s): events.append("up " + s))
	cloud.downloaded.connect(func(s): events.append("down " + s))
	cloud.conflict_found.connect(func(s, r): events.append("conflict %s %s" % [s, Reason.keys()[r]]))
	cloud.failed.connect(func(s, st): events.append("failed %s %s" % [s, Status.keys()[st]]))
	root.add_child(cloud)
	await process_frame


## Saves a slot where the only progress is a number.
func play(n: int, slot := &"slot1") -> void:
	save.data.set_object("global", "p", {"n": n})
	save.save_slot(slot)


func stored(slot := &"slot1") -> int:
	var r := save.backend.read(slot)
	return r.data.scopes.global.objects.p.n if r.data.has("scopes") else -1


func in_cloud(slot := "slot1", account := "player") -> int:
	if not store.get(account, {}).has(slot):
		return -1
	return cloud._unpack(store[account][slot].bytes).data.scopes.global.objects.p.n


## Until the connector is in the middle of a call.
func during(what: String) -> void:
	while net.calls.is_empty() or net.calls[-1] != what:
		await process_frame


func wait(seconds: float) -> void:
	await create_timer(seconds).timeout


# --- The usual path ---

func test_continue_on_another_device() -> void:
	await on("pc")
	play(1)
	eq(await cloud.sync(), Status.OK, "uploaded")
	await on("phone")
	await cloud.sync()
	eq([stored(), events], [1, ["down slot1"]], "the phone has it")
	eq(save.load_slot(&"slot1"), OK, "and it loads")
	eq(save.read_slot_meta(&"slot1").slot, &"slot1", "with its meta")
	play(2)
	await cloud.sync()
	await on("pc")
	await cloud.sync()
	eq(stored(), 2, "back on the PC")
	net.calls = []
	await cloud.sync()
	eq(net.calls, PackedStringArray(["list_slots"]), "nothing changed, nothing moved")


func test_same_save_everywhere_is_not_a_conflict() -> void:
	await on("pc")
	play(1)
	await cloud.sync()
	DirAccess.remove_absolute(state + "/pc.json")
	await on("pc")
	await cloud.sync()
	eq([events, cloud.get_conflicts().size()], [[], 0], "the sync state was lost and equal saves are matched")


func test_file_backend() -> void:
	for enc in [GFSaveFileBackend.Encoding.BINARY, GFSaveFileBackend.Encoding.TEXT]:
		store = {}
		for d in ["fa", "fb"]:
			var b := GFSaveFileBackend.new()
			b.directory = state + "/%s%d" % [d, enc]
			b.encoding = enc
			for s in b.list():
				b.remove(s)
			disks[d + str(enc)] = b
		await on("fa" + str(enc))
		save.data.set_object("global", "p", {"n": 7, "at": Vector2(0.1, 1.0 / 3.0), "f": 0.1 + 0.2})
		save.save_slot(&"slot1")
		await cloud.sync()
		await cloud.sync()
		eq(events, ["up slot1"], "one upload")
		await on("fb" + str(enc))
		await cloud.sync()
		await cloud.sync()
		eq([events, stored()], [["down slot1"], 7], "one download")
		eq(save.load_slot(&"slot1"), OK, "it loads")


# --- Never losing progress ---

func _diverge() -> void:
	await on("pc")
	play(1)
	await cloud.sync()
	await on("phone")
	await cloud.sync()
	play(20)
	await cloud.sync()
	await on("pc")
	play(10)
	await cloud.sync()


func test_both_changed() -> void:
	await _diverge()
	eq(events, ["conflict slot1 BOTH_CHANGED"], "conflict")
	eq([stored(), in_cloud()], [10, 20], "nothing was overwritten")
	var c := cloud.get_conflict(&"slot1")
	check(c.local.has("timestamp") and c.cloud.has("timestamp"), "both metas for the choice screen")
	play(11)
	await cloud.sync()
	eq([events.size(), in_cloud()], [1, 20], "reported once and still waiting")
	await cloud.resolve(&"slot1", Keep.LOCAL)
	eq([stored(), in_cloud(), cloud.get_conflicts().size()], [11, 11, 0], "the player kept this device")


func test_keep_cloud() -> void:
	await _diverge()
	await cloud.resolve(&"slot1", Keep.CLOUD)
	eq([stored(), in_cloud()], [20, 20], "the player kept the cloud")
	eq(events[-1], "down slot1", "the game is told to load it")
	play(21)
	await cloud.sync()
	eq(in_cloud(), 21, "and goes on")


func test_cloud_changes_again_before_the_choice() -> void:
	await _diverge()
	var c: Dictionary = store.player.slot1
	c.revision = "changed"
	await cloud.resolve(&"slot1", Keep.LOCAL)
	eq([in_cloud(), cloud.get_conflicts().size()], [20, 1], "asked again instead of overwriting something unseen")


func test_slot_being_played() -> void:
	await on("pc")
	play(1)
	await cloud.sync()
	var pc_save := save
	await on("phone")
	await cloud.sync()
	save.load_slot(&"slot1")
	play(5)
	await cloud.sync()
	await on("pc")
	save.load_slot(&"slot1")
	await cloud.sync()
	eq([events, stored()], [["conflict slot1 IN_USE"], 1], "not replaced under the running game")
	save.new_game()
	await cloud.sync()
	eq(stored(), 5, "replaced once nobody plays it")


func test_other_account() -> void:
	await on("pc", "ana")
	play(1)
	await cloud.sync()
	await on("pc", "luis")
	await cloud.sync()
	eq(events, ["conflict slot1 OTHER_ACCOUNT"], "Ana's save is not given to Luis")
	eq(in_cloud("slot1", "luis"), -1, "nothing uploaded")
	net.account = "ana"
	await cloud.sync()
	eq([cloud.get_conflicts().size(), in_cloud("slot1", "ana")], [0, 1], "fine again as Ana")
	check(not FileAccess.get_file_as_string(cloud.state_path).contains("ana"), "the account is not written in the open")


func test_account_changes_during_a_download() -> void:
	await on("pc", "ana")
	play(1)
	await cloud.sync()
	await on("phone", "ana")
	net.latency = 0.05
	cloud.sync()
	await during("download")
	net.account = "luis"
	await cloud.sync()
	eq(stored(), -1, "Ana's save does not land in Luis's game")


func test_deleted_elsewhere() -> void:
	await on("pc")
	play(1)
	await cloud.sync()
	await on("phone")
	await cloud.sync()
	cloud.delete_slot(&"slot1")
	await cloud.sync()
	eq([stored(), in_cloud()], [-1, -1], "deleted here and in the cloud")
	await on("pc")
	await cloud.sync()
	eq([events, stored()], [["conflict slot1 DELETED_IN_CLOUD"], 1], "the other device asks first")
	await cloud.resolve(&"slot1", Keep.CLOUD)
	eq([stored(), save.has_slot(&"slot1")], [-1, false], "deleted when accepted")


func test_deleted_elsewhere_and_kept() -> void:
	await on("pc")
	play(1)
	await cloud.sync()
	store.player.clear()
	await cloud.sync()
	await cloud.resolve(&"slot1", Keep.LOCAL)
	eq([in_cloud(), stored()], [1, 1], "uploaded again")


func test_delete_offline() -> void:
	await on("pc")
	play(1)
	await cloud.sync()
	net.fail_with = Status.OFFLINE
	cloud.delete_slot(&"slot1")
	await cloud.sync()
	await on("pc")
	await cloud.sync()
	eq([stored(), in_cloud()], [-1, -1], "remembered after a restart, and it does not come back")


func test_delete_offline_but_played_elsewhere() -> void:
	await on("phone")
	play(1)
	await cloud.sync()
	await on("pc")
	await cloud.sync()
	net.fail_with = Status.OFFLINE
	cloud.delete_slot(&"slot1")
	await cloud.sync()
	await on("phone")
	play(9)
	await cloud.sync()
	await on("pc")
	await cloud.sync()
	eq([stored(), in_cloud()], [9, 9], "new progress wins over an old delete")


func test_delete_during_an_upload() -> void:
	await on("pc")
	net.latency = 0.05
	play(1)
	cloud.sync()
	await during("upload")
	cloud.delete_slot(&"slot1")
	await cloud.sync()
	eq([stored(), in_cloud()], [-1, -1], "deleted")


func test_saved_during_an_upload() -> void:
	await on("pc")
	net.latency = 0.05
	play(1)
	cloud.sync()
	await during("upload")
	play(2)
	await cloud.sync()
	eq([in_cloud(), stored(), cloud.get_conflicts().size()], [2, 2, 0], "the newer one arrives too")


func test_saved_during_a_download() -> void:
	await on("pc")
	play(1)
	await cloud.sync()
	await on("phone")
	net.latency = 0.05
	cloud.sync()
	await during("download")
	play(50)
	await cloud.sync()
	eq([stored(), in_cloud(), events], [50, 1, ["conflict slot1 BOTH_CHANGED"]], "the new save is not replaced")


func test_two_devices_upload_at_once() -> void:
	for atomic in [true, false]:
		store = {}
		await on("pc%s" % atomic)
		net.checks_revision = atomic
		net.latency = 0.05
		play(1)
		cloud.sync()
		await during("list_slots")
		var other := GFSaveCloudMemoryConnector.new()
		other.store = store
		await other.upload("slot1", cloud._read_local(&"slot1").bytes, "", {})
		play(2)
		await cloud.sync()
		check(cloud.get_conflicts().size() == 1 and in_cloud() == 1, "the second one asks (checks_revision %s)" % atomic)


# --- When things break ---

func test_offline() -> void:
	await on("pc")
	net.fail_with = Status.OFFLINE
	play(1)
	eq(await cloud.sync(), Status.OFFLINE, "told")
	eq([stored(), cloud.has_pending()], [1, true], "saved here, still pending")
	eq(await cloud.flush(0.5), false, "flush says so")
	net.fail_with = Status.OK
	eq([await cloud.flush(0.5), in_cloud()], [true, 1], "uploaded when it is back")


func test_retries_alone() -> void:
	await on("pc")
	cloud.auto_sync = true
	cloud.upload_delay = 0.05
	cloud.retry_delay = 0.1
	net.fail_with = Status.OFFLINE
	play(1)
	await wait(0.12)
	eq(in_cloud(), -1, "offline")
	net.fail_with = Status.OK
	await wait(0.4)
	eq([in_cloud(), cloud.has_pending()], [1, false], "tried again without being asked")
	net.calls = []
	for n in 10:
		play(n)
		await wait(0.01)
	await wait(0.3)
	eq(in_cloud(), 9, "last save uploaded")
	check(net.calls.count("upload") <= 4, "many saves, few uploads (%d)" % net.calls.count("upload"))


func test_answer_lost() -> void:
	await on("pc")
	net.lose_next_answer = true
	play(1)
	eq(await cloud.sync(), Status.OFFLINE, "it looked offline")
	eq(await cloud.sync(), Status.OK, "next time")
	eq([cloud.get_conflicts().size(), net.calls.count("upload")], [0, 1], "it sees that the upload had worked")


func test_connector_that_never_answers() -> void:
	await on("pc")
	net.latency = 60.0
	cloud.call_timeout = 0.1
	play(1)
	eq(await cloud.sync(), Status.OFFLINE, "gives up")
	net.latency = 0.0
	eq([await cloud.sync(), in_cloud()], [Status.OK, 1], "and is not stuck")


func test_signed_out() -> void:
	await on("pc", "")
	play(1)
	eq(await cloud.sync(), Status.SIGNED_OUT, "told")
	net.account = "player"
	await cloud.sync()
	eq(in_cloud(), 1, "uploaded after signing in")
	cloud.connector = null
	eq(await cloud.sync(), Status.SIGNED_OUT, "no connector")


func test_one_bad_slot_does_not_stop_the_rest() -> void:
	await on("pc")
	net.max_bytes = 900
	save.data.set_object("global", "p", {"n": 1, "big": "x".repeat(2000)})
	save.save_slot(&"a_big")
	play(2, &"b_ok")
	await cloud.sync()
	eq(events, ["failed a_big TOO_BIG", "up b_ok"], "the other slot is synced")


func test_damaged_cloud() -> void:
	await on("pc")
	play(1)
	await cloud.sync()
	await on("phone")
	store.player.slot1.bytes[60] ^= 0xFF
	await cloud.sync()
	eq([events, stored()], [["failed slot1 DAMAGED"], -1], "not written on a new device")
	store.player.slot1.revision = "other"
	await on("pc")
	await cloud.sync()
	eq([events, stored()], [["conflict slot1 CLOUD_DAMAGED"], 1], "nor over a good save")
	await cloud.resolve(&"slot1", Keep.LOCAL)
	eq(in_cloud(), 1, "the good one repairs the cloud")


func test_damaged_local() -> void:
	var b := GFSaveFileBackend.new()
	b.directory = state + "/dmg"
	for s in b.list():
		b.remove(s)
	disks.pc = b
	await on("pc")
	play(1)
	play(2)
	await cloud.sync()
	var f := FileAccess.open(state + "/dmg/slot1.save", FileAccess.WRITE)
	f.store_string("garbage")
	f.close()
	await on("pc")
	await cloud.sync()
	eq([events, in_cloud()], [["conflict slot1 LOCAL_DAMAGED"], 2], "an old backup does not replace the cloud")
	await cloud.resolve(&"slot1", Keep.CLOUD)
	eq(stored(), 2, "recovered from the cloud")


func test_newer_game_version() -> void:
	await on("pc")
	save.save_version = 3
	play(1)
	await cloud.sync()
	await on("phone")
	await cloud.sync()
	await cloud.sync()
	eq([events, stored()], [["failed slot1 NEWER_VERSION"], -1], "an old game does not take it")
	play(4)
	await cloud.sync()
	eq(in_cloud(), 1, "nor overwrites it")


func test_hostile_slot_names() -> void:
	await on("pc")
	play(1)
	await cloud.sync()
	store.player["../../evil"] = store.player.slot1
	store.player["con"] = store.player.slot1
	await on("phone")
	await cloud.sync()
	eq(save.backend.list(), [&"slot1"] as Array[StringName], "names from the cloud cannot leave the folder")


func test_excluded_and_choice_inside_the_signal() -> void:
	await _diverge()
	cloud._conflicts.clear()
	cloud.excluded_slots = [&"autosave"]
	cloud.conflict_found.connect(func(s, _r): cloud.resolve(s, Keep.CLOUD))
	save.autosave()
	await cloud.sync()
	eq([stored(), in_cloud("autosave")], [20, -1], "resolved from the signal; the autosave stays here")


func test_game_closes_during_a_sync() -> void:
	await on("pc")
	net.latency = 0.05
	play(1)
	cloud.sync()
	await during("upload")
	await on("pc")
	await wait(0.1)
	await cloud.sync()
	eq([in_cloud(), cloud.get_conflicts().size()], [1, 0], "the next start finds it uploaded")


func test_app_goes_to_the_background() -> void:
	await on("pc")
	cloud.auto_sync = true
	cloud.upload_delay = 60.0
	play(1)
	cloud.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	await process_frame
	eq(in_cloud(), 1, "uploaded at once, without waiting for the delay")
	store.player.slot1.revision = "elsewhere"
	net.calls = []
	cloud.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	eq(net.calls[0], "list_slots", "and compared when it comes back")


func test_ensure_as_in_the_docs() -> void:
	await on("pc")
	play(3)
	cloud.free()
	cloud = GFSaveCloud.ensure(root)
	cloud.state_path = state + "/docs.json"
	cloud.connector = net
	eq([await cloud.sync(), in_cloud()], [Status.OK, 3], "sync() right after ensure()")


func test_bad_connector() -> void:
	await on("pc")
	cloud.connector = GFSaveCloudConnector.new()
	eq(await cloud.sync(), Status.SIGNED_OUT, "an empty connector does nothing")
