extends SceneTree
## Renders the default button glyphs of ss-gameforge-wired into
## addons/ss-gameforge-wired/glyphs/default/<glyph id>.png.
##
## Needs a rendering window (not --headless):
##   godot --path . -s res://tools/wired_glyphs/generate_glyphs.gd
## Then open the editor once (or run with --import) so the PNGs get imported.
##
## Everything is drawn here with shapes and Godot's built-in font, so the
## images carry no third-party license.

const OUT_DIR := "res://addons/ss-gameforge-wired/glyphs/default"
const H := 96

const C_BASE := Color("2b2f3a")
const C_EDGE := Color("1a1d24")
const C_RIM := Color("4a5163")
const C_TEXT := Color("f2f3f5")
const C_DIM := Color("8d93a3")
const XBOX_COLORS := {"a": Color("5cb85c"), "b": Color("e2483d"), "x": Color("3b82d6"), "y": Color("f0b429")}
const PS_COLORS := {"cross": Color("7ea6e8"), "circle": Color("ea6f7a"), "square": Color("e08cc6"), "triangle": Color("4cc9a0")}
const FAMILY_PREFIX := ["pad", "xbox", "ps", "switch"]
const KEY_SHORT := {
	"Escape": "Esc", "Backspace": "Back", "PageUp": "PgUp", "PageDown": "PgDn",
	"CapsLock": "Caps", "Insert": "Ins", "Delete": "Del", "Comma": ",", "Period": ".",
	"Slash": "/", "Semicolon": ";", "Apostrophe": "'", "BracketLeft": "[",
	"BracketRight": "]", "Minus": "-", "Equal": "=", "BackSlash": "\\", "QuoteLeft": "`",
}


class Canvas extends Control:
	var spec: Dictionary = {}
	var painter: Callable

	func _draw() -> void:
		painter.call(self, spec)


var _vp: SubViewport
var _canvas: Canvas
var _font: Font
var _count := 0


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	_font = ThemeDB.fallback_font
	_vp = SubViewport.new()
	_vp.transparent_bg = true
	_vp.disable_3d = true
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(_vp)
	_canvas = Canvas.new()
	_canvas.painter = _paint
	_vp.add_child(_canvas)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))

	for spec in _pad_specs():
		await _render(spec)
	for spec in _mouse_specs():
		await _render(spec)
	for spec in _key_specs():
		await _render(spec)
	print("generated %d glyphs into %s" % [_count, OUT_DIR])
	quit()


func _render(spec: Dictionary) -> void:
	var w: int = spec.get("width", H)
	_vp.size = Vector2i(w, H)
	_canvas.size = Vector2(w, H)
	_canvas.spec = spec
	_canvas.queue_redraw()
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := _vp.get_texture().get_image()
	img.save_png(ProjectSettings.globalize_path(OUT_DIR.path_join(spec["id"] + ".png")))
	_count += 1


# ---------------------------------------------------------------- specs

