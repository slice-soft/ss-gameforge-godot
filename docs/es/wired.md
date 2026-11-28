# Wired

`GWInputManager` es un sistema de entrada construido alrededor de **acciones** y
**jugadores**. El código de gameplay pide `"jump"`, nunca `KEY_SPACE`. Cada
jugador tiene una copia privada de todas las acciones, así que dos personas en la
misma máquina pueden remapear la misma acción de forma distinta.

> Requiere `ss-gameforge-singleton`: `GWInputManager` extiende `SingletonNode`.

## Cuándo usarlo

- Cuando los jugadores deben poder remapear controles en tiempo de ejecución.
- Cuando necesitas cooperativo local donde cada jugador tiene su dispositivo y sus bindings.
- Cuando quieres gamepads conectables en caliente, incluido "presiona cualquier botón para unirte".
- Cuando el mapa de entrada del proyecto en Godot no alcanza porque es global.

## El modelo

| Concepto | Qué es |
|---|---|
| `GWBinding` | Una entrada física: una tecla, un botón de mouse, un botón de pad, un lado de eje. |
| `GWAction` | Un grupo con nombre de 1..N bindings. Es a lo que se refiere el gameplay. |
| `GWPlayer` | Un jugador con su copia de todas las acciones y su lista de dispositivos. |
| `GWDevice` | Un dispositivo conectado. `-1` es siempre teclado/mouse. |

Las acciones se registran primero como **plantillas** en el manager, y luego se
clonan en cada jugador al crearlo. Remapear la acción de un jugador nunca toca la
plantilla ni a los demás jugadores.

## API clave

- `GWInputManager.i` devuelve la instancia activa; `GWInputManager.ensure(root)` la crea.
- `define_action(name, display_name, bindings, category, max_bindings)` registra una plantilla.
- `define_axis(name, display_name, positive, negative, category, max_bindings, positive_name, negative_name)` registra una plantilla de eje.
- `create_player(player_id, player_name)` clona las plantillas en un jugador nuevo.
- `is_action_pressed(name, player_id)`, `is_action_just_pressed(name, event, player_id)`,
  `is_action_just_released(name, event, player_id)`, `get_action_strength(name, player_id)`.
- `get_action_axis(name, player_id)` y `get_vector(neg_x, pos_x, neg_y, pos_y, player_id)`.
- `start_rebind_listen(player_id, action_name, binding_index)` captura la siguiente entrada.
- `GWRebindMenu` (`scenes/gw_rebind_menu.tscn`) es una pantalla de remapeo lista, construida sobre esa API.
- `reset_player_to_defaults(player_id)` restaura un jugador; `GWPlayer.remove_binding(action, slot, negative)` vacía una ranura.
- `save_all_profiles(path)` / `load_all_profiles(path)` persisten los bindings como JSON.
- `GWBinding.from_key()`, `.from_joy_button()`, `.from_joy_axis()`, `.from_mouse_button()`.

> Los bindings de teclado son **físicos**: `from_key(KEY_W)` es la tecla en la
> posición de la W, que en un teclado AZERTY es la Z, así que WASD funciona en
> cualquier distribución. `GWBinding.get_display_name()` muestra la etiqueta de
> esa tecla en la distribución actual del jugador (en escritorio; en headless,
> móvil y web usa el nombre de US QWERTY). Las entradas de gamepad llevan prefijo
> — `Pad A`, `Pad LX +` — para que nunca se confundan con teclas.

## Uso: crear el manager

```gdscript
func _enter_tree() -> void:
	SingletonNode.ensure_for(GWInputManager, get_tree().root, "GWInputManager")
```

`GWInputManager.ensure(get_tree().root)` hace lo mismo en una sola llamada.

## Uso: definir acciones y un jugador

Las plantillas deben existir **antes** de `create_player()`, porque es ahí donde
se clonan. Esta es la configuración del showcase:

```gdscript
func _setup_input() -> void:
	var wired := GWInputManager.i

	wired.define_action("next_pokemon", "Next Pokémon", [
		GWBinding.from_key(KEY_RIGHT),
		GWBinding.from_key(KEY_D),
	], "Navigation", 2)

	wired.define_action("open_pokedex", "Open Pokédex", [
		GWBinding.from_key(KEY_ENTER),
		GWBinding.from_key(KEY_SPACE),
	], "Navigation", 2)

	var player := wired.create_player(0, "Player 1")
	player.accepts_keyboard = true
```

