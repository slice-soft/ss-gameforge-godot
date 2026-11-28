class_name DialogueView extends Control

## Emitted when the open animation starts.
signal dialogue_started
## Emitted each time a new line starts. index is 0-based.
signal line_changed(index: int)
## Emitted once when the sequence ends (all lines done, or stop()) and the close
## animation finishes.
signal dialogue_finished
## BUBBLE layout: emitted when the bubble's size changes (a new line was laid out).
signal bubble_resized(size: Vector2)
## Emitted for each character revealed while a line types (not when a skip
## completes it). Use it for your own effects: mouth flaps, custom sounds.
signal character_typed(character: String)
## Emitted when typing reaches an [emit=name] tag in a line. Skipping a line
## emits the tags it had not reached yet, in order, so game state never misses one.
signal dialogue_event(event_name: String)

## How the box is laid out.
enum Layout {
	SCREEN, ## Spans the bottom of the view (the screen by default) and grows upward.
	BUBBLE, ## Sized to its text, bottom-centre on the view's origin. For speech bubbles.
}

## Where skip_action is read from.
enum InputMode {
	AUTO,    ## Input events, or polling when the view's viewport receives none (a SubViewport used as a texture).
	EVENTS,  ## Only _unhandled_input events; the press is marked handled.
	POLLING, ## Input.is_action_just_pressed() every frame; works in any viewport.
	NONE,    ## The view reads no input; call skip() from your own input code.
}

## Input action used to skip typing or advance to the next line.
@export var skip_action: StringName = "ui_accept"
## Visual configuration. When null, a built-in default style is applied.
@export var dialogue_theme: DialogueTheme
## Optional: assign a resource to auto-start when auto_start is true on it.
@export var resource: DialogueResource
## Screen box or speech bubble.
@export var layout: Layout = Layout.SCREEN:
	set(value):
		layout = value
		if is_node_ready():
			apply_theme()
## Where skip_action is read from.
@export var input_mode: InputMode = InputMode.AUTO
## Optional input action that shows the previous line again (empty = off).
@export var back_action: StringName = &""
## Optional input action that hides every dialogue (all views, 2D and 3D) while
## held. They keep running and skip_action still works (empty = off).
@export var hide_action: StringName = &""
## Where shown lines are recorded. Assign one shared DialogueHistory to several
## views to gather every speaker in one log; when empty, the view keeps its own.
@export var history: DialogueHistory
## Audio bus the speakers' voice blips play on.
@export var voice_bus: StringName = &"Master"

## Optional: called with each line after translation and before the inline tags
## are read; returns the text to show. Use it for your own markup, e.g. a
## transliterator that turns [myscript]...[/myscript] into a custom font.
var text_processor: Callable

## Optional: your own scene for the box, used instead of the built-in one. Its
## root is the box (a Container, so it sizes to its content) and it must have a
## RichTextLabel named DialogueText; a Label named SpeakerName and a TextureRect
## named Portrait are optional, and so is a node named PortraitFrame, shown only
## when there is a portrait. The scene keeps its own look: dialogue_theme
## then only places the box (position_margin, bubble_max_width). Set it before
## the view enters the tree.
@export var box_scene: PackedScene

const _GROUP := &"ss_gameforge_dialogue_views"
## Pause of a [wait] tag written without a value, in seconds.
const DEFAULT_WAIT := 0.5
# Inline tags: [wait], [wait=s], [speed=x], [/speed], [emit=name].
const _TAG_PATTERN := "\\[(?:(wait|speed|emit)(?:=([^\\]]*))?|(/speed))\\]"
# Stand in for a tag while Godot parses the BBCode, to learn where it falls:
# Unicode noncharacters, never used by text or fonts (unlike the Private Use
# Area, where custom scripts live). The first one absent from the line is used.
const _MARK_FIRST := 0xFDD0
const _MARK_LAST := 0xFDEF
static var _hidden_by_code := false
static var _hidden_by_hold := false

enum _State { IDLE, WAITING, OPENING, TYPING, HOLDING, CLOSING }

