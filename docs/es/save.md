# Save

`ss-gameforge-save` hace que cada objeto se guarde solo. Agrega un `GFSaveable` bajo
un cofre, una moneda, una puerta o el jugador, elige qué guardar, y él se registra,
se guarda, se restaura y se elimina por su cuenta. Los ids sobreviven a renombrar o
mover nodos y archivos de nivel, y los archivos de guardado se escriben de forma segura.

Sirve para cualquier género. Qué persiste se decide por objeto, en tus escenas.

> Requiere `ss-gameforge-singleton`: `GFSave` extiende `SingletonNode`.
> Con addonkit se instala automáticamente.

## Cuándo usarlo

- El mundo debe recordar cosas: cofres abiertos, monedas recogidas, jefes derrotados,
  atajos abiertos, zonas descubiertas.
- Quieres slots de guardado, un autoguardado y una pantalla de slots con tiempo de
  juego o el lugar actual.
- Reorganizas niveles seguido y los guardados no deben romperse al mover nodos o archivos.

## Configuración

1. Activa **GameForge Save** (y **GameForge Singleton**) en
   **Proyecto → Configuración del proyecto → Plugins**.
2. Agrega un nodo `GFSave` a tu escena principal o a una escena autoload, o créalo en código:

```gdscript
GFSave.ensure(get_tree().root)
```

## Inicio rápido: una moneda y un cofre, sin código

Agrega un `GFSaveable` como hijo del objeto a guardar. El editor llena `save_id` por ti.

```
Cofre (chest.gd: var opened := false)
└─ GFSaveable   properties = [opened]
```

Pon todos los cofres que quieras: cada copia en un nivel recibe su propio id de
instancia, así que abrir uno no abre los demás.

Para guardar, cargar y recoger cosas:

```gdscript
GFSave.i.save_slot(&"slot1")
GFSave.i.load_slot(&"slot1")

# coin.gd
func _on_body_entered(_body: Node) -> void:
	$GFSaveable.remove_permanently()  # en vez de queue_free(): no vuelve nunca
```

## Qué persiste: lo eliges por objeto

Solo persisten los objetos con un `GFSaveable`. Las reglas del género son una
decisión de diseño de niveles:

| Objeto | Configuración | Resultado |
|---|---|---|
| Coleccionable (moneda, fragmento, objeto clave) | `GFSaveable` + `remove_permanently()` al recogerlo | no vuelve nunca |
| Enemigo común | sin `GFSaveable` | reaparece cada vez que carga la escena |
| Jefe / mini-jefe | `GFSaveable` + `remove_permanently()` al derrotarlo | queda derrotado |
| Muro rompible, atajo, palanca | `GFSaveable` con `properties = [open]` | queda abierto |
| Jugador, inventario | `GFSaveable` con `scope = GLOBAL` | los mismos datos en todos los niveles |
| Ítem soltado, trampa colocada, invocación | creado con `GFSaveSpawner.spawn()` | vuelve donde estaba |

### Grupos de reseteo

Para enemigos que siguen muertos hasta que el jugador descansa, pon `reset_group` en
su `GFSaveable` (por ejemplo `enemies`) y elimínalos con `remove_permanently()`.
Cuando el jugador descansa:

```gdscript
GFSave.i.reset_group(&"enemies")  # vuelven la próxima vez que cargue cada nivel
```

Los jefes no tienen grupo, así que siguen derrotados.

## API principal

### `GFSaveable` (hijo del objeto que guarda)

| Miembro | Qué hace |
|---|---|
| `save_id` | Id del objeto. Lo llena el editor; edítalo para un nombre legible (`jefe_final`). |
| `scope` | `SCENE` (por defecto): una entrada por nivel e instancia. `GLOBAL`: una sola entrada para todo el juego. |
| `properties` | Propiedades del padre a guardar (`hp`, `opened`, `global_position`...). |
| `reset_group` | Grupo opcional para `GFSave.reset_group()`. |
| `mark_changed()` | Llámalo tras un cambio importante: arranca la cuenta del autoguardado. |
| `remove_permanently()` | Libera al padre y evita que vuelva. |
| `_get_save_data() -> Dictionary` / `_load_save_data(data)` | Sobrescríbelos para guardar algo propio. |
| `get_full_id()` | El id en el archivo (`uid://.../3fa1/chest`). |
| `is_changed()` | Verdadero tras `mark_changed()` hasta el siguiente guardado exitoso. |

Señal: `loaded(data)`, emitida tras aplicar los datos guardados.

Los datos se restauran **después del `_ready` del padre**, así que un `_ready` que
reinicia valores no pisa lo que se cargó.

### `GFSave` (uno por juego)

