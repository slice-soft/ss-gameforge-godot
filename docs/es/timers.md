# Timers

`GFTimerWindow` es una ventana de tiempo corta de gameplay: coyote time, buffer de
salto, duración y cooldown del dash, frames de invencibilidad, ventanas de combo. Cada
ventana tiene **una sola fuente de verdad**: le preguntas directo, en lugar de mantener
un flag sincronizado con un `Timer` y un callback.

`GFTimers` agrupa las ventanas de una entidad. `GFTimerOverlay` muestra las ventanas
abiertas mientras corre el juego.

El reparto del trabajo: un programador coloca las ventanas y las conecta en código; un
diseñador ajusta cada `duration` en el inspector y lo comprueba en el juego con el
overlay. El código dice **qué** ventana, nunca **cuánto** dura.

## Cuándo usarlo

- Ventanas de input: coyote time, buffer de salto, doble tap, ventanas de combo.
- Cooldowns y duraciones: dash, habilidades, invencibilidad después de un golpe.
- Cualquier chequeo de "¿esto todavía se permite ahora?" en gameplay.

Para timers que se repiten (spawn cada N segundos) o esperas sueltas, `Timer` y
`get_tree().create_timer()` de Godot siguen siendo la herramienta correcta.

## Configuración

1. Agrega un nodo `GFTimers` a tu personaje.
2. Agrega un hijo `GFTimerWindow` por ventana y ponle nombre. Configura su `duration`
   (segundos) y una `note` para el equipo.
3. En el script del personaje, exporta una referencia por ventana y asígnalas en el
   inspector.

```
Hero
└─ Timers          (GFTimers)
   ├─ Coyote       (GFTimerWindow)  duration 0.12
   ├─ JumpBuffer   (GFTimerWindow)  duration 0.15
   ├─ Dash         (GFTimerWindow)  duration 0.18
   └─ DashCooldown (GFTimerWindow)  duration 0.6
```

```gdscript
@export var timers: GFTimers
@export var coyote: GFTimerWindow
@export var jump_buffer: GFTimerWindow
@export var dash: GFTimerWindow
@export var dash_cooldown: GFTimerWindow

func _ready() -> void:
	GFTimers.require_exports(self)
```

El editor mantiene sincronizadas las referencias exportadas: renombrar o mover una
ventana no rompe el código. `require_exports(self)` revisa cada `GFTimerWindow` exportada
del script, así que una sin asignar falla al cargar la escena, con un solo error que las
lista todas, y no en el primer salto. Un export nuevo queda revisado sin tocar esa línea.

## GFTimerWindow

- `start(duration = -1)` abre o reinicia la ventana. `-1` usa `duration`; otro valor se
  usa solo en esa ejecución.
- `is_active() -> bool` es `true` mientras la ventana está abierta.
- `consume() -> bool` cierra una ventana abierta y devuelve `true`; `false` si estaba
  cerrada. Pensado para buffers y ventanas de un solo uso.
- `stop() -> bool` cierra sin emitir `timed_out`.
- `time_left() -> float`, y `duration` / `note` como propiedades exportadas.
- `add_time(seconds) -> bool` alarga una ventana abierta; con valores negativos la
  acorta, y si llega a 0 termina en el acto.
- `enable_debug_logging` imprime start, consume, stop y timeout de esta ventana (builds
  de debug). Bajo un padre `GFTimers`, cualquiera de los dos flags lo activa.
- `get_debug_label() -> String`: `Host/Ventana`, como lo muestran el overlay y los logs.
- `signal timed_out` se emite cuando la ventana se agota (por tiempo o por `add_time`),
  nunca con `stop` ni `consume`. La ventana ya está cerrada, así que el handler puede
  reiniciarla.

Una ventana se descuenta en frames de física, así que las ventanas de input son exactas
por frame, y solo mientras está abierta: las ventanas inactivas no cuestan nada. Se
detiene con el árbol en pausa (sigue su `process_mode`). Una ventana iniciada durante
un frame de física no pierde tiempo en ese frame. También funciona sola, sin `GFTimers`.

## GFTimers

- `GFTimers.require_exports(node, optional = []) -> bool` (estática) revisa que cada
  `GFTimerWindow` exportada de `node`, subclases incluidas, esté asignada (ver Configuración). `optional`
  nombra exports que pueden quedar vacíos. También sirve para ventanas sueltas.
- `require(entries) -> bool` revisa una lista de referencias e ids de ventanas.
- `signal timeout(id)` se emite cuando cualquier ventana hija se agota, con su nombre.
- `stop_all()`, `get_active() -> Dictionary[StringName, float]` (para overlays de debug).
- `enable_debug_logging` imprime cada start, consume, stop y timeout.
- `get_timer_window(id) -> GFTimerWindow`: el hijo con ese nombre.
- Las operaciones por nombre de nodo, para casos dinámicos: `start(id, duration = -1)`,
  `is_active(id)`, `consume(id)`, `stop(id)`, `time_left(id)`, `add_time(id, s)`,
  `get_duration(id)`. `start(id, duration)` sin un hijo con ese nombre lo crea. Un id
  desconocido simplemente está inactivo.

Los ids son nombres de nodo exactos (mayúsculas incluidas) y no se actualizan al
renombrar. Prefiere referencias; si usas ids, ponlos en `require()`.

## Uso

```gdscript
func _physics_process(delta: float) -> void:
	# Se bajó de una cornisa sin saltar: abre el coyote time.
	if was_on_floor and not is_on_floor() and not jumped:
		coyote.start()

	# Recuerda la pulsación un momento, por si aterriza justo después.
	if Input.is_action_just_pressed("jump"):
		jump_buffer.start()

	if (is_on_floor() or coyote.is_active()) and jump_buffer.consume():
		coyote.consume()
		jump()

	if Input.is_action_just_pressed("dash") \
			and not dash.is_active() and not dash_cooldown.is_active():
		dash.start()
```

Reacciona al final de una ventana solo cuando algo tiene que pasar en ese momento:

```gdscript
func _ready() -> void:
	dash.timed_out.connect(dash_cooldown.start)
```

Con una máquina de estados, un estado `Dash` puede llamar `dash_cooldown.start()` en su
`end()`.

## GFTimerOverlay

Un `CanvasLayer` que lista las ventanas abiertas mientras corre el juego: `Host/Ventana`,
segundos restantes / duración de esa ejecución, y una barra. Agrégalo a la escena
principal, o a una escena de prueba, y ejecuta; no necesita código.

- `show_inactive`: lista también las ventanas cerradas.
- `toggle_action`: una acción de input que lo muestra y lo oculta (vacío: siempre visible).
- `show_in_release`: lo mantiene en exports de release (apagado por defecto: solo builds
  de debug).
- `screen_offset`, `font_size`.

Se dibuja encima (`layer` 128) e ignora el mouse.

## Diseñadores

Todo lo que un diseñador ajusta está en el árbol de escena: selecciona una ventana,
cambia `duration`, guarda y ejecuta con un `GFTimerOverlay` para verlo. Sin tocar scripts, y Ctrl+Z funciona. Una escena heredada
(un enemigo más rápido, por ejemplo) puede cambiar una sola ventana. Un power-up puede
usar `add_time()` en runtime (por ejemplo, una invencibilidad más larga). Los hijos de
`GFTimers` que no son `GFTimerWindow` muestran un warning en el editor y se ignoran.
