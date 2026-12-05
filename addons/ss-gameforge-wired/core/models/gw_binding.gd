@tool
## Atom of the input system. Represents a single physical input.
## Bindings do not know which action they belong to.
extends Resource
class_name GWBinding

## Type of physical input this binding represents.
enum BindingType { KEY, MOUSE_BUTTON, JOY_BUTTON, JOY_AXIS }

## Type of physical input.
@export var type: BindingType = BindingType.KEY
## Device ID. -1 = any gamepad or keyboard/mouse. >= 0 = specific gamepad.
@export var device_id: int = -1
## Keyboard key (only when type == KEY), as a physical position on a US QWERTY
## layout: KEY_W is the key above S on any layout (Z on AZERTY).
@export var key_code: Key = KEY_NONE
## Mouse button (only when type == MOUSE_BUTTON).
@export var mouse_button: MouseButton = MOUSE_BUTTON_NONE
## Gamepad button (only when type == JOY_BUTTON).
@export var joy_button: JoyButton = JOY_BUTTON_INVALID
## Gamepad axis (only when type == JOY_AXIS).
@export var joy_axis: JoyAxis = JOY_AXIS_INVALID
## Axis direction: +1.0 (positive side) or -1.0 (negative side).
@export var axis_direction: float = 1.0
## Minimum axis magnitude to consider the binding active.
@export var deadzone: float = 0.2


# --- Factories ---

## Creates a binding from a keyboard key position (physical keycode, US QWERTY names).
static func from_key(p_key_code: Key) -> GWBinding:
	var b := GWBinding.new()
	b.type = BindingType.KEY
	b.key_code = p_key_code
	return b


## Creates a binding from a gamepad button. device_id = -1 matches any gamepad.
static func from_joy_button(p_joy_button: JoyButton, p_device_id: int = -1) -> GWBinding:
	var b := GWBinding.new()
	b.type = BindingType.JOY_BUTTON
	b.joy_button = p_joy_button
	b.device_id = p_device_id
	return b


## Creates a binding from a gamepad axis. axis_direction is +1.0 or -1.0.
static func from_joy_axis(p_joy_axis: JoyAxis, p_axis_direction: float = 1.0, p_device_id: int = -1) -> GWBinding:
	var b := GWBinding.new()
	b.type = BindingType.JOY_AXIS
	b.joy_axis = p_joy_axis
	b.axis_direction = p_axis_direction
	b.device_id = p_device_id
	return b


## Creates a binding from a mouse button.
static func from_mouse_button(p_mouse_button: MouseButton) -> GWBinding:
	var b := GWBinding.new()
	b.type = BindingType.MOUSE_BUTTON
	b.mouse_button = p_mouse_button
	return b


## Binding for the input an event comes from, as rebinding captures it: a key
## press (physical position), mouse button press, pad button press, or pad
## axis pushed past half way. null for anything else (releases, echoes, small
## stick moves). Pad bindings use device_id -1 (any pad).
static func from_event(event: InputEvent) -> GWBinding:
	if event is InputEventKey:
		var ev := event as InputEventKey
		if ev.is_pressed() and not ev.is_echo():
			return from_key(ev.physical_keycode if ev.physical_keycode != KEY_NONE else ev.keycode)
	elif event is InputEventMouseButton:
		var ev := event as InputEventMouseButton
		if ev.is_pressed():
			return from_mouse_button(ev.button_index)
	elif event is InputEventJoypadButton:
		var ev := event as InputEventJoypadButton
		if ev.is_pressed():
			return from_joy_button(ev.button_index)
	elif event is InputEventJoypadMotion:
		var ev := event as InputEventJoypadMotion
		if absf(ev.axis_value) > 0.5:
			return from_joy_axis(ev.axis, 1.0 if ev.axis_value > 0.0 else -1.0)
	return null


# --- Button labels ---

## When true, face buttons follow the letter printed on the pad instead of its
## position: a JOY_BUTTON_X binding reads the button labeled X. Only Nintendo
## pads differ (A/B and X/Y swapped), so only they change. Off by default:
## position is what SDL, Steam and most games use. Set it through
## GWInputManager.use_button_labels or GWConfig.use_button_labels.
static var use_button_labels := false

# Device ids of connected Nintendo-family pads, kept by GWInputManager.
static var _label_swapped_pads: Dictionary = {}