| Miembro | Qué hace |
|---|---|
| `GFSave.i` / `GFSave.ensure(root)` | La instancia activa. |
| `save_slot(slot)` / `load_slot(slot)` | Guarda o carga un slot. Ids de slot: minúsculas, dígitos, `_`; se rechazan los nombres de dispositivo de Windows (`con`, `nul`, `com1`...). |
| `delete_slot(slot)` / `has_slot(slot)` | Gestión de slots. |
| `list_slots() -> Array[Dictionary]` | Meta de cada slot, el más reciente primero. |
| `read_slot_meta(slot)` | Meta de un slot, sin cargarlo. |
| `current_slot` | Último slot guardado o cargado. |
| `new_game()` | Olvida la partida en memoria y cancela un autoguardado pendiente. |
| `last_save_time` | Hora unix del último guardado exitoso, `0` antes del primero. |
| `autosave_enabled`, `autosave_delay`, `autosave_slot` | Ajustes del autoguardado (`true`, `2.0`, `autosave`). |
| `autosave()` | Escribe el autoguardado ya (un checkpoint). |
| `adopt_autosave(slot)` | Copia el autoguardado a un slot. |
| `save_version` / `add_migration(from, fn)` | Versionado de tus datos guardados. |
| `reset_group(group)` | Ver [Grupos de reseteo](#grupos-de-reseteo). |
| `backend` | Dónde se guarda. Por defecto `GFSaveFileBackend` en `user://saves`. |

Señales: `saved(slot, error)`, `loaded(slot, status)`, `failed(slot, error)`,
`collecting_meta(meta)`.

## Pantallas de slots

Cada slot tiene un archivo meta pequeño que se lee sin cargar la partida. Agrega lo
que muestra tu pantalla de slots con `collecting_meta`:

```gdscript
GFSave.i.collecting_meta.connect(func(meta: Dictionary):
	meta.lugar = current_zone_name
	meta.porcentaje = Progress.percent()
	meta.monedas = player.coins
	meta.items = ["llave_roja", "doble_salto"])

for meta in GFSave.i.list_slots():
	add_row(meta.slot, meta.lugar, meta.porcentaje,
		Time.get_datetime_string_from_unix_time(meta.timestamp))
```

`timestamp`, `slot` y `save_version` siempre están. El meta guarda solo datos
simples: para íconos guarda una ruta o un id, no una textura.

Los nombres visibles ("Slot 1", "Última partida") son de tu UI y tus traducciones,
no de los ids de slot.

## Autoguardado

`mark_changed()` (y `remove_permanently()`) arrancan una cuenta de `autosave_delay`
segundos. Los cambios en medio la reinician, así que una ráfaga de cambios es una
sola escritura. Un autoguardado pendiente también se escribe al cerrar la ventana del
juego o al salir del juego. El autoguardado solo escribe `autosave_slot`: para guardar también el slot del
jugador, llama tú a `save_slot()`.

## Cambio de escena

Cargar un slot restaura datos; ir a la escena correcta es trabajo de tu juego. Guarda
la ruta de la escena en un saveable global o en el meta, y cambia de escena después
de `load_slot()`. Los objetos se restauran solos al cargar su escena.

Dentro de una misma sesión, un nivel que dejas guarda su estado en memoria, así que
volver no requiere cargar. Cargar un slot también reinicia los objetos vivos de los que
el slot no tiene datos, así que nada de la sesión anterior se cuela en la partida cargada.

## Objetos creados en juego (`GFSaveSpawner`)

Los objetos creados mientras se juega (un ítem que suelta el jugador, una antorcha
colocada, un aliado invocado) no están en ningún archivo de escena, así que nada los
traería de vuelta. Créalos con un `GFSaveSpawner`:

```gdscript
@onready var drops: GFSaveSpawner = $Drops

func drop_item(scene: PackedScene, at: Vector2) -> void:
	var item: Node2D = drops.spawn(scene)
	item.position = at
```

| Miembro | Qué hace |
|---|---|
| `spawn(scene) -> Node` | Crea `scene` como hijo, lo registra y arranca la cuenta del autoguardado. |
| `get_spawned() -> Array[Node]` | Objetos registrados que siguen vivos. |
| `remove_permanently()` | Libera todos los objetos creados y los olvida; el spawner se queda. |

- El spawner guarda la escena de cada objeto (`uid://`) y su transform relativo al
  spawner (`transform` para Node2D/Node3D, `position` para Control). Lo demás lo
  guardan los `GFSaveable` que lleve dentro, como siempre.
- Al cargar, o al volver al nivel, el spawner crea los objetos que faltan, mueve los
  que siguen y libera los que el guardado no tiene.
- Un objeto liberado de cualquier forma (`queue_free()`, `remove_permanently()`) no se
  vuelve a crear y sus datos se descartan. Los ids de runtime nunca se reutilizan en un guardado.
- El spawner es un `GFSaveable`: recibe su `save_id` del editor y tiene `scope`. Los
  saveables dentro de objetos creados se guardan bajo él (`<nivel>/drops/r3/item`),
  así que se pueden anidar spawners.
- Los hijos que agregues al spawner en el editor nunca se tocan.
- Las escenas deben estar guardadas en un archivo: una `PackedScene` sin guardar se
  crea pero no se registra, con un aviso.

## Alcances e ids

- Un saveable con `scope = SCENE` pertenece al archivo de escena más externo en el que
  está (normalmente tu nivel). El alcance usa el `uid://` de esa escena, así que
  renombrar o mover el archivo conserva los guardados.
- Dentro del nivel, cada instancia de escena que contiene saveables recibe un id de
  instancia (metadata `gf_save_iid`), que escribe el plugin del editor. Duplicar un
  nodo con Ctrl+D le da a la copia un id nuevo.
- Salas cargadas dentro de una escena más grande, o escenas agregadas por código:
  agrega un `GFSaveScope` en su raíz. Pon su `key` cuando la misma escena puede
  agregarse más de una vez (`room_3`). Sin key usa el `uid://` de la escena.
- Cuando una escena nueva entra antes de que se libere la vieja (un fade, reiniciar un
  nivel), los objetos con el mismo id coinciden un momento: el nuevo espera y toma el
  relevo, con los datos más recientes, cuando el viejo sale. Dos objetos que siguen en
  el árbol con el mismo id se reportan con un aviso, y solo se guarda el primero.

## Versionado

Sube `save_version` cuando los datos guardados cambien de significado, y agrega una
migración desde la versión anterior. Una migración recibe el Dictionary crudo del
guardado (`meta`, `scopes`) y lo edita en el lugar:

```gdscript
GFSave.i.save_version = 2
GFSave.i.add_migration(1, func(save: Dictionary):
	var player: Dictionary = save.scopes.global.objects.get("player", {})
	player.lives = player.get("hp", 3))  # "hp" pasó a llamarse "lives"
```

Un guardado de una versión más nueva se rechaza (`failed` con `ERR_FILE_UNRECOGNIZED`).

## Archivos

`GFSaveFileBackend` escribe `user://saves/<slot>.save` y `<slot>.meta`.

- Cada escritura va primero a un archivo `.tmp` y reemplaza el guardado solo cuando
  está completo. El guardado anterior queda como `.bak`.
- Un guardado ilegible se mueve a `.corrupt` y se usa el `.bak`.
- Un guardado `BINARY` termina con un checksum SHA-256, así que un archivo dañado que
  todavía se puede decodificar se trata como ilegible en vez de cargar valores
  erróneos. Los guardados sin checksum (0.1.0) se siguen cargando y lo reciben la
  próxima vez que se escriben. Detecta daños, no trampas: cualquiera puede editar un
  guardado y volver a calcularlo. Los guardados `TEXT` no lo llevan, para poder
  editarlos a mano.
- `encoding`: `BINARY` (por defecto) o `TEXT` (JSON legible que conserva `Vector2`,
  `Color` y otros tipos).
- Los guardados nunca contienen Objects. Cargar un archivo nunca crea uno, así que un
  guardado compartido o editado no puede ejecutar código. Los Objects en los datos se
  descartan con un aviso.

Para continuar en otro dispositivo usa [Save Cloud](save-cloud.md). Para reemplazar los
archivos por otro almacenamiento que responda de inmediato, extiende `GFSaveBackend`
y asígnalo a `GFSave.i.backend`.

### En la Web

Godot mantiene `user://` en memoria y lo copia al almacenamiento del navegador un momento
después de cada escritura. Un guardado que devolvió `OK` se pierde si la pestaña se cierra
antes de que termine esa copia, pero los archivos ya almacenados siguen enteros.

- Un autoguardado pendiente **no** se conserva al cerrar la pestaña ni al salir del juego.
  Llama a `save_slot()` en los momentos importantes (un checkpoint, el final de un nivel)
  y usa un `autosave_delay` corto.
- No le digas al jugador que ya puede cerrar la pestaña justo después de guardar. Espera
  antes al menos un segundo; un equipo ocupado necesita más. Godot no avisa cuándo termina la copia.

## Overlay de depuración

Agrega un `GFSaveOverlay` (un `CanvasLayer`) en cualquier parte de la escena en juego.
Muestra el slot actual, hace cuánto se guardó y si hay un autoguardado pendiente, y
luego una fila por saveable vivo: su id (con el `uid://` acortado), su alcance y un
`*` cuando cambió desde el último guardado. Exports: `toggle_action`,
`show_in_release`, `screen_offset`, `font_size`. Oculto en builds de release salvo que
`show_in_release` esté activo.
