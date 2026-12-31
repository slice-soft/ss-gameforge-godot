<p align="center">
  <a href="https://gameforge.abeki.studio"><img src=".github/assets/banner.png" alt="GameForge, open source addons for Godot 4" width="100%"></a>
</p>

<p align="center">
  <a href="https://gameforge.abeki.studio">Website</a> ·
  <a href="https://docs.gameforge.abeki.studio">Documentation</a> ·
  <a href="https://github.com/slice-soft/ss-gameforge-godot/releases">Releases</a> ·
  <a href="https://discord.gg/fBY3phPJzV">Discord</a>
</p>

# GameForge for Godot

[Versión en Español](README.es.md)

`ss-gameforge-godot` is the GameForge toolkit by Abeki Studio for **Godot Engine 4.x**.
It packages practical gameplay and architecture building blocks that can move
from prototype to production without forcing a rigid project structure.

[![Release](https://img.shields.io/github/v/release/slice-soft/ss-gameforge-godot)](https://github.com/slice-soft/ss-gameforge-godot/releases)
![Godot](https://img.shields.io/badge/Godot-4.x-478CBF?logo=godotengine&logoColor=white)
![License](https://img.shields.io/badge/License-MIT-green)
![Made in Colombia](https://img.shields.io/badge/Made%20in-Colombia-FCD116?labelColor=003893)

## Philosophy

GameForge is built around a few simple principles:

- **Opt-in over lock-in**: use only the modules your game actually needs
- **Readable over magical**: the implementation should stay easy to inspect and extend
- **Reusable over disposable**: carry the same foundation across multiple Godot projects
- **Practical over ceremonial**: solve common problems with small, direct APIs

## Addons

- `ss-gameforge-dialogue`
- `ss-gameforge-event-bus`
- `ss-gameforge-save`
- `ss-gameforge-save-cloud`
- `ss-gameforge-save-savekit`
- `ss-gameforge-settings`
- `ss-gameforge-singleton`
- `ss-gameforge-state-machine`
- `ss-gameforge-timers`
- `ss-gameforge-toast`
- `ss-gameforge-wired`

## Included Modules

### SingletonNode
Safe singleton access for service-like nodes.

```gdscript
SaveService.i.save_game()
BossFightDirector.i.next_phase()
```

### State Machine
Gameplay-oriented FSM utilities for characters, enemies, UI, and flow control.
States are child nodes, and the machine forwards only the callbacks each one defines.

```gdscript
@export var running: StateBase   # rename-safe reference
state_machine.change_to(running)
```

<img src=".github/assets/state_machine.gif" alt="A character cycling Idle, Run, Jump, Fall and Land" width="560">

### Toast UI
Quick feedback helpers with queueing, animations, and theme support.

```gdscript
ToastService.i.info("Saved")
ToastService.i.success("Level complete")
ToastService.i.danger("Load error")
```

<img src=".github/assets/toast.gif" alt="Info, success and danger toasts, a loader tied to a task and a top-right toast" width="560">

### Dialogue Manager
Dialogue orchestration decoupled from presentation. The lines live in a
`DialogueResource`, so writing content never means touching the view.

```gdscript
dialogue_view.play(resource)
```

<img src=".github/assets/dialogue.gif" alt="A dialogue box with speakers, then a speech bubble over a character" width="560">

> Early stage: lines play in sequence, with a typewriter reveal and BBCode
> support. Branching and choices are not implemented yet.

### Wired
Action-based input: gameplay asks for `"jump"`, never for `KEY_SPACE`. Supports
per-player bindings, runtime rebinding, local co-op and hot-plugged gamepads.

```gdscript
if GWInputManager.i.is_action_just_pressed("jump"):
	jump()
```

<img src=".github/assets/wired.gif" alt="The ready-made rebind menu remapping Jump and Dash" width="560">

### Event Bus
Typed, per-game events: each game extends `EventBus` with its own signals, and
listeners disconnect automatically when they leave the scene tree.

```gdscript
GameEvents.i.player_died.emit(player_id)
GameEvents.i.listen(self, {GameEvents.i.player_died: _on_player_died})
```

### Save
Each object saves itself: add a `GFSaveable` under a chest, a coin or the player and
list what to save. Rename-safe ids, per-level scope, permanent removal for collectibles
and bosses, reset groups, slots with metadata for slot screens, debounced autosave,
migrations and safe writes. `GFSaveSpawner` brings back objects created at runtime, and
`GFSaveOverlay` lists live saveables while playing.

```gdscript
$GFSaveable.remove_permanently()   # a collected coin never comes back
GFSave.i.save_slot(&"slot1")
```

### Settings
Declared user settings (volume, window mode, language...) with validation,
migrations, safe saves in `user://`, preview/revert for risky changes, and
optional audio, display and locale appliers.

```gdscript
GFSettings.i.set_value(&"audio/master", 0.8)
GFSettings.i.begin_preview(10.0)  # "Keep these display settings?"
```

### Timers
Gameplay time windows (coyote time, jump buffer, cooldowns) with one source of truth
per window. Each window is a child node designers tune in the scene tree; code only names it.
`GFTimerOverlay` shows the open windows while the game runs.

```gdscript
@export var coyote: GFTimerWindow   # rename-safe reference
coyote.start()
if want_jump and coyote.consume(): jump()
```

## Documentation

Every addon has a reference page in both languages:

| Addon | English | Español |
|---|---|---|
| `ss-gameforge-singleton` | [SingletonNode](docs/en/singleton-node.md) | [SingletonNode](docs/es/singleton-node.md) |
| `ss-gameforge-toast` | [Toast](docs/en/toast.md) | [Toast](docs/es/toast.md) |
| `ss-gameforge-dialogue` | [Dialogue](docs/en/dialogue.md) | [Dialogue](docs/es/dialogue.md) |
| `ss-gameforge-state-machine` | [State Machine](docs/en/state-machine.md) | [State Machine](docs/es/state-machine.md) |
| `ss-gameforge-wired` | [Wired](docs/en/wired.md) | [Wired](docs/es/wired.md) |
| `ss-gameforge-event-bus` | [Event Bus](docs/en/event-bus.md) | [Event Bus](docs/es/event-bus.md) |
| `ss-gameforge-settings` | [Settings](docs/en/settings.md) | [Settings](docs/es/settings.md) |
| `ss-gameforge-save` | [Save](docs/en/save.md) | [Save](docs/es/save.md) |
| `ss-gameforge-save-cloud` | [Save Cloud](docs/en/save-cloud.md) | [Save Cloud](docs/es/save-cloud.md) |
| `ss-gameforge-save-savekit` | [Save for SaveKit](docs/en/save-savekit.md) | [Save para SaveKit](docs/es/save-savekit.md) |
| `ss-gameforge-timers` | [Timers](docs/en/timers.md) | [Timers](docs/es/timers.md) |

## Getting Started

### With addonkit (recommended)

[addonkit](https://github.com/slice-soft/ss-godot-addonkit) installs gameforge addons from
GitHub together with the addons they depend on, and records the exact versions in a lockfile.
Install addonkit ([Godot Asset Store](https://store.godotengine.org/asset/slice-soft/addonkit/)
or its GitHub release), enable it, then use **Add** in its **Addons** dock with source
`github:slice-soft/ss-gameforge-godot`, or list the addons in `res://addonkit.cfg`:

```ini
[dependencies]

ss-gameforge-toast={"source": "github:slice-soft/ss-gameforge-godot", "version": "^1.2.0"}
```

`ss-gameforge-singleton` comes along automatically: Toast, Wired, Event Bus and Settings declare it in
the `[dependencies]` section of their `plugin.cfg`.

### By hand

1. Copy the addon from this repository into your Godot project under `res://addons/`.
2. Enable the plugin from `Project Settings -> Plugins`.
3. Install the required autoloads from the plugin panel if the module needs them.

> Each module is its own addon directory — `addons/ss-gameforge-toast/`,
> `addons/ss-gameforge-wired/`, and so on. Copy only the ones you need, plus
> `ss-gameforge-singleton`: Toast, Wired and Event Bus extend `SingletonNode`.

## Roadmap

- [ ] Autoload setup wizard
- [ ] Scene and feature generators
- [ ] Dialogue importers (JSON / CSV)
- [ ] Expanded module documentation
- [ ] Demo scenes

## Release Flow

- Feature work (`feature/<issue>-desc`, `fix/<issue>-desc`, ...) lands in `release` through
  squash merges. PR titles are Conventional Commits ending in `(#<issue>)`.
- release-please opens an rc PR on `release`. Merging it publishes prereleases such as
  `ss-gameforge-toast-v1.2.0-rc.1`.
- After QA, open the promotion PR from `release` to `main` and merge it with a
  **merge commit** (the only method `main` allows). That keeps `release` an ancestor
  of `main`, so the two branches never diverge.
- release-please then opens the stable release PR on `main`. Merging it publishes the
  stable releases, and the pipeline opens the version-update PRs on the landing page
  and docs repos.
- Finally, fast-forward `release` to `main` so the next cycle starts from the stable state.

## Contributing

See [CONTRIBUTING.md](./CONTRIBUTING.md) for setup and repository-specific
rules. The shared workflow, commit conventions, and community standards live in
[ss-community](https://github.com/slice-soft/ss-community/blob/main/CONTRIBUTING.md).

## Community

- 💬 **Questions and chat:** [Abeki Studio Discord](https://discord.gg/fBY3phPJzV), channel `#support`
- 🐛 **Bugs, ideas and proposals:** [open an issue](https://github.com/slice-soft/ss-gameforge-godot/issues/new/choose)
- 📜 **Governance:** the rules for every SliceSoft project live in [ss-community](https://github.com/slice-soft/ss-community). Key documents:

| Document | |
|---|---|
| [CONTRIBUTING.md](https://github.com/slice-soft/ss-community/blob/main/CONTRIBUTING.md) | Workflow, commit conventions, and PR guidelines |
| [GOVERNANCE.md](https://github.com/slice-soft/ss-community/blob/main/GOVERNANCE.md) | Decision-making and project roles |
| [CODE_OF_CONDUCT.md](https://github.com/slice-soft/ss-community/blob/main/CODE_OF_CONDUCT.md) | Community standards |
| [VERSIONING.md](https://github.com/slice-soft/ss-community/blob/main/VERSIONING.md) | SemVer policy and breaking changes |
| [SECURITY.md](https://github.com/slice-soft/ss-community/blob/main/SECURITY.md) | How to report vulnerabilities |
| [MAINTAINERS.md](https://github.com/slice-soft/ss-community/blob/main/MAINTAINERS.md) | Active maintainers |

## License

MIT. See [LICENSE](./LICENSE).

*Part of [GameForge](https://gameforge.abeki.studio), open source Godot tools by [Abeki Studio](https://abeki.studio). Built by [SliceSoft](https://slicesoft.dev) · [Sponsor SliceSoft](https://github.com/sponsors/slice-soft).*
