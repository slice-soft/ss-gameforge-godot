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
- `define_action(name, display_name, bindings, category, max_bindings, maps)` registra una plantilla.
- `define_axis(name, display_name, positive, negative, category, max_bindings, positive_name, negative_name, maps)` registra una plantilla de eje.
- `set_map_enabled(map, enabled, player_id)` / `enable_only_maps(maps, player_id)` cambian el contexto de entrada (Gameplay, UI, Vehicle).
- `is_action_long_pressed()`, `is_action_tapped()`, `is_action_double_tapped()`, `get_action_hold_time()`, `is_action_held_for()` leen mantener y toques.
- `use_button_labels = true` lee los botones del mando por letra impresa y no por posición (en mandos Nintendo se intercambian A/B y X/Y).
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

## Uso: mantener, toque y doble toque

Estos comportamientos son **opcionales por acción**: enciende los que una
acción necesite con sus flags `behaviors`. Una acción sin ellos nunca dispara
pulsación larga, toque ni doble toque, y no emite sus señales.

| Flag | Activa |
|---|---|
| `GWAction.HOLD` | `is_action_long_pressed()`, `action_long_pressed` |
| `GWAction.TAP` | `is_action_tapped()`, `action_tapped` |
| `GWAction.DOUBLE_TAP` | `is_action_double_tapped()`, `action_double_tapped` |

Dos ajustes los afinan: `hold_time` (0.5 s por defecto) y `double_tap_time`
(0.3 s por defecto). `get_action_hold_time()` e `is_action_held_for()` funcionan
en cualquier acción, con o sin flags.

| Consulta | True |
|---|---|
| `is_action_long_pressed(action)` | En el cuadro en que la acción llega a `hold_time` mantenida. Una vez por pulsación. |
| `is_action_tapped(action)` | En el cuadro en que se suelta antes de `hold_time`. |
| `is_action_double_tapped(action)` | En el cuadro de un segundo toque que empieza dentro de `double_tap_time` tras soltar el primero. |
| `get_action_hold_time(action)` | Segundos mantenida en la pulsación actual (0 si está suelta). |
| `is_action_held_for(action, seconds)` | Mientras lleva al menos `seconds` mantenida. |

```gdscript
var fire := GWInputManager.i.define_action("fire", "Disparar", [GWBinding.from_key(KEY_L)])
fire.behaviors = GWAction.HOLD | GWAction.TAP | GWAction.DOUBLE_TAP
fire.hold_time = 0.6   # antes de create_player(), o en player.actions["fire"]

func _process(_delta: float) -> void:
	var w := GWInputManager.i
	barra_carga.value = minf(w.get_action_hold_time("fire") / 0.6, 1.0)
	if w.is_action_long_pressed("fire"):
		disparo_cargado()
	elif w.is_action_double_tapped("fire"):
		esquivar()
	elif w.is_action_tapped("fire"):
		disparar()
```

- Se leen como `is_action_just_pressed()`: true en un solo cuadro, desde
  `_process()` o `_physics_process()`. Todas reciben `player_id` (0 por defecto).
- Señales para código por eventos: `action_long_pressed(player_id, action)`,
  `action_tapped(player_id, action)`, `action_double_tapped(player_id, action)`.
- Una pulsación larga no es toque: soltar después de `hold_time` no dispara
  nada. Las dos pulsaciones de un doble toque también son toques, así que un
  doble toque dispara toque, doble toque, toque. Si un toque simple no debe
  ejecutarse cuando le sigue un doble toque, actúa sobre el toque cuando haya
  pasado `double_tap_time` sin doble toque.
- Tres toques rápidos hacen un doble toque; un cuarto hace el segundo.
- Siguen los mapas de acciones: no se mide nada mientras los mapas de la acción
  están apagados, y una entrada ya mantenida cuando su mapa se enciende no
  empieza a contar.
- En un `GWConfig`, `behaviors` (casillas en el inspector), `hold_time` y
  `double_tap_time` están en cada `GWActionConfig`.

## Uso: mapas de acciones (contextos)

