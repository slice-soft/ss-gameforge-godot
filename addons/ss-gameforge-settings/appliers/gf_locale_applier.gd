## Sets the game language. The setting is a String locale code, e.g. "es".
class_name GFLocaleApplier
extends GFSettingsApplier

## Setting key holding the locale.
@export var key: StringName = &"i18n/locale"


func handles(p_key: StringName) -> bool:
	return key != &"" and p_key == key


func apply(p_key: StringName, value: Variant) -> void:
	if not handles(p_key):
		return
	if typeof(value) != TYPE_STRING and typeof(value) != TYPE_STRING_NAME:
		push_warning("[GFSettings] %s must be a String locale code" % p_key)
		return
	TranslationServer.set_locale(String(value))
