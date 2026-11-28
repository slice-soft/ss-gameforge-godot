## Abstraction of a physical input device (keyboard/mouse or gamepad).
## Uses RefCounted to avoid SceneTree overhead — not a Node.
extends RefCounted
class_name GWDevice

## Category of physical device.
enum DeviceType { KEYBOARD_MOUSE, GAMEPAD, UNKNOWN }

## Gamepad family, for button names and glyphs.
enum PadFamily { GENERIC, XBOX, PLAYSTATION, SWITCH }

## Specific pad model, when it can be told. Third-party pads report the model
## they emulate (an 8BitDo in X mode is an Xbox pad).
enum PadModel {
	UNKNOWN,
	XBOX_360, XBOX_ONE, XBOX_SERIES,
	DUALSHOCK_3, DUALSHOCK_4, DUALSENSE,
	SWITCH_PRO, JOY_CON, GAMECUBE,
}

const _MODEL_PRODUCTS := {
	0x045E: {
		0x028E: PadModel.XBOX_360, 0x028F: PadModel.XBOX_360, 0x0291: PadModel.XBOX_360, 0x0719: PadModel.XBOX_360,
		0x02D1: PadModel.XBOX_ONE, 0x02DD: PadModel.XBOX_ONE, 0x02E3: PadModel.XBOX_ONE, 0x02EA: PadModel.XBOX_ONE,
		0x02FD: PadModel.XBOX_ONE, 0x0B00: PadModel.XBOX_ONE, 0x0B05: PadModel.XBOX_ONE,
		0x0B12: PadModel.XBOX_SERIES, 0x0B13: PadModel.XBOX_SERIES, 0x0B20: PadModel.XBOX_SERIES,
		0x0B21: PadModel.XBOX_SERIES, 0x0B22: PadModel.XBOX_SERIES,
	},
	0x054C: {
		0x0268: PadModel.DUALSHOCK_3,
		0x05C4: PadModel.DUALSHOCK_4, 0x09CC: PadModel.DUALSHOCK_4, 0x0BA0: PadModel.DUALSHOCK_4,
		0x0CE6: PadModel.DUALSENSE, 0x0DF2: PadModel.DUALSENSE,
	},
	0x057E: {
		0x2009: PadModel.SWITCH_PRO,
		0x2006: PadModel.JOY_CON, 0x2007: PadModel.JOY_CON, 0x2008: PadModel.JOY_CON,
		0x0337: PadModel.GAMECUBE, 0x2073: PadModel.GAMECUBE,
	},
}

const _VENDOR_MICROSOFT := 0x045E
const _VENDOR_SONY := 0x054C
const _VENDOR_NINTENDO := 0x057E

## Godot device index. -1 = keyboard/mouse.
var device_id: int = -1
## Category of this device.
var device_type: DeviceType = DeviceType.UNKNOWN
## Name reported by the operating system.
var device_name: String = ""
## Whether the device is currently connected.
var is_connected: bool = true
## ID of the player this device is assigned to. -1 = unassigned.
var assigned_player: int = -1
## Gamepad family (GENERIC for keyboard/mouse).
var pad_family: PadFamily = PadFamily.GENERIC
## Gamepad model, UNKNOWN when it cannot be told.
var pad_model: PadModel = PadModel.UNKNOWN
## USB ids reported by the platform (0 = not reported).
var vendor_id: int = 0
var product_id: int = 0


# --- Factories ---

## Creates the keyboard/mouse device entry (device_id = -1).
static func create_keyboard_mouse() -> GWDevice:
	var d := GWDevice.new()
	d.device_id = -1
	d.device_type = DeviceType.KEYBOARD_MOUSE
	d.device_name = "Keyboard & Mouse"
	d.is_connected = true
	return d


