# Save

`ss-gameforge-save` lets every object save itself. Add a `GFSaveable` under a chest,
a coin, a door or the player, pick what to save, and it registers, saves, restores
and removes itself. Ids survive renaming or moving nodes and level files, and save
files are written safely.

It works for any genre. What persists is decided per object, in your scenes.

> Requires `ss-gameforge-singleton`: `GFSave` extends `SingletonNode`.
> With addonkit, it is installed automatically.

## When to use

- The world must remember things: opened chests, collected coins, defeated bosses,
  opened shortcuts, discovered zones.
- You want save slots, an autosave and a slot screen with playtime or the current place.
- You reorganise levels often and saves must not break when nodes or files move.

## Setup

1. Enable **GameForge Save** (and **GameForge Singleton**) in
   **Project → Project Settings → Plugins**.
2. Add a `GFSave` node to your main scene or an autoload scene, or create it in code:

```gdscript
GFSave.ensure(get_tree().root)
```

## Quick start: a coin and a chest, no code

Add a `GFSaveable` as a child of the object to save. The editor fills `save_id`
for you.

```
Chest (chest.gd: var opened := false)
└─ GFSaveable   properties = [opened]
```

Place as many chests as you want: each copy in a level gets its own instance id, so
opening one does not open the others.

To save, load and pick up things:

```gdscript
GFSave.i.save_slot(&"slot1")
GFSave.i.load_slot(&"slot1")

# coin.gd
func _on_body_entered(_body: Node) -> void:
	$GFSaveable.remove_permanently()  # instead of queue_free(): it never comes back
```

## What persists: you choose per object

Only objects with a `GFSaveable` persist. Genre rules are a level-design choice:

| Object | Setup | Result |
|---|---|---|
| Collectible (coin, shard, key item) | `GFSaveable` + `remove_permanently()` on pickup | never comes back |
| Common enemy | no `GFSaveable` | respawns every time the scene loads |
| Boss / mini-boss | `GFSaveable` + `remove_permanently()` on defeat | stays defeated |
| Breakable wall, shortcut, lever | `GFSaveable` with `properties = [open]` | stays open |
| Player, inventory | `GFSaveable` with `scope = GLOBAL` | same data in every level |
| Dropped item, placed trap, summon | created with `GFSaveSpawner.spawn()` | comes back where it was |

### Reset groups

For enemies that stay dead until the player rests, set `reset_group` on their
`GFSaveable` (for example `enemies`) and remove them with `remove_permanently()`.
When the player rests:

```gdscript
GFSave.i.reset_group(&"enemies")  # they come back the next time each level loads
```

Bosses have no group, so they stay defeated.

## Key API

### `GFSaveable` (child of the object it saves)

| Member | What it does |
|---|---|
| `save_id` | Id of the object. Filled by the editor; edit it for a readable name (`boss_final`). |
| `scope` | `SCENE` (default): one entry per level and instance. `GLOBAL`: one entry for the whole game. |
| `properties` | Properties of the parent to save (`hp`, `opened`, `global_position`...). |
| `reset_group` | Optional group for `GFSave.reset_group()`. |
| `mark_changed()` | Call after a meaningful change: it starts the autosave countdown. |
| `remove_permanently()` | Frees the parent and keeps it from coming back. |
| `_get_save_data() -> Dictionary` / `_load_save_data(data)` | Override to save something custom. |
| `get_full_id()` | The id in the save file (`uid://.../3fa1/chest`). |
| `is_changed()` | True after `mark_changed()` until the next successful save. |

Signal: `loaded(data)`, emitted after saved data was applied.

Data is restored **after the parent's `_ready`**, so a `_ready` that resets values
does not overwrite what was loaded.

### `GFSave` (one per game)