Un mapa de acciones es un contexto en el que un grupo de acciones tiene
sentido: `Gameplay`, `UI`, `Vehicle`, `Dialogue`. Pon las acciones en mapas y
luego enciende y apaga mapas por jugador según cambie el contexto del juego. Un
menú de pausa, por ejemplo, apaga `Gameplay` para que el personaje no salte
mientras el jugador elige opciones con los mismos botones.

```gdscript
var w := GWInputManager.i
w.define_action("jump", "Saltar", [GWBinding.from_key(KEY_SPACE)], "Movimiento", 2, ["Gameplay"])
w.define_action("accept", "Aceptar", [GWBinding.from_key(KEY_SPACE)], "Menú", 2, ["UI"])
w.define_action("pause", "Pausa", [GWBinding.from_key(KEY_ESCAPE)], "Sistema", 2, ["Gameplay", "UI"])
w.define_action("screenshot", "Captura", [GWBinding.from_key(KEY_F12)])  # sin mapa: siempre activa

func abrir_menu() -> void:
	GWInputManager.i.enable_only_maps(["UI"])

func cerrar_menu() -> void:
	GWInputManager.i.enable_only_maps(["Gameplay"])
```

- Una acción puede estar en varios mapas y se lee mientras **alguno** esté
  encendido. Una acción sin mapa se lee siempre.
- Todos los mapas empiezan encendidos. `set_map_enabled(map, enabled,
  player_id)` enciende o apaga uno; `enable_only_maps(maps, player_id)` deja
  encendidos exactamente esos. Ambos usan el jugador 0 por defecto; pasa
  `GWInputManager.ALL_PLAYERS` para todos, o llámalos directo sobre un `GWPlayer`.
- Una acción con todos sus mapas apagados se lee como suelta:
  `is_action_pressed()` es false, la fuerza y el eje son 0, y no dispara
  `just_pressed` / `just_released`.
- Cambiar de mapa nunca dispara flancos por sí solo. Si Espacio cierra el menú y
  enciende `Gameplay` mientras sigue presionado, `jump` no se dispara; se
  dispara en la siguiente pulsación.
- Los conflictos solo cuentan entre acciones que pueden estar encendidas a la
  vez. Espacio en `jump` (Gameplay) y `accept` (UI) está bien; Escape en `back`
  (UI) y `pause` (Gameplay + UI) es conflicto. `rebind_conflict` y la política de
  conflictos del menú de remapeo siguen esta regla.
- Remapear funciona con cualquier mapa encendido, y los perfiles guardados
  conservan los bindings de todas las acciones. Qué mapas están encendidos es
  estado del juego, así que no se guarda.
- `is_map_enabled(map, player_id)`, `is_action_enabled(action, player_id)`,
  `get_map_names()` y la señal `map_toggled(player_id, map, enabled)` te dicen
  cómo está todo.
- En un `GWConfig`, cada acción tiene una lista `maps` (el campo **Maps** del
  panel del editor, separado por comas).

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

Solo el dispositivo que el jugador está usando cuando empieza la escucha puede
dar el nuevo binding. Un jugador con control remapea solo con los botones y
sticks de ese control, así que se ignoran el teclado y un scroll accidental del
trackpad. Un jugador con teclado/mouse remapea solo con teclas y botones del
mouse. Si el jugador aún no ha presionado nada, sirve cualquier dispositivo
suyo. Escape siempre cancela. Con
`GWInputManager.i.rebind_from_active_device = false` se acepta cualquier
dispositivo del jugador.

Para fijar tú el tipo de dispositivo, pásalo como quinto argumento:

```gdscript
# Espera un botón del mando aunque el jugador lo abrió con el mouse.
GWInputManager.i.start_rebind_listen(0, "jump", 1, false, GWInputManager.RebindDevice.GAMEPAD)
```

| `RebindDevice` | Escucha |
|---|---|
| `ACTIVE` (por defecto) | El dispositivo en uso cuando empieza la escucha. |
| `KEYBOARD_MOUSE` | Solo teclas y botones del mouse. |
| `GAMEPAD` | Cualquier mando del jugador, nunca teclado ni mouse. |
| `ANY` | Cualquier dispositivo del jugador. |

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