## Creates a GWDevice for the given Godot gamepad index.
static func create_gamepad(device_index: int) -> GWDevice:
	var d := GWDevice.new()
	d.device_id = device_index
	d.device_type = DeviceType.GAMEPAD
	d.device_name = Input.get_joy_name(device_index)
	d.pad_family = detect_pad_family(device_index)
	var info := Input.get_joy_info(device_index)
	d.vendor_id = int(info.get("vendor_id", 0))
	d.product_id = int(info.get("product_id", 0))
	d.pad_model = model_from(d.device_name, d.vendor_id, d.product_id)
	d.is_connected = true
	return d


## Family of a connected gamepad, from its USB vendor id when the platform
## reports it, else from its name. GENERIC when neither says.
static func detect_pad_family(device_index: int) -> PadFamily:
	var info := Input.get_joy_info(device_index)
	var vendor := int(info.get("vendor_id", 0))
	return family_from(Input.get_joy_name(device_index), vendor)


## Family from a pad's name and USB vendor id (0 = unknown).
static func family_from(joy_name: String, vendor_id: int = 0) -> PadFamily:
	match vendor_id:
		_VENDOR_MICROSOFT: return PadFamily.XBOX
		_VENDOR_SONY:      return PadFamily.PLAYSTATION
		_VENDOR_NINTENDO:  return PadFamily.SWITCH
	var n := joy_name.to_lower()
	for word in ["xbox", "xinput", "microsoft"]:
		if word in n:
			return PadFamily.XBOX
	for word in ["playstation", "dualsense", "dualshock", "ps5", "ps4", "ps3", "sony"]:
		if word in n:
			return PadFamily.PLAYSTATION
	for word in ["nintendo", "switch", "joy-con", "joycon", "pro controller"]:
		if word in n:
			return PadFamily.SWITCH
	return PadFamily.GENERIC


## Model from a pad's name and USB ids (0 = unknown).
static func model_from(joy_name: String, vendor_id: int = 0, product_id: int = 0) -> PadModel:
	if _MODEL_PRODUCTS.has(vendor_id) and (_MODEL_PRODUCTS[vendor_id] as Dictionary).has(product_id):
		return _MODEL_PRODUCTS[vendor_id][product_id]
	var n := joy_name.to_lower()
	var by_name := [
		["gamecube", PadModel.GAMECUBE], ["joy-con", PadModel.JOY_CON], ["joycon", PadModel.JOY_CON],
		["pro controller", PadModel.SWITCH_PRO], ["dualsense", PadModel.DUALSENSE], ["ps5", PadModel.DUALSENSE],
		["dualshock 4", PadModel.DUALSHOCK_4], ["ps4", PadModel.DUALSHOCK_4],
		["dualshock 3", PadModel.DUALSHOCK_3], ["ps3", PadModel.DUALSHOCK_3],
		["series", PadModel.XBOX_SERIES], ["xbox one", PadModel.XBOX_ONE], ["360", PadModel.XBOX_360],
	]
	for pair in by_name:
		if pair[0] in n:
			return pair[1]
	return PadModel.UNKNOWN


## Scans and returns all currently connected devices (keyboard/mouse + all gamepads).
static func scan_connected_devices() -> Array:
	var result: Array = []
	result.append(GWDevice.create_keyboard_mouse())
	for idx in Input.get_connected_joypads():
		result.append(GWDevice.create_gamepad(idx))
	return result


# --- Queries ---

## Returns a display-friendly name, including player slot if assigned.
func get_display_name() -> String:
	if device_type == DeviceType.KEYBOARD_MOUSE:
		return "Keyboard & Mouse"
	var base := device_name if not device_name.is_empty() else "Gamepad %d" % device_id
	if assigned_player >= 0:
		return "%s (P%d)" % [base, assigned_player + 1]
	return base


## Returns true if this device is a gamepad.
func is_gamepad() -> bool:
	return device_type == DeviceType.GAMEPAD


## Returns true if this device is assigned to a player.
func is_assigned() -> bool:
	return assigned_player >= 0
