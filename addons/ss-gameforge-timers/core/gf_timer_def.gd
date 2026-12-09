## One gameplay time window: an id and how long it lasts.
## Pure data, edited in the inspector inside a GFTimerSet.
class_name GFTimerDef
extends Resource

## Id the code uses, e.g. &"coyote". Unique within its GFTimerSet.
@export var id: StringName
## Seconds the window stays open after GFTimers.start(id).
@export_range(0.0, 600.0, 0.01, "or_greater", "suffix:s") var duration: float = 0.1
## Free text for designers: what this window does in the game.
@export_multiline var note: String = ""


func _init(p_id: StringName = &"", p_duration: float = 0.1, p_note: String = "") -> void:
	id = p_id
	duration = p_duration
	note = p_note
