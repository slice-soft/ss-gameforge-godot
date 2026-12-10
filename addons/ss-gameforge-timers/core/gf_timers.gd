@tool
@icon("res://addons/ss-gameforge-timers/icons/gf_timers.svg")
## Groups the gameplay time windows of one entity: one GFTimerWindow child per
## window. Designers tune each window in the scene tree.
##
## Prefer holding window references (rename-safe, see GFTimerWindow):
## [codeblock]
## @export var coyote: GFTimerWindow
## coyote.start()
## [/codeblock]
## The same operations by node name stay available for dynamic cases:
## [codeblock]
## timers.start(&"Coyote")
## timers.start(&"Stun", 0.4)   # no child named Stun yet: creates one
## [/codeblock]
## Call require_exports(self) (or require()) in _ready() to fail at load time
## when a window reference is not assigned or an id does not match a window.
class_name GFTimers
extends Node

## A child window reached 0 (by time or by add_time). Not emitted by stop() or consume().
signal timeout(id: StringName)

## Prints start, consume, stop and timeout of every window (debug builds only).
@export var enable_debug_logging: bool = false


func _ready() -> void:
	if Engine.is_editor_hint():
		child_order_changed.connect(update_configuration_warnings)
		return
	for child in get_children():
		if not child is GFTimerWindow:
			push_warning("[GFTimers] %s: child '%s' is not a GFTimerWindow and is ignored"
				% [_host_name(), child.name])


func _get_configuration_warnings() -> PackedStringArray:
	var out := PackedStringArray()
	for child in get_children():
		if not child is GFTimerWindow:
			out.append("'%s' is not a GFTimerWindow and is ignored." % child.name)
	if get_child_count() == 0:
		out.append("Add a GFTimerWindow child per time window (its name is the id).")
	return out


## Checks that every entry is a window: a StringName/String naming a child
## GFTimerWindow, or an assigned GFTimerWindow reference. Reports every problem
## in one error and returns false. Call it in _ready():
## `timers.require([coyote, jump_buffer, &"Stun"])`.
func require(entries: Array) -> bool:
	var missing := PackedStringArray()
	for i in entries.size():
		var e: Variant = entries[i]
		if e is GFTimerWindow:
			continue
		if (e is StringName or e is String) and get_timer_window(StringName(e)) != null:
			continue
		if e == null:
			missing.append("entry %d is not assigned" % i)
		elif e is StringName or e is String:
			missing.append("no GFTimerWindow child named '%s'" % e)
		else:
			missing.append("entry %d is not a GFTimerWindow or an id" % i)
	if missing.is_empty():
		return true
	push_error("[GFTimers] %s: %s" % [_host_name(), ", ".join(missing)])
	return false


## Checks every exported property of `node` (usually `self`) typed GFTimerWindow
## or a subclass of it, and reports the unassigned ones in one error. Returns false if any is missing.
## `optional` names exports that may stay empty. Static, so it also works with
## standalone windows: `GFTimers.require_exports(self)` in _ready().
static func require_exports(node: Object, optional: Array = []) -> bool:
	var skip := PackedStringArray()
	for o in optional:
		skip.append(String(o))
	var types := _subclasses_of(&"GFTimerWindow")
	var found := 0
	var missing := PackedStringArray()
	for p in node.get_property_list():
		if p["usage"] & PROPERTY_USAGE_SCRIPT_VARIABLE == 0 \
				or p["usage"] & PROPERTY_USAGE_EDITOR == 0:
			continue
		if p["type"] != TYPE_OBJECT or not types.has(p["hint_string"]):
			continue
		found += 1
		if not is_instance_valid(node.get(p["name"])) and not skip.has(p["name"]):
			missing.append(p["name"])
	var host := String(node.name) if node is Node else str(node)
	if found == 0:
		push_warning("[GFTimers] %s: require_exports found no exported GFTimerWindow" % host)
		return true
	if missing.is_empty():
		return true
	push_error("[GFTimers] %s: GFTimerWindow exports not assigned: %s" % [host, ", ".join(missing)])
	return false


# `base` and every global class that inherits from it.
static func _subclasses_of(base: StringName) -> PackedStringArray:
	var parent := {}
	for c in ProjectSettings.get_global_class_list():
		parent[String(c["class"])] = String(c["base"])
	var out := PackedStringArray([String(base)])
	for c in parent:
		var b: String = parent[c]
		while b != "" and not out.has(b) and parent.has(b):
			b = parent[b]
		if out.has(b):
			out.append(c)
	return out


## The GFTimerWindow child named `id`, or null.
func get_timer_window(id: StringName) -> GFTimerWindow:
	return get_node_or_null(NodePath(String(id))) as GFTimerWindow


## Opens (or restarts) the window `id`. duration < 0 uses the window's duration.
## With no child named `id` and a duration >= 0, creates the window. Returns
## false when the id has no window and no duration.
func start(id: StringName, duration: float = -1.0) -> bool:
	var w := get_timer_window(id)
	if w == null:
		if duration < 0.0:
			push_error("[GFTimers] %s: no GFTimerWindow child named '%s' (add one, or pass a duration)"
				% [_host_name(), id])
			return false
		w = GFTimerWindow.new()
		w.name = String(id)
		w.duration = duration
		add_child(w)
	w.start(duration)
	return true


## Closes the window without emitting timeout. Returns true if it was open.
func stop(id: StringName) -> bool:
	var w := get_timer_window(id)
	return w != null and w.stop()


## True while the window is open. An unknown id is inactive.
func is_active(id: StringName) -> bool:
	var w := get_timer_window(id)
	return w != null and w.is_active()


## If the window is open, closes it and returns true.
func consume(id: StringName) -> bool:
	var w := get_timer_window(id)
	return w != null and w.consume()


## Seconds left, 0 when closed or unknown.
func time_left(id: StringName) -> float:
	var w := get_timer_window(id)
	return w.time_left() if w != null else 0.0


## Adds seconds to an open window (negative subtracts). Returns false if closed.
func add_time(id: StringName, seconds: float) -> bool:
	var w := get_timer_window(id)
	return w != null and w.add_time(seconds)


## Configured duration of the window, or -1 without a child of that name.
func get_duration(id: StringName) -> float:
	var w := get_timer_window(id)
	return w.duration if w != null else -1.0


## Closes every window without emitting timeout.
func stop_all() -> void:
	for w in _windows():
		w.stop()
	_log("stop_all")


## Open windows: id -> seconds left, for debug overlays and logs.
func get_active() -> Dictionary[StringName, float]:
	var out: Dictionary[StringName, float] = {}
	for w in _windows():
		if w.is_active():
			out[StringName(w.name)] = w.time_left()
	return out


func _windows() -> Array[GFTimerWindow]:
	var out: Array[GFTimerWindow] = []
	for child in get_children():
		if child is GFTimerWindow:
			out.append(child)
	return out


func _log(msg: String) -> void:
	if enable_debug_logging and OS.is_debug_build():
		print("[GFTimers] %s: %s" % [_host_name(), msg])


func _host_name() -> String:
	var host := get_parent()
	return String(host.name) if host != null else String(name)
