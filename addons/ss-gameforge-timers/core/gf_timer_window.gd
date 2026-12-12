@icon("res://addons/ss-gameforge-timers/icons/gf_timer_window.svg")
## One gameplay time window: coyote time, jump buffer, a cooldown...
##
## Hold a reference to it and talk to it directly. An exported reference is
## kept in sync by the editor when the node is renamed or moved:
## [codeblock]
## @export var coyote: GFTimerWindow
## coyote.start()
## if coyote.consume():
##     jump()
## [/codeblock]
## Usually a child of GFTimers, which groups the windows of one entity and also
## reaches them by node name. It works on its own too.
## Counts down in physics frames, only while open, and stops while the tree is
## paused (follows its process_mode).
class_name GFTimerWindow
extends Node

## The window reached 0 (by time or by add_time). Not emitted by stop() or consume().
## The window is already closed, so a handler may start it again.
signal timed_out

## Float slack so 6 x (1/60) closes a 0.1s window on frame 6, not 7.
const EPSILON := 0.0001
## Every window joins this group at runtime (GFTimerOverlay lists it).
const GROUP := &"gf_timer_windows"

## Seconds the window stays open after start().
@export_range(0.0, 600.0, 0.01, "or_greater", "suffix:s") var duration: float = 0.1
## Free text for the team: what this window does in the game.
@export_multiline var note: String = ""
## Prints start, consume, stop and timeout of this window (debug builds only).
## Under a GFTimers parent, its enable_debug_logging also turns this on.
@export var enable_debug_logging: bool = false

var _left := 0.0
# Seconds of the current run (duration, or start()'s override). Read by GFTimerOverlay.
var _run_duration := 0.0
# Physics frame of the last start(); that frame does not count down.
var _started_frame := -1


func _ready() -> void:
	add_to_group(GROUP)
	set_physics_process(false)


func _physics_process(delta: float) -> void:
	if Engine.get_physics_frames() == _started_frame:
		return
	_left -= delta
	if _left <= EPSILON:
		_finish()


## Opens (or restarts) the window. duration < 0 uses `duration`; another value
## is used for this run only.
func start(p_duration: float = -1.0) -> void:
	var d := duration if p_duration < 0.0 else p_duration
	if d <= 0.0:
		_log("start (0s: times out now)")
		_finish()
		return
	_left = d
	_run_duration = d
	_started_frame = Engine.get_physics_frames()
	set_physics_process(true)
	_log("start %.3fs" % d)


## Closes the window without emitting timed_out. Returns true if it was open.
func stop() -> bool:
	if not is_active():
		return false
	_close()
	_log("stop")
	return true


## If the window is open, closes it and returns true. For buffers and one-use
## windows: `if jump_buffer.consume(): jump()`.
func consume() -> bool:
	if not is_active():
		return false
	_close()
	_log("consume")
	return true


## True while the window is open.
func is_active() -> bool:
	return _left > 0.0


## Seconds left, 0 when closed.
func time_left() -> float:
	return _left


## Adds seconds to an open window (negative subtracts). Reaching 0 times out now.
## Returns false if the window is closed.
func add_time(seconds: float) -> bool:
	if not is_active():
		return false
	_left += seconds
	_log("add_time %+.3fs -> %.3fs" % [seconds, _left])
	if _left <= EPSILON:
		_finish()
	return true


func _close() -> void:
	_left = 0.0
	set_physics_process(false)


func _finish() -> void:
	_close()
	_log("timeout")
	timed_out.emit()
	var group := get_parent() as GFTimers
	if group != null:
		group.timeout.emit(StringName(name))


## "Host/Window": the entity that owns the window, then the window name.
func get_debug_label() -> String:
	var host := get_parent()
	if host is GFTimers:
		host = host.get_parent()
	return "%s/%s" % [host.name, name] if host != null else String(name)


func _log(msg: String) -> void:
	var group := get_parent() as GFTimers
	if group != null and group.enable_debug_logging:
		group._log("%s %s" % [name, msg])
	elif enable_debug_logging and OS.is_debug_build():
		print("[GFTimerWindow] %s: %s" % [get_debug_label(), msg])
