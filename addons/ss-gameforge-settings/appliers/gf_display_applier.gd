## Applies display settings to the main window. Leave a key empty to not
## handle it. Value types:
##   window_mode_key  int, DisplayServer.WindowMode
##   vsync_key        int, DisplayServer.VSyncMode
##   window_size_key  Vector2i
##   scale_3d_key     float, 0.25..2.0
## Nothing is applied in headless runs. Window mode and size are skipped on the
## Web and on mobile, where the platform controls the window.
class_name GFDisplayApplier
extends GFSettingsApplier

@export var window_mode_key: StringName
@export var vsync_key: StringName
@export var window_size_key: StringName
@export var scale_3d_key: StringName


func handles(key: StringName) -> bool:
	return key != &"" and (key == window_mode_key or key == vsync_key
			or key == window_size_key or key == scale_3d_key)


func apply(key: StringName, value: Variant) -> void:
	if not handles(key) or DisplayServer.get_name() == "headless":
		return
	var window := (Engine.get_main_loop() as SceneTree).root
	var fixed_window := OS.has_feature("web") or OS.has_feature("mobile")
	match key:
		window_mode_key:
			if fixed_window:
				return
			if typeof(value) != TYPE_INT or value < 0 or value > DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN:
				push_warning("[GFSettings] %s must be a DisplayServer.WindowMode int" % key)
				return
			window.mode = value
		vsync_key:
			if typeof(value) != TYPE_INT or value < 0 or value > DisplayServer.VSYNC_MAILBOX:
				push_warning("[GFSettings] %s must be a DisplayServer.VSyncMode int" % key)
				return
			DisplayServer.window_set_vsync_mode(value)
		window_size_key:
			if fixed_window:
				return
			if typeof(value) != TYPE_VECTOR2I or value.x <= 0 or value.y <= 0:
				push_warning("[GFSettings] %s must be a positive Vector2i" % key)
				return
			window.size = value
			window.move_to_center()
		scale_3d_key:
			if typeof(value) != TYPE_FLOAT and typeof(value) != TYPE_INT:
				push_warning("[GFSettings] %s must be a float 0.25..2.0" % key)
				return
			window.scaling_3d_scale = clampf(float(value), 0.25, 2.0)
