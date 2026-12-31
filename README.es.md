<p align="center">
  <a href="https://gameforge.abeki.studio"><img src=".github/assets/banner.png" alt="GameForge, addons open source para Godot 4" width="100%"></a>
</p>

<p align="center">
  <a href="https://gameforge.abeki.studio/es/">Sitio web</a> ·
  <a href="https://docs.gameforge.abeki.studio/es/">Documentación</a> ·
  <a href="https://github.com/slice-soft/ss-gameforge-godot/releases">Releases</a> ·
  <a href="https://discord.gg/fBY3phPJzV">Discord</a>
</p>

# GameForge para Godot

[English Version](README.md)

`ss-gameforge-godot` es el toolkit GameForge de Abeki Studio para
**Godot Engine 4.x**. Reúne bloques prácticos de gameplay y arquitectura para
acelerar proyectos sin imponer una estructura rígida.

[![Release](https://img.shields.io/github/v/release/slice-soft/ss-gameforge-godot)](https://github.com/slice-soft/ss-gameforge-godot/releases)
![Godot](https://img.shields.io/badge/Godot-4.x-478CBF?logo=godotengine&logoColor=white)
![License](https://img.shields.io/badge/License-MIT-green)
![Made in Colombia](https://img.shields.io/badge/Made%20in-Colombia-FCD116?labelColor=003893)

## Filosofía

GameForge sigue una línea simple:

- **Opt-in sobre lock-in**: usa solo los módulos que tu juego necesita
- **Legible sobre mágico**: el código debe poder inspeccionarse y extenderse con facilidad
- **Reutilizable sobre desechable**: la base debe servir en varios proyectos Godot
- **Práctico sobre ceremonial**: resolver problemas comunes con APIs pequeñas y directas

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

## Módulos incluidos

### SingletonNode
Acceso seguro a singletons tipo servicio.

```gdscript
SaveService.i.save_game()
BossFightDirector.i.next_phase()
```

### State Machine
Utilidades FSM orientadas a gameplay para personajes, enemigos, UI y flujos.
Los estados son nodos hijos, y la máquina solo reenvía los callbacks que cada uno define.

```gdscript
@export var running: StateBase   # referencia que sobrevive a renombrar
state_machine.change_to(running)
```

<img src=".github/assets/state_machine.gif" alt="Un personaje pasando por Idle, Run, Jump, Fall y Land" width="560">

### Toast UI
Helpers de feedback visual con cola, animaciones y soporte de temas.

```gdscript
ToastService.i.info("Guardado")
ToastService.i.success("Nivel completado")
ToastService.i.danger("Error al cargar")
```

<img src=".github/assets/toast.gif" alt="Toasts de info, éxito y error, un loader atado a una tarea y un toast arriba a la derecha" width="560">

### Dialogue Manager
Orquestación de diálogos desacoplada de la presentación. Las líneas viven en un
`DialogueResource`, así que escribir contenido nunca implica tocar la vista.

```gdscript
dialogue_view.play(resource)
```

<img src=".github/assets/dialogue.gif" alt="Una caja de diálogo con personajes y luego un globo de texto sobre uno de ellos" width="560">

> Etapa temprana: las líneas se reproducen en secuencia, con efecto máquina de
> escribir y soporte de BBCode. Las ramificaciones y opciones todavía no están.

### Wired
Entrada basada en acciones: el gameplay pide `"jump"`, nunca `KEY_SPACE`. Soporta
bindings por jugador, remapeo en runtime, cooperativo local y gamepads en caliente.

```gdscript
if GWInputManager.i.is_action_just_pressed("jump"):
	saltar()
```

<img src=".github/assets/wired.gif" alt="El menú de reasignación incluido cambiando Jump y Dash" width="560">

### Event Bus
Eventos tipados por juego: cada juego extiende `EventBus` con sus propias señales, y
los listeners se desconectan solos cuando salen del árbol de escena.

```gdscript
GameEvents.i.player_died.emit(player_id)
GameEvents.i.listen(self, {GameEvents.i.player_died: _on_player_died})
```

### Settings
Ajustes de usuario declarados (volumen, modo de ventana, idioma...) con validación,
migraciones, guardado seguro en `user://`, preview/revert para cambios arriesgados y
appliers opcionales de audio, display y locale.

```gdscript
GFSettings.i.set_value(&"audio/master", 0.8)
GFSettings.i.begin_preview(10.0)  # "¿Mantener estos ajustes de pantalla?"
```

### Timers
Ventanas de tiempo de gameplay (coyote time, buffer de salto, cooldowns) con una sola
fuente de verdad por ventana. Cada ventana es un nodo hijo que los diseñadores ajustan
en el árbol de escena; el código solo la nombra. `GFTimerOverlay` muestra las ventanas
abiertas mientras corre el juego.

```gdscript
@export var coyote: GFTimerWindow   # referencia que sobrevive a renombrar
coyote.start()
if want_jump and coyote.consume(): jump()
```

## Documentación

Cada addon tiene su página de referencia en ambos idiomas:

| Addon | Español | English |
|---|---|---|
| `ss-gameforge-singleton` | [SingletonNode](docs/es/singleton-node.md) | [SingletonNode](docs/en/singleton-node.md) |
| `ss-gameforge-toast` | [Toast](docs/es/toast.md) | [Toast](docs/en/toast.md) |
| `ss-gameforge-dialogue` | [Dialogue](docs/es/dialogue.md) | [Dialogue](docs/en/dialogue.md) |
| `ss-gameforge-state-machine` | [State Machine](docs/es/state-machine.md) | [State Machine](docs/en/state-machine.md) |
| `ss-gameforge-wired` | [Wired](docs/es/wired.md) | [Wired](docs/en/wired.md) |
| `ss-gameforge-event-bus` | [Event Bus](docs/es/event-bus.md) | [Event Bus](docs/en/event-bus.md) |
| `ss-gameforge-settings` | [Settings](docs/es/settings.md) | [Settings](docs/en/settings.md) |
| `ss-gameforge-save` | [Save](docs/es/save.md) | [Save](docs/en/save.md) |
| `ss-gameforge-save-cloud` | [Save Cloud](docs/es/save-cloud.md) | [Save Cloud](docs/en/save-cloud.md) |
| `ss-gameforge-save-savekit` | [Save para SaveKit](docs/es/save-savekit.md) | [Save for SaveKit](docs/en/save-savekit.md) |
| `ss-gameforge-timers` | [Timers](docs/es/timers.md) | [Timers](docs/en/timers.md) |

## Primeros pasos

1. Copia el addon de este repositorio dentro de `res://addons/` en tu proyecto Godot.
2. Activa el plugin desde `Project Settings -> Plugins`.
3. Instala los autoloads requeridos desde el panel del plugin si el módulo lo necesita.

> Cada módulo es su propio directorio de addon — `addons/ss-gameforge-toast/`,
> `addons/ss-gameforge-wired/`, y así. Copia solo los que necesites, más
> `ss-gameforge-singleton`: Toast, Wired, Event Bus y Settings extienden `SingletonNode`.

## Roadmap

- [ ] Wizard de autoloads
- [ ] Generadores de escenas y features
- [ ] Importadores de diálogos (JSON / CSV)
- [ ] Documentación ampliada por módulo
- [ ] Escenas demo

## Flujo de release

- Los features (`feature/<issue>-desc`, `fix/<issue>-desc`, ...) llegan a `release` mediante
  squash merge. Los títulos de PR siguen Conventional Commits y terminan en `(#<issue>)`.
- release-please abre un PR rc en `release`. Al mergearlo se publican prereleases como
  `ss-gameforge-toast-v1.2.0-rc.1`.
- Después de QA, abre el PR de promoción de `release` a `main` y mergéalo con
  **merge commit** (el único método que `main` permite). Así `release` sigue siendo
  ancestro de `main` y las ramas no divergen.
- Luego release-please abre el PR de release estable en `main`. Al mergearlo se publican
  los releases estables y el pipeline abre los PRs de actualización de versiones en los
  repos de la landing y la documentación.
- Por último, haz fast-forward de `release` a `main` para que el siguiente ciclo parta
  del estado estable.

## Contribuir

Consulta [CONTRIBUTING.md](./CONTRIBUTING.md) para setup y reglas específicas
de este repositorio. El flujo general, las convenciones de commit y las normas
de comunidad viven en
[ss-community](https://github.com/slice-soft/ss-community/blob/main/CONTRIBUTING.md).

## Comunidad

- 💬 **Preguntas y conversación:** [Discord de Abeki Studio](https://discord.gg/fBY3phPJzV), canal `#support`
- 🐛 **Bugs, ideas y propuestas:** [abre un issue](https://github.com/slice-soft/ss-gameforge-godot/issues/new/choose)
- 📜 **Gobernanza:** las reglas de todos los proyectos de SliceSoft viven en [ss-community](https://github.com/slice-soft/ss-community). Documentos clave:

| Documento | |
|---|---|
| [CONTRIBUTING.md](https://github.com/slice-soft/ss-community/blob/main/CONTRIBUTING.md) | Flujo de trabajo, commits y PRs |
| [GOVERNANCE.md](https://github.com/slice-soft/ss-community/blob/main/GOVERNANCE.md) | Toma de decisiones y roles |
| [CODE_OF_CONDUCT.md](https://github.com/slice-soft/ss-community/blob/main/CODE_OF_CONDUCT.md) | Estándares de comunidad |
| [VERSIONING.md](https://github.com/slice-soft/ss-community/blob/main/VERSIONING.md) | Política SemVer y breaking changes |
| [SECURITY.md](https://github.com/slice-soft/ss-community/blob/main/SECURITY.md) | Reporte de vulnerabilidades |
| [MAINTAINERS.md](https://github.com/slice-soft/ss-community/blob/main/MAINTAINERS.md) | Maintainers activos |

## Licencia

MIT. Consulta [LICENSE](./LICENSE).

*Parte de [GameForge](https://gameforge.abeki.studio/es/), herramientas open source para Godot de [Abeki Studio](https://abeki.studio). Hecho por [SliceSoft](https://slicesoft.dev) · [Patrocina a SliceSoft](https://github.com/sponsors/slice-soft).*
