## Stores each slot as two files in directory: <slot>.save (the save) and
## <slot>.meta (always readable JSON, for slot screens).
##
## A write goes to <file>.tmp first and replaces the file only once it is fully
## written; the previous save is kept as <slot>.save.bak. An unreadable save is
## moved to <slot>.save.corrupt and the backup is tried. Files are never decoded
## into Objects, so a shared or edited save cannot run code.
class_name GFSaveFileBackend
extends GFSaveBackend

enum Encoding {
	BINARY,  ## Compact; var_to_bytes without objects.
	TEXT,    ## Readable JSON (JSON.from_native) that keeps Vector2, Color and other types.
}

## Folder of the save files.
var directory: String = "user://saves"
## How <slot>.save is written. Reading detects either.
var encoding: Encoding = Encoding.BINARY


func write(slot: StringName, data: Dictionary, meta: Dictionary) -> Error:
	var err := DirAccess.make_dir_recursive_absolute(directory)
	if err != OK and not DirAccess.dir_exists_absolute(directory):
		push_error("[GFSave] Could not create %s (%s)" % [directory, error_string(err)])
		return err
	var clean := _sanitized(data, "slot " + slot)
	var path := _save_path(slot)
	err = _safe_write(path, _encode(clean, encoding), true)
	if err != OK:
		return err
	return _safe_write(_meta_path(slot), _encode(_sanitized(meta, "meta of " + slot), Encoding.TEXT), false)


func read(slot: StringName) -> Dictionary:
	var path := _save_path(slot)
	var main_exists := FileAccess.file_exists(path)
	if main_exists:
		var d: Variant = _decode_file(path)
		if d is Dictionary:
			return {"status": LoadStatus.OK, "data": d}
		var corrupt := path + ".corrupt"
		if FileAccess.file_exists(corrupt):
			DirAccess.remove_absolute(corrupt)
		DirAccess.rename_absolute(path, corrupt)
		push_error("[GFSave] Unreadable save, moved to %s" % corrupt)
	var bak := path + ".bak"
	if FileAccess.file_exists(bak):
		var d: Variant = _decode_file(bak)
		if d is Dictionary:
			push_warning("[GFSave] Save restored from backup: %s" % bak)
			return {"status": LoadStatus.RECOVERED_FROM_BACKUP, "data": d}
	if main_exists or FileAccess.file_exists(bak):
		return {"status": LoadStatus.CORRUPT, "data": {}}
	return {"status": LoadStatus.MISSING, "data": {}}


func read_meta(slot: StringName) -> Dictionary:
	var p := _meta_path(slot)
	if not FileAccess.file_exists(p):
		return {}
	var d: Variant = _decode_file(p)
	return d if d is Dictionary else {}


func exists(slot: StringName) -> bool:
	var p := _save_path(slot)
	return FileAccess.file_exists(p) or FileAccess.file_exists(p + ".bak")


func remove(slot: StringName) -> void:
	var p := _save_path(slot)
	var m := _meta_path(slot)
	for f in [p, p + ".tmp", p + ".bak", p + ".corrupt", m, m + ".tmp"]:
		if FileAccess.file_exists(f):
			DirAccess.remove_absolute(f)


func list() -> Array[StringName]:
	var out: Array[StringName] = []
	if not DirAccess.dir_exists_absolute(directory):
		return out
	for f in DirAccess.get_files_at(directory):
		var slot := ""
		if f.ends_with(".save"):
			slot = f.trim_suffix(".save")
		elif f.ends_with(".save.bak"):
			slot = f.trim_suffix(".save.bak")
		if slot != "" and not out.has(StringName(slot)):
			out.append(StringName(slot))
	out.sort()
	return out


func _save_path(slot: StringName) -> String:
	return directory.path_join(String(slot) + ".save")


func _meta_path(slot: StringName) -> String:
	return directory.path_join(String(slot) + ".meta")


# TEXT files start with "{" (JSON); anything else is read as binary.
func _encode(d: Dictionary, enc: Encoding) -> PackedByteArray:
	if enc == Encoding.TEXT:
		return JSON.stringify(JSON.from_native(d, false), "\t").to_utf8_buffer()
	return var_to_bytes(d)


func _decode_file(path: String) -> Variant:
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.is_empty():
		return null
	# Text saves may start with a UTF-8 BOM or whitespace (edited by hand).
	var start := 0
	if bytes.size() >= 3 and bytes[0] == 0xEF and bytes[1] == 0xBB and bytes[2] == 0xBF:
		start = 3
	while start < bytes.size() and bytes[start] in [0x20, 0x09, 0x0A, 0x0D]:
		start += 1
	if start < bytes.size() and bytes[start] == 0x7B:  # "{"
		var parsed: Variant = JSON.parse_string(bytes.slice(start).get_string_from_utf8())
		if parsed == null:
			return null
		return JSON.to_native(parsed, false)
	return bytes_to_var(bytes)


func _safe_write(path: String, bytes: PackedByteArray, keep_backup: bool) -> Error:
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		var open_err := FileAccess.get_open_error()
		push_error("[GFSave] Could not write %s (%s)" % [tmp, error_string(open_err)])
		return open_err
	f.store_buffer(bytes)
	var err := f.get_error()
	f.close()
	if err != OK:
		DirAccess.remove_absolute(tmp)
		push_error("[GFSave] Could not write %s (%s)" % [tmp, error_string(err)])
		return err
	var backed_up := true
	if keep_backup and FileAccess.file_exists(path):
		if not (_decode_file(path) is Dictionary):
			backed_up = false  # never copy an unreadable file over a good backup
		else:
			backed_up = DirAccess.copy_absolute(path, path + ".bak") == OK
	err = DirAccess.rename_absolute(tmp, path)
	if err != OK and (backed_up or not keep_backup) and FileAccess.file_exists(path):
		# Some platforms refuse to rename over an existing file.
		DirAccess.remove_absolute(path)
		err = DirAccess.rename_absolute(tmp, path)
	if err != OK:
		push_error("[GFSave] Could not replace %s (%s)" % [path, error_string(err)])
	return err
