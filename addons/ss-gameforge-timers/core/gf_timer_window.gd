@tool
@icon("res://addons/ss-gameforge-timers/icons/gf_timer_window.svg")
## One gameplay time window, as a child of GFTimers. The node name is its id:
## a node "Coyote" is started with timers.start(&"Coyote").
## Pure data: GFTimers does the counting. Select it in the scene tree to tune it.
class_name GFTimerWindow
extends Node

## Seconds the window stays open after GFTimers.start().
@export_range(0.0, 600.0, 0.01, "or_greater", "suffix:s") var duration: float = 0.1
## Free text for the team: what this window does in the game.
@export_multiline var note: String = ""


func _notification(what: int) -> void:
	if what == NOTIFICATION_PARENTED or what == NOTIFICATION_UNPARENTED:
		update_configuration_warnings()


func _get_configuration_warnings() -> PackedStringArray:
	if get_parent() != null and not get_parent() is GFTimers:
		return PackedStringArray(["GFTimerWindow only works as a direct child of a GFTimers node."])
	return PackedStringArray()
