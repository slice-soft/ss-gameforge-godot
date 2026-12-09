# Timers

`GFTimers` guarda las ventanas de tiempo cortas de una entidad: coyote time, buffer de
salto, duración y cooldown del dash, frames de invencibilidad, ventanas de combo. Cada
ventana es un id con **una sola fuente de verdad**: le preguntas directo, en lugar de
mantener un flag sincronizado con un `Timer` y un callback.

Las duraciones viven en un recurso `GFTimerSet` (`.tres`) que un diseñador edita en el
inspector. El código dice **qué** ventana, nunca **cuánto** dura.

## Cuándo usarlo

- Ventanas de input: coyote time, buffer de salto, doble tap, ventanas de combo.
- Cooldowns y duraciones: dash, habilidades, invencibilidad después de un golpe.
- Cualquier chequeo de "¿esto todavía se permite ahora?" en gameplay.

Para timers que se repiten (spawn cada N segundos) o esperas sueltas, `Timer` y
`get_tree().create_timer()` de Godot siguen siendo la herramienta correcta.

## Configuración

1. Crea un recurso `GFTimerSet` (`Nuevo recurso → GFTimerSet`) y agrega un `GFTimerDef`
   por ventana: `id`, `duration` (segundos) y una `note` para el equipo.
2. Agrega un nodo `GFTimers` a tu personaje y asigna el set en `timer_set`.
3. Opcional pero recomendado: una clase de constantes con los mismos ids, para tener
   autocompletado y que un error de escritura falle al compilar.

```gdscript
# hero_timers.gd
class_name HeroTimers
const COYOTE := &"coyote"
const JUMP_BUFFER := &"jump_buffer"
const DASH := &"dash"
const DASH_COOLDOWN := &"dash_cooldown"
```

## API principal

- `start(id, duration = -1) -> bool` abre o reinicia una ventana. `-1` usa la duración
  del set; una duración explícita siempre gana. Solo falla (`false` + error) si el id no
  tiene duración en ningún lado.
- `is_active(id) -> bool` es `true` mientras la ventana está abierta. Un id que nunca
  arrancó simplemente está inactivo.
- `consume(id) -> bool` cierra una ventana abierta y devuelve `true`; `false` si estaba
  cerrada. Pensado para buffers y ventanas de un solo uso.
- `stop(id) -> bool` cierra sin emitir `timeout`.
- `time_left(id) -> float`, `get_duration(id) -> float` (`-1` si no está en el set).
- `add_time(id, seconds) -> bool` alarga una ventana abierta; con valores negativos la
  acorta, y si llega a 0 termina en el acto.
- `stop_all()`, `get_active() -> Dictionary[StringName, float]` (para overlays de debug).
- `signal timeout(id)` se emite cuando una ventana se agota (por tiempo o por
  `add_time`), nunca con `stop` ni `consume`. La ventana ya está cerrada, así que el
  handler puede reiniciarla.
- `enable_debug_logging` imprime cada start, consume, stop y timeout.

Las ventanas se descuentan en frames de física, así que las ventanas de input son
exactas por frame, y se detienen con el árbol en pausa (siguen el `process_mode` del
nodo). Una ventana iniciada durante un frame de física no pierde tiempo en ese frame.

## Uso

```gdscript
@onready var timers: GFTimers = $Timers

func _physics_process(delta: float) -> void:
	# Se bajó de una cornisa sin saltar: abre el coyote time.
	if was_on_floor and not is_on_floor() and not jumped:
		timers.start(HeroTimers.COYOTE)

	# Recuerda la pulsación un momento, por si aterriza justo después.
	if Input.is_action_just_pressed("jump"):
		timers.start(HeroTimers.JUMP_BUFFER)

	if (is_on_floor() or timers.is_active(HeroTimers.COYOTE)) \
			and timers.consume(HeroTimers.JUMP_BUFFER):
		timers.consume(HeroTimers.COYOTE)
		jump()

	if Input.is_action_just_pressed("dash") \
			and not timers.is_active(HeroTimers.DASH) \
			and not timers.is_active(HeroTimers.DASH_COOLDOWN):
		timers.start(HeroTimers.DASH)
```

Reacciona al final de una ventana solo cuando algo tiene que pasar en ese momento:

```gdscript
func _ready() -> void:
	timers.timeout.connect(_on_timer_timeout)

func _on_timer_timeout(id: StringName) -> void:
	if id == HeroTimers.DASH:
		timers.start(HeroTimers.DASH_COOLDOWN)
```

Con una máquina de estados, un estado `Dash` puede llamar
`timers.start(HeroTimers.DASH_COOLDOWN)` en su `end()`.

## Diseñadores

Todo lo que un diseñador ajusta está en el `.tres`: lo abre, cambia `duration` y guarda.
Sin tocar scripts. Un power-up puede usar `add_time()` en runtime (por ejemplo, una
invencibilidad más larga) sin tocar el set. Los ids duplicados o vacíos en un set
imprimen un warning cuando el nodo está listo.
