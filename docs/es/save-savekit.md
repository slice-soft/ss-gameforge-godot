# Save para SaveKit

`ss-gameforge-save-savekit` es un adaptador opcional para juegos que ya usan
[SaveKit](https://github.com/fernforestgames/godot-savekit). SaveKit convierte en datos los
nodos del grupo `saveable` y los restaura; [Save](save.md) guarda esos datos, con slots,
respaldo, checksum, autoguardado y migraciones.

> Para un juego nuevo usa solo Save: cada objeto se guarda solo y renombrar nodos es seguro.

## Configuración

Instálalo con addonkit, que también instala `ss-gameforge-save` y SaveKit 0.1.1. Activa
**GameForge Save** y **GameForge Singleton**. El autoload `SaveManager` de SaveKit no hace falta.

Agrega un `GFSaveKitSnapshot` como hijo del nivel:

```
Level
├─ GFSaveKitSnapshot
├─ Player   (grupo: saveable)
└─ Chest    (grupo: saveable)
```

```gdscript
GFSave.i.save_slot(&"slot1")
GFSave.i.load_slot(&"slot1")
```

Guarda los nodos que están **debajo** de su padre, no el padre. No toca los nodos de otros
niveles ni los autoloads. `save_to_dict`, `load_from_dict` y los demás métodos de SaveKit
funcionan igual. No llames además a `save_game()` y `load_game()` de SaveKit.

## Partidas que no encajan con la escena

SaveKit busca los nodos por su ruta y libera los que no están en la partida. Por sí solo, si
renombras `World` a `Overworld`, libera todos sus nodos al cargar una partida vieja.

Este adaptador compara primero la partida con la escena:

| Desde que se guardó la partida | Qué pasa |
|---|---|
| Se renombró, movió o quitó un nodo de la escena | Se rechaza: nada cambia |
| Ya no existe la escena de un objeto creado al jugar, o su padre | Se rechaza: nada cambia |
| Se agregó un nodo al archivo de la escena | Se queda, con sus propios valores |
| El jugador recogió o destruyó un nodo | No está, como se guardó |

Cuando se rechaza una partida se emite `restore_refused(problems)`, y volver a guardar
conserva los datos viejos en vez de sobrescribirlos. `load_slot()` igual devuelve `OK`,
porque el resto de la partida sí se cargó. Después puedes:

- **Indicar qué cambió** en `renamed_paths`. Cubre todo lo que hay debajo de cada ruta. Una
  ruta nueva vacía significa que el nodo se quitó a propósito:

```gdscript
renamed_paths = {
	"/root/Level/World": "/root/Level/Overworld",
	"/root/Level/World/OldChest": "",
}
```

- **Renunciar a los datos viejos** con `accept_current_state()`.

## API

| Miembro | Qué hace |
|---|---|
| `saveable_group` | El grupo que se guarda. Por defecto `saveable`. |
| `renamed_paths` | Ruta vieja -> ruta nueva. |
| `problems` | Por qué se rechazó la última restauración. |
| `accept_current_state()` | Desde ahora guarda la escena como está. |
| `restore_refused(problems)` | Señal: la partida no encajó. |

Extiende `GFSaveable`, así que `save_id`, `scope`, `reset_group` y `mark_changed()` también funcionan.

## Migraciones

La entrada tiene `nodes`, `placed` y `payload`, el JSON de SaveKit como texto. Una
[migración](save.md#versionado) puede editarlo.

## Límites

- Probado solo con SaveKit 0.1.1 (commit `9ca2dab`), en Godot 4.5 y 4.7. Esa versión está fijada.
- No puede detectar que dos nodos intercambiaron sus nombres, ni que un nodo tomó el nombre de otro anterior.
- Un nodo hecho por código, que no viene de una escena, solo recupera sus datos si tu código
  lo crea otra vez antes de cargar. SaveKit no puede crearlo.
- Los decimales conservan unos 15 dígitos.
- Cada vez se escribe el nivel completo. En un nivel grande, Save solo es más liviano de mantener.