@onready var _timer: Timer = $Timer
# The box and its parts. A custom box_scene may lack the name and portrait
# (null), and has no _margin or _content of ours.
var _box: Control
var _margin: MarginContainer
var _content: HBoxContainer
var _portrait: TextureRect
var _name_label: Label
var _label: RichTextLabel
# Optional node of a custom box shown and hidden with the portrait.
var _portrait_frame: CanvasItem
var _custom_box := false
# Name colour a custom box's scene sets itself (null = none), restored when a
# speaker without name_color follows one with it.
var _scene_name_color: Variant = null

var _resource: DialogueResource
var _idx: int = 0
var _state: _State = _State.IDLE
var _box_tween: Tween
var _current_tween: Tween
var _current_line: String = ""
var _current_line_visible_length: int = 0
var _theme: DialogueTheme
# Highest line index of the running sequence already written to history.
var _recorded_upto: int = -1
var _speaker: DialogueSpeaker
var _voice: AudioStreamPlayer
# Revealed characters of the current line, and how many counted for the voice.
var _revealed: int = 0
var _voiced: int = 0
# Inline tags of the current line: {"at": visible index, "kind": "wait" |
# "speed" | "emit", "value"}, in order.
var _marks: Array[Dictionary] = []
# Emit tags of the current line not reached yet.
var _pending_events: PackedStringArray = []
static var _tag_regex: RegEx
# Last line given to _parse_tags and its text without tags, so laying out the
# same line twice (open, then show) parses and warns once.
var _parsed_from: String = ""
var _parsed_clean: String = ""


func _ready() -> void:
	_build_box()
	_label.bbcode_enabled = true
	_label.visible_characters_behavior = TextServer.VC_CHARS_AFTER_SHAPING
	_clear_current_line()
	_box.visible = false
	_box.scale = Vector2.ZERO
	set_process_unhandled_input(false)
	set_process(false)
	_box.resized.connect(_place_bubble)
	_voice = AudioStreamPlayer.new()
	_voice.name = "Voice"
	_voice.max_polyphony = 1
	add_child(_voice)
	add_to_group(_GROUP)
	if history == null:
		history = DialogueHistory.new()
	_apply_hidden()
	apply_theme()
	if resource and resource.auto_start:
		play(resource)


## Primary entry point. Call this to start a dialogue sequence.
## Applies the current dialogue_theme before starting, so runtime theme changes take effect.
## Ignored while another sequence is running or closing.
func play(res: DialogueResource) -> void:
	if res == null:
		push_error("DialogueView.play(): resource is null.")
		return
	if _state != _State.IDLE:
		return
	apply_theme()
	_resource = res
	_state = _State.WAITING
	_start_timer(_resource.time_to_start)


## Cancels the current dialogue and plays the close animation.
## Safe to call at any time, including during the pre-start delay, the open
## animation, or more than once. dialogue_finished is emitted once.
func stop() -> void:
	match _state:
		_State.IDLE, _State.CLOSING:
			return
		_State.WAITING:
			_timer.stop()
			_state = _State.IDLE
			return
	_finish_dialogue()


## The box on screen: the built-in one or your box_scene's root. Use it to
## reach your own nodes in a custom box.
func get_box() -> Control:
	return _box


## True from play() until dialogue_finished.
func is_playing() -> bool:
	return _state != _State.IDLE


## Who says the line on screen, or null.
func get_speaker() -> DialogueSpeaker:
	return _speaker


## Shows the previous line of the running sequence again, fully revealed.
## Returns false on the first line or when no line is on screen.
func back() -> bool:
	if _state not in [_State.TYPING, _State.HOLDING] or _idx <= 0:
		return false
	if _current_tween != null:
		_current_tween.kill()
		_current_tween = null
	_timer.stop()
	_pending_events.clear()
	_idx -= 1
	_set_line(_idx)
	_state = _State.TYPING
	line_changed.emit(_idx)
	_on_line_typed()
	return true


