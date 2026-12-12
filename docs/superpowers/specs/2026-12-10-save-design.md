# ss-gameforge-save: design

Issue: #184 · Status: approved 2026-12-10

## Intent

Every game needs to persist two kinds of state: global data (player stats, inventory,
progress, unlocks) and the state of its world (a chest opened, a lever pulled, an enemy
killed, a coin picked up, a zone discovered, an item the player dropped). Hand-rolled save
systems usually end up with a central manager that knows every object, string keys that
break on rename, and no answer for "this object must not come back".

The addon makes each object own its persistence: drop a `GFSaveable` under it, pick what
to save, and it registers, saves, restores and removes itself. The programmer wires
objects once; the designer reorganises scenes and levels without breaking saves.

It must fit any game and genre (platformer, metroidvania, RPG, puzzle, roguelite with
meta-progression, open zones). Nothing in the addon may assume Chajiri's structure.
Chajiri is the first validation project, not the target.

## Goals

- **Self-managed objects.** A `GFSaveable` registers itself on entering the tree, hands its
  data back to memory on leaving it, and pulls its data on (re)entering. No central list
  of objects to maintain.
- **Rename/move-safe identity.** Renaming or moving nodes, or renaming or moving the level
  file, never loses a save.
- **Global and per-scene scope** on the same component.
- **Three world cases:** placed objects (restore data), placed objects that disappear
  for good (do not come back), and objects spawned at runtime (recreated on load).
- **No-code path for designers:** a list of the target's properties to save, in the
  inspector. Code path for programmers: override two methods.
- **Slots, autosave (debounced), metadata for slot screens**, reading a slot's metadata
  without loading it, adopting the autosave into a slot.
- **Safe files:** atomic write, backup, corrupt-file detection, versioning with migrations.
- **Debug:** an overlay listing live saveables, matching the timers and state machine overlays.

## Non-goals

- No scene changing or level streaming. Loading a slot restores data; going to the right
  scene is the game's job (it can store the scene in its own global saveable or in slot
  metadata).
- No cloud saves, encryption or compression in v0.1. The backend strategy leaves room for them.
- No automatic polling of watched properties in v0.1. Changes are signalled with
  `mark_changed()`.
- No saving of Objects/Resources by reference. Data is plain Variant (numbers, strings,
  vectors, colors, arrays, dictionaries).

## Anti-goals (a failure even if it works)

- Game-specific concepts in the addon (game modes, Chajiri autoloads, event buses).
- Hidden string keys the designer cannot see or fix.
- A save file that can execute code when loaded (no `allow_objects`).
- Losing data from scenes that are not currently loaded.

## Approaches considered (identity of world objects)

| | How | Trade-off |
|---|---|---|
| A. Path-based | scene path + node path | Zero setup. Breaks on rename/move, the same magic-string problem removed from timers and state machine. |
| B. Editor-generated id | unique id written into the `.tscn` | Survives node rename/move. Ctrl+D copies the id, so duplicates must be detected. Moving the level file still breaks its scope if the scope key is the file path. |
| **C. Hybrid (chosen)** | scope = the level's resource UID (`uid://…`); inside it, editor-generated ids, editable for readable names | Survives node rename/move *and* level file rename/move. Needs an editor plugin for id generation and duplicate handling. |

Chosen by the user on 2026-12-10.

## Design

### Components

| Node / class | Role |
|---|---|
| `GFSave` (`SingletonNode`, `GFSave.i` / `GFSave.ensure(root)`, like `GFSettings`) | In-memory save data, slots, autosave, migrations, signals. |
| `GFSaveable` (`@tool` Node) | Attached as a child of the object it saves (its *target* = parent). |
| `GFSaveScope` (Node, optional) | Marks a scene as its own scope (for additive rooms or chunks loaded inside a world scene). |
| `GFSaveSpawner` (Node) | Container that remembers the objects it spawned at runtime and recreates them on load. |
| `GFSaveBackend` (RefCounted) + `GFSaveFileBackend`, `GFSaveMemoryBackend` | Storage strategy. The file backend is the default; the memory backend is for tests. |
| `GFSaveOverlay` (CanvasLayer) | Debug overlay, same conventions as `GFTimerOverlay` and `GFStateMachineOverlay`. |
| Editor plugin | Generates ids and fixes duplicates in the edited scene. |

### Identity

- `GFSaveable.save_id: StringName` is generated in the editor when the node is added. It
  is editable, so `boss_final` is fine.
