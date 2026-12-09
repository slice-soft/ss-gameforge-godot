## Gameplay time windows for one entity: coyote time, jump buffer, cooldowns...
##
## Each window is an id with one source of truth: ask it directly instead of
## mirroring it in a bool flag.
## [codeblock]
## timers.start(HeroTimers.COYOTE)               # duration from the GFTimerSet
## if want_jump and timers.consume(HeroTimers.COYOTE):
##     jump()                                     # was open; now closed
## if not timers.is_active(HeroTimers.DASH_COOLDOWN):
##     dash()
## [/codeblock]
## Windows count down in physics frames and stop while the tree is paused
## (follow this node's process_mode).
class_name GFTimers
extends Node

## A window reached 0 (by time or by add_time). Not emitted by stop() or consume().
signal timeout(id: StringName)

## Durations for start(id). Designers edit this resource.
@export var timer_set: GFTimerSet
## Prints start, consume, stop and timeout of every window (debug builds only).
@export var enable_debug_logging: bool = false

# Float slack so 6 x (1/60) closes a 0.1s window on frame 6, not 7.
const _EPSILON := 0.0001

# id -> seconds left. Only open windows are stored.
var _left: Dictionary[StringName, float] = {}
# id -> physics frame in which it was (re)started; that frame does not count down.
var _started_frame: Dictionary[StringName, int] = {}


func _ready() -> void:
	if timer_set != null:
		for bad in timer_set.problems():
			push_warning("[GFTimers] %s: timer id '%s' is empty or duplicated in %s"
				% [_host_name(), bad, timer_set.resource_path])


func _physics_process(delta: float) -> void:
	if _left.is_empty():
		return
	var frame := Engine.get_physics_frames()
	var finished: Array[StringName] = []
	for id in _left:
		if _started_frame.get(id, -1) == frame:
			continue
		_left[id] -= delta
		if _left[id] <= _EPSILON:
			finished.append(id)
	for id in finished:
		_finish(id)


## Opens (or restarts) the window `id`. duration < 0 uses the GFTimerSet value.
## Returns false when the id has no duration anywhere.
func start(id: StringName, duration: float = -1.0) -> bool:
	if duration < 0.0:
		duration = get_duration(id)
		if duration < 0.0:
			push_error("[GFTimers] %s: no duration for '%s' (add it to the timer_set or pass one)"
				% [_host_name(), id])
			return false
	if duration == 0.0:
		_log("start %s (0s: times out now)" % id)
		_left.erase(id)
		timeout.emit(id)
		return true
	_left[id] = duration
	_started_frame[id] = Engine.get_physics_frames()
	_log("start %s %.3fs" % [id, duration])
	return true


## Closes the window without emitting timeout. Returns true if it was open.
func stop(id: StringName) -> bool:
	if not _left.has(id):
		return false
	_close(id)
	_log("stop %s" % id)
	return true


## True while the window is open.
func is_active(id: StringName) -> bool:
	return _left.has(id)


## If the window is open, closes it and returns true. For buffers and one-use
## windows: `if timers.consume(&"jump_buffer"): jump()`.
func consume(id: StringName) -> bool:
	if not _left.has(id):
		return false
	_close(id)
	_log("consume %s" % id)
	return true


## Seconds left, 0 when closed.
func time_left(id: StringName) -> float:
	return _left.get(id, 0.0)


## Adds seconds to an open window (negative subtracts). Reaching 0 times out now.
## Returns false if the window is closed.
func add_time(id: StringName, seconds: float) -> bool:
	if not _left.has(id):
		return false
	_left[id] += seconds
	_log("add_time %s %+.3fs -> %.3fs" % [id, seconds, _left[id]])
	if _left[id] <= _EPSILON:
		_finish(id)
	return true


## Duration configured in the GFTimerSet, or -1 if the id is not there.
func get_duration(id: StringName) -> float:
	if timer_set == null:
		return -1.0
	var def := timer_set.find(id)
	return def.duration if def != null else -1.0


## Closes every window without emitting timeout.
func stop_all() -> void:
	_left.clear()
	_started_frame.clear()
	_log("stop_all")


## Open windows: id -> seconds left. A copy, for debug overlays and logs.
func get_active() -> Dictionary[StringName, float]:
	return _left.duplicate()


func _close(id: StringName) -> void:
	_left.erase(id)
	_started_frame.erase(id)


# Removes before emitting, so a timeout handler may start the window again.
func _finish(id: StringName) -> void:
	_close(id)
	_log("timeout %s" % id)
	timeout.emit(id)


func _log(msg: String) -> void:
	if enable_debug_logging and OS.is_debug_build():
		print("[GFTimers] %s: %s" % [_host_name(), msg])


func _host_name() -> String:
	var host := get_parent()
	return String(host.name) if host != null else String(name)