const _LABEL_SWAP := {
	JOY_BUTTON_A: JOY_BUTTON_B, JOY_BUTTON_B: JOY_BUTTON_A,
	JOY_BUTTON_X: JOY_BUTTON_Y, JOY_BUTTON_Y: JOY_BUTTON_X,
}


## Records a pad's family so labels mode knows whether to swap its buttons.
static func set_pad_family(p_device_id: int, family: int) -> void:
	if family == 3:  # GWDevice.PadFamily.SWITCH
		_label_swapped_pads[p_device_id] = true
	else:
		_label_swapped_pads.erase(p_device_id)


## Converts between a button index on a device and the binding's button.
## The swap is its own inverse, so it works both ways: physical index of a
## binding, or binding for a physical press (rebinding).
static func label_button(button: JoyButton, p_device_id: int) -> JoyButton:
	if use_button_labels and _label_swapped_pads.has(p_device_id) and _LABEL_SWAP.has(button):
		return _LABEL_SWAP[button]
	return button


## Physical button index this binding reads on a device.
func button_on(p_device_id: int) -> JoyButton:
	return label_button(joy_button, p_device_id)


# --- Evaluation ---

## Returns true if the given InputEvent matches this binding's configuration.
func matches_event(event: InputEvent) -> bool:
	match type:
		BindingType.KEY:
			if event is InputEventKey:
				return (event as InputEventKey).physical_keycode == key_code
		BindingType.MOUSE_BUTTON:
			if event is InputEventMouseButton:
				return (event as InputEventMouseButton).button_index == mouse_button
		BindingType.JOY_BUTTON:
			if event is InputEventJoypadButton:
				var ev := event as InputEventJoypadButton
				return (device_id < 0 or device_id == ev.device) and ev.button_index == button_on(ev.device)
		BindingType.JOY_AXIS:
			if event is InputEventJoypadMotion:
				var ev := event as InputEventJoypadMotion
				var dir := 1.0 if ev.axis_value > 0.0 else -1.0
				return (device_id < 0 or device_id == ev.device) and ev.axis == joy_axis and dir == axis_direction
	return false


## Returns true if the event comes from the physical input this binding reads,
## whatever its value. Unlike matches_event(), a JOY_AXIS binding matches motion
## on its axis in either direction, including the return to 0 — which is what
## edge detection needs to notice a release.
func matches_input(event: InputEvent) -> bool:
	if type == BindingType.JOY_AXIS and event is InputEventJoypadMotion:
		var ev := event as InputEventJoypadMotion
		return (device_id < 0 or device_id == ev.device) and ev.axis == joy_axis
	return matches_event(event)


## Returns true if this binding is currently held.
## assigned_devices is the list of int device IDs owned by the querying player.
func is_pressed(assigned_devices: Array) -> bool:
	return get_strength(assigned_devices) > 0.0


## Returns the current input strength in [0.0, 1.0].
## assigned_devices is the list of int device IDs owned by the querying player.
func get_strength(assigned_devices: Array) -> float:
	match type:
		BindingType.KEY:
			if not assigned_devices.has(-1):
				return 0.0
			return 1.0 if Input.is_physical_key_pressed(key_code) else 0.0
		BindingType.MOUSE_BUTTON:
			if not assigned_devices.has(-1):
				return 0.0
			return 1.0 if Input.is_mouse_button_pressed(mouse_button) else 0.0
		BindingType.JOY_BUTTON:
			for dev_id in assigned_devices:
				if (dev_id as int) < 0:
					continue
				if device_id >= 0 and device_id != dev_id:
					continue
				if Input.is_joy_button_pressed(dev_id, button_on(dev_id)):
					return 1.0
			return 0.0
		BindingType.JOY_AXIS:
			var best := 0.0
			for dev_id in assigned_devices:
				if (dev_id as int) < 0:
					continue
				if device_id >= 0 and device_id != dev_id:
					continue
				var raw := Input.get_joy_axis(dev_id, joy_axis)
				var directed := raw * axis_direction
				if directed > deadzone:
					best = maxf(best, directed)
			return best
	return 0.0


## Display servers that implement keyboard_get_label_from_physical(). Elsewhere
## (headless, mobile, web) the call logs an error, so the US QWERTY name is used.
const _LAYOUT_AWARE_SERVERS: Array[String] = ["Windows", "macOS", "X11", "Wayland"]


