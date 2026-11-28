# Wired default glyphs

`generate_glyphs.gd` draws the default button glyphs of `ss-gameforge-wired`
(pads, keyboard keys, mouse) into `addons/ss-gameforge-wired/glyphs/default/`.
Everything is drawn with shapes and Godot's built-in font, so the images carry
no third-party license.

Regenerate after changing the style or the glyph id rules (needs a window, not
`--headless`), then import:

```
godot --path . -s res://tools/wired_glyphs/generate_glyphs.gd
godot --headless --path . --import
```
