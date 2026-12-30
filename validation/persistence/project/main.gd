extends Node
## Runs one phase of the persistence validation and quits. run.py starts the
## exported game once per phase, so every "reload" is a new process.
##
##     game --headless -- --phase=<first|second|cases|kill> --out=<file> [--ack=<file>]
##
## Results go to --out, one per line: "PASS name", "FAIL name", "INFO name value".

const SAVES := "user://saves"
const SETTINGS := "user://settings.cfg"
## Big enough for a kill to land in the middle of writing the file itself.
const BLOB_SIZE := 8 * 1024 * 1024

const SaveStatus := GFSaveBackend.LoadStatus
const SettingsStatus := GFSettingsFile.LoadStatus

var _args: Dictionary[String, String] = {}
var _out: FileAccess
var _save: GFSave
var _settings: GFSettings
var _hero: Node


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		var parts := arg.trim_prefix("--").split("=", true, 1)
		_args[parts[0]] = parts[1] if parts.size() > 1 else ""
	_out = FileAccess.open(_args.get("out", "user://report.txt"), FileAccess.WRITE)
	var phase: String = _args.get("phase", "")
	if phase == "first":
		_wipe()
	if phase == "kill":
		_kill_loop()
		return
	_start_addons()
	await get_tree().process_frame
	await get_tree().process_frame
	match phase:
		"first":
			_first_run()
		"second":
			_second_run()
		"cases":
			_save_cases()
			_settings_cases()
		_:
			_check("known phase", false)
	_info("done", phase)
	get_tree().quit()


# --- Phases ---

## A player opens the game for the first time, plays and quits.
func _first_run() -> void:
	_info("os", "%s %s" % [OS.get_name(), OS.get_version()])
	_info("arch", Engine.get_architecture_name())
	_info("engine", Engine.get_version_info().string)
	_info("build", "export (%s)" % ("debug" if OS.is_debug_build() else "release") if OS.has_feature("template") else "editor")
	_check("first run: no settings file", _settings.last_load_status == SettingsStatus.NO_FILE)
	_check("first run: settings use defaults", _settings.get_value(&"audio/master") == 1.0)
	_check("first run: empty slot", _save.load_slot(&"slot1") == ERR_FILE_NOT_FOUND)
	_set_hero(Vector2(1.5, -2), Color(0.25, 0.5, 0.75), ["key", "ñandú 🗝"])
	_check("first run: slot saved", _save.save_slot(&"slot1") == OK)
	_check("first run: setting accepted", _settings.set_value(&"audio/master", 0.25))
	# Both of these are pending when the game quits.
	_hero.items.append("late")
	_save.request_autosave()
	_check("first run: autosave pending on quit", _save.autosave_pending)


## The same player comes back.
func _second_run() -> void:
	_check("restart: settings loaded", _settings.last_load_status == SettingsStatus.LOADED)
	_check("restart: pending setting was written on quit", _settings.get_value(&"audio/master") == 0.25)
	_check("restart: slot loads", _save.load_slot(&"slot1") == OK)
	_check("restart: values and types kept", _hero.pos == Vector2(1.5, -2) and _hero.tint == Color(0.25, 0.5, 0.75)
		and _hero.items == ["key", "ñandú 🗝"])
	_check("restart: pending autosave was written on quit", _save.load_slot(&"autosave") == OK and _hero.items.has("late"))
	_check("restart: slots listed", _save.list_slots().size() == 2)
	_check("restart: slot meta readable", _save.read_slot_meta(&"slot1").get("slot") == &"slot1")
	_set_hero(Vector2(9, 9), Color.RED, [])
	_check("restart: existing slot replaced", _save.save_slot(&"slot1") == OK)
	_set_hero(Vector2.ZERO, Color.WHITE, ["x"])
	_check("restart: replaced slot has the new data", _save.load_slot(&"slot1") == OK and _hero.pos == Vector2(9, 9))
	_check("restart: no temporary files left", not FileAccess.file_exists(SAVES + "/slot1.save.tmp"))