| Member | What it does |
|---|---|
| `GFSave.i` / `GFSave.ensure(root)` | The active instance. |
| `save_slot(slot)` / `load_slot(slot)` | Save or load a slot. Slot ids: lowercase letters, digits, `_`; Windows device names (`con`, `nul`, `com1`...) are refused. |
| `delete_slot(slot)` / `has_slot(slot)` | Manage slots. |
| `list_slots() -> Array[Dictionary]` | Meta of every slot, newest first. |
| `read_slot_meta(slot)` | One slot's meta, without loading it. |
| `current_slot` | Slot last saved or loaded. |
| `new_game()` | Forgets the live save and cancels a pending autosave. |
| `last_save_time` | Unix time of the last successful save, `0` before the first. |
| `autosave_enabled`, `autosave_delay`, `autosave_slot` | Autosave settings (`true`, `2.0`, `autosave`). |
| `autosave()` | Writes the autosave now (a checkpoint). |
| `adopt_autosave(slot)` | Copies the autosave into a slot. |
| `save_version` / `add_migration(from, fn)` | Versioning of your save layout. |
| `reset_group(group)` | See [Reset groups](#reset-groups). |
| `backend` | Where saves go. Default `GFSaveFileBackend` in `user://saves`. |

Signals: `saved(slot, error)`, `loaded(slot, status)`, `failed(slot, error)`,
`collecting_meta(meta)`.

## Slot screens

Each slot has a small meta file that is read without loading the save. Add what your
slot screen shows with `collecting_meta`:

```gdscript
GFSave.i.collecting_meta.connect(func(meta: Dictionary):
	meta.place = current_zone_name
	meta.percent = Progress.percent()
	meta.coins = player.coins
	meta.items = ["red_key", "double_jump"])

for meta in GFSave.i.list_slots():
	add_row(meta.slot, meta.place, meta.percent,
		Time.get_datetime_string_from_unix_time(meta.timestamp))
```

`timestamp`, `slot` and `save_version` are always set. The meta holds plain data
only: store a path or an id for icons, not a texture.

Display names ("Slot 1", "Last game") belong to your UI and translations, not to
slot ids.

## Autosave

`mark_changed()` (and `remove_permanently()`) start a countdown of `autosave_delay`
seconds. Changes in between restart it, so a burst of changes is one write. A
pending autosave is also written when the game window closes or the game quits. The autosave writes
`autosave_slot` only: to save the player's slot too, call `save_slot()` yourself.

## Changing scenes

Loading a slot restores data; going to the right scene is your game's job. Save the
scene path in a global saveable or in the meta, then change scene after
`load_slot()`. Objects restore themselves as their scene loads.

Within one session, a level you leave keeps its state in memory, so coming back
needs no load. Loading a slot also resets live objects that the slot has no data
for, so nothing from the previous session leaks into the loaded game.

## Runtime spawns (`GFSaveSpawner`)

Objects created while playing (an item the player drops, a placed torch, a summoned
ally) are not in any scene file, so nothing would bring them back. Create them through
a `GFSaveSpawner` instead:

```gdscript
@onready var drops: GFSaveSpawner = $Drops

func drop_item(scene: PackedScene, at: Vector2) -> void:
	var item: Node2D = drops.spawn(scene)
	item.position = at
```

| Member | What it does |
|---|---|
| `spawn(scene) -> Node` | Creates `scene` as a child, tracks it and starts the autosave countdown. |
| `get_spawned() -> Array[Node]` | Tracked objects that are alive. |
| `remove_permanently()` | Frees every spawned object and forgets them; the spawner stays. |

- The spawner saves each object's scene (`uid://`) and its transform relative to the
  spawner (`transform` for Node2D/Node3D, `position` for Control). Anything else is
  saved by the `GFSaveable`s inside the object, as usual.
- On load, or when the level comes back, the spawner creates the missing objects,
  moves the ones that are still there and frees the ones the save does not have.
- An object freed in any way (`queue_free()`, `remove_permanently()`) is not created
  again, and its saved data is dropped. Runtime ids are never reused within a save.
- The spawner is a `GFSaveable`: it gets its `save_id` from the editor and has a
  `scope`. Saveables inside spawned objects are saved under it
  (`<level>/drops/r3/item`), so spawners can be nested.
- Children you add to the spawner in the editor are never touched.
- Scenes must be saved to a file: an unsaved `PackedScene` is created but not tracked,
  with a warning.

## Scopes and ids

- A saveable with `scope = SCENE` belongs to the outermost scene file it is in
  (usually your level). The scope is keyed by that scene's `uid://`, so renaming or
  moving the file keeps the saves.
- Inside the level, each scene instance that holds saveables gets an instance id
  (node metadata `gf_save_iid`), written by the editor plugin. Duplicating a node
  with Ctrl+D gives the copy a new id.
- Rooms loaded inside a bigger scene, or scenes added by code: add a `GFSaveScope`
  to their root. Set its `key` when the same scene can be added more than once
  (`room_3`). Without a key it uses the scene's `uid://`.
- When a new scene is added before the old one is freed (a fade, a level restart),
  objects with the same id overlap for a moment: the new one waits and takes over,
  with the latest data, when the old one leaves. Two objects that stay in the tree
  with the same id are reported with a warning, and only the first one is saved.

## Versioning

Bump `save_version` when saved data changes meaning, and add a migration from the
previous version. A migration gets the raw save Dictionary (`meta`, `scopes`) and
edits it in place:

```gdscript
GFSave.i.save_version = 2
GFSave.i.add_migration(1, func(save: Dictionary):
	var player: Dictionary = save.scopes.global.objects.get("player", {})
	player.lives = player.get("hp", 3))  # "hp" was renamed to "lives"
```

A save from a newer version is refused (`failed` with `ERR_FILE_UNRECOGNIZED`).

## Files

`GFSaveFileBackend` writes `user://saves/<slot>.save` and `<slot>.meta`.

- Every write goes to a `.tmp` file first and replaces the save only once it is
  complete. The previous save is kept as `.bak`.
- An unreadable save is moved to `.corrupt` and the `.bak` is used.
- A `BINARY` save ends with a SHA-256 checksum, so a damaged file that still decodes is
  treated as unreadable instead of loading wrong values. Saves without a checksum
  (0.1.0) still load, and get one the next time they are written. It detects damage,
  not cheating: anyone can edit a save and compute it again. `TEXT` saves have none, so
  you can edit them by hand.
- `encoding`: `BINARY` (default) or `TEXT` (readable JSON that keeps `Vector2`,
  `Color` and other types).
- Saves never hold Objects. Loading a file never creates one, so a shared or edited
  save cannot run code. Objects in saved data are dropped with a warning.

To continue on another device, use [Save Cloud](save-cloud.md). To replace files with other
storage that answers at once, extend `GFSaveBackend` and
assign it to `GFSave.i.backend`.

### On the Web

Godot keeps `user://` in memory and copies it to the browser's storage a moment after
each write. A save that returned `OK` is lost if the tab closes before that copy ends,
but the files already stored stay whole.

- A pending autosave is **not** kept when the tab closes or the game quits. Call
  `save_slot()` at the moments that matter (a checkpoint, the end of a level), and
  use a short `autosave_delay`.
- Do not tell the player that it is safe to close the tab right after saving. Wait at
  least a second first; a busy device needs longer. Godot gives no signal when the copy ends.

## Debug overlay

Add a `GFSaveOverlay` (a `CanvasLayer`) anywhere in the running scene. It shows the
current slot, how long ago the game was saved and whether an autosave is pending,
then one row per live saveable: its id (the `uid://` shortened), its scope and a `*`
when it changed since the last save. Exports: `toggle_action`, `show_in_release`,
`screen_offset`, `font_size`. Hidden in release builds unless `show_in_release` is on.
