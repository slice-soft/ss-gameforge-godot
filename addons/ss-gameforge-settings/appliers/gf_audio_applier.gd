## Sets audio bus volumes. Each mapped setting is a float, linear volume 0..1.
class_name GFAudioApplier
extends GFSettingsApplier

## Setting key -> audio bus name, e.g. {&"audio/master": "Master"}.
@export var buses: Dictionary = {}


func handles(key: StringName) -> bool:
	return key != &"" and buses.has(key)


func apply(key: StringName, value: Variant) -> void:
	if not handles(key):
		return
	var bus := str(buses[key])
	var idx := AudioServer.get_bus_index(bus)
	if idx < 0:
		push_warning("[GFSettings] Audio bus not found: %s (setting %s)" % [bus, key])
		return
	if typeof(value) != TYPE_FLOAT and typeof(value) != TYPE_INT:
		push_warning("[GFSettings] %s must be a float 0..1" % key)
		return
	AudioServer.set_bus_volume_linear(idx, clampf(float(value), 0.0, 1.0))