# Pad button names per family: [glyph id, label] for GENERIC, XBOX, PLAYSTATION,
# SWITCH. Switch names follow the button's position (Godot's A is the bottom
# button, which Nintendo labels B), unless use_button_labels is on.
const _PAD_BUTTONS := {
	JOY_BUTTON_A:              [["a", "A"], ["a", "A"], ["cross", "Cross"], ["b", "B"]],
	JOY_BUTTON_B:              [["b", "B"], ["b", "B"], ["circle", "Circle"], ["a", "A"]],
	JOY_BUTTON_X:              [["x", "X"], ["x", "X"], ["square", "Square"], ["y", "Y"]],
	JOY_BUTTON_Y:              [["y", "Y"], ["y", "Y"], ["triangle", "Triangle"], ["x", "X"]],
	JOY_BUTTON_LEFT_SHOULDER:  [["lb", "LB"], ["lb", "LB"], ["l1", "L1"], ["l", "L"]],
	JOY_BUTTON_RIGHT_SHOULDER: [["rb", "RB"], ["rb", "RB"], ["r1", "R1"], ["r", "R"]],
	JOY_BUTTON_BACK:           [["back", "Back"], ["view", "View"], ["share", "Share"], ["minus", "-"]],
	JOY_BUTTON_START:          [["start", "Start"], ["menu", "Menu"], ["options", "Options"], ["plus", "+"]],
	JOY_BUTTON_GUIDE:          [["guide", "Guide"], ["guide", "Xbox"], ["ps", "PS"], ["home", "Home"]],
	JOY_BUTTON_LEFT_STICK:     [["ls", "LS"], ["ls", "LS"], ["l3", "L3"], ["ls", "LS"]],
	JOY_BUTTON_RIGHT_STICK:    [["rs", "RS"], ["rs", "RS"], ["r3", "R3"], ["rs", "RS"]],
	JOY_BUTTON_DPAD_UP:        [["dpad_up", "D-Up"], ["dpad_up", "D-Up"], ["dpad_up", "D-Up"], ["dpad_up", "D-Up"]],
	JOY_BUTTON_DPAD_DOWN:      [["dpad_down", "D-Down"], ["dpad_down", "D-Down"], ["dpad_down", "D-Down"], ["dpad_down", "D-Down"]],
	JOY_BUTTON_DPAD_LEFT:      [["dpad_left", "D-Left"], ["dpad_left", "D-Left"], ["dpad_left", "D-Left"], ["dpad_left", "D-Left"]],
	JOY_BUTTON_DPAD_RIGHT:     [["dpad_right", "D-Right"], ["dpad_right", "D-Right"], ["dpad_right", "D-Right"], ["dpad_right", "D-Right"]],
}
const _PAD_TRIGGERS := {
	JOY_AXIS_TRIGGER_LEFT:  [["lt", "LT"], ["lt", "LT"], ["l2", "L2"], ["zl", "ZL"]],
	JOY_AXIS_TRIGGER_RIGHT: [["rt", "RT"], ["rt", "RT"], ["r2", "R2"], ["zr", "ZR"]],
}
const _FAMILY_PREFIX := ["pad", "xbox", "ps", "switch"]


## Returns a human-readable label: "Space", "Pad A", "Pad LX +", "Mouse L", etc.
## Pass a GWDevice.PadFamily to name pad inputs the way that pad prints them:
## "Pad Cross", "Pad ZL", "Pad LS →".
func get_display_name(family: int = -1) -> String:
	if family >= 0 and (type == BindingType.JOY_BUTTON or type == BindingType.JOY_AXIS):
		var label := _pad_entry(family)[1] as String
		if label != "":
			return "Pad " + label
	match type:
		BindingType.KEY:
			# Label of the key at this position on the user's current layout.
			var label := key_code
			if _LAYOUT_AWARE_SERVERS.has(DisplayServer.get_name()):
				var local := DisplayServer.keyboard_get_label_from_physical(key_code)
				if local != KEY_NONE:
					label = local
			return OS.get_keycode_string(label)
		BindingType.MOUSE_BUTTON:
			match mouse_button:
				MOUSE_BUTTON_LEFT:       return "Mouse L"
				MOUSE_BUTTON_RIGHT:      return "Mouse R"
				MOUSE_BUTTON_MIDDLE:     return "Mouse M"
				MOUSE_BUTTON_WHEEL_UP:   return "Wheel Up"
				MOUSE_BUTTON_WHEEL_DOWN: return "Wheel Down"
				_: return "Mouse %d" % mouse_button
		BindingType.JOY_BUTTON:
			return "Pad " + _joy_button_name(joy_button)
		BindingType.JOY_AXIS:
			var dir_str := "+" if axis_direction > 0.0 else "-"
			return "Pad %s %s" % [_joy_axis_name(joy_axis), dir_str]
	return "Unknown"