## Hides (true) or shows again (false) every DialogueView and DialogueView3D.
## Hidden dialogues keep running. Independent from hide_action.
static func set_all_hidden(hidden: bool) -> void:
	_hidden_by_code = hidden
	_refresh_hidden()


## True while dialogues are hidden, by set_all_hidden() or a held hide_action.
static func is_all_hidden() -> bool:
	return _hidden_by_code or _hidden_by_hold


static func _set_hold_hidden(hidden: bool) -> void:
	if _hidden_by_hold == hidden:
		return
	_hidden_by_hold = hidden
	_refresh_hidden()


static func _refresh_hidden() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return
	for view in tree.get_nodes_in_group(_GROUP):
		(view as DialogueView)._apply_hidden()


func _apply_hidden() -> void:
	visible = not is_all_hidden()


## Does what a skip_action press does: completes the line being typed, or
## advances to the next one (not in AUTO mode). Use it to drive the dialogue
## from your own input code. Returns true if it did something.
func skip() -> bool:
	if _resource == null or not _resource.allow_skip:
		return false
	match _state:
		_State.TYPING:
			if _current_tween != null:
				_current_tween.kill()
				_current_tween = null
			_flush_events()
			_on_line_typed()
			return true
		_State.HOLDING:
			if _resource.advance_mode == DialogueConstants.AdvanceMode.AUTO:
				return false
			_timer.stop()
			_advance()
			return true
		_State.OPENING:
			# Swallowed so the press that opened the dialogue does not skip line 0.
			return true
	return false


func apply_theme() -> void:
	var t := dialogue_theme if dialogue_theme != null else _default_theme()
	_theme = t
	if not _custom_box:
		_style_box(t)
	_apply_speaker()

	if layout == Layout.SCREEN:
		# Full width minus the margins, bottom edge position_margin.y above the
		# view's bottom; the box grows upward to fit its text.
		_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_label.custom_minimum_size.x = 0.0
		_place_screen_box()
	else:
		# Free-sized box; _place_bubble() keeps its bottom-centre on the origin.
		_box.set_anchors_preset(Control.PRESET_TOP_LEFT)
		_fit_bubble()


# Finds the box parts, swapping in box_scene when there is one.
func _build_box() -> void:
	_box = $DialogueBox
	if box_scene != null:
		var node := box_scene.instantiate()
		var custom := node as Control
		var text: RichTextLabel = null
		if custom != null:
			text = custom.find_child("DialogueText", true, false) as RichTextLabel
		if text == null:
			push_error("DialogueView: box_scene needs a Control root with a RichTextLabel named DialogueText; using the built-in box.")
			node.free()
		else:
			remove_child(_box)
			_box.free()
			custom.name = "DialogueBox"
			add_child(custom)
			move_child(custom, 0)
			_box = custom
			_custom_box = true
			_label = text
			_name_label = custom.find_child("SpeakerName", true, false) as Label
			if _name_label != null and _name_label.has_theme_color_override("font_color"):
				_scene_name_color = _name_label.get_theme_color("font_color")
			_portrait = custom.find_child("Portrait", true, false) as TextureRect
			_portrait_frame = custom.find_child("PortraitFrame", true, false) as CanvasItem
			return
	_margin = $DialogueBox/Margin
	_content = $DialogueBox/Margin/Content
	_portrait = $DialogueBox/Margin/Content/Portrait
	_name_label = $DialogueBox/Margin/Content/Column/SpeakerName
	_label = $DialogueBox/Margin/Content/Column/DialogueText


