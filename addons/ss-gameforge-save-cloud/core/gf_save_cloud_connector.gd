## A cloud service that stores save slots. Extend it once per service (a
## platform API, your own server) and assign it to GFSaveCloud.connector.
##
## A connector only moves bytes: what to upload, when, and what to do with two
## different saves is decided by GFSaveCloud. Every method but the first three
## may use await. A call that takes longer than GFSaveCloud.call_timeout counts
## as OFFLINE, and what it returns later is ignored.
class_name GFSaveCloudConnector
extends RefCounted

enum Status {
	OK,             ## It worked.
	OFFLINE,        ## The service could not be reached. Tried again later.
	SIGNED_OUT,     ## There is no player signed in. Call GFSaveCloud.sync() after signing in.
	CHANGED,        ## The slot is not at the expected revision; nothing was done.
	MISSING,        ## The slot is not in the cloud.
	TOO_BIG,        ## The save does not fit. Not tried again until it changes.
	FAILED,         ## Anything else. Tried again later.
	DAMAGED,        ## Used by GFSaveCloud: what the cloud holds is not a valid save.
	NEWER_VERSION,  ## Used by GFSaveCloud: the cloud save needs a newer version of the game.
}


## A fixed name for the service ("epic", "my-server").
func get_id() -> String:
	return ""


## An id of the signed-in player that never changes, or "" when signed out.
func get_account() -> String:
	return ""


## What the service can do:
## "max_bytes": the largest save it accepts, 0 for no limit.
## "checks_revision": true when upload() and remove() compare the revision and
## write in one step. When false, GFSaveCloud asks for the revision right before
## each upload, which leaves a short moment where another device can write.
func get_capabilities() -> Dictionary:
	return {"max_bytes": 0, "checks_revision": false}


## Returns {"status": Status, "slots": {slot: revision}}. A revision is any
## non-empty String that changes on every upload.
func list_slots() -> Dictionary:
	return {"status": Status.FAILED}


## Returns {"status": Status, "bytes": PackedByteArray, "revision": String}.
func download(_slot: String) -> Dictionary:
	return {"status": Status.FAILED}


## Stores bytes when the slot is still at expected_revision ("" when it must not
## exist); otherwise returns CHANGED. meta is the slot's meta, for services that
## show a description. Returns {"status": Status, "revision": String}.
func upload(_slot: String, _bytes: PackedByteArray, _expected_revision: String, _meta: Dictionary) -> Dictionary:
	return {"status": Status.FAILED}


## Deletes the slot when it is still at expected_revision. Returns {"status": Status}.
func remove(_slot: String, _expected_revision: String) -> Dictionary:
	return {"status": Status.FAILED}
