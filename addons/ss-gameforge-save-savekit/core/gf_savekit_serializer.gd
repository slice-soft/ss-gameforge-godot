extends "res://addons/savekit/json_serializer.gd"
## SaveKit's JSON, without indentation and with vectors and colors kept exactly.


func _init() -> void:
	indent = ""
	full_precision = true