# Built-in box only: background, padding, fonts and portrait size from the theme.
func _style_box(t: DialogueTheme) -> void:

	var style: StyleBox
	if t.background_texture != null:
		var tex := StyleBoxTexture.new()
		tex.texture = t.background_texture
		tex.texture_margin_left = t.texture_patch_margin
		tex.texture_margin_top = t.texture_patch_margin
		tex.texture_margin_right = t.texture_patch_margin
		tex.texture_margin_bottom = t.texture_patch_margin
		tex.modulate_color = t.background_color
		style = tex
	else:
		var flat := StyleBoxFlat.new()
		flat.bg_color = t.background_color
		flat.border_color = t.border_color
		flat.set_border_width_all(t.border_width)
		flat.set_corner_radius_all(int(t.corner_radius))
		style = flat
	_box.add_theme_stylebox_override("panel", style)

	_margin.add_theme_constant_override("margin_left", int(t.padding.x))
	_margin.add_theme_constant_override("margin_right", int(t.padding.x))
	_margin.add_theme_constant_override("margin_top", int(t.padding.y))
	_margin.add_theme_constant_override("margin_bottom", int(t.padding.y))

	_label.add_theme_color_override("default_color", t.font_color)
	_label.add_theme_font_size_override("normal_font_size", t.font_size)
	_name_label.add_theme_font_size_override("font_size", t.name_font_size if t.name_font_size > 0 else t.font_size)
	if t.font:
		_label.add_theme_font_override("normal_font", t.font)
		_name_label.add_theme_font_override("font", t.font)
	else:
		_label.remove_theme_font_override("normal_font")
		_name_label.remove_theme_font_override("font")
	_portrait.custom_minimum_size = t.portrait_size


func _start_dialogue() -> void:
	_box.visible = true
	_idx = 0
	_recorded_upto = -1
	_state = _State.OPENING
	# Lay out the first line before opening, so the box opens at its final size.
	if not _resource.dialogues.is_empty():
		_set_line(0)
	_listen(true)
	dialogue_started.emit()
	_animate_box(
		Vector2.ONE,
		_resource.open_time,
		_resource.open_transition,
		_resource.open_ease,
		_show_line
	)


func _line_text(index: int) -> String:
	var key := _resource.dialogues[index]
	var line := tr(key) if _resource.use_translation else key
	line = line.replace("\\n", "\n")
	if text_processor.is_valid():
		line = String(text_processor.call(line))
	return line


func _show_line() -> void:
	if _idx >= _resource.dialogues.size():
		_finish_dialogue()
		return

	_set_line(_idx)
	_state = _State.TYPING
	if _idx > _recorded_upto:
		_recorded_upto = _idx
		history.add(_current_line, _resource, _idx, _speaker, _speaker_name())
	line_changed.emit(_idx)

	_revealed = 0
	_voiced = 0
	_pending_events.clear()
	for mark in _marks:
		if mark["kind"] == "emit":
			_pending_events.append(mark["value"])
	_current_tween = _build_typing_tween()
	_current_tween.finished.connect(func():
		_current_tween = null
		_on_line_typed()
	)


# Types the line segment by segment: each tag splits it, and changes the
# speed, pauses or emits its event when typing reaches it.
func _build_typing_tween() -> Tween:
	var tween := create_tween()
	var at := 0
	var speed := 1.0
	var steps := 0
	for mark in _marks + [{"at": _current_line_visible_length, "kind": "end", "value": null}]:
		var to: int = mark["at"]
		if to > at:
			tween.tween_method(_reveal, float(at), float(to), _resource.text_speed * float(to - at) / speed)
			steps += 1
			at = to
		match mark["kind"]:
			"speed":
				speed = mark["value"]
			"wait":
				tween.tween_interval(mark["value"])
				steps += 1
			"emit":
				tween.tween_callback(_emit_next_event)
				steps += 1
	if steps == 0:
		# An empty line still takes a moment, like before tags existed.
		tween.tween_interval(0.01)
	return tween


func _emit_next_event() -> void:
	if _pending_events.is_empty():
		return
	var event_name := _pending_events[0]
	_pending_events.remove_at(0)
	dialogue_event.emit(event_name)


# Emits the events of a skipped line that typing had not reached.
func _flush_events() -> void:
	while not _pending_events.is_empty():
		_emit_next_event()