El menú refleja los cambios hechos desde fuera mientras está abierto:
`load_all_profiles()`, un reset llamado por tu código, o `set_binding()` /
`remove_binding()` / `apply_dict()` sobre su jugador. Se reconstruye una vez por
frame y mantiene el foco en la misma ranura.

Ocultar el menú cancela una captura en curso. Solo ofrece la primera ranura
vacía de cada acción (los bindings se llenan en orden) y oculta las acciones con
`allow_rebind = false`, salvo que actives `show_locked_actions`.

| Propiedad | Por defecto | Hace |
|---|---|---|
| `player_id` | `0` | De quién son los bindings que se muestran. Cambiarlo reconstruye la lista. |
| `slots` | `2` | Columnas de ranuras. Una acción con `max_bindings` menor muestra menos. Se ignora con `slot_devices`. |
| `slot_devices` | vacío | Una columna por tipo de dispositivo, p. ej. `[KEYBOARD_MOUSE, GAMEPAD]` (ver abajo). |
| `categories` | todas | Solo estas categorías, en este orden. |
| `maps` | todos | Solo acciones en estos mapas (las acciones sin mapa siempre se muestran). |
| `conflict_policy` | `SWAP` | Qué pasa cuando la nueva entrada ya está asignada (ver abajo). |
| `listen_timeout` | `5.0` | Segundos antes de abandonar una captura (`0` = nunca). |
| `auto_save` / `save_path` | `true` / archivo por defecto | Guarda cada cambio con `save_all_profiles()`. |
| `focus_on_show` | `true` | Enfoca la primera ranura al mostrarse, para navegar con mando. |
| `show_glyphs` | `true` | Muestra íconos en las ranuras; desactivado = solo texto. |
| `glyph_set` | set por defecto | Tus propios íconos (ver *familias de mando e íconos de botones*). Una ranura sin ícono muestra su nombre en texto. |
| `pad_family` | Auto | Nombres e íconos de esta familia de mando. Auto sigue el mando que usa el jugador y se actualiza al cambiar. |
| `glyph_size` | `40` | Alto del ícono en píxeles. |
| Grupo de textos | inglés | Título, avisos y botones; cada uno pasa por `tr()`. |

Un conflicto es que la nueva entrada ya esté en otra ranura del mismo jugador:
otra acción, u otra ranura o el otro lado de la misma acción. `conflict_policy`
decide qué pasa. Con Q en "Jump" y el jugador poniendo Q en "Dash":

| Política | Resultado |
|---|---|
| `SWAP` (por defecto) | Dash queda con Q y Jump recibe la tecla vieja de Dash. Cualquier otro conflicto se vacía. |
| `REJECT` | Se rechaza: Dash conserva lo que tenía y el menú avisa que Q ya está en uso. |
| `ALLOW` | Ambos se quedan con Q, con un aviso. Para entradas compartidas entre contextos. |

Con `SWAP` y `REJECT` una entrada nunca termina haciendo dos cosas y ninguna
acción queda sin binding. Cada política muestra su propia línea de estado
(`swapped_text`, `rejected_text`, `conflict_text`).

Señales: `closed`, `binding_changed(action_name, slot, negative)` (no se emite
cuando `REJECT` rechaza) y `conflict_detected(action_name, conflicting_actions)`.

El menú trae un `Theme` sencillo por defecto. Reemplaza el `theme` de la raíz
por el tuyo para cambiar su estilo. Además de los tipos estándar usa las
variaciones de tipo `GWRebindCategory`, `GWRebindAction` y `GWRebindColumn`
(Labels), `GWRebindSlot` (Buttons) y `GWRebindStatus` (la línea de aviso y
conflictos).

### Una columna por dispositivo: `slot_devices`

La mayoría de los juegos separan la pantalla de controles en una columna de
teclado y otra de mando. Con `slot_devices`, cada columna toma un tipo de
dispositivo:

```gdscript
menu.slot_devices = [GWInputManager.RebindDevice.KEYBOARD_MOUSE, GWInputManager.RebindDevice.GAMEPAD]
```

