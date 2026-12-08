## The game's settings: loads them on ready, applies them, and saves changes
## safely after a short delay. One instance, reached with GFSettings.i.
##
## Place it in a scene with a GFSettingsSchema, or create it in code:
##     var settings := GFSettings.ensure(get_tree().root)
##     settings.schema = preload("res://settings_schema.tres")
## Values in a preview (begin_preview) are never written to disk.
class_name GFSettings
extends SingletonNode

const LoadStatus := GFSettingsFile.LoadStatus

static var i: GFSettings:
	get:
		return SingletonNode.get_instance_for(GFSettings) as GFSettings


## Returns the instance, creating it under root when there is none. A created
## instance enters the tree at the end of the frame; set schema before then.
static func ensure(root: Node) -> GFSettings:
	return SingletonNode.ensure_for(GFSettings, root, "GFSettings") as GFSettings


## Emitted when a value changes (after the appliers ran).
signal changed(key: StringName, value: Variant)
## Emitted after load_settings() with how the file was read.
signal loaded(status: LoadStatus)
## Emitted after every write attempt.
signal saved(error: Error)
## Emitted when a preview with a timeout ran out and was reverted.
signal preview_expired
## Emitted when a setting with confirm_timeout changed and joined the preview:
## show a "Keep these changes?" prompt, then call confirm_preview() or
## revert_preview(). keys lists every key waiting for confirmation.
signal confirm_requested(keys: Array[StringName], time_left: float)

## Settings layout and appliers.
@export var schema: GFSettingsSchema
## Settings file.
@export var path: String = "user://settings.cfg"
## Seconds to wait after the last change before saving. 0 saves at once.
@export var autosave_delay: float = 0.5
## Load the file when the node is ready. Turn it off to add migrations first,
## then call load_settings().
@export var load_on_ready: bool = true

var store := GFSettingsStore.new()
var last_load_status: LoadStatus = LoadStatus.NO_FILE

var _appliers: Array[GFSettingsApplier] = []
var _schema_ready := false
var _dirty := false
var _save_in := -1.0        # seconds until the pending save, -1 = none
var _preview_left := 0.0    # seconds until the preview reverts, 0 = no timer
var _reverting := false
var _registering: StringName = &""
var _registered_applied := false
var _newer_file_version := -1
var _newer_source := ""


func _init() -> void:
	store.changed.connect(_on_store_changed)
	process_mode = Node.PROCESS_MODE_ALWAYS


func _ready() -> void:
	if not is_active_instance():
		return
	if load_on_ready:
		load_settings()


func _process(delta: float) -> void:
	if _preview_left > 0.0:
		_preview_left -= delta
		if _preview_left <= 0.0:
			_preview_left = 0.0
			revert_preview()
			preview_expired.emit()
	if _save_in >= 0.0:
		_save_in -= delta
		if _save_in < 0.0:
			save_now()


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_WM_CLOSE_REQUEST, NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_WM_GO_BACK_REQUEST:
			_flush()


func _exit_tree() -> void:
	_flush()
	super()


# --- Loading and saving ---

## Reads the file (with migrations and recovery) and applies every value.
func load_settings() -> LoadStatus:
	_ensure_schema()
	# The file replaces every value: a running preview has nothing left to revert.
	store.confirm_preview()
	_preview_left = 0.0
	var r := GFSettingsFile.read(path)
	var status: LoadStatus = r.status
	_newer_file_version = -1
	_newer_source = ""
	if r.config != null:
		var cf: ConfigFile = r.config
		var version := _schema_version()
		_reverting = true  # loading is not a change to save
		var err := store.from_config(cf, version)
		_reverting = false
		if err == ERR_FILE_UNRECOGNIZED:
			status = LoadStatus.NEWER_VERSION
			var v: Variant = cf.get_value(GFSettingsStore.META_SECTION, GFSettingsStore.VERSION_KEY, 0)
			_newer_file_version = v if typeof(v) == TYPE_INT else 0
			_newer_source = r.source
	else:
		_reverting = true
		store.reset_all()
		_reverting = false
	_dirty = false
	_save_in = -1.0
	last_load_status = status
	apply_all()
	loaded.emit(status)
	return status


## Writes the confirmed values now (never the values of a running preview).
func save_now() -> Error:
	_ensure_schema()
	_save_in = -1.0
	if _newer_file_version >= 0:
		var copy_err := GFSettingsFile.preserve_copy(path, _newer_file_version, _newer_source)
		if copy_err != OK:
			push_warning("[GFSettings] Could not keep a copy of the newer settings file (%s)" % error_string(copy_err))
		_newer_file_version = -1
	var cf := store.to_config(_schema_version(), store.get_confirmed_values())
	var err := GFSettingsFile.write(cf, path)
	if err == OK:
		_dirty = false
	saved.emit(err)
	return err


