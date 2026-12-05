## Base class for objects that push setting values into the engine or game.
## Extend it for your own settings and add it to GFSettingsSchema.appliers or
## with GFSettings.add_applier().
class_name GFSettingsApplier
extends Resource


## True when this applier acts on key.
func handles(_key: StringName) -> bool:
	return false


## Applies one value. Called on load (for every setting) and on every change.
func apply(_key: StringName, _value: Variant) -> void:
	pass