```
Acción     Teclado / Mouse    Mando
Saltar     [ Space ]          [ ✕ ]
Dash       [ K ]              [ ○ ]
```

- Una columna muestra el primer binding de su tipo, **esté donde esté en la
  lista de la acción**. Un perfil guardado con un botón de mando primero y una
  tecla después igual muestra cada uno en su columna. Dos columnas del mismo
  tipo muestran el primer y el segundo binding de ese tipo.
- Una columna **solo escucha su tipo**, sin importar cómo se abrió la ranura.
  Si haces clic en la columna del mando con el mouse, igual espera un botón del
  mando.
- Una columna vacía agrega un binding nuevo. Si la acción ya llegó a
  `max_bindings`, la columna queda deshabilitada.
- `SWAP` y `REJECT` funcionan igual. Una tecla nunca choca con un botón de
  mando, así que un intercambio siempre queda dentro de la columna.
- Los encabezados salen de `keyboard_mouse_text` y `gamepad_text` y pasan por
  `tr()`. Una entrada `ANY` o `ACTIVE` crea una columna que toma el binding que
  sobre, con `any_device_text` como encabezado.
- La columna del mando usa los íconos de la familia del mando del jugador,
  aunque en ese momento esté usando el teclado.

Sin `slot_devices`, el menú mantiene el diseño clásico: la columna *i* es el
binding *i* de la acción.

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

Cada perfil es su propio archivo, `user://gw_profile_<nombre>.json`. El nombre
del perfil debe ser un nombre de archivo simple: los nombres con `/`, `\` o `..`
se rechazan con `ERR_INVALID_PARAMETER`. `delete_profile()` también borra los
archivos de respaldo del perfil.

### Guardado seguro y archivos dañados

Guardar y cargar devuelven un `Error`, así puedes avisarle al jugador si algo
falló:

```gdscript
if GWInputManager.i.save_all_profiles() != OK:
	show_warning("No se pudieron guardar tus controles")
```

- **Guardar nunca deja un archivo a medias.** Los datos van primero a
  `<archivo>.tmp` y reemplazan el archivo solo cuando están escritos por
  completo. El archivo anterior queda como `<archivo>.bak` (un archivo
  ilegible nunca reemplaza un respaldo bueno). Si la plataforma no deja
  renombrar encima del archivo anterior, se borra y se reintenta, pero solo
  cuando el respaldo ya existe. Si falta el archivo, `load_all_profiles()` carga
  `<archivo>.bak`.
- **Un archivo dañado se recupera desde el respaldo.** Si el archivo no se
  puede leer (el juego se cerró mientras guardaba, o se editó a mano), se
  renombra a `<archivo>.corrupt` y se carga `<archivo>.bak` en su lugar. Sin un
  respaldo válido los bindings quedan como están y `load_all_profiles()`
  devuelve `ERR_FILE_CORRUPT`.
- **Una entrada mala nunca deja una acción vacía.** Cada acción guardada se
  revisa completa antes de reemplazar algo. Una acción con datos mal formados
  conserva sus bindings actuales, el resto del archivo carga igual y un aviso
  dice qué se saltó.
- `load_all_profiles()` devuelve `ERR_FILE_NOT_FOUND` cuando todavía no hay
  archivo (la primera vez que se juega), y no cambia nada.

El archivo guarda la versión de su formato (`"version": 1`). Los archivos
guardados por wired 2.2 o anteriores no la tienen y cargan igual.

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

### Bindings por defecto en el panel

Selecciona una acción y debajo de sus propiedades aparece la lista **Default
Bindings** (dos listas, positiva y negativa, en un eje):

| Control | Qué hace |
|---|---|
| **+ Capture** | Escucha la siguiente tecla, botón del mouse o entrada del mando y la agrega. Esc cancela. |
| **+ Pad** | Elige un botón del mando o una dirección de stick/gatillo de una lista, sin mando conectado. |
| **Capture** en una fila | Reemplaza ese binding con la siguiente entrada (un stick conserva su zona muerta). |
| **✕** | Quita el binding. |
| **Deadzone** | Solo ejes del mando: los valores por debajo leen 0. |

Cada fila muestra el tipo de dispositivo, y su tooltip cómo imprimen esa entrada
los mandos Xbox, PlayStation y Nintendo. **Max Bindings** limita cada lista (0 =
sin límite), la misma entrada nunca se agrega dos veces, y un aviso lista las
entradas que ya usa otra acción que comparte un mapa. **Behaviors**, **Hold
Time** y **Double Tap Time** configuran mantener, toque y doble toque; **Pad
Buttons** configura `use_button_labels`. Todo se escribe en el `GWConfig` al
presionar **Save Config**.

Los bindings de mando capturados aquí leen cualquier mando del jugador, por
posición, igual que `from_joy_button()` en código.

## Uso: familias de mando e íconos de botones

Wired sabe qué tipo de mando tiene un jugador y qué dispositivo está usando en
ese momento, así los avisos pueden decir "Presiona Ⓐ", "Presiona ✕" o
"Presiona E" según cambie el jugador.

```gdscript
var family := GWInputManager.i.get_pad_family(0)       # GWDevice.PadFamily
var on_pad := GWInputManager.i.is_using_gamepad(0)