## Runs every applier for every setting.
func apply_all() -> void:
	for key in store.keys():
		_apply(key, store.get_value(key))


## Adds an applier at runtime; it runs for every current value right away.
func add_applier(applier: GFSettingsApplier) -> void:
	if applier == null or _appliers.has(applier):
		return
	_appliers.append(applier)
	for key in store.keys():
		if applier.handles(key):
			applier.apply(key, store.get_value(key))


# --- Store forwarders ---

func get_value(key: StringName) -> Variant:
	return store.get_value(key)


## Stores a value (see GFSettingsStore.set_value). A setting with
## confirm_timeout joins the preview first and emits confirm_requested.
func set_value(key: StringName, value: Variant) -> bool:
	var joined := _join_confirm_preview(key, value)
	var ok := store.set_value(key, value)
	if joined:
		confirm_requested.emit(store.preview_keys(), _preview_left)
	return ok


func reset(key: StringName) -> void:
	store.reset(key)


func reset_all() -> void:
	store.reset_all()


## Adds a setting at runtime. Its appliers run once with its value.
func register(def: GFSettingDef) -> bool:
	_ensure_schema()
	_registering = def.key if def != null else &""
	_registered_applied = false
	var ok := store.register(def)
	_registering = &""
	if ok and not _registered_applied:
		_apply(def.key, store.get_value(def.key))
	return ok


func add_migration(from_version: int, fn: Callable) -> void:
	store.add_migration(from_version, fn)


# --- Preview ---

## Starts a preview. With timeout_sec > 0 it reverts by itself when the time
## runs out and emits preview_expired.
func begin_preview(timeout_sec: float = 0.0) -> void:
	var was := store.is_previewing()
	store.begin_preview()
	if not was and timeout_sec > 0.0:
		_preview_left = timeout_sec


func is_previewing() -> bool:
	return store.is_previewing()


## The keys the running preview covers; every key for begin_preview().
func preview_keys() -> Array[StringName]:
	return store.preview_keys()


## Seconds until the preview reverts; 0 when no timer runs.
func preview_time_left() -> float:
	return _preview_left if store.is_previewing() else 0.0


## Keeps the previewed values and saves them.
func confirm_preview() -> void:
	if not store.is_previewing():
		return
	_preview_left = 0.0
	store.confirm_preview()
	_dirty = true
	_schedule_save()


## Restores the values from before the preview. Nothing is saved.
func revert_preview() -> void:
	_preview_left = 0.0
	_reverting = true
	store.revert_preview()
	_reverting = false


# --- Private ---

func _ensure_schema() -> void:
	if _schema_ready:
		return
	_schema_ready = true
	if schema == null:
		return
	store.register_schema(schema)
	for a in schema.appliers:
		if a != null and not _appliers.has(a):
			_appliers.append(a)


# Puts a confirm setting into the preview before a real change to it.
func _join_confirm_preview(key: StringName, value: Variant) -> bool:
	var def := store.get_def(key)
	if def == null or def.confirm_timeout <= 0.0 or store.is_in_preview(key):
		return false
	var r := def.sanitize(value)
	if not r.ok or GFSettingDef.values_equal(r.value, store.get_value(key)):
		return false
	if store.is_previewing():
		store.add_to_preview(key)
		if _preview_left > 0.0:
			_preview_left = maxf(_preview_left, def.confirm_timeout)
	else:
		store.begin_preview([key])
		_preview_left = def.confirm_timeout
	return true


func _schema_version() -> int:
	return schema.schema_version if schema != null else 1


func _on_store_changed(key: StringName, value: Variant) -> void:
	_apply(key, value)
	if key == _registering:
		_registered_applied = true
	changed.emit(key, value)
	if _reverting or store.is_in_preview(key):
		return
	_dirty = true
	_schedule_save()


func _schedule_save() -> void:
	if not is_inside_tree() or not is_active_instance():
		return
	if autosave_delay <= 0.0:
		save_now()
	else:
		_save_in = autosave_delay


func _apply(key: StringName, value: Variant) -> void:
	for a in _appliers:
		if a.handles(key):
			a.apply(key, value)


func _flush() -> void:
	if _dirty and is_active_instance():
		save_now()