func _pad_specs() -> Array:
	var specs: Array = []
	var buttons := [
		JOY_BUTTON_A, JOY_BUTTON_B, JOY_BUTTON_X, JOY_BUTTON_Y,
		JOY_BUTTON_LEFT_SHOULDER, JOY_BUTTON_RIGHT_SHOULDER,
		JOY_BUTTON_BACK, JOY_BUTTON_START, JOY_BUTTON_GUIDE,
		JOY_BUTTON_LEFT_STICK, JOY_BUTTON_RIGHT_STICK,
		JOY_BUTTON_DPAD_UP, JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_DPAD_RIGHT,
	]
	var face_pos := {JOY_BUTTON_A: "bottom", JOY_BUTTON_B: "right", JOY_BUTTON_X: "left", JOY_BUTTON_Y: "top"}
	for family in 4:
		for button in buttons:
			var b := GWBinding.from_joy_button(button)
			var spec := {"id": b.get_glyph_ids(family)[0], "family": family,
				"label": b.get_display_name(family).trim_prefix("Pad ")}
			if face_pos.has(button):
				spec["kind"] = "face"
				spec["pos"] = face_pos[button]
				spec["name"] = (b.get_glyph_ids(family)[0] as String).trim_prefix(FAMILY_PREFIX[family] + "_")
			elif button in [JOY_BUTTON_LEFT_SHOULDER, JOY_BUTTON_RIGHT_SHOULDER]:
				spec["kind"] = "shoulder"
			elif button in [JOY_BUTTON_BACK, JOY_BUTTON_START]:
				spec["kind"] = "pill"
			elif button == JOY_BUTTON_GUIDE:
				spec["kind"] = "guide"
			elif button in [JOY_BUTTON_LEFT_STICK, JOY_BUTTON_RIGHT_STICK]:
				spec["kind"] = "stick_press"
			else:
				spec["kind"] = "dpad"
				spec["dir"] = {JOY_BUTTON_DPAD_UP: "up", JOY_BUTTON_DPAD_DOWN: "down",
					JOY_BUTTON_DPAD_LEFT: "left", JOY_BUTTON_DPAD_RIGHT: "right"}[button]
			specs.append(spec)
		for axis in [JOY_AXIS_TRIGGER_LEFT, JOY_AXIS_TRIGGER_RIGHT]:
			var t := GWBinding.from_joy_axis(axis)
			specs.append({"id": t.get_glyph_ids(family)[0], "kind": "trigger", "family": family,
				"label": t.get_display_name(family).trim_prefix("Pad ")})
		for axis in [JOY_AXIS_LEFT_X, JOY_AXIS_LEFT_Y, JOY_AXIS_RIGHT_X, JOY_AXIS_RIGHT_Y]:
			for dir in [1.0, -1.0]:
				var s := GWBinding.from_joy_axis(axis, dir)
				var horizontal: bool = axis == JOY_AXIS_LEFT_X or axis == JOY_AXIS_RIGHT_X
				var arrow := ("right" if dir > 0 else "left") if horizontal else ("down" if dir > 0 else "up")
				var left: bool = axis == JOY_AXIS_LEFT_X or axis == JOY_AXIS_LEFT_Y
				specs.append({"id": s.get_glyph_ids(family)[0], "kind": "stick", "family": family,
					"dir": arrow, "label": "L" if left else "R"})
	return specs


func _mouse_specs() -> Array:
	var specs: Array = []
	for pair in [[MOUSE_BUTTON_LEFT, "left"], [MOUSE_BUTTON_RIGHT, "right"], [MOUSE_BUTTON_MIDDLE, "middle"],
			[MOUSE_BUTTON_WHEEL_UP, "wheel_up"], [MOUSE_BUTTON_WHEEL_DOWN, "wheel_down"]]:
		var b := GWBinding.from_mouse_button(pair[0])
		specs.append({"id": b.get_glyph_ids()[0], "kind": "mouse", "part": pair[1]})
	return specs


func _key_specs() -> Array:
	var keys: Array = []
	for code in range(KEY_A, KEY_Z + 1):
		keys.append(code)
	for code in range(KEY_0, KEY_9 + 1):
		keys.append(code)
	for code in range(KEY_F1, KEY_F12 + 1):
		keys.append(code)
	keys.append_array([KEY_SPACE, KEY_ENTER, KEY_ESCAPE, KEY_TAB, KEY_SHIFT, KEY_CTRL, KEY_ALT,
		KEY_META, KEY_BACKSPACE, KEY_UP, KEY_DOWN, KEY_LEFT, KEY_RIGHT, KEY_INSERT, KEY_DELETE,
		KEY_HOME, KEY_END, KEY_PAGEUP, KEY_PAGEDOWN, KEY_CAPSLOCK, KEY_COMMA, KEY_PERIOD,
		KEY_SLASH, KEY_SEMICOLON, KEY_APOSTROPHE, KEY_BRACKETLEFT, KEY_BRACKETRIGHT, KEY_MINUS,
		KEY_EQUAL, KEY_BACKSLASH, KEY_QUOTELEFT])
	var specs: Array = []
	for code in keys:
		var name := OS.get_keycode_string(code)
		var id := "key_" + name.to_lower().replace(" ", "_")
		var spec := {"id": id, "kind": "key", "label": KEY_SHORT.get(name, name)}
		match code:
			KEY_UP: spec["arrow"] = "up"
			KEY_DOWN: spec["arrow"] = "down"
			KEY_LEFT: spec["arrow"] = "left"
			KEY_RIGHT: spec["arrow"] = "right"
		var size := 40 if (spec["label"] as String).length() == 1 else 30
		spec["size"] = size
		var text_w := _font.get_string_size(spec["label"], HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
		spec["width"] = maxi(H, int(ceil(text_w)) + 44) if not spec.has("arrow") else H
		specs.append(spec)
	return specs


# ---------------------------------------------------------------- painting

func _paint(c: Control, s: Dictionary) -> void:
	match s["kind"]:
		"face": _face(c, s)
		"shoulder": _shoulder(c, s)
		"trigger": _trigger(c, s)
		"pill": _pill(c, s)
		"guide": _guide(c, s)
		"stick_press": _stick_press(c, s)
		"stick": _stick(c, s)
		"dpad": _dpad(c, s)
		"mouse": _mouse(c, s)
		"key": _key(c, s)


func _text(c: Control, text: String, center: Vector2, size: int, color := C_TEXT) -> void:
	var sz := _font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size)
	var pos := Vector2(center.x - sz.x / 2.0, center.y + (_font.get_ascent(size) - _font.get_descent(size)) / 2.0)
	c.draw_string(_font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)