func _save_cases() -> void:
	for encoding: int in [GFSaveFileBackend.Encoding.BINARY, GFSaveFileBackend.Encoding.TEXT]:
		var label := "save (%s): " % ("binary" if encoding == GFSaveFileBackend.Encoding.BINARY else "text")
		var backend := GFSaveFileBackend.new()
		backend.directory = "user://cases"
		backend.encoding = encoding as GFSaveFileBackend.Encoding
		var file := "user://cases/s.save"

		_two_versions(backend)
		_write_text(file, "garbage{{")
		var r := backend.read(&"s")
		_check(label + "garbage recovers the backup", r.status == SaveStatus.RECOVERED_FROM_BACKUP and r.data.v == 1)
		_check(label + "garbage is kept as .corrupt", FileAccess.file_exists(file + ".corrupt"))
		_check(label + "saving works after recovery", backend.write(&"s", {"v": 3}, {}) == OK and backend.read(&"s").data.v == 3)

		_two_versions(backend)
		var bytes := FileAccess.get_file_as_bytes(file)
		_write_bytes(file, bytes.slice(0, bytes.size() / 2))
		r = backend.read(&"s")
		_check(label + "truncated file recovers the backup", r.status == SaveStatus.RECOVERED_FROM_BACKUP and r.data.v == 1)

		_two_versions(backend)
		_write_bytes(file, PackedByteArray())
		_check(label + "empty file recovers the backup", backend.read(&"s").status == SaveStatus.RECOVERED_FROM_BACKUP)

		_two_versions(backend)
		DirAccess.remove_absolute(file)
		_check(label + "missing file recovers the backup", backend.read(&"s").status == SaveStatus.RECOVERED_FROM_BACKUP)

		_two_versions(backend)
		_write_text(file, "garbage{{")
		_write_text(file + ".bak", "garbage{{")
		_check(label + "both files damaged is reported", backend.read(&"s").status == SaveStatus.CORRUPT)

		# What a write leaves behind when it is interrupted at each of its steps.
		_two_versions(backend)
		bytes = FileAccess.get_file_as_bytes(file)
		_write_bytes(file + ".tmp", bytes.slice(0, bytes.size() / 2))
		r = backend.read(&"s")
		_check(label + "interrupted while writing keeps the last save", r.status == SaveStatus.OK and r.data.v == 2)
		_write_bytes(file + ".bak", bytes.slice(0, bytes.size() / 2))
		r = backend.read(&"s")
		_check(label + "interrupted during the backup keeps the last save", r.status == SaveStatus.OK and r.data.v == 2)
		_two_versions(backend)
		DirAccess.rename_absolute(file, file + ".tmp")
		r = backend.read(&"s")
		_check(label + "interrupted between removing and renaming recovers the backup",
			r.status == SaveStatus.RECOVERED_FROM_BACKUP and r.data.v == 1)
		_check(label + "saving works after an interrupted write", backend.write(&"s", {"v": 3}, {}) == OK and backend.read(&"s").data.v == 3)

		# A directory in the place of the temporary file makes the write fail everywhere.
		_two_versions(backend)
		DirAccess.make_dir_absolute(file + ".tmp")
		_check(label + "failed write returns an error", backend.write(&"s", {"v": 3}, {}) != OK)
		DirAccess.remove_absolute(file + ".tmp")
		r = backend.read(&"s")
		_check(label + "failed write keeps the last save", r.status == SaveStatus.OK and r.data.v == 2)

		# Windows may refuse to replace a file that something else has open.
		_two_versions(backend)
		var held := FileAccess.open(file, FileAccess.READ)
		var err := backend.write(&"s", {"v": 3}, {})
		held.close()
		r = backend.read(&"s")
		_info(label + "write while the file is open", error_string(err))
		_check(label + "nothing lost when the file was open", r.data.get("v") == (3 if err == OK else 2))

	var binary := GFSaveFileBackend.new()
	binary.directory = "user://cases"
	_two_versions(binary)
	var damaged := FileAccess.get_file_as_bytes("user://cases/s.save")
	damaged[12] ^= 0x01
	_write_bytes("user://cases/s.save", damaged)
	_check("save (binary): one changed bit is detected", binary.read(&"s").status == SaveStatus.RECOVERED_FROM_BACKUP)

	for slot: StringName in [&"../out", &"Slot", &"con", &""]:
		_check("save: slot id '%s' refused" % slot, _save.save_slot(slot) == ERR_INVALID_PARAMETER)

	_save.save_slot(&"old")
	_save.save_version = 2
	var calls := [0]
	_save.add_migration(1, func(_raw: Dictionary) -> void: calls[0] += 1)
	_check("save: older version is migrated once", _save.load_slot(&"old") == OK and calls[0] == 1)
	_save.save_slot(&"new")
	_save.save_version = 1
	_check("save: newer version is refused", _save.load_slot(&"new") == ERR_FILE_UNRECOGNIZED)
	_save.save_version = 2
	_check("save: refused file is still there", _save.load_slot(&"new") == OK)


