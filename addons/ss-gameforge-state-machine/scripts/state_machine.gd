@tool
@icon("res://addons/ss-gameforge-state-machine/icons/state_machine.svg")
class_name StateMachine extends Node
## Improved state machine with validations and logging.
##
## Transition by node name, or by a StateBase reference that the editor keeps in
## sync on rename/move:
## [codeblock]
## @export var dash: StateBase
## state_machine.change_to(dash)
## [/codeblock]
## Call StateMachine.require_exports(self) in _ready() to fail at load time when
## an exported state reference is not assigned.

## Every machine joins this group at runtime (GFStateMachineOverlay lists it).
const GROUP := &"gf_state_machines"

## Fires after the new state has started. `from` is "" for the default state.
signal state_changed(from: String, to: String)

## The node the states act on: the machine's owner (the scene root), or its
## parent when the machine itself is the scene root.
@onready var controlled_node: Node = owner if owner != null else get_parent()

@export var default_state: StateBase:
	set(value):
		default_state = value
		if Engine.is_editor_hint():
			update_configuration_warnings()
@export var enable_debug_logging: bool = false

var current_state: StateBase = null
var previous_state: StateBase = null

# Debug statistics.
var state_changes: int = 0
var state_history: Array[String] = []
const MAX_HISTORY: int = 10

# True while end()/start() of a transition run; change_to() calls made from
# them are queued and run once the current transition has finished.
var _transitioning := false
var _pending: Array = []
# Ticks (msec) when the current state started.
var _entered_msec := 0


func _ready() -> void:
	if Engine.is_editor_hint():
		# @tool only for configuration warnings: nothing runs in the editor.
		set_process(false)
		set_physics_process(false)
		set_process_input(false)
		set_process_unhandled_input(false)
		set_process_unhandled_key_input(false)
		child_order_changed.connect(update_configuration_warnings)
		return
	add_to_group(GROUP)
	call_deferred("_state_default_start")


func _get_configuration_warnings() -> PackedStringArray:
	var out := PackedStringArray()
	if default_state == null:
		out.append("Set default_state to the state that runs first.")
	elif default_state.get_parent() != self:
		out.append("default_state '%s' is not a child of this StateMachine." % default_state.name)
	for child in get_children():
		if not _is_state(child):
			out.append("'%s' is not a StateBase: change_to() rejects it." % child.name)
	return out


## Checks every exported property of `node` typed StateBase or a subclass of it
## (`@export var dash: DashState`) and reports the unassigned ones in one error.
## Returns false if any is missing. `optional` names exports that may stay empty.
## Call it in _ready(): `StateMachine.require_exports(self)`.
static func require_exports(node: Object, optional: Array = []) -> bool:
	var skip := PackedStringArray()
	for o in optional:
		skip.append(String(o))
	var types := _subclasses_of(&"StateBase")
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
		push_warning("[StateMachine] %s: require_exports found no exported StateBase" % host)
		return true
	if missing.is_empty():
		return true
	push_error("[StateMachine] %s: StateBase exports not assigned: %s" % [host, ", ".join(missing)])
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


# True for a StateBase node. Checks the script chain too, since in the editor
# non-tool state scripts are placeholders.
static func _is_state(node: Node) -> bool:
	if node is StateBase:
		return true
	var script := node.get_script() as Script
	while script != null:
		if script.get_global_name() == &"StateBase":
			return true
		script = script.get_base_script()
	return false


func _state_default_start() -> void:
	# A change_to() before this deferred start already picked the first state.
	if current_state != null:
		return
	if not default_state:
		push_error("[StateMachine] No default_state set on %s" % _host_name())
		return
	_enter(default_state)


## Transitions to a child state, given by node name (String / StringName) or by
## a StateBase reference. Called from start()/end() it runs after the current
## transition.
func change_to(new_state: Variant) -> void:
	if _transitioning:
		_pending.append(new_state)
		return

	var target: StateBase
	if new_state is StateBase:
		target = new_state
		if target.get_parent() != self:
			push_error("[StateMachine] %s is not a state of the machine on %s"
				% [target.name, _host_name()])
			return
	elif new_state is String or new_state is StringName:
		# Validate: state exists and is a state.
		if not has_node(NodePath(String(new_state))):
			push_error("[StateMachine] State not found: %s on %s" % [new_state, _host_name()])
			return
		target = get_node(NodePath(String(new_state))) as StateBase
		if target == null:
			push_error("[StateMachine] %s on %s is not a StateBase" % [new_state, _host_name()])
			return
	else:
		push_error("[StateMachine] change_to() takes a state name or a StateBase, got %s on %s"
			% [type_string(typeof(new_state)) if new_state != null else "null", _host_name()])
		return

	# Validate: avoid transitioning to the same state.
	if current_state == target:
		if enable_debug_logging:
			push_warning("[StateMachine] Attempted transition to the same state: %s" % target.name)
		return

	_enter(target)


func change_to_previous() -> void:
	if previous_state == null:
		if enable_debug_logging:
			push_warning("[StateMachine] No previous state to return to on %s" % _host_name())
		return
	change_to(previous_state)


# Ends the current state, starts `target`, emits state_changed, then runs any
# transition requested meanwhile, so listeners always see transitions in order.
func _enter(target: StateBase) -> void:
	var from_name: String = current_state.name if current_state else ""

	if enable_debug_logging and OS.is_debug_build():
		print("[StateMachine] %s: %s -> %s" % [_host_name(), from_name if from_name != "" else "null", target.name])

	_transitioning = true
	if current_state:
		if current_state.has_method("end"):
			current_state.end()
		previous_state = current_state

	current_state = target
	_entered_msec = Time.get_ticks_msec()
	state_changes += 1
	_update_history(target.name)
	_state_start()
	_transitioning = false

	state_changed.emit(from_name, target.name)

	while not _pending.is_empty() and not _transitioning:
		change_to(_pending.pop_front())


func _update_history(state_name: String) -> void:
	"""Maintains a state history for debugging."""
	state_history.append(state_name)
	if state_history.size() > MAX_HISTORY:
		state_history.pop_front()


func get_state_history() -> Array[String]:
	"""Returns the state history (useful for debugging)."""
	return state_history.duplicate()

## Seconds since the current state started; 0 before the first state.
func get_time_in_state() -> float:
	if current_state == null:
		return 0.0
	return (Time.get_ticks_msec() - _entered_msec) / 1000.0

func _state_start() -> void:
	current_state.controlled_node = controlled_node
	current_state.state_machine = self
	current_state.start()

func _host_name() -> String:
	return String(controlled_node.name) if controlled_node != null else String(name)

func _process(delta: float) -> void:
	if Engine.is_editor_hint():
		return
	if current_state and current_state.has_method("on_process"):
		current_state.on_process(delta)

func _physics_process(delta: float) -> void:
	if Engine.is_editor_hint():
		return
	if current_state and current_state.has_method("on_physics_process"):
		current_state.on_physics_process(delta)

func _input(event: InputEvent) -> void:
	if current_state and current_state.has_method("on_input"):
		current_state.on_input(event)

func _unhandled_input(event: InputEvent) -> void:
	if current_state and current_state.has_method("on_unhandled_input"):
		current_state.on_unhandled_input(event)

func _unhandled_key_input(event: InputEvent) -> void:
	if current_state and current_state.has_method("on_unhandled_key_input"):
		current_state.on_unhandled_key_input(event)