## Glyph ids for this binding, most specific first: the family's own id
## ("ps_cross") then the generic pad id ("pad_a"). Keyboard and mouse have one
## ("key_w", "mouse_left"). GWGlyphSet looks textures up by these ids.
func get_glyph_ids(family: int = 0) -> PackedStringArray:
	match type:
		BindingType.KEY:
			# The label on the player's layout first (Z on AZERTY), then the US name.
			var ids := PackedStringArray()
			if _LAYOUT_AWARE_SERVERS.has(DisplayServer.get_name()):
				var local := DisplayServer.keyboard_get_label_from_physical(key_code)
				if local != KEY_NONE and local != key_code:
					ids.append("key_" + OS.get_keycode_string(local).to_lower().replace(" ", "_"))
			ids.append("key_" + OS.get_keycode_string(key_code).to_lower().replace(" ", "_"))
			return ids
		BindingType.MOUSE_BUTTON:
			var m := {
				MOUSE_BUTTON_LEFT: "left", MOUSE_BUTTON_RIGHT: "right", MOUSE_BUTTON_MIDDLE: "middle",
				MOUSE_BUTTON_WHEEL_UP: "wheel_up", MOUSE_BUTTON_WHEEL_DOWN: "wheel_down",
			}
			return PackedStringArray(["mouse_" + str(m.get(mouse_button, mouse_button))])
	var ids := PackedStringArray()
	var fam := clampi(family, 0, 3)
	var own := _pad_entry(fam)[0] as String
	if own != "":
		ids.append("%s_%s" % [_FAMILY_PREFIX[fam], own])
	var generic := _pad_entry(0)[0] as String
	if generic != "" and fam != 0:
		ids.append("pad_" + generic)
	return ids


# [glyph id, label] of a pad input for a family; ["", ""] when unnamed.
func _pad_entry(family: int) -> Array:
	var fam := clampi(family, 0, 3)
	if type == BindingType.JOY_BUTTON and _PAD_BUTTONS.has(joy_button):
		if use_button_labels and fam == 3 and _LABEL_SWAP.has(joy_button):
			return _PAD_BUTTONS[joy_button][1]  # the letter itself: X is X
		return _PAD_BUTTONS[joy_button][fam]
	if type == BindingType.JOY_AXIS:
		if _PAD_TRIGGERS.has(joy_axis):
			return _PAD_TRIGGERS[joy_axis][fam]
		var stick := ""
		match joy_axis:
			JOY_AXIS_LEFT_X, JOY_AXIS_LEFT_Y: stick = "ls"
			JOY_AXIS_RIGHT_X, JOY_AXIS_RIGHT_Y: stick = "rs"
		if stick != "":
			var horizontal := joy_axis == JOY_AXIS_LEFT_X or joy_axis == JOY_AXIS_RIGHT_X
			var dir := ""
			var arrow := ""
			if horizontal:
				dir = "right" if axis_direction > 0.0 else "left"
				arrow = "→" if axis_direction > 0.0 else "←"
			else:
				dir = "down" if axis_direction > 0.0 else "up"
				arrow = "↓" if axis_direction > 0.0 else "↑"
			var stick_label := stick.to_upper()
			if fam == 2:
				stick_label = "L3" if stick == "ls" else "R3"
			return ["%s_%s" % [stick, dir], "%s %s" % [stick_label, arrow]]
	return ["", ""]


static func _joy_button_name(button: JoyButton) -> String:
	match button:
		JOY_BUTTON_A:              return "A"
		JOY_BUTTON_B:              return "B"
		JOY_BUTTON_X:              return "X"
		JOY_BUTTON_Y:              return "Y"
		JOY_BUTTON_LEFT_SHOULDER:  return "LB"
		JOY_BUTTON_RIGHT_SHOULDER: return "RB"
		JOY_BUTTON_BACK:           return "Back"
		JOY_BUTTON_START:          return "Start"
		JOY_BUTTON_LEFT_STICK:     return "LS"
		JOY_BUTTON_RIGHT_STICK:    return "RS"
		JOY_BUTTON_DPAD_UP:        return "D-Up"
		JOY_BUTTON_DPAD_DOWN:      return "D-Down"
		JOY_BUTTON_DPAD_LEFT:      return "D-Left"
		JOY_BUTTON_DPAD_RIGHT:     return "D-Right"
		_:                         return "Button %d" % button


