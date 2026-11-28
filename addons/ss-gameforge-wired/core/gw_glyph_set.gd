class_name GWGlyphSet extends Resource
## Textures for binding prompts: one per input, looked up by glyph id
## (GWBinding.get_glyph_ids()): "key_w", "mouse_left", "xbox_a", "ps_cross",
## "switch_zl", "pad_ls_up"...
##
## Point `folder` at a directory of images named after those ids
## (xbox_a.png, key_space.png...) and/or fill `textures` by hand; `textures`
## wins. Anything missing falls back to `fallback`, then to no texture, so text
## labels (GWBinding.get_display_name()) still work.

## Directory of images named <glyph id>.png / .svg / .webp.
@export_dir var folder: String = ""
## Glyph id -> Texture2D. Takes precedence over `folder`.
@export var textures: Dictionary = {}
## Looked up when this set has no texture for an id.
@export var fallback: GWGlyphSet

const _EXTENSIONS := ["png", "svg", "webp"]
const DEFAULT_PATH := "res://addons/ss-gameforge-wired/glyphs/gw_default_glyphs.tres"

static var _default: GWGlyphSet


## The glyphs bundled with the addon: Xbox, PlayStation, Switch and generic
## pads, keyboard keys and mouse buttons. Use it as is, or as the `fallback` of
## your own set so you only replace the images you care about.
static func get_default() -> GWGlyphSet:
	if _default == null and ResourceLoader.exists(DEFAULT_PATH):
		_default = load(DEFAULT_PATH) as GWGlyphSet
	return _default

var _cache: Dictionary = {}


## Texture for a binding on a pad family (GWDevice.PadFamily), or null.
func texture_for(binding: GWBinding, family: int = 0) -> Texture2D:
	if binding == null:
		return null
	for id in binding.get_glyph_ids(family):
		var tex := get_texture(id)
		if tex != null:
			return tex
	return null


## Texture for a glyph id, or null.
func get_texture(id: String) -> Texture2D:
	if textures.has(id):
		return textures[id] as Texture2D
	if not _cache.has(id):
		_cache[id] = _from_folder(id)
	var tex: Texture2D = _cache[id]
	if tex == null and fallback != null:
		return fallback.get_texture(id)
	return tex


func _from_folder(id: String) -> Texture2D:
	if folder == "":
		return null
	for ext in _EXTENSIONS:
		var path := folder.path_join("%s.%s" % [id, ext])
		if ResourceLoader.exists(path):
			return load(path) as Texture2D
		# Not imported (e.g. a user:// folder): read the image directly.
		if ext != "svg" and FileAccess.file_exists(path):
			var image := Image.load_from_file(path)
			if image != null:
				return ImageTexture.create_from_image(image)
	return null
