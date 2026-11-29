@tool
## Serializable definition of a single action.
## Used as the data source for the editor panel and GWConfig.
## Default bindings are editable in the Godot inspector on each resource instance.
extends Resource
class_name GWActionConfig

## Whether this action represents a digital press or an analog axis.
enum ActionType { BUTTON, AXIS }

## Stable unique identifier for this action. Kept independent from action_name.
@export var action_id: String = ""
## Internal identifier used in gameplay code (e.g. "jump", "move_left").
@export var action_name: String = ""
## Label shown in the player's rebind screen.
@export var display_name: String = ""
## Optional tooltip for the rebind screen.
@export var description: String = ""
## Groups this action in the rebind screen (e.g. "Movement", "Combat").
@export var category: String = "General"
## Action maps (contexts) this action belongs to, e.g. ["Gameplay"]. Players
## read it only while one of them is enabled. Empty = always read.
@export var maps: PackedStringArray = []
## Maximum binding slots per player. 0 = unlimited.
@export var max_bindings: int = 2
## Whether this action is a digital button or an analog axis.
@export var action_type: ActionType = ActionType.BUTTON
## Axis only — label for the positive direction (e.g. "right", "up", "accelerate").
@export var positive_name: String = ""
## Axis only — label for the negative direction (e.g. "left", "down", "brake").
@export var negative_name: String = ""
## If false, the action cannot be rebound at runtime.
@export var allow_rebind: bool = true
## Timing behaviors this action detects. None = no long press, tap or double
## tap for it.
@export_flags("Hold", "Tap", "Double tap") var behaviors: int = 0
## Seconds the action must be held to count as a long press. A shorter press
## is a tap.
@export_range(0.05, 5.0, 0.05, "suffix:s") var hold_time: float = 0.5
## Seconds after a tap's release in which a second tap makes a double tap.
@export_range(0.05, 2.0, 0.05, "suffix:s") var double_tap_time: float = 0.3
## Default bindings cloned into each player on load_config().
## For AXIS actions these push toward +1.0.
## Configure these in the Godot inspector or via code after load_config().
@export var default_bindings: Array[GWBinding] = []
## AXIS only — default bindings that push toward -1.0.
@export var default_negative_bindings: Array[GWBinding] = []