GWInputManager.i.active_device_changed.connect(func(player_id, device_id):
	refresh_prompts()   # device_id -1 = teclado/ratón
)
```

- **La familia** (`GENERIC`, `XBOX`, `PLAYSTATION`, `SWITCH`) sale del vendor
  id USB del mando cuando la plataforma lo informa, si no, de su nombre.
  `get_pad_family()` usa el mando en el que el jugador presionó algo por última
  vez, o su primer mando.
- **El dispositivo activo** cambia solo con pulsaciones: soltar, un poco de
  movimiento del stick o mover el ratón nunca lo cambian.
- **El modelo** (`GWDevice.PadModel`: `XBOX_360`, `XBOX_ONE`, `XBOX_SERIES`,
  `DUALSHOCK_3`, `DUALSHOCK_4`, `DUALSENSE`, `SWITCH_PRO`, `JOY_CON`,
  `GAMECUBE`, o `UNKNOWN`) sale del product id USB o del nombre:
  `get_pad_model(player_id)`. Los mandos de terceros se reportan como el modelo
  que emulan (un 8BitDo en modo X es un mando Xbox, en modo Switch un Pro
  Controller). `GWDevice.vendor_id` / `product_id` guardan los ids crudos.

### Avisos por jugador

Pide una acción y un jugador y obtienes lo que ese jugador presionaría **en
este momento**: la tecla si está en el teclado, el botón del mando (con el
nombre y el dibujo de su mando) si está en un mando. Un jugador: omite el id.
Dos o más: pasa el id de cada uno.

```gdscript
prompt_icon.texture = GWInputManager.i.get_action_glyph("jump")       # jugador 0
p2_icon.texture = GWInputManager.i.get_action_glyph("jump", 1)         # jugador 1
prompt_text.text = GWInputManager.i.get_action_label("interact", 0)    # "E" o "Pad Cross"
GWInputManager.i.get_action_glyph("move_x", 0, true)                   # el lado negativo de un eje
GWInputManager.i.get_active_device(0)                                  # el GWDevice en uso
```

Actualízalos con `active_device_changed`. `get_action_binding()` devuelve el
binding en sí, y `get_action_glyph()` acepta tu propio `GWGlyphSet` como último
argumento.

### Nombres por familia

`get_display_name(family)` nombra las entradas del mando como las imprime ese
mando. Sin familia no cambia (`Pad A`):

| Binding | `XBOX` | `PLAYSTATION` | `SWITCH` |
|---|---|---|---|
| `JOY_BUTTON_A` (abajo) | `Pad A` | `Pad Cross` | `Pad B` |
| `JOY_BUTTON_Y` (arriba) | `Pad Y` | `Pad Triangle` | `Pad X` |
| Hombro / gatillo izquierdo | `Pad LB` / `Pad LT` | `Pad L1` / `Pad L2` | `Pad L` / `Pad ZL` |
| Stick izquierdo arriba | `Pad LS ↑` | `Pad L3 ↑` | `Pad LS ↑` |

En Switch los nombres siguen la **posición** del botón: el `JOY_BUTTON_A` de
Godot es el botón de abajo, que Nintendo llama B.

### Posición o letra impresa: `use_button_labels`

Por defecto los botones del mando se leen por **posición**, como SDL, Steam y
la mayoría de juegos: `JOY_BUTTON_X` es el botón izquierdo en todos los mandos,
y en un mando Nintendo se llama `Pad Y` porque eso es lo que tiene impreso.

Activa `use_button_labels` para leerlos por la **letra impresa**: un binding
`JOY_BUTTON_X` se dispara con el botón que dice X en cualquier mando. Solo
cambian los mandos de la familia Nintendo (se intercambian A/B y X/Y); los
nombres, los íconos y el remapeo siguen la misma regla.

```gdscript
GWInputManager.i.use_button_labels = true
# o en el recurso: GWConfig.use_button_labels = true
```

| `JOY_BUTTON_X` en un mando Nintendo | Botón que dispara | Nombre |
|---|---|---|
| `use_button_labels = false` (por defecto) | izquierdo (dice Y) | `Pad Y` |
| `use_button_labels = true` | arriba (dice X) | `Pad X` |

### Texturas de íconos: `GWGlyphSet`

Wired trae un set por defecto: mandos de Xbox, PlayStation, Switch y
genéricos, teclas del teclado y botones del ratón, dibujados para el addon (sin
licencias de terceros). `GWGlyphSet.get_default()` lo devuelve:

```gdscript
var family := GWInputManager.i.get_pad_family(0)
icon.texture = GWGlyphSet.get_default().texture_for(binding, family)
```

Para usar tu propio arte, un `GWGlyphSet` asocia **ids de ícono** a texturas,
así sirve cualquier pack de íconos (por ejemplo el gratuito *Input Prompts* de
Kenney, CC0). Nombra los archivos con los ids y apunta `folder` a ellos. Dale el
set por defecto como `fallback` para reemplazar solo algunas imágenes:

```gdscript
var glyphs := GWGlyphSet.new()
glyphs.folder = "res://ui/prompts"            # xbox_a.png, ps_cross.png, key_space.png...
glyphs.fallback = GWGlyphSet.get_default()   # lo que falte sale del set por defecto