# Tween step: reveals up to `amount` characters, signalling each new one.
func _reveal(amount: float) -> void:
	var upto := mini(int(amount), _current_line_visible_length)
	if upto <= _revealed:
		return
	_label.visible_characters = upto
	var parsed := _label.get_parsed_text()
	var voice_due := false
	for i in range(_revealed, upto):
		var ch := parsed[i] if i < parsed.length() else ""
		character_typed.emit(ch)
		if ch.strip_edges() != "":
			_voiced += 1
			if _speaker != null and (_voiced - 1) % maxi(_speaker.voice_every, 1) == 0:
				voice_due = true
	_revealed = upto
	if voice_due:
		_play_voice()


func _play_voice() -> void:
	if _speaker == null or _speaker.voice == null:
		return
	_voice.stream = _speaker.voice
	_voice.bus = voice_bus
	_voice.volume_db = _speaker.voice_volume_db
	var v := _speaker.pitch_variation
	_voice.pitch_scale = maxf(_speaker.voice_pitch * randf_range(1.0 - v, 1.0 + v), 0.01)
	_voice.play()


func _on_line_typed() -> void:
	_label.visible_characters = -1
	_state = _State.HOLDING
	match _resource.advance_mode:
		DialogueConstants.AdvanceMode.AUTO, DialogueConstants.AdvanceMode.HYBRID:
			_start_timer(_resource.hold_after_line)
		DialogueConstants.AdvanceMode.MANUAL:
			pass


func _advance() -> void:
	_idx += 1
	_show_line()


func _finish_dialogue() -> void:
	_state = _State.CLOSING
	_timer.stop()
	_listen(false)
	if _current_tween != null:
		_current_tween.kill()
		_current_tween = null
	_pending_events.clear()
	_animate_box(
		Vector2.ZERO,
		_resource.close_time,
		_resource.close_transition,
		_resource.close_ease,
		func():
			_box.visible = false
			_state = _State.IDLE
			_clear_current_line()
			dialogue_finished.emit()
	)


func _on_timer_timeout() -> void:
	match _state:
		_State.WAITING:
			_start_dialogue()
		_State.HOLDING:
			_advance()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(skip_action) and skip():
		get_viewport().set_input_as_handled()
	elif _has_action(back_action) and event.is_action_pressed(back_action) and back():
		get_viewport().set_input_as_handled()


func _process(_delta: float) -> void:
	if _uses_polling():
		if Input.is_action_just_pressed(skip_action):
			skip()
		elif _has_action(back_action) and Input.is_action_just_pressed(back_action):
			back()
	if _has_action(hide_action):
		_set_hold_hidden(Input.is_action_pressed(hide_action))


# Turns the chosen input source on or off for the running sequence.
func _listen(on: bool) -> void:
	var reads_input := input_mode != InputMode.NONE
	var polling := _uses_polling()
	set_process_unhandled_input(on and reads_input and not polling)
	set_process(on and reads_input and (polling or _has_action(hide_action)))
	if _has_action(hide_action):
		# On start, pick up a hold already in progress. On stop, release it: this
		# view no longer watches the button, and any other view still running
		# re-applies it on its next frame.
		_set_hold_hidden(on and reads_input and Input.is_action_pressed(hide_action))


static func _has_action(action: StringName) -> bool:
	return action != &"" and InputMap.has_action(action)


func _uses_polling() -> bool:
	match input_mode:
		InputMode.POLLING:
			return true
		InputMode.AUTO:
			# A SubViewport only gets events through a SubViewportContainer (or
			# when the game pushes them); one used as a texture gets none.
			var vp := get_viewport()
			return vp is SubViewport and not (vp.get_parent() is SubViewportContainer)
	return false


# Timer.start(0) would reuse the node's wait_time, so a zero delay is clamped
# to the shortest one instead.
func _start_timer(seconds: float) -> void:
	_timer.start(maxf(seconds, 0.001))


func _animate_box(
	target_scale: Vector2,
	time: float,
	trans: Tween.TransitionType,
	ease: Tween.EaseType,
	callback: Callable
) -> void:
	if _box_tween != null:
		_box_tween.kill()
	_box.pivot_offset = _pivot()
	_box_tween = create_tween()
	_box_tween.tween_property(_box, "scale", target_scale, maxf(time, 0.0))\
		.set_trans(trans)\
		.set_ease(ease)
	_box_tween.finished.connect(func():
		_box_tween = null
		callback.call()
	)