- **Global scope:** full id = `save_id`. The same `player.tscn` instanced in every level
  shares one global entry, which is what a player wants.
- **Scene scope:** full id = `scope_key` + instance chain + `save_id`.
  - `scope_key` = UID of the nearest `GFSaveScope`'s scene. Without one, it is the UID of
    `get_tree().current_scene`.
  - **Instance chain:** a `chest.tscn` reused five times in a level holds the *same*
    `save_id` in every copy (it lives in chest.tscn). To tell the copies apart, each
    instanced-scene root between the scope and the saveable carries an instance id,
    stored as node metadata (`gf_save_iid`) **in the containing scene**. The editor plugin
    assigns it. Nested instances chain: `uid://lvl/3fa1/9c02/chest`.
- **Duplicates:** when the plugin sees a duplicated node (Ctrl+D, copy/paste) whose id
  collides within the scope, it regenerates the copy's id. `GFSaveable` also shows a
  configuration warning for a missing or colliding id.
- **Scenes added by code outside a spawner** (e.g. a room chunk added twice with
  `add_child`): they have no instance id from the editor. They must either go through a
  `GFSaveSpawner` or carry a `GFSaveScope` whose key the game sets (`scope.key = &"room_3"`).
  If two live saveables resolve to the same full id, `GFSave` reports it with a
  `push_error`.
- Global saveables use the same entry shape under scope `"global"`, so they can also be
  removed for good or reset (e.g. a unique NPC that appears in several scenes).
- `local_id` = full id without its scope (`3fa1/chest`).
- **Scenes without a UID** (should not happen in Godot 4.4+; there is a fallback to
  `scene_file_path` with a warning).

### Lifecycle of a `GFSaveable`

1. **Enter tree:** resolves its full id and registers with `GFSave`.
2. **Apply:** if memory has data for the id, it is applied **after the target's `_ready`**
   (the target's own `_ready` must not overwrite restored values). The `loaded(data)`
   signal is emitted.
3. **Removed for good:** if the id is in the scope's `removed` list, the target is freed
   at once.
4. **Play:** game code calls `saveable.mark_changed()` after meaningful changes, which
   triggers the debounced autosave if it is on.
5. **Exit tree (scene unload):** writes its current data back into memory and
   unregisters. Returning to the level in the same session keeps state with no disk write.
6. **`remove_permanently()`:** records the id in the scope's `removed` list, marks a
   change, and frees the target. This is explicit because Godot cannot tell "died" from
   "scene unloaded".

### Persistence is per object (opt-in)

Only objects with a `GFSaveable` persist. That makes genre rules a level-design choice,
not addon code. For example, a metroidvania-style setup:

| Object | Setup | Result |
|---|---|---|
| Collectible (coin, shard, key item) | `GFSaveable` + `remove_permanently()` on pickup | never comes back |
| Common enemy | no `GFSaveable` | respawns every time the scene loads |
| Boss / mini-boss | `GFSaveable` + `remove_permanently()` on defeat | stays defeated |
| Breakable wall, shortcut, lever | `GFSaveable` with `props=[open]` or removal | stays open |

**Reset groups** (for "respawn on rest" rules):
- `GFSaveable.reset_group: StringName` is optional.
- `GFSave.reset_group(&"enemies")` drops the saved data and removals of every saveable in
  that group, across all scopes, including scenes that are not loaded.
- Example: enemies that stay dead until the player rests at a checkpoint, while bosses
  (no group) stay dead forever. Live saveables in the group are not touched until their
  scene reloads.

### Data of a saveable

- **No-code:** `@export var properties: Array[StringName]` lists properties of the target
  (`hp`, `global_position`, `opened`). The editor warns about names the target does not have.
- **Code:** override `_get_save_data() -> Dictionary` and `_load_save_data(data: Dictionary)`.
  The defaults use `properties`.

### Runtime-spawned objects (`GFSaveSpawner`)

- `spawner.spawn(scene: PackedScene) -> Node` instances the scene as a child and gives it
  a runtime id. The spawner records `{scene uid, runtime id}`.
- Saveables inside spawned objects are scoped under the spawner's own id + runtime id.
- On load, the spawner re-instances the recorded scenes, and their saveables restore
  themselves through the normal lifecycle.
- A spawned object freed with `remove_permanently()` drops out of the spawner's list.
- The spawner stores each spawned root's transform (`position`/`global_transform` for
  Node2D/Node3D/Control), so drops reappear where they were. Extra data goes through the
  object's own saveables.