var binding: GWBinding = player.actions["jump"].bindings[1]
icon.texture = glyphs.texture_for(binding, GWInputManager.i.get_pad_family(0))
```

`textures` (un diccionario id → `Texture2D`) reemplaza archivos sueltos, y
`fallback` es otro set donde buscar. Si no hay textura, `texture_for()`
devuelve `null` y muestras el nombre en texto.

Ids de ícono (`GWBinding.get_glyph_ids(family)` los lista, del más específico
al más general):

| Entrada | Ids |
|---|---|
| Teclas | `key_` + la etiqueta de la tecla en la distribución del jugador, luego su nombre US-QWERTY, en minúsculas: `key_w`, `key_space`, `key_escape` |
| Ratón | `mouse_left`, `mouse_right`, `mouse_middle`, `mouse_wheel_up`, `mouse_wheel_down` |
| Xbox | `xbox_a`, `xbox_b`, `xbox_x`, `xbox_y`, `xbox_lb`, `xbox_rb`, `xbox_lt`, `xbox_rt`, `xbox_view`, `xbox_menu`, `xbox_ls`, `xbox_rs` |
| PlayStation | `ps_cross`, `ps_circle`, `ps_square`, `ps_triangle`, `ps_l1`, `ps_r1`, `ps_l2`, `ps_r2`, `ps_share`, `ps_options`, `ps_l3`, `ps_r3` |
| Switch | `switch_b`, `switch_a`, `switch_y`, `switch_x`, `switch_l`, `switch_r`, `switch_zl`, `switch_zr`, `switch_minus`, `switch_plus` |
| Cualquier familia | `<familia>_dpad_up/down/left/right`, `<familia>_ls_up/down/left/right`, `<familia>_rs_…` |
| Genérico | `pad_a`, `pad_b`, `pad_lb`, `pad_lt`, `pad_back`, `pad_start`… (también se prueban después del id de la familia) |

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