`display_name` y `category` son lo que muestra y agrupa una pantalla de
remapeo; `max_bindings` limita cuántas alternativas acepta la acción
(`0` = sin límite).

> Un jugador creado antes de definir una acción no la tendrá. Define todas las
> acciones primero, o vuelve a llamar `create_player()` después de agregar más.

## Uso: leer la entrada

El jugador `0` es el predeterminado, así que el código de un solo jugador queda corto:

```gdscript
func _process(_delta: float) -> void:
	if GWInputManager.i.is_action_just_pressed("open_pokedex"):
		abrir_pokedex()

	if GWInputManager.i.is_action_pressed("run"):
		speed = run_speed
```

Llamados sin evento, `is_action_just_pressed()` e `is_action_just_released()`
usan seguimiento por frame, así que son seguros dentro de `_process()` y de
`_physics_process()`. Una pulsación cuenta una sola vez: mantener el stick, la
repetición de tecla o pulsar un segundo binding de una acción que ya está
presionada no la vuelve a disparar, y la liberación solo se emite cuando ya no
queda ningún binding presionado. Pasa el evento cuando estés en `_input()` y
quieras reaccionar a ese evento exacto:

```gdscript
func _input(event: InputEvent) -> void:
	if GWInputManager.i.is_action_just_pressed("jump", event):
		saltar()
```

Para movimiento, `get_vector()` arma el vector con cuatro acciones:

```gdscript
var direction := GWInputManager.i.get_vector(
	"move_left", "move_right", "move_up", "move_down"
)
```

## Uso: cooperativo local

Dale a cada jugador su propio dispositivo. El teclado se habilita por jugador;
los gamepads se asignan en exclusiva:

```gdscript
var p1 := wired.create_player(0, "Player 1")
p1.accepts_keyboard = true

var p2 := wired.create_player(1, "Player 2")
p2.assign_gamepad(0)
```

Asignar un pad se lo quita a quien lo tuviera antes. Para un solo jugador que
debe tomar cualquier pad que se conecte, usa `accepts_any_gamepad`: lee todos
los pads conectados que ningún otro jugador haya reclamado. Cargar una config
`SINGLE` u `ONLINE` lo activa para el jugador 0.

```gdscript
var p1 := wired.create_player(0, "Player 1")
p1.accepts_keyboard = true
p1.accepts_any_gamepad = true
```

Luego pasa el id del jugador al leer:

```gdscript
if GWInputManager.i.is_action_pressed("attack", 1):
	players[1].attack()
```

### Presiona para unirte

`unassigned_device_pressed` se emite cuando un dispositivo que nadie tiene
asignado produce una pulsación — que es justo la señal que necesita una pantalla
de ingreso:

```gdscript
func _ready() -> void:
	GWInputManager.i.unassigned_device_pressed.connect(_on_device_pressed)

func _on_device_pressed(device_id: int) -> void:
	var slot := siguiente_slot_libre()
	var player := GWInputManager.i.create_player(slot, "Player %d" % (slot + 1))
	player.assign_gamepad(device_id)
```

`get_unassigned_gamepads()` lista los pads todavía libres, y
`device_connected` / `device_disconnected` cubren la conexión en caliente. Un
pad que se desconecta vuelve al mismo jugador cuando se reconecta.

> Llamar a `create_player()` con un id que ya existe reemplaza a ese jugador
> (primero se emite `player_removed`) y libera sus pads.

## Uso: remapear en tiempo de ejecución

El remapeo es un modo de escucha: el manager captura la siguiente entrada válida
de un dispositivo **que pertenece al jugador** y la escribe en el slot que
nombraste. La entrada de dispositivos de otros jugadores se ignora, así que P1
no puede remapear con el pad de P2.

```gdscript
func _on_boton_remapear(action_name: String) -> void:
	GWInputManager.i.rebind_listening.connect(_on_listening, CONNECT_ONE_SHOT)
	GWInputManager.i.binding_remapped.connect(_on_remapped, CONNECT_ONE_SHOT)
	GWInputManager.i.start_rebind_listen(0, action_name, 0)

func _on_listening(player_id: int, action_name: String, binding_index: int) -> void:
	label.text = "Presiona una entrada para %s..." % action_name

func _on_remapped(player_id: int, action_name: String) -> void:
	refrescar_lista_remapeo()
```

