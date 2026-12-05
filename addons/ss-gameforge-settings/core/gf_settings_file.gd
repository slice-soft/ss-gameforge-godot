## Safe reading and writing of a settings ConfigFile.
##
## A write goes to <path>.tmp first and replaces the file only once it is fully
## written; the previous file is kept as <path>.bak. A file that cannot be
## parsed is moved to <path>.corrupt and <path>.bak is tried. A file is used
## whole or not at all.
class_name GFSettingsFile
extends RefCounted

enum LoadStatus {
	LOADED,                  ## The file was read.
	NO_FILE,                 ## No file yet: defaults.
	RESTORED_FROM_BACKUP,    ## The file was missing or unreadable; <path>.bak was read.
	CORRUPT_USING_DEFAULTS,  ## The file was unreadable and there was no usable backup.
	NEWER_VERSION,           ## The file came from a newer schema; read best-effort (set by GFSettings).
}


## Writes cf to path safely. Returns OK or the error that stopped the write;
## on error the existing file is left as it was.
static func write(cf: ConfigFile, path: String) -> Error:
	var tmp := path + ".tmp"
	var err := cf.save(tmp)
	if err != OK:
		if FileAccess.file_exists(tmp):
			DirAccess.remove_absolute(tmp)
		push_error("[GFSettings] Could not write %s (%s)" % [tmp, error_string(err)])
		return err
	var backed_up := false
	if FileAccess.file_exists(path):
		var bak_err := DirAccess.copy_absolute(path, path + ".bak")
		backed_up = bak_err == OK
		if not backed_up:
			push_warning("[GFSettings] Could not back up %s (%s)" % [path, error_string(bak_err)])
	else:
		backed_up = true  # nothing to lose
	err = DirAccess.rename_absolute(tmp, path)
	if err != OK and backed_up and FileAccess.file_exists(path):
		# Some platforms refuse to rename over an existing file. The old content
		# is safe in .bak, so remove it and try once more.
		DirAccess.remove_absolute(path)
		err = DirAccess.rename_absolute(tmp, path)
	if err != OK:
		push_error("[GFSettings] Could not replace %s (%s)" % [path, error_string(err)])
	return err


## Reads path. Returns {"status": LoadStatus, "config": ConfigFile or null}.
static func read(path: String) -> Dictionary:
	var main_exists := FileAccess.file_exists(path)
	if main_exists:
		var cf := _load(path)
		if cf != null:
			return {"status": LoadStatus.LOADED, "config": cf}
		var corrupt := path + ".corrupt"
		if FileAccess.file_exists(corrupt):
			DirAccess.remove_absolute(corrupt)
		DirAccess.rename_absolute(path, corrupt)
		push_error("[GFSettings] Unreadable settings file, moved to %s" % corrupt)
	var bak := path + ".bak"
	if FileAccess.file_exists(bak):
		var cf := _load(bak)
		if cf != null:
			push_warning("[GFSettings] Settings restored from backup: %s" % bak)
			return {"status": LoadStatus.RESTORED_FROM_BACKUP, "config": cf}
	if main_exists:
		return {"status": LoadStatus.CORRUPT_USING_DEFAULTS, "config": null}
	return {"status": LoadStatus.NO_FILE, "config": null}


## Copies path to <path>.v<version>, unless that copy already exists.
static func preserve_copy(path: String, version: int) -> Error:
	var dest := "%s.v%d" % [path, version]
	if FileAccess.file_exists(dest) or not FileAccess.file_exists(path):
		return OK
	return DirAccess.copy_absolute(path, dest)


## Removes path and its .tmp, .bak and .corrupt siblings. .v<N> copies stay.
static func delete(path: String) -> void:
	for p in [path, path + ".tmp", path + ".bak", path + ".corrupt"]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(p)


static func _load(path: String) -> ConfigFile:
	var cf := ConfigFile.new()
	return cf if cf.load(path) == OK else null