func _settings_cases() -> void:
	_settings_versions(0.5, 0.75)
	_write_text(SETTINGS, "[audio]\nmaster=0.1\n[[[garbage")
	_check("settings: damaged file recovers the backup",
		_settings.load_settings() == SettingsStatus.RESTORED_FROM_BACKUP and _settings.get_value(&"audio/master") == 0.5)
	_check("settings: damaged file is kept as .corrupt", FileAccess.file_exists(SETTINGS + ".corrupt"))

	_settings_versions(0.5, 0.75)
	_write_text(SETTINGS, "")
	_check("settings: empty file recovers the backup", _settings.load_settings() == SettingsStatus.RESTORED_FROM_BACKUP)

	_settings_versions(0.5, 0.75)
	_write_text(SETTINGS + ".tmp", "[audio]\nmas")
	_check("settings: interrupted while writing keeps the last file",
		_settings.load_settings() == SettingsStatus.LOADED and _settings.get_value(&"audio/master") == 0.75)
	DirAccess.rename_absolute(SETTINGS, SETTINGS + ".tmp")
	_check("settings: interrupted between removing and renaming recovers the backup",
		_settings.load_settings() == SettingsStatus.RESTORED_FROM_BACKUP and _settings.get_value(&"audio/master") == 0.5)

	_write_text(SETTINGS, "[[[")
	_write_text(SETTINGS + ".bak", "[[[")
	_check("settings: both files damaged uses defaults",
		_settings.load_settings() == SettingsStatus.CORRUPT_USING_DEFAULTS and _settings.get_value(&"audio/master") == 1.0)

	_write_text(SETTINGS, "[meta]\nschema_version=2\n[audio]\nmaster=\"loud\"\n")
	_check("settings: invalid value uses the default",
		_settings.load_settings() == SettingsStatus.LOADED and _settings.get_value(&"audio/master") == 1.0)

	_write_text(SETTINGS, "[meta]\nschema_version=1\n[sound]\nvolume=40\n")
	_check("settings: older version is migrated",
		_settings.load_settings() == SettingsStatus.LOADED and is_equal_approx(_settings.get_value(&"audio/master"), 0.4))

	_write_text(SETTINGS, "[meta]\nschema_version=9\n[audio]\nmaster=0.3\n")
	_check("settings: newer version is detected", _settings.load_settings() == SettingsStatus.NEWER_VERSION)
	_check("settings: newer file is copied before replacing it",
		_settings.save_now() == OK and FileAccess.file_exists(SETTINGS + ".v9"))

	_settings_versions(0.5, 0.75)
	DirAccess.make_dir_absolute(SETTINGS + ".tmp")
	_settings.set_value(&"audio/master", 0.1)
	_check("settings: failed write returns an error", _settings.save_now() != OK)
	DirAccess.remove_absolute(SETTINGS + ".tmp")
	_check("settings: failed write keeps the last file",
		_settings.load_settings() == SettingsStatus.LOADED and _settings.get_value(&"audio/master") == 0.75)

	_settings_versions(0.5, 0.75)
	var held := FileAccess.open(SETTINGS, FileAccess.READ)
	_settings.set_value(&"audio/master", 0.1)
	var err := _settings.save_now()
	held.close()
	_settings.load_settings()
	_info("settings: write while the file is open", error_string(err))
	_check("settings: nothing lost when the file was open", _settings.get_value(&"audio/master") == (0.1 if err == OK else 0.75))