# Puts line `index` and its speaker on screen, nothing revealed yet.
func _set_line(index: int) -> void:
	_speaker = _resource.get_speaker(index)
	_apply_speaker()
	_set_current_line(_parse_tags(_line_text(index)))


# Shows the current speaker's name and portrait, or hides them.
func _apply_speaker() -> void:
	var shown_name := _speaker_name()
	if _name_label != null:
		_name_label.text = shown_name
		_name_label.visible = shown_name != ""
		if _speaker != null and _speaker.name_color.a > 0.0:
			_name_label.add_theme_color_override("font_color", _speaker.name_color)
		elif _custom_box:
			# A custom box keeps the colour its scene gives the name.
			if _scene_name_color != null:
				_name_label.add_theme_color_override("font_color", _scene_name_color)
			else:
				_name_label.remove_theme_color_override("font_color")
		else:
			_name_label.add_theme_color_override("font_color", _theme.name_color if _theme != null else Color.WHITE)
	if _portrait != null:
		_portrait.texture = _speaker.portrait if _speaker != null else null
		_portrait.visible = _portrait.texture != null
	if _portrait_frame != null:
		_portrait_frame.visible = _speaker != null and _speaker.portrait != null


# The current speaker's name as displayed (translated), or "".
func _speaker_name() -> String:
	if _speaker == null or _speaker.display_name == "":
		return ""
	if _resource != null and _resource.use_translation:
		return tr(_speaker.display_name)
	return _speaker.display_name


# Takes the inline tags out of `line` into _marks and returns the text to show.
# Each tag's position is counted on the text as Godot parses it, so BBCode
# around it never shifts it.
func _parse_tags(line: String) -> String:
	if line == _parsed_from:
		return _parsed_clean
	_parsed_from = line
	_parsed_clean = _strip_tags(line)
	return _parsed_clean


func _strip_tags(line: String) -> String:
	_marks.clear()
	if _tag_regex == null:
		_tag_regex = RegEx.create_from_string(_TAG_PATTERN)
	var found := _tag_regex.search_all(line)
	if found.is_empty():
		return line
	var mark := _free_mark(line)
	if mark == "":
		push_warning("DialogueView: inline tags ignored, the line uses every marker character.")
		return line
	var marked := ""
	var clean := ""
	var from := 0
	var kinds: Array[Dictionary] = []
	for m in found:
		var piece := line.substr(from, m.get_start() - from)
		marked += piece + mark
		clean += piece
		from = m.get_end()
		kinds.append(_tag_mark(m))
	marked += line.substr(from)
	clean += line.substr(from)
	_label.text = marked
	var parsed := _label.get_parsed_text()
	var n := 0
	var seen := 0
	for i in parsed.length():
		if parsed[i] == mark:
			if not kinds[n].is_empty():
				var tag := kinds[n]
				tag["at"] = i - seen
				_marks.append(tag)
			n += 1
			seen += 1
	return clean


static func _free_mark(line: String) -> String:
	for code in range(_MARK_FIRST, _MARK_LAST + 1):
		var c := char(code)
		if not line.contains(c):
			return c
	return ""


# What a matched tag does; empty for one with an unusable value.
static func _tag_mark(m: RegExMatch) -> Dictionary:
	if m.get_string(3) != "":
		return {"kind": "speed", "value": 1.0}
	var kind := m.get_string(1)
	var value := m.get_string(2).strip_edges()
	match kind:
		"wait":
			if value == "":
				return {"kind": "wait", "value": DEFAULT_WAIT}
			if value.is_valid_float() and value.to_float() >= 0.0:
				return {"kind": "wait", "value": value.to_float()}
		"speed":
			if value.is_valid_float() and value.to_float() > 0.0:
				return {"kind": "speed", "value": value.to_float()}
		"emit":
			if value != "":
				return {"kind": "emit", "value": value}
	push_warning("DialogueView: ignored inline tag '%s'." % m.get_string())
	return {}


