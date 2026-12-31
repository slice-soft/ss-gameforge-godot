# Save Cloud

`ss-gameforge-save-cloud` keeps the slots of [Save](save.md) in sync with a cloud service, so a
player can continue on another device.

- **The game does not wait.** `save_slot()` works as always: it writes on the device, at once.
  The upload happens later, in the background.
- **It works offline.** What could not be uploaded is uploaded when the connection returns, or the
  next time the game starts.
- **It never picks a winner.** When two devices hold different progress, nothing is overwritten and
  the player decides.

> There are no connectors for real services yet, only a pretend one to build and test your game.
> The connector API may still change with the first real one.

## How it fits together

```
your game → GFSave → the device, always first
               ↓
          GFSaveCloud → connector → a service
```

`GFSaveCloud` decides what to upload and download. A **connector** only moves bytes to one service,
so changing the service does not change your game.

Both devices must use the same service and the same account: a connector does not join accounts of
different stores.

## Setup

```gdscript
func _ready() -> void:
	var cloud := GFSaveCloud.ensure(get_tree().root)
	cloud.connector = GFSaveCloudMemoryConnector.new()  # a pretend cloud
	cloud.conflict_found.connect(_on_conflict)
	cloud.downloaded.connect(_on_downloaded)
	await cloud.sync()  # when the game starts, after signing in
```

After that, slots are uploaded alone a few seconds after each save.

## When two saves differ

```gdscript
func _on_conflict(slot: StringName, reason: GFSaveCloud.Reason) -> void:
	var c := GFSaveCloud.i.get_conflict(slot)
	# c.local and c.cloud are the metas of both saves: timestamp, place, percent...
	var keep: GFSaveCloud.Keep = await my_dialog.ask(c.local, c.cloud)
	GFSaveCloud.i.resolve(slot, keep)  # GFSaveCloud.Keep.LOCAL or CLOUD

func _on_downloaded(slot: StringName) -> void:
	if slot == GFSave.i.current_slot:
		GFSave.i.load_slot(slot)
```

The save that is not chosen is replaced. Until the player answers, the slot keeps working on the
device and is not uploaded.

| Reason | What happened |
|---|---|
| `BOTH_CHANGED` | It was played on two devices without syncing in between. |
| `IN_USE` | The cloud has newer progress, but the slot is being played right now. |
| `DELETED_IN_CLOUD` | Another device deleted it. `Keep.CLOUD` deletes it here too. |
| `LOCAL_DAMAGED` | The save of this device was damaged and its older backup is in use. |
| `CLOUD_DAMAGED` | What the cloud holds cannot be read. `Keep.LOCAL` repairs it. |
| `OTHER_ACCOUNT` | The save of this device belongs to another account. |

## Reference

| Member | What it does |
|---|---|
| `connector` | The service. Null: nothing is synced. |
| `sync()` | Compares every slot. Returns a `Status`; use `await`. |
| `flush(timeout)` | Uploads what is pending. Use `await` before quitting. |
| `has_pending()` | True while something waits to be uploaded. |
| `get_conflicts()` / `get_conflict(slot)` / `resolve(slot, keep)` | See above. |
| `delete_slot(slot)` | Deletes here and in the cloud. A slot deleted only with `GFSave.delete_slot()` comes back from the cloud. |
| `auto_sync`, `upload_delay`, `call_timeout`, `retry_delay`, `retry_max` | When it works on its own. |
| `excluded_slots` | Slots that stay on this device. |

Signals: `sync_started`, `sync_finished(status)`, `uploaded(slot)`, `downloaded(slot)`,
`conflict_found(slot, reason)` and `failed(slot, status)`, for a slot that is `TOO_BIG`, `DAMAGED`, or
saved by a `NEWER_VERSION` of the game (a higher `save_version`).

### Quitting

What is not uploaded when the game closes waits for the next start on that device. To give it a chance:

```gdscript
func quit_game() -> void:
	GFSave.i.save_slot(&"slot1")
	await GFSaveCloud.i.flush(3.0)
	get_tree().quit()
```

On phones it starts uploading when the app goes to the background, but the system may stop it first.

## Write a connector

Extend `GFSaveCloudConnector`. Every method but the first three can use `await`:

| Method | Returns |
|---|---|
| `get_id()` | A fixed name: `"my-server"`. |
| `get_account()` | An id of the player that never changes, or `""` when signed out. |
| `get_capabilities()` | `max_bytes` (0: no limit) and `checks_revision`. |
| `list_slots()` | `{"status", "slots": {slot: revision}}` |
| `download(slot)` | `{"status", "bytes", "revision"}` |
| `upload(slot, bytes, expected_revision, meta)` | `{"status", "revision"}`, or `CHANGED` when the slot is at another revision. |
| `remove(slot, expected_revision)` | `{"status"}` |

A **revision** is any text that changes on every upload. If the service can compare it and write in
one step, set `checks_revision` to true: that is what makes two devices uploading at the same moment
safe. Otherwise the revision is asked right before each upload, and a short risk remains.

Return `OFFLINE` when the service cannot be reached, so that it is tried again.

What is uploaded has a checksum, and reading it never creates Objects. It is not encrypted by the
addon, and a player can edit their own saves.