`binding_index` es qué slot sobrescribir — `0` es el binding principal, `1` la
primera alternativa, y así. Un slot más allá de `max_bindings` no se puede
llenar: el remapeo se cancela y se emite `rebind_cancelled` en lugar de
`binding_remapped`.

`start_rebind_listen()` devuelve `false` y no escucha cuando el jugador o la
acción no existen, o la acción tiene `allow_rebind = false`.

Mientras escucha, `is_listening_for_rebind()` devuelve true y las consultas de
gameplay no reciben entrada, así que la tecla que se está capturando no dispara
también aquello a lo que está asignada hoy. `cancel_rebind_listen()` aborta y
emite `rebind_cancelled`.

Los bindings de gamepad capturados se guardan con `device_id = -1`, es decir
"cualquier pad de este jugador", así que siguen funcionando tras una reconexión
o en otra máquina.

Para remapear el lado negativo de una acción de eje, pasa `negative = true`:

```gdscript
GWInputManager.i.start_rebind_listen(0, "steer", 0, true)   # "girar a la izquierda"
```

Si la nueva entrada ya está asignada a otras acciones del mismo jugador, el
remapeo se mantiene y se emite
`rebind_conflict(player_id, action_name, conflicting_actions)` para que la
pantalla avise o intercambie:

```gdscript
GWInputManager.i.rebind_conflict.connect(func(pid, action, others):
	warning.text = "%s también lo usa %s" % [action, ", ".join(others)]
)
```

## Uso: el menú de remapeo listo

`GWRebindMenu` es una pantalla de controles que puedes meter en cualquier menú
de opciones. Instancia
`res://addons/ss-gameforge-wired/scenes/gw_rebind_menu.tscn` y muéstrala:

```gdscript
const REBIND_MENU := preload("res://addons/ss-gameforge-wired/scenes/gw_rebind_menu.tscn")

func open_controls() -> void:
	var menu: GWRebindMenu = REBIND_MENU.instantiate()
	menu.player_id = 0
	menu.closed.connect(menu.queue_free)
	$UI.add_child(menu)
```

Lista las acciones del jugador por categoría, una fila por acción (dos para un
eje: su lado positivo y su lado negativo, nombrados con `positive_name` /
`negative_name`) y un botón por ranura de binding:

- **Presiona una ranura** (clic, o `ui_accept` con el foco de teclado o mando)
  y la siguiente entrada del jugador pasa a ser ese binding. Escape o
  `listen_timeout` segundos la cancelan.
- **Clic derecho sobre una ranura** la vacía.
- **Reset to defaults** restaura los bindings por defecto de este jugador.
- **Back**, o `ui_cancel`, emite `closed`. Qué pasa después lo decides tú.

Ocultar el menú cancela una captura en curso. Solo ofrece la primera ranura
vacía de cada acción (los bindings se llenan en orden) y oculta las acciones con
`allow_rebind = false`, salvo que actives `show_locked_actions`.

| Propiedad | Por defecto | Hace |
|---|---|---|
| `player_id` | `0` | De quién son los bindings que se muestran. Cambiarlo reconstruye la lista. |
| `slots` | `2` | Columnas de ranuras. Una acción con `max_bindings` menor muestra menos. |
| `categories` | todas | Solo estas categorías, en este orden. |
| `conflict_policy` | `SWAP` | Qué pasa cuando la nueva entrada ya está asignada (ver abajo). |
| `listen_timeout` | `5.0` | Segundos antes de abandonar una captura (`0` = nunca). |
| `auto_save` / `save_path` | `true` / archivo por defecto | Guarda cada cambio con `save_all_profiles()`. |
| `focus_on_show` | `true` | Enfoca la primera ranura al mostrarse, para navegar con mando. |
| Grupo de textos | inglés | Título, avisos y botones; cada uno pasa por `tr()`. |

Un conflicto es que la nueva entrada ya esté en otra ranura del mismo jugador:
otra acción, u otra ranura o el otro lado de la misma acción. `conflict_policy`
decide qué pasa. Con Q en "Jump" y el jugador poniendo Q en "Dash":