func _rounded(c: Control, rect: Rect2, radius: float, fill: Color, border := Color.TRANSPARENT, bw := 0) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill
	sb.set_corner_radius_all(int(radius))
	sb.anti_aliasing = true
	if bw > 0:
		sb.border_color = border
		sb.set_border_width_all(bw)
	sb.draw(c.get_canvas_item(), rect)


func _disc(c: Control, center: Vector2, r: float, fill: Color) -> void:
	c.draw_circle(center, r + 3, C_EDGE, true, -1.0, true)
	c.draw_circle(center, r, fill, true, -1.0, true)


# A glossy button: dark rim, radial shading and a soft highlight on top.
func _glossy(c: Control, center: Vector2, r: float, base: Color) -> void:
	c.draw_circle(center, r + 4, Color("0b0c10"), true, -1.0, true)
	var steps := 18
	var hi := center + Vector2(0, -r * 0.3)
	for i in steps:
		var t := float(i) / steps
		var col := base.darkened(0.3).lerp(base.lightened(0.12), t)
		c.draw_circle(center.lerp(hi, t), r * (1.0 - t * 0.75), col, true, -1.0, true)
	for k in 4:
		var f := 1.0 - k * 0.2
		_ellipse(c, center + Vector2(0, -r * 0.52), Vector2(r * 0.6 * f, r * 0.24 * f), Color(1, 1, 1, 0.05))


func _ellipse(c: Control, center: Vector2, radii: Vector2, color: Color) -> void:
	var pts := PackedVector2Array()
	for i in 40:
		var a := TAU * i / 40.0
		pts.append(center + Vector2(cos(a) * radii.x, sin(a) * radii.y))
	c.draw_colored_polygon(pts, color)


func _shadow_text(c: Control, text: String, center: Vector2, size: int, color: Color) -> void:
	_text(c, text, center + Vector2(0, 2), size, Color(0, 0, 0, 0.45))
	_text(c, text, center, size, color)


# GameCube-style bean around the big A button.
func _bean(c: Control, center: Vector2, arc_center: Vector2, from_deg: float, to_deg: float, color: Color) -> void:
	var a0 := deg_to_rad(from_deg)
	var a1 := deg_to_rad(to_deg)
	var rad := center.distance_to(arc_center)
	c.draw_arc(arc_center, rad, a0, a1, 32, Color("0b0c10"), 36, true)
	for a in [a0, a1]:
		c.draw_circle(arc_center + Vector2(cos(a), sin(a)) * rad, 18, Color("0b0c10"), true, -1.0, true)
	c.draw_arc(arc_center, rad, a0, a1, 32, color, 28, true)
	for a in [a0, a1]:
		c.draw_circle(arc_center + Vector2(cos(a), sin(a)) * rad, 14, color, true, -1.0, true)
	c.draw_arc(arc_center, rad + 6, a0 + 0.15, a1 - 0.15, 24, Color(1, 1, 1, 0.25), 5, true)