static func _joy_axis_name(axis: JoyAxis) -> String:
	match axis:
		JOY_AXIS_LEFT_X:       return "LX"
		JOY_AXIS_LEFT_Y:       return "LY"
		JOY_AXIS_RIGHT_X:      return "RX"
		JOY_AXIS_RIGHT_Y:      return "RY"
		JOY_AXIS_TRIGGER_LEFT: return "LT"
		JOY_AXIS_TRIGGER_RIGHT: return "RT"
		_:                     return "Axis %d" % axis


# --- Serialization ---

## True for pad buttons and axes; false for keys and mouse buttons.
func is_gamepad() -> bool:
	return type == BindingType.JOY_BUTTON or type == BindingType.JOY_AXIS


## True when both bindings read the same physical input (device and deadzone
## are not compared).
func same_input(other: GWBinding) -> bool:
	if other == null or other.type != type:
		return false
	match type:
		BindingType.KEY:          return other.key_code == key_code
		BindingType.MOUSE_BUTTON: return other.mouse_button == mouse_button
		BindingType.JOY_BUTTON:   return other.joy_button == joy_button
		BindingType.JOY_AXIS:     return other.joy_axis == joy_axis and signf(other.axis_direction) == signf(axis_direction)
	return false


## Serializes this binding to a plain Dictionary.
func to_dict() -> Dictionary:
	return {
		"type": type,
		"device_id": device_id,
		"key_code": key_code,
		"mouse_button": mouse_button,
		"joy_button": joy_button,
		"joy_axis": joy_axis,
		"axis_direction": axis_direction,
		"deadzone": deadzone,
	}


## True when d is a binding Dictionary from_dict() can read safely: every
## field it holds is a number and the input its type uses is a real one.
## Saved profiles are checked with this before they replace any binding.
static func is_valid_dict(d: Variant) -> bool:
	if not d is Dictionary:
		return false
	var dict := d as Dictionary
	for field in ["type", "device_id", "key_code", "mouse_button", "joy_button", "joy_axis", "axis_direction", "deadzone"]:
		if dict.has(field) and not _is_number(dict[field]):
			return false
	var t := int(dict.get("type", BindingType.KEY))
	match t:
		BindingType.KEY:
			return int(dict.get("key_code", KEY_NONE)) != KEY_NONE
		BindingType.MOUSE_BUTTON:
			return int(dict.get("mouse_button", MOUSE_BUTTON_NONE)) != MOUSE_BUTTON_NONE
		BindingType.JOY_BUTTON:
			var btn := int(dict.get("joy_button", JOY_BUTTON_INVALID))
			return btn >= 0 and btn < JOY_BUTTON_MAX
		BindingType.JOY_AXIS:
			var axis := int(dict.get("joy_axis", JOY_AXIS_INVALID))
			return axis >= 0 and axis < JOY_AXIS_MAX and float(dict.get("axis_direction", 1.0)) != 0.0
	return false


static func _is_number(v: Variant) -> bool:
	return typeof(v) == TYPE_INT or (typeof(v) == TYPE_FLOAT and is_finite(v))


## Deserializes a GWBinding from a plain Dictionary.
## Does not validate: check untrusted data with is_valid_dict() first.
static func from_dict(d: Dictionary) -> GWBinding:
	var b := GWBinding.new()
	b.type = d.get("type", GWBinding.BindingType.KEY) as GWBinding.BindingType
	b.device_id = d.get("device_id", -1)
	b.key_code = d.get("key_code", KEY_NONE) as Key
	b.mouse_button = d.get("mouse_button", MOUSE_BUTTON_NONE) as MouseButton
	b.joy_button = d.get("joy_button", JOY_BUTTON_INVALID) as JoyButton
	b.joy_axis = d.get("joy_axis", JOY_AXIS_INVALID) as JoyAxis
	b.axis_direction = d.get("axis_direction", 1.0)
	b.deadzone = d.get("deadzone", 0.2)
	return b
