@icon("res://addons/ss-gameforge-save/icons/gf_save_overlay.svg")
## In-game list of live saveables, for checking what will be saved while playing.
##
## Add it anywhere in the running scene (no code). The header shows the current
## slot, the time since the last save and a pending autosave; each row shows a
## saveable's id (uid shortened), its scope and a "*" when it changed since the
## last save. Hidden in release builds unless show_in_release is on. Draws on top
## of the game and ignores the mouse.
class_name GFSaveOverlay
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


## {slot, last_save_time, autosave_pending} of GFSave.i, or {} without one.
func get_header() -> Dictionary:
	var s := GFSave.i
	if s == null:
		return {}
	return {"slot": s.current_slot, "last_save_time": s.last_save_time,
			"autosave_pending": s.autosave_pending}


## Rows the overlay draws: {id, scope, changed}, sorted by id. scope is "global" or "scene".
func get_rows() -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	var s := GFSave.i
	if s == null:
		return rows
	for n in s.get_registered():
		var sv := n as GFSaveable
		if sv == null:
			continue
		rows.append({"id": sv.get_full_id(),
				"scope": "global" if sv.get_scope_key() == GFSaveData.GLOBAL else "scene",
				"changed": sv.is_changed()})
	rows.sort_custom(func(a, b): return a["id"] < b["id"])
	return rows


## Shortens a uid:// scope to its last 4 characters ("uid://b8x2k4mqa1zz/chest" -> "…a1zz/chest").
static func short_id(full: String) -> String:
	if not full.begins_with("uid://"):
		return full
	var slash := full.find("/", 6)
	var uid := full.substr(6) if slash < 0 else full.substr(6, slash - 6)
	var rest := "" if slash < 0 else full.substr(slash)
	return "…" + uid.right(4) + rest


func _draw_rows() -> void:
	var font := ThemeDB.fallback_font
	var line_h := font.get_height(font_size) + 4.0
	var h := get_header()
	var title := "GF Save"
	var lines := PackedStringArray()
	var changed: Array[bool] = []
	if h.is_empty():
		title = "GF Save (no GFSave)"
	else:
		var slot := String(h["slot"]) if h["slot"] != &"" else "-"
		var saved := "never"
		if h["last_save_time"] > 0:
			saved = "%ds ago" % maxi(0, int(Time.get_unix_time_from_system()) - h["last_save_time"])
		var head := "slot %s · saved %s" % [slot, saved]
		if h["autosave_pending"]:
			head += " · autosave pending"
		lines.append(head)
		changed.append(true)
		for r in get_rows():
			lines.append("%s  %s%s" % [short_id(r["id"]), r["scope"], "  *" if r["changed"] else ""])
			changed.append(r["changed"])
	var text_w := font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	for l in lines:
		text_w = maxf(text_w, font.get_string_size(l, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)
	var size := Vector2(text_w + PAD * 2.0, line_h * (lines.size() + 1) + PAD * 2.0)
	_canvas.draw_rect(Rect2(screen_offset, size), Color(0, 0, 0, 0.6))
	var pos := screen_offset + Vector2(PAD, PAD + font.get_ascent(font_size))
	_canvas.draw_string(font, pos, title, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Color(0.75, 0.8, 1.0))
	for i in lines.size():
		pos.y += line_h
		var color := Color.WHITE if changed[i] else Color(1, 1, 1, 0.6)
		_canvas.draw_string(font, pos, lines[i], HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color)
