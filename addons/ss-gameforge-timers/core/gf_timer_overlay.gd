@icon("res://addons/ss-gameforge-timers/icons/gf_timer_overlay.svg")
## In-game list of open GFTimerWindows, for tuning durations while playing.
##
## Add it anywhere in the running scene (no code): each open window shows as
## "Host/Window", a bar and "left / duration". Hidden in release builds unless
## show_in_release is on. Draws on top of the game and ignores the mouse.
class_name GFTimerOverlay
extends CanvasLayer

## Also list closed windows (with an empty bar).
@export var show_inactive: bool = false
## Input action that shows/hides the overlay. Empty: always visible.
@export var toggle_action: StringName = &""
## Keep the overlay in release (non-debug) exports.
@export var show_in_release: bool = false
## Distance from the top-left corner of the screen.
@export var screen_offset: Vector2 = Vector2(12, 12)
@export_range(8, 48) var font_size: int = 14

const BAR_WIDTH := 120.0
const PAD := 6.0

var _canvas: Control


func _init() -> void:
	layer = 128


func _ready() -> void:
	if not OS.is_debug_build() and not show_in_release:
		visible = false
		set_process(false)
		set_process_unhandled_input(false)
		return
	_canvas = Control.new()
	_canvas.name = "Canvas"
	_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_canvas.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_canvas)
	_canvas.draw.connect(_draw_rows)


func _process(_delta: float) -> void:
	if visible:
		_canvas.queue_redraw()


func _unhandled_input(event: InputEvent) -> void:
	if toggle_action != &"" and InputMap.has_action(toggle_action) \
			and event.is_action_pressed(toggle_action):
		visible = not visible


## Rows the overlay draws: {label, left, duration, active}, sorted by label.
## duration is the current run's (start() may override it), else the configured one.
func get_rows() -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	for node in get_tree().get_nodes_in_group(GFTimerWindow.GROUP):
		var w := node as GFTimerWindow
		if w == null or not (w.is_active() or show_inactive):
			continue
		rows.append({"label": w.get_debug_label(), "left": w.time_left(),
				"duration": w._run_duration if w.is_active() else w.duration, "active": w.is_active()})
	rows.sort_custom(func(a, b): return a["label"] < b["label"])
	return rows


func _draw_rows() -> void:
	var font := ThemeDB.fallback_font
	var line_h := font.get_height(font_size) + 4.0
	var lines := PackedStringArray()
	var rows := get_rows()
	for r in rows:
		lines.append("%s  %.2f / %.2fs" % [r["label"], r["left"], r["duration"]])
	var title := "GF Timers" if not rows.is_empty() else "GF Timers (none open)"
	var text_w := font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	for l in lines:
		text_w = maxf(text_w, font.get_string_size(l, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)
	var size := Vector2(text_w + BAR_WIDTH + PAD * 3.0, line_h * (rows.size() + 1) + PAD * 2.0)
	_canvas.draw_rect(Rect2(screen_offset, size), Color(0, 0, 0, 0.6))
	var pos := screen_offset + Vector2(PAD, PAD + font.get_ascent(font_size))
	_canvas.draw_string(font, pos, title, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Color(0.75, 0.8, 1.0))
	for i in rows.size():
		var r := rows[i]
		pos.y += line_h
		var color := Color.WHITE if r["active"] else Color(1, 1, 1, 0.45)
		_canvas.draw_string(font, pos, lines[i], HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color)
		var bar := Rect2(Vector2(screen_offset.x + PAD * 2.0 + text_w, pos.y - font.get_ascent(font_size) + 3.0),
				Vector2(BAR_WIDTH, line_h - 8.0))
		_canvas.draw_rect(bar, Color(1, 1, 1, 0.15))
		var total := maxf(r["duration"], r["left"])
		if total > 0.0 and r["left"] > 0.0:
			bar.size.x *= clampf(r["left"] / total, 0.0, 1.0)
			_canvas.draw_rect(bar, Color(0.55, 0.94, 0.6))