- The spawner is itself identified like a `GFSaveable` (generated id, either scope).

### `GFSave` (singleton node)

- Memory: one Dictionary, the live save. Scenes not currently loaded keep their entries untouched.
- Slots (StringName ids, never display strings):
  - `save_slot(slot)`, `load_slot(slot)`, `delete_slot(slot)`, `has_slot(slot)`.
  - `list_slots() -> Array[Dictionary]`, which reads metadata only.
  - `read_slot_meta(slot)`, `current_slot`.
- `new_game()` clears memory.
- Autosave:
  - `autosave_enabled`, `autosave_delay` (debounce), `autosave_slot` (default `&"autosave"`).
  - `autosave()` to force one.
  - `adopt_autosave(slot)`, from Chajiri's "continue last game into a slot".
- Metadata:
  - Built in: `timestamp`, `slot`, `save_version`.
  - The game adds its own (playtime, chapter, screenshot path) through the
    `collecting_meta(meta: Dictionary)` signal.
- Versioning: `save_version: int` and `add_migration(from_version, Callable(data))`, the
  same pattern as `GFSettings`. A missing step causes a best-effort read with a warning.
  A newer file than the game causes a refusal and `failed`.
- Signals: `saved(slot)`, `loaded(slot)`, `failed(slot, error)`, `collecting_meta(meta)`.
- Logging: `enable_debug_logging`, with the same prefix style as the other addons.
- Project settings for the defaults (path, debounce, format), set up by the plugin.

### File format

```
{ "format": "gf_save", "save_version": 1,
  "meta":   { timestamp, slot, ...game meta },
  "scopes": { "global" | scope_key: {
      "objects": { local_id: data },
      "removed": [ local_id ],
      "reset":   { group: [ local_id ] },
      "spawned": { spawner_id: { "next": int, "list": [ { scene, runtime_id, transform } ] } } } } }
```

- `GFSaveFileBackend` writes to `user://saves/<slot>.save` by default.
  - Two encodings: binary `store_var` (default) and text JSON via `JSON.from_native` (readable, keeps
    Vector2/Color; for debugging).
  - Never `allow_objects`.
  - Safe write as in `GFSettingsFile`: write `.tmp`, keep `.bak`, rename. A corrupt file
    is moved to `.corrupt`, a warning is printed, and `.bak` is tried.
- Metadata is stored so `list_slots()` does not decode whole worlds. Separate `.meta`
  file or header: builder's call.

### Debug overlay (`GFSaveOverlay`)

- Header: current slot, last save time, autosave pending.
- One row per live saveable: full id (short form), scope, `changed` flag.
- Same exports as the other overlays: `toggle_action`, `show_in_release`, `screen_offset`,
  `font_size`.

## Validation in Chajiri (not part of the addon)

- `GameInfoSaveHandler` becomes a `GFSaveable` (global scope, code path). Its schema
  validation stays as Chajiri code.
- A chest and a discovery zone in the 3D level use scene scope (no-code path).
- An enemy is removed with `remove_permanently()`.
- `SaveManager`, `SaveStore` and `VarFileBackend` are replaced by `GFSave`, migrating
  callers: game_state_saving, game_state_playing, select_save, SceneDirector.
- Old Chajiri save files are not migrated (no shipped players). My call, to confirm.

## Release plan (my call)

- **0.1.0-rc.1:**
  - `GFSave`, `GFSaveable` (both scopes, both data paths), `GFSaveScope`, editor plugin
    for ids and duplicates.
  - `remove_permanently`.
  - File and memory backends, slots, autosave, metadata, migrations.
- **0.1.0-rc.2:** `GFSaveSpawner` and `GFSaveOverlay`.
- New addon checklist applies (initial version per channel, landing and docs entries,
  dry-run). Docs in en and es.
- Tests (local only): ids and instance chain, duplicates, scope by UID after file move,
  removal, round trip per encoding, corrupt and backup recovery, migrations, unload and
  reload within the session, apply-after-ready order. Run on Godot 4.7 and 4.5.

## Left to the builder

- Exact editor-plugin hooks for id assignment and duplicate detection, and how the edited
  scene is marked modified.
- Id format and length (short random, collision-checked within the scope).
- Whether metadata lives in a header or a sidecar file.
- Debounce timer implementation and its pause/process mode.
