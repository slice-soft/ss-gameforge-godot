# State Machine

`StateMachine` es un `Node` cuyos hijos son los estados. Cada estado es un nodo
`StateBase` que recibe `start()` al entrar y `end()` al salir, y que se suscribe
solo a los callbacks de proceso y entrada que realmente necesita.

## Cuándo usarlo

- Cuando un personaje, enemigo o pantalla de UI tiene comportamiento por fases claras.
- Cuando quieres expresar el flujo de una escena (boot → loading → viewing) como nodos.
- Cuando quieres ver, en el árbol de escenas remoto, qué estado está corriendo.

## API clave

- `change_to(state)` transiciona a un estado hijo, dado como referencia `StateBase`
  (sobrevive a renombrar) o por nombre de nodo.
- `StateMachine.require_exports(node, optional = [])` (estática) revisa que cada
  propiedad `StateBase` exportada de `node`, subclases incluidas, esté asignada.
- `change_to_previous()` vuelve al estado que se dejó por último.
- `current_state` y `previous_state` guardan las instancias `StateBase`.
- `signal state_changed(from, to)` se emite después de que el nuevo estado arrancó.
- `@export default_state: StateBase` es el estado al que se entra en `_ready()`.
- `@export enable_debug_logging: bool` imprime las transiciones en builds de depuración.
- `get_state_history()` devuelve los últimos 10 nombres de estado.
- `get_time_in_state()` devuelve los segundos desde que arrancó el estado actual.
- `GFStateMachineOverlay` muestra cada máquina en ejecución dentro del juego (ver abajo).

En `StateBase`:

- `start()` y `end()`, sobrescritos por cada estado.
- `controlled_node` es el nodo sobre el que actúa la máquina.
- `state_machine` es la referencia de vuelta a la máquina.

## Uso: armar la escena

Agrega un nodo `StateMachine` y haz que cada estado sea hijo suyo:

```
Player
└── StateMachine        (default_state → Idle)
    ├── Idle
    ├── Running
    └── Jumping
```

Define `default_state` en el inspector apuntando al estado que debe correr
primero. El nodo `StateMachine` muestra un aviso en el editor cuando
`default_state` está vacío o no es uno de sus hijos, y por cada hijo que no es un
`StateBase`.

> `controlled_node` se resuelve como el `owner` de la máquina — la raíz de la
> escena en la que se guardó — o como su padre cuando la máquina es ella misma la
> raíz de la escena. Cada estado lo recibe antes de que se llame `start()`.

## Uso: escribir un estado

```gdscript
extends StateBase
class_name RunningState

func start() -> void:
	controlled_node.play_animation("run")

func end() -> void:
	controlled_node.stop_animation()

func on_physics_process(delta: float) -> void:
	if controlled_node.velocity.is_zero_approx():
		state_machine.change_to("Idle")
```

Mejor usar referencias que nombres, ver
[Referirse a estados](#uso-referirse-a-estados-sobrevive-a-renombrar).

La máquina solo reenvía un callback si el estado lo define, así que un estado que
no necesita física simplemente omite `on_physics_process`. Los hooks disponibles
son `on_process(delta)`, `on_physics_process(delta)`, `on_input(event)`,
`on_unhandled_input(event)` y `on_unhandled_key_input(event)`.

## Uso: tipar `controlled_node`

`controlled_node` es un `Node` a secas. Una pequeña clase base por máquina te da
autocompletado y chequeo de tipos en todos los estados — el showcase lo hace así:

```gdscript
extends StateBase
class_name GameManagerStateBase

var game_manager: GameManager:
	set(value): controlled_node = value
	get: return controlled_node as GameManager
```

Los estados entonces extienden `GameManagerStateBase` y usan `game_manager`
directamente.

## Uso: referirse a estados (sobrevive a renombrar)

Un nombre de estado escrito como string es una segunda copia del nombre del nodo:
renombrar el nodo no lo actualiza, y nada falla hasta que corre esa transición.
Exporta una referencia; el editor la mantiene sincronizada cuando el nodo se
renombra o se mueve.

```gdscript
extends StateBase
class_name RunningState

@export var idle: StateBase
@export var jump: JumpState      # una subclase de StateBase también sirve

func _ready() -> void:
	StateMachine.require_exports(self)

func on_physics_process(delta: float) -> void:
	if Input.is_action_just_pressed("jump"):
		state_machine.change_to(jump)
	elif controlled_node.velocity.is_zero_approx():
		state_machine.change_to(idle)
```

Asigna cada export en el inspector: selecciona el nodo `Running` y arrastra el
estado destino desde el árbol de escena hasta el campo, o usa *Assign…*. Solo se
pueden elegir nodos del tipo exportado.

`require_exports(self)` reporta en un solo error, al cargar la escena, cada export
`StateBase` del script sin asignar, en vez de fallar en el primer salto. Los
exports nuevos quedan revisados sin tocar esa línea; `optional` lista exports que
pueden quedar vacíos.

Los nombres siguen funcionando (`change_to("Idle")`, o constantes en un recurso),
para casos dinámicos como un nombre de estado leído de datos.

## Uso: reaccionar a las transiciones

```gdscript
func _ready() -> void:
	$StateMachine.state_changed.connect(_on_state_changed)

func _on_state_changed(from: String, to: String) -> void:
	print("%s -> %s" % [from, to])
```

El estado por defecto también la emite, con `from` como string vacío, porque
antes no había nada corriendo. También aparece primero en `get_state_history()`.

## Verlo en el juego: GFStateMachineOverlay

Un `CanvasLayer` que lista cada máquina en ejecución mientras corre el juego: host,
estado actual, tiempo en ese estado y estado anterior. Agrégalo a la escena
principal, o a una escena de prueba, y ejecuta; no necesita código.

- `toggle_action`: una acción de input que lo muestra y lo oculta (vacío: siempre visible).
- `show_in_release`: lo mantiene en exports de release (apagado por defecto: solo builds
  de debug).
- `screen_offset`, `font_size`.

Se dibuja encima (`layer` 128) e ignora el mouse.

## Comportamiento que conviene saber

- **Volver a entrar al estado actual se ignora.** `change_to()` retorna temprano
  cuando el destino ya está activo, así que un estado no puede reiniciarse así.
- **Un estado inexistente es un error, no un crash.** Un nombre desconocido, un
  hijo que no es `StateBase`, o una referencia a un estado de otra máquina llama a
  `push_error()` y deja corriendo el estado actual.
- **Las transiciones pedidas durante una transición esperan su turno.** Un
  `change_to()` llamado desde `start()` o `end()` corre justo después de que la
  transición actual termine y emita `state_changed`, así que los listeners
  siempre ven `A -> B` antes que `B -> C`.
- **El estado por defecto arranca diferido.** `_ready()` difiere la primera
  transición, así que el árbol completo está disponible cuando corre `start()`.
  Un `change_to()` hecho antes gana: entonces se salta el estado por defecto.
- **`change_to_previous()` recuerda un solo paso atrás.** Es un intercambio, no
  una pila: úsalo para pantallas de pausa, no para historial de navegación profundo.
