## Declarative definition of one user setting. Pure data: no apply logic, no UI.
##
## Keys have the form "section/name". The text before the first "/" is the
## ConfigFile section; the rest (which may contain more "/") is the key.
class_name GFSettingDef
extends Resource

const SUPPORTED_TYPES: Array[int] = [
	TYPE_BOOL, TYPE_INT, TYPE_FLOAT, TYPE_STRING, TYPE_STRING_NAME,
	TYPE_VECTOR2, TYPE_VECTOR2I, TYPE_VECTOR3, TYPE_VECTOR3I, TYPE_COLOR,
]

## Unique key, "section/name".
@export var key: StringName
## Value type. One of SUPPORTED_TYPES.
@export var type: Variant.Type = TYPE_FLOAT
## Value used when nothing valid is stored.
@export var default_value: Variant
## Lower bound for int and float settings.
@export var min_value: float = -INF
## Upper bound for int and float settings.
@export var max_value: float = INF
## Allowed values. Empty means any value of the right type.
@export var options: Array = []
## OS.has_feature() tags. Empty means every platform.
@export var platforms: PackedStringArray = []
## Seconds the player has to keep a change, e.g. a new resolution. Above 0,
## changing it through GFSettings.set_value() starts a preview of this key
## that reverts by itself unless confirm_preview() is called. 0 = no confirm.
@export var confirm_timeout: float = 0.0


## Builds a definition in code.
static func make(p_key: StringName, p_type: Variant.Type, p_default: Variant) -> GFSettingDef:
	var d := GFSettingDef.new()
	d.key = p_key
	d.type = p_type
	d.default_value = p_default
	return d


## True when the setting exists on this platform.
func is_available() -> bool:
	if platforms.is_empty():
		return true
	for p in platforms:
		if OS.has_feature(p):
			return true
	return false


## Returns {"ok": bool, "value": Variant}. Numeric values are coerced between
## int, float and bool and clamped to the range (still ok); String and
## StringName are interchangeable. A value that cannot be coerced, or is not
## one of the options, returns ok = false and the default value.
func sanitize(value: Variant) -> Dictionary:
	var v: Variant = _coerce(value)
	if v == null and not (typeof(value) == type and value == null):
		return {"ok": false, "value": default_value}
	if type == TYPE_INT or type == TYPE_FLOAT:
		v = type_convert(clampf(float(v), min_value, max_value), type)
	if not options.is_empty():
		var found := false
		for o in options:
			if values_equal(_coerce(o), v):
				found = true
				break
		if not found:
			return {"ok": false, "value": default_value}
	return {"ok": true, "value": v}


## Configuration errors; empty when the definition is usable.
func validate() -> PackedStringArray:
	var errors := PackedStringArray()
	if split_key(key).is_empty():
		errors.append("key '%s' must have the form section/name" % key)
	if confirm_timeout < 0.0:
		errors.append("key '%s': confirm_timeout must be 0 or more" % key)
	if not SUPPORTED_TYPES.has(type):
		errors.append("key '%s': unsupported type %s" % [key, type_string(type)])
		return errors
	if typeof(default_value) != type:
		errors.append("key '%s': default %s is not a %s" % [key, str(default_value), type_string(type)])
		return errors
	var r := sanitize(default_value)
	if not r.ok or not values_equal(r.value, default_value):
		errors.append("key '%s': default %s is outside the range or options" % [key, str(default_value)])
	return errors


## Equality that never compares values of different types.
static func values_equal(a: Variant, b: Variant) -> bool:
	return typeof(a) == typeof(b) and a == b


## Splits "section/name" at the first "/". Empty when either part is missing.
static func split_key(p_key: StringName) -> PackedStringArray:
	var s := String(p_key)
	var i := s.find("/")
	if i <= 0 or i == s.length() - 1:
		return PackedStringArray()
	return PackedStringArray([s.substr(0, i), s.substr(i + 1)])


# Converts value to the definition's type, or returns null when it cannot.
func _coerce(value: Variant) -> Variant:
	var t := typeof(value)
	if t == type:
		return value
	match type:
		TYPE_INT, TYPE_FLOAT:
			if t == TYPE_INT or t == TYPE_FLOAT or t == TYPE_BOOL:
				return type_convert(value, type)
		TYPE_STRING:
			if t == TYPE_STRING_NAME:
				return String(value)
		TYPE_STRING_NAME:
			if t == TYPE_STRING:
				return StringName(value)
	return null