| Política | Resultado |
|---|---|
| `SWAP` (por defecto) | Dash queda con Q y Jump recibe la tecla vieja de Dash. Cualquier otro conflicto se vacía. |
| `REPLACE` | Dash queda con Q y la ranura de Jump queda vacía. |
| `REJECT` | Se rechaza: Dash conserva lo que tenía y el menú avisa que Q ya está en uso. |
| `ALLOW` | Ambos se quedan con Q, con un aviso. Para entradas compartidas entre contextos. |

Con `SWAP`, `REPLACE` y `REJECT` una entrada nunca termina haciendo dos cosas.
Cada política muestra su propia línea de estado (`swapped_text`,
`replaced_text`, `rejected_text`, `conflict_text`).

Señales: `closed`, `binding_changed(action_name, slot, negative)` (no se emite
cuando `REJECT` rechaza) y `conflict_detected(action_name, conflicting_actions)`.

El menú trae un `Theme` sencillo por defecto. Reemplaza el `theme` de la raíz
por el tuyo para cambiar su estilo. Además de los tipos estándar usa las
variaciones de tipo `GWRebindCategory` y `GWRebindAction` (Labels),
`GWRebindSlot` (Buttons) y `GWRebindStatus` (la línea de aviso y conflictos).

Para cooperativo local, muestra un menú por jugador con distinto `player_id`:
cada uno captura solo de los dispositivos de su jugador.

## Uso: guardar los bindings

```gdscript
GWInputManager.i.save_all_profiles()                  # user://gw_bindings.json
GWInputManager.i.load_all_profiles()
GWInputManager.i.reset_all_to_defaults()
```

`load_all_profiles()` no hace nada si el archivo no existe, y solo aplica
bindings a jugadores que **ya existen** — así que crea los jugadores primero y
carga después. Además de los bindings restaura `accepts_keyboard` y
`accepts_any_gamepad` de cada jugador. Las asignaciones de gamepads no se
guardan, porque los ids de dispositivo cambian entre sesiones.

Para varios perfiles con nombre, `GWProfileManager` envuelve lo mismo en slots:

```gdscript
GWProfileManager.save(GWInputManager.i, "zurdo")
GWProfileManager.load_profile(GWInputManager.i, "zurdo")
GWProfileManager.list_profiles()      # ["zurdo", "default"]
GWProfileManager.delete_profile("zurdo")
```

Cada perfil es su propio archivo, `user://gw_profile_<nombre>.json`.

## Uso: el panel del editor

Al habilitar el plugin aparece una pestaña principal **GodotWired** junto a 2D,
3D y Script. Úsala para construir un recurso `GWConfig` — la lista de acciones
del proyecto, su modo de jugadores (`SINGLE`, `LOCAL_COOP`, `ONLINE`) y los
bindings por defecto — y cárgalo al arrancar en vez de llamar `define_action()` a
mano:

```gdscript
const CONFIG := preload("res://input/game_input.tres")

func _enter_tree() -> void:
	SingletonNode.ensure_for(GWInputManager, get_tree().root, "GWInputManager")
	GWInputManager.i.load_config(CONFIG)
```

> `load_config()` limpia todas las plantillas **y jugadores** existentes antes de
> aplicar la configuración. Llámalo durante el arranque, no a mitad de partida.

## Acciones de eje

Una acción puede ser un eje en vez de un botón. Entonces guarda bindings para la
dirección positiva y una segunda lista para la negativa, y se lee como un único
valor en `[-1.0, 1.0]`:

```gdscript
wired.define_axis("steer", "Steer",
	[GWBinding.from_key(KEY_D), GWBinding.from_joy_axis(JOY_AXIS_LEFT_X, 1.0)],
	[GWBinding.from_key(KEY_A), GWBinding.from_joy_axis(JOY_AXIS_LEFT_X, -1.0)],
	"Driving", 2, "right", "left")

var steer := GWInputManager.i.get_action_axis("steer")
```

En un `GWConfig`, pon `action_type` en `AXIS` y llena `default_bindings` (lado
positivo) y `default_negative_bindings` (lado negativo).

`positive_name` y `negative_name` en la acción son las etiquetas que muestra una
pantalla de remapeo para cada lado ("acelerar" / "frenar").
