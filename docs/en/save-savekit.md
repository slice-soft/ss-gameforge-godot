# Save for SaveKit

`ss-gameforge-save-savekit` is an optional adapter for games that already use
[SaveKit](https://github.com/fernforestgames/godot-savekit). SaveKit turns the nodes of
the group `saveable` into data and back; [Save](save.md) stores that data, with slots,
backup, checksum, autosave and migrations.

> For a new game, use Save alone: each object saves itself, and renaming nodes is safe.

## Setup

Install it with addonkit, which also installs `ss-gameforge-save` and SaveKit 0.1.1.
Enable **GameForge Save** and **GameForge Singleton**. SaveKit's `SaveManager` autoload is not needed.

Add a `GFSaveKitSnapshot` as a child of the level:

```
Level
├─ GFSaveKitSnapshot
├─ Player   (group: saveable)
└─ Chest    (group: saveable)
```

```gdscript
GFSave.i.save_slot(&"slot1")
GFSave.i.load_slot(&"slot1")
```

It saves the nodes **below** its parent, not the parent. Nodes of other levels and
autoloads are left alone. `save_to_dict`, `load_from_dict` and the other SaveKit methods
work as usual. Do not call SaveKit's own `save_game()` and `load_game()` too.

## Saves that do not fit the scene

SaveKit finds nodes by their path and frees the ones that are not in the save. On its own,
renaming `World` to `Overworld` makes it free every node in it when an old save is loaded.

This adapter compares the save with the scene first:

| Since the save was made | What happens |
|---|---|
| A node of the scene was renamed, moved or removed | Refused: nothing changes |
| The scene of a spawned object, or its parent, no longer exists | Refused: nothing changes |
| A node was added to the scene file | It stays, with its own values |
| The player collected or destroyed a node | It is gone, as saved |

When a save is refused, `restore_refused(problems)` is emitted, and saving again keeps the
old data instead of overwriting it. `load_slot()` still returns `OK`, because the rest of
the save was loaded. Then either:

- **List what changed** in `renamed_paths`. It covers everything below each path. An empty
  new path means that the node was removed on purpose:

```gdscript
renamed_paths = {
	"/root/Level/World": "/root/Level/Overworld",
	"/root/Level/World/OldChest": "",
}
```

- **Give up on the old data** with `accept_current_state()`.

## API

| Member | What it does |
|---|---|
| `saveable_group` | The group to save. Default `saveable`. |
| `renamed_paths` | Old path -> new path. |
| `problems` | Why the last restore was refused. |
| `accept_current_state()` | Saves the scene as it is from now on. |
| `restore_refused(problems)` | Signal: the save did not fit. |

It extends `GFSaveable`, so `save_id`, `scope`, `reset_group` and `mark_changed()` work too.

## Migrations

The entry holds `nodes`, `placed` and `payload`, SaveKit's JSON as text. A
[migration](save.md#versioning) can edit it.

## Limits

- Tested with SaveKit 0.1.1 only (commit `9ca2dab`), on Godot 4.5 and 4.7. That version is pinned.
- Swapping the names of two nodes, or giving a node the name an old one had, cannot be detected.
- A node made by code, not from a scene, only gets its data back if your code creates it
  again before the load. SaveKit cannot create it.
- Decimal numbers keep about 15 digits.
- The whole level is written each time. In a big level, Save alone is lighter to maintain.