func _set_current_line(line: String) -> void:
	_current_line = line
	_label.text = line
	_current_line_visible_length = _label.get_total_character_count()
	_label.visible_characters = 0
	if layout == Layout.BUBBLE:
		_fit_bubble()
	else:
		_place_screen_box()


# SCREEN: full width minus the margins, bottom edge position_margin.y above the
# view's bottom, as tall as its content. Set again for every line: content that
# changed while the box was hidden (it is cleared on close) leaves Godot's
# cached minimum size stale, and the box would keep an empty box's height.
func _place_screen_box() -> void:
	if _theme == null:
		return
	var m := _theme.position_margin
	_box.set_anchor_and_offset(SIDE_LEFT, 0.0, m.x)
	_box.set_anchor_and_offset(SIDE_RIGHT, 1.0, -m.x)
	_box.set_anchor_and_offset(SIDE_TOP, 1.0, -m.y)
	_box.set_anchor_and_offset(SIDE_BOTTOM, 1.0, -m.y)
	_box.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_box.update_minimum_size()


# BUBBLE: one line as wide as its text, wrapping at bubble_max_width.
func _fit_bubble() -> void:
	if _theme == null:
		return
	var font := _label.get_theme_font("normal_font")
	var font_size := _label.get_theme_font_size("normal_font_size")
	var text_width := font.get_multiline_string_size(_label.get_parsed_text(), HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	if _custom_box:
		_fit_custom_bubble(ceilf(text_width))
		return
	var style := _box.get_theme_stylebox("panel")
	var chrome := _theme.padding.x * 2.0 + style.get_margin(SIDE_LEFT) + style.get_margin(SIDE_RIGHT)
	if _portrait.visible:
		chrome += _portrait.custom_minimum_size.x + _content.get_theme_constant("separation")
	if _name_label.visible:
		# A long name widens a short line's bubble rather than overflowing it.
		text_width = maxf(text_width, _name_label.get_minimum_size().x)
	var room := maxf(_theme.bubble_max_width - chrome, 1.0)
	if text_width > room:
		_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_label.custom_minimum_size.x = room
	else:
		_label.autowrap_mode = TextServer.AUTOWRAP_OFF
		_label.custom_minimum_size.x = ceilf(text_width)
	_box.reset_size()
	_place_bubble()
	# The wrapped label only knows its height once it has its new width, which
	# happens on the next layout pass; shrink the box again then, or it keeps the
	# height measured at the old, narrower width.
	_shrink_bubble.call_deferred()


# A custom box's frame is unknown: lay the text out on one line, measure how
# much wider the whole box is, and wrap the text if that passes the limit.
func _fit_custom_bubble(text_width: float) -> void:
	_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	_label.custom_minimum_size.x = text_width
	var chrome := _box.get_combined_minimum_size().x - text_width
	var room := maxf(_theme.bubble_max_width - chrome, 1.0)
	if text_width > room:
		_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_label.custom_minimum_size.x = room
	_box.reset_size()
	_place_bubble()
	_shrink_bubble.call_deferred()


func _shrink_bubble() -> void:
	if layout != Layout.BUBBLE:
		return
	_box.reset_size()
	_place_bubble()


func _place_bubble() -> void:
	if layout != Layout.BUBBLE:
		return
	_box.position = Vector2(-_box.size.x / 2.0, -_box.size.y)
	_box.pivot_offset = _pivot()
	bubble_resized.emit(_box.size)


# Scale animations grow from the bubble's tail (bottom-centre) or the box centre.
func _pivot() -> Vector2:
	if layout == Layout.BUBBLE:
		return Vector2(_box.size.x / 2.0, _box.size.y)
	return _box.size / 2.0


func _clear_current_line() -> void:
	_speaker = null
	_apply_speaker()
	_marks.clear()
	_pending_events.clear()
	_parsed_from = ""
	_parsed_clean = ""
	_current_line = ""
	_current_line_visible_length = 0
	_label.text = ""
	_label.visible_characters = -1


static func _default_theme() -> DialogueTheme:
	return DialogueTheme.new()