## Checks what the previous kill left behind, then writes without stopping until
## run.py kills the process. Every finished write is recorded in --ack, so the
## next process knows the oldest save the player may find.
func _kill_loop() -> void:
	var backend := GFSaveFileBackend.new()
	backend.directory = "user://kill"
	var path := "user://kill_settings.cfg"
	var saved := 0
	var configured := 0
	if FileAccess.file_exists(_args.ack):
		for line in FileAccess.get_file_as_string(_args.ack).split("\n", false):
			# A line cut by the kill has no end mark.
			if line.ends_with(";"):
				saved = maxi(saved, int(line.get_slice(" ", 1))) if line.begins_with("save") else saved
				configured = maxi(configured, int(line.get_slice(" ", 1))) if line.begins_with("settings") else configured
	else:
		_wipe()
	var next := maxi(saved, configured) + 1
	if saved > 0:
		var r := backend.read(&"s")
		var n: int = r.data.get("n", -1)
		_info("write in progress", "yes" if FileAccess.file_exists("user://kill/s.save.tmp") or FileAccess.file_exists(path + ".tmp")
			or FileAccess.file_exists("user://kill/s.meta.tmp") else "no")
		_info("save status", SaveStatus.keys()[r.status])
		_check("kill: save readable", r.status in [SaveStatus.OK, SaveStatus.RECOVERED_FROM_BACKUP])
		_check("kill: no finished save lost", n >= saved)
		_check("kill: save is whole", r.data.get("blob") == _blob(n))
		_info("save meta", "readable" if backend.read_meta(&"s").has("n") else "missing")
		next = maxi(next, n + 1)
	if configured > 0:
		var r := GFSettingsFile.read(path)
		var cf: ConfigFile = r.config if r.config != null else ConfigFile.new()
		var n: int = cf.get_value("a", "n", -1)
		_info("settings status", SettingsStatus.keys()[r.status])
		_check("kill: settings readable", r.status in [SettingsStatus.LOADED, SettingsStatus.RESTORED_FROM_BACKUP])
		_check("kill: no finished settings lost", n >= configured)
		_check("kill: settings are whole", cf.get_value("z", "n", -2) == n)
		next = maxi(next, n + 1)
	_info("done", "kill")
	var ack := FileAccess.open(_args.ack, FileAccess.WRITE)
	ack.store_string("save %d ;\nsettings %d ;\n" % [saved, configured])
	ack.flush()
	while true:
		if backend.write(&"s", {"n": next, "blob": _blob(next)}, {"n": next}) == OK:
			ack.store_string("save %d ;\n" % next)
			ack.flush()
		var cf := ConfigFile.new()
		cf.set_value("a", "n", next)
		cf.set_value("m", "filler", "x".repeat(1024 * 1024))
		cf.set_value("z", "n", next)
		if GFSettingsFile.write(cf, path) == OK:
			ack.store_string("settings %d ;\n" % next)
			ack.flush()
		next += 1


# --- Setup ---

func _start_addons() -> void:
	var volume := GFSettingDef.new()
	volume.key = &"audio/master"
	volume.type = TYPE_FLOAT
	volume.default_value = 1.0
	volume.min_value = 0.0
	volume.max_value = 1.0
	var schema := GFSettingsSchema.new()
	schema.schema_version = 2
	schema.settings.append(volume)
	_settings = GFSettings.ensure(get_tree().root)
	_settings.schema = schema
	_settings.autosave_delay = 60.0  # only an explicit save or quitting writes
	_settings.add_migration(1, func(cf: ConfigFile) -> void:
		cf.set_value("audio", "master", float(cf.get_value("sound", "volume", 100)) / 100.0)
		cf.erase_section("sound"))
	_save = GFSave.ensure(get_tree().root)
	_save.autosave_delay = 60.0
	_hero = preload("res://hero.gd").new()
	_hero.name = "Hero"
	var saveable := GFSaveable.new()
	saveable.save_id = &"hero"
	saveable.scope = GFSaveable.Scope.GLOBAL
	saveable.properties = [&"pos", &"tint", &"items"]
	_hero.add_child(saveable)
	add_child(_hero)


func _set_hero(pos: Vector2, tint: Color, items: Array[String]) -> void:
	_hero.pos = pos
	_hero.tint = tint
	_hero.items = items


func _two_versions(backend: GFSaveFileBackend) -> void:
	backend.remove(&"s")
	# Bigger than the checksum, so half a file is half the data.
	backend.write(&"s", {"v": 1, "text": "a".repeat(1000)}, {})
	backend.write(&"s", {"v": 2, "text": "b".repeat(1000)}, {})


func _settings_versions(first: float, second: float) -> void:
	GFSettingsFile.delete(SETTINGS)
	for value: float in [first, second]:
		_settings.set_value(&"audio/master", value)
		_settings.save_now()


# --- Files and results ---

func _wipe() -> void:
	for dir: String in ["user://saves", "user://cases", "user://kill"]:
		if DirAccess.dir_exists_absolute(dir):
			for file in DirAccess.get_files_at(dir):
				DirAccess.remove_absolute(dir.path_join(file))
	for file in DirAccess.get_files_at("user://"):
		if file.contains("settings.cfg"):
			DirAccess.remove_absolute("user://" + file)


func _blob(n: int) -> PackedByteArray:
	var part := ("%08d" % n).sha256_buffer()
	while part.size() < BLOB_SIZE:
		part.append_array(part)
	return part


func _write_text(path: String, text: String) -> void:
	_write_bytes(path, text.to_utf8_buffer())


func _write_bytes(path: String, bytes: PackedByteArray) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_buffer(bytes)
	file.close()


func _check(what: String, ok: bool) -> void:
	_line(("PASS " if ok else "FAIL ") + what)


func _info(what: String, value: String) -> void:
	_line("INFO %s\t%s" % [what, value])


func _line(text: String) -> void:
	print(text)
	_out.store_line(text)
	_out.flush()
