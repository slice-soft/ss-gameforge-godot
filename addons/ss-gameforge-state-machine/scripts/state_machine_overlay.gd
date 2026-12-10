@icon("res://addons/ss-gameforge-state-machine/icons/state_machine_overlay.svg")
## In-game list of running StateMachines, for checking transitions while playing.
##
## Add it anywhere in the running scene (no code): each machine shows as
## "Host  State  time in state  (prev Previous)". Hidden in release builds unless
## show_in_release is on. Draws on top of the game and ignores the mouse.
class_name GFStateMachineOverlay
extends CanvasLayer

## Input action that shows/hides the overlay. Empty: always visible.
@export var toggle_action: StringName = &""
## Keep the overlay in release (non-debug) exports.
@export var show_in_release: bool = false
## Distance from the top-left corner of the screen.
@export var screen_offset: Vector2 = Vector2(12, 12)
@export_range(8, 48) var font_size: int = 14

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


## Rows the overlay draws: {host, state, previous, time}, sorted by host.
## state / previous are "" when there is none yet.
func get_rows() -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	for node in get_tree().get_nodes_in_group(StateMachine.GROUP):
		var sm := node as StateMachine
		if sm == null:
			continue
		rows.append({"host": sm._host_name(),
				"state": String(sm.current_state.name) if sm.current_state else "",
				"previous": String(sm.previous_state.name) if sm.previous_state else "",
				"time": sm.get_time_in_state()})
	rows.sort_custom(func(a, b): return a["host"] < b["host"])
	return rows


func _draw_rows() -> void:
	var font := ThemeDB.fallback_font
	var line_h := font.get_height(font_size) + 4.0
	var rows := get_rows()
	var lines := PackedStringArray()
	for r in rows:
		var line := "%s  %s  %.2fs" % [r["host"], r["state"] if r["state"] != "" else "-", r["time"]]
		if r["previous"] != "":
			line += "  (prev %s)" % r["previous"]
		lines.append(line)
	var title := "State machines" if not rows.is_empty() else "State machines (none running)"
	var text_w := font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	for l in lines:
		text_w = maxf(text_w, font.get_string_size(l, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)
	var box := Vector2(text_w + PAD * 2.0, line_h * (rows.size() + 1) + PAD * 2.0)
	_canvas.draw_rect(Rect2(screen_offset, box), Color(0, 0, 0, 0.6))
	var pos := screen_offset + Vector2(PAD, PAD + font.get_ascent(font_size))
	_canvas.draw_string(font, pos, title, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Color(0.75, 0.8, 1.0))
	for l in lines:
		pos.y += line_h
		_canvas.draw_string(font, pos, l, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Color.WHITE)