func _face(c: Control, s: Dictionary) -> void:
	var center := Vector2(H, H) / 2.0
	var family: int = s["family"]
	match family:
		1: # Xbox: glossy black button, coloured letter
			_glossy(c, center, 40, Color("1d1f25"))
			_shadow_text(c, s["label"], center, 50, XBOX_COLORS.get(s["name"], C_TEXT))
		2: # PlayStation: glossy silver button, dark tinted symbol
			_glossy(c, center, 40, Color("c4c8d0"))
			var col: Color = (PS_COLORS[s["name"]] as Color).darkened(0.35)
			for pass_i in 2:
				var off := Vector2(0, 2) if pass_i == 0 else Vector2.ZERO
				var cc := center + off
				var draw_col := Color(0, 0, 0, 0.3) if pass_i == 0 else col
				match s["name"]:
					"cross":
						c.draw_line(cc + Vector2(-17, -17), cc + Vector2(17, 17), draw_col, 8, true)
						c.draw_line(cc + Vector2(17, -17), cc + Vector2(-17, 17), draw_col, 8, true)
					"circle":
						c.draw_arc(cc, 19, 0, TAU, 48, draw_col, 8, true)
					"square":
						c.draw_rect(Rect2(cc - Vector2(17, 17), Vector2(34, 34)), draw_col, false, 8)
					"triangle":
						var pts := PackedVector2Array([cc + Vector2(0, -21), cc + Vector2(21, 15), cc + Vector2(-21, 15), cc + Vector2(0, -21)])
						c.draw_polyline(pts, draw_col, 8, true)
		3: # Nintendo, GameCube style
			match s["name"]:
				"a": # big green A
					_glossy(c, center, 42, Color("2fb34a"))
					_shadow_text(c, "A", center, 52, C_TEXT)
				"b": # smaller red B
					_glossy(c, center, 32, Color("d8333a"))
					_shadow_text(c, "B", center, 40, C_TEXT)
				"x": # bean over the top
					_bean(c, center + Vector2(0, -8), center + Vector2(0, 26), -150, -30, Color("c9ccd3"))
					_shadow_text(c, "X", center + Vector2(0, -8), 30, Color("2b2f3a"))
				_: # "y": bean on the left
					_bean(c, center + Vector2(-8, 0), center + Vector2(26, 0), 120, 240, Color("c9ccd3"))
					_shadow_text(c, "Y", center + Vector2(-8, 0), 30, Color("2b2f3a"))
		_: # Generic: glossy dark button, the pressed position lit
			_glossy(c, center, 40, C_BASE)
			var offsets := {"top": Vector2(0, -20), "bottom": Vector2(0, 20), "left": Vector2(-20, 0), "right": Vector2(20, 0)}
			for p in offsets:
				var lit: bool = p == s["pos"]
				c.draw_circle(center + offsets[p], 10 if lit else 8, C_TEXT if lit else C_RIM, true, -1.0, true)


func _shoulder(c: Control, s: Dictionary) -> void:
	var gc: bool = s["family"] == 3
	_rounded(c, Rect2(6, 24, H - 12, 48), 14, Color("a7abb5") if gc else C_BASE, C_EDGE, 3)
	_text(c, s["label"], Vector2(H / 2.0, 48), 32, Color("2b2f3a") if gc else C_TEXT)


func _trigger(c: Control, s: Dictionary) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("6a4bc7") if s["family"] == 3 else C_BASE
	sb.border_color = C_EDGE
	sb.set_border_width_all(3)
	sb.corner_radius_top_left = 30
	sb.corner_radius_top_right = 30
	sb.corner_radius_bottom_left = 10
	sb.corner_radius_bottom_right = 10
	sb.anti_aliasing = true
	sb.draw(c.get_canvas_item(), Rect2(14, 8, H - 28, H - 16))
	_text(c, s["label"], Vector2(H / 2.0, H / 2.0 + 4), 30)


func _pill(c: Control, s: Dictionary) -> void:
	var label: String = s["label"]
	if s["family"] == 1 and label in ["Menu", "View"]:
		var center := Vector2(H, H) / 2.0
		_glossy(c, center, 34, Color("1d1f25"))
		if label == "Menu":
			for dy in [-9, 0, 9]:
				c.draw_line(center + Vector2(-13, dy), center + Vector2(13, dy), C_TEXT, 4, true)
		else:
			_rounded(c, Rect2(center + Vector2(-14, -12), Vector2(18, 16)), 3, Color.TRANSPARENT, C_TEXT, 3)
			_rounded(c, Rect2(center + Vector2(-4, -4), Vector2(18, 16)), 3, Color("1d1f25"), C_TEXT, 3)
		return
	var size := 40 if label.length() == 1 else (22 if label.length() > 5 else 26)
	_rounded(c, Rect2(4, 28, H - 8, 40), 20, C_BASE, C_EDGE, 3)
	_text(c, label, Vector2(H / 2.0, 48), size)


func _guide(c: Control, s: Dictionary) -> void:
	var center := Vector2(H, H) / 2.0
	_disc(c, center, 40, C_BASE)
	c.draw_arc(center, 30, 0, TAU, 48, C_RIM, 3, true)
	var label: String = s["label"]
	_text(c, label, center, 26 if label.length() > 2 else 32)


func _stick_press(c: Control, s: Dictionary) -> void:
	var center := Vector2(H, H) / 2.0
	_disc(c, center, 40, C_BASE)
	c.draw_circle(center, 26, C_RIM, true, -1.0, true)
	_text(c, s["label"], center, 26)


func _stick(c: Control, s: Dictionary) -> void:
	var center := Vector2(H, H) / 2.0
	_disc(c, center, 40, C_BASE)
	c.draw_circle(center, 18, C_RIM, true, -1.0, true)
	_text(c, s["label"], center, 22)
	var dirs := {"up": Vector2.UP, "down": Vector2.DOWN, "left": Vector2.LEFT, "right": Vector2.RIGHT}
	var d: Vector2 = dirs[s["dir"]]
	var tip := center + d * 36
	var side := Vector2(-d.y, d.x) * 9
	var base := center + d * 25
	c.draw_colored_polygon(PackedVector2Array([tip, base + side, base - side]), C_TEXT)


func _dpad(c: Control, s: Dictionary) -> void:
	var center := Vector2(H, H) / 2.0
	var arm := 26.0
	var half := 14.0
	var rects := {
		"up": Rect2(center.x - half, center.y - half - arm, half * 2, arm),
		"down": Rect2(center.x - half, center.y + half, half * 2, arm),
		"left": Rect2(center.x - half - arm, center.y - half, arm, half * 2),
		"right": Rect2(center.x + half, center.y - half, arm, half * 2),
	}
	c.draw_rect(Rect2(center.x - half - arm - 3, center.y - half - 3, (half + arm) * 2 + 6, half * 2 + 6), C_EDGE)
	c.draw_rect(Rect2(center.x - half - 3, center.y - half - arm - 3, half * 2 + 6, (half + arm) * 2 + 6), C_EDGE)
	c.draw_rect(Rect2(center - Vector2(half, half), Vector2(half, half) * 2), C_BASE)
	for d in rects:
		c.draw_rect(rects[d], C_TEXT if d == s["dir"] else C_BASE)


func _mouse(c: Control, s: Dictionary) -> void:
	var body := Rect2(H / 2.0 - 26, 8, 52, 80)
	_rounded(c, body, 26, C_BASE, C_EDGE, 3)
	var mid := H / 2.0
	var part: String = s["part"]
	if part == "left":
		_rounded(c, Rect2(body.position.x + 4, body.position.y + 4, 21, 32), 18, C_TEXT)
	elif part == "right":
		_rounded(c, Rect2(mid + 1, body.position.y + 4, 21, 32), 18, C_TEXT)
	c.draw_line(Vector2(mid, body.position.y + 3), Vector2(mid, body.position.y + 38), C_EDGE, 3)
	c.draw_line(Vector2(body.position.x + 3, body.position.y + 38), Vector2(body.end.x - 3, body.position.y + 38), C_EDGE, 3)
	var wheel_lit := part == "middle"
	_rounded(c, Rect2(mid - 5, body.position.y + 12, 10, 18), 5, C_TEXT if wheel_lit else C_RIM)
	if part in ["wheel_up", "wheel_down"]:
		var up := part == "wheel_up"
		var y := 62.0
		var tip := Vector2(mid, y - 12 if up else y + 12)
		var b1 := Vector2(mid - 11, y + (6 if up else -6))
		var b2 := Vector2(mid + 11, y + (6 if up else -6))
		c.draw_colored_polygon(PackedVector2Array([tip, b1, b2]), C_TEXT)


func _key(c: Control, s: Dictionary) -> void:
	var w: float = s.get("width", H)
	_rounded(c, Rect2(4, 10, w - 8, H - 14), 14, C_EDGE)
	_rounded(c, Rect2(4, 6, w - 8, H - 20), 14, C_BASE, C_RIM, 2)
	var center := Vector2(w / 2.0, (H - 14) / 2.0 + 6)
	if s.has("arrow"):
		var dirs := {"up": Vector2.UP, "down": Vector2.DOWN, "left": Vector2.LEFT, "right": Vector2.RIGHT}
		var d: Vector2 = dirs[s["arrow"]]
		var tip := center + d * 18
		var side := Vector2(-d.y, d.x) * 16
		var base := center - d * 10
		c.draw_colored_polygon(PackedVector2Array([tip, base + side, base - side]), C_TEXT)
	else:
		_text(c, s["label"], center, s["size"])
