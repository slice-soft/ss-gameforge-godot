# Dialogue

`DialogueView` es un `Control` que escribe una secuencia de líneas carácter por
carácter y anima una caja de entrada y salida alrededor. La caja puede ser una
caja de diálogo en pantalla o un globo sobre un personaje, en 2D o en 3D
(`DialogueView3D`). Las líneas viven en un
`DialogueResource`, así que escribir contenido nunca implica tocar la vista.

## Cuándo usarlo

- Cuando necesitas una caja de diálogo con efecto máquina de escribir y animación de apertura y cierre.
- Cuando quieres que el contenido sea data, editable como recurso.
- Cuando tus líneas usan BBCode y deben revelarse correctamente, etiqueta por etiqueta.
- Cuando quieres una caja fija abajo en la pantalla, globos en el mundo, o ambos.

## API clave

- `play(resource)` inicia una secuencia. Es el punto de entrada principal.
- `stop()` cancela el diálogo actual y reproduce la animación de cierre.
- `apply_theme()` reaplica `dialogue_theme`; `play()` ya lo llama.
- `is_playing()` es true desde `play()` hasta `dialogue_finished`.
- `skip()` completa la línea actual o avanza, como una pulsación de `skip_action`.
- `back()` vuelve a mostrar la línea anterior; `@export back_action` lo hace desde la entrada.
- `@export history: DialogueHistory` registra cada línea mostrada; se puede compartir entre vistas.
- `@export hide_action` oculta todos los diálogos mientras se mantiene; `DialogueView.set_all_hidden()` desde código.
- `@export layout`: `SCREEN` (caja abajo) o `BUBBLE` (globo).
- `@export input_mode`: `AUTO`, `EVENTS`, `POLLING` o `NONE`.
- `DialogueView3D` es un globo `Node3D` que envuelve un `DialogueView`.
- `@export box_scene`: tu propia escena para la caja; `get_box()` la devuelve.
- Fuentes mezcladas y alfabetos propios (fuentes en el Área de Uso Privado) en una línea; `text_processor` convierte tu propio marcado en BBCode.
- `DialogueSpeaker` da a una línea nombre, retrato y voz; `get_speaker()` devuelve el actual.
- Las etiquetas `[wait]`, `[speed]` y `[emit]` dentro de una línea pausan, cambian la velocidad o lanzan `dialogue_event(name)`.
- Señales: `dialogue_started`, `line_changed(index)`, `character_typed(character)`, `dialogue_event(event_name)`, `dialogue_finished`.
- `@export skip_action` es la acción de entrada que salta el tipeo o avanza. Por defecto `ui_accept`.
- `DialogueResource` contiene las líneas y toda la configuración de tiempos y animación.
- `DialogueConstants.AdvanceMode`: `AUTO`, `MANUAL`, `HYBRID`.

## Uso: agregar la vista

Instancia `res://addons/ss-gameforge-dialogue/scenes/dialogue_view.tscn` en tu
escena. Arranca oculto y se muestra solo cuando corre `play()`.

La vista ocupa todo su padre (toda la pantalla si no está dentro de un
contenedor) y deja pasar el mouse. La caja abarca el ancho, queda a
`position_margin` del borde inferior y crece hacia arriba según su texto, que
salta a tantas líneas como necesite. Pon la vista en un `CanvasLayer` si tu juego
usa una `Camera2D`, para que la cámara no la mueva.

> No la metas dentro de un `VBoxContainer` u otro contenedor: el contenedor la
> reduce a su tamaño mínimo y la caja se queda sin dónde anclarse.

## Uso: escribir el contenido

Crea un `DialogueResource` y llena `dialogues`:

```gdscript
var resource := DialogueResource.new()
resource.dialogues = [
	"La puerta no se abrirá sin el sello.",
	"Búscalo en el [i]ala este[/i].",
]
resource.use_translation = false
```

> `use_translation` viene en **true**, lo que significa que cada entrada se trata
> como clave de traducción y pasa por `tr()`. Ponlo en `false` para mostrar los
> textos tal como están escritos.

Los saltos de línea funcionan con un `\n` literal dentro del string, que la vista
convierte en un salto real.

## Uso: reproducir una secuencia

```gdscript
@onready var dialogue_view: DialogueView = $DialogueView

func _on_npc_hablado() -> void:
	dialogue_view.dialogue_finished.connect(_on_dialogue_finished, CONNECT_ONE_SHOT)
	dialogue_view.play(resource)

func _on_dialogue_finished() -> void:
	print("listo")
```

> `CONNECT_ONE_SHOT` importa cuando la misma vista reproduce muchas secuencias:
> sin él, el callback se acumula en cada reproducción.

Reutilizar un recurso ya autorado para varios diálogos se resuelve con
`duplicate()`, que es lo que hace el showcase:

```gdscript
const BASE_RESOURCE := preload("res://examples/showcase/game_manager_dialogue_resource.tres")

var resource := BASE_RESOURCE.duplicate() as DialogueResource
resource.dialogues = pokemon_flavor_texts
dialogue_view.play(resource)
```

`play()` se ignora mientras otra secuencia está corriendo o cerrándose, así que
es seguro llamarlo desde un manejador de entrada. `stop()` es seguro en cualquier
momento, incluso durante la espera inicial o la animación de apertura, y
`dialogue_finished` se emite una vez por secuencia (ninguna si `stop()` cancela
durante la espera inicial, porque no se abrió nada).

La pulsación de `skip_action` que salta o avanza se marca como manejada, así que
no le llega también al juego. Las pulsaciones durante la animación de apertura se
descartan, así que la misma pulsación que inició la conversación nunca salta su
primera línea.

## Uso: cómo avanzan las líneas

`advance_mode` en el recurso decide quién mueve el diálogo hacia adelante:

| Modo | Comportamiento |
|---|---|
| `AUTO` | Avanza solo tras `hold_after_line`. La espera no se puede saltar. |
| `MANUAL` | Espera `skip_action`. Sin temporizador. |
| `HYBRID` | Avanza por temporizador o por entrada del jugador. Es el valor por defecto. |

En todos los modos, presionar `skip_action` mientras una línea se está
escribiendo la completa de inmediato — siempre que `allow_skip` sea true.

## Uso: layouts — caja de pantalla o globo

`layout` decide dónde va la caja. El mismo recurso, tema y API funcionan con los
dos, así que un juego puede usar la caja de pantalla en las escenas de historia y
globos para la charla de fondo.

| Layout | Se ve como | Sirve para |
|---|---|---|
| `SCREEN` (por defecto) | Una caja a lo ancho de la parte de abajo de la vista, que crece hacia arriba. | Juegos con vista cenital o lateral y una caja de diálogo fija. |
| `BUBBLE` | Una caja del tamaño de su texto (salta de línea en el `bubble_max_width` del tema), con su centro inferior en el origen de la vista. | Globos de diálogo sobre personajes, en 2D o 3D. |

### Globo en 2D

Pon un `DialogueView` con `layout = BUBBLE` bajo un `Node2D` (un `Marker2D` sobre
la cabeza del personaje funciona bien). La cola del globo queda en ese punto y
sigue al personaje y a la cámara:

```gdscript
@onready var bubble: DialogueView = $HeadMarker/DialogueView  # layout = BUBBLE

func talk() -> void:
	bubble.play(npc_lines)
```

### Globo en 3D: `DialogueView3D`

`DialogueView3D` es un `Node3D` que arma solo el montaje en el mundo: un
`SubViewport` transparente con un `DialogueView` en layout `BUBBLE`, mostrado en
un `Sprite3D` con billboard, y el viewport se ajusta al globo en cada línea.
Ponlo donde debe apuntar la cola y llama a `play()`:

```gdscript
@onready var bubble: DialogueView3D = $Head/DialogueView3D

func talk() -> void:
	bubble.play(npc_lines)
```

Reenvía `play()`, `stop()`, `skip()`, `is_playing()` y las tres señales;
`get_view()` devuelve el `DialogueView` interno para lo demás. Opciones del
sprite: `pixel_size` (unidades del mundo por píxel del globo, por defecto
`0.01`), `billboard`, `no_depth_test` (activo por defecto, para que la geometría
nunca tape el texto) y `fixed_size` (mismo tamaño en pantalla a cualquier
distancia).

## Uso: entrada

`skip_action` se lee según `input_mode`:

| Modo | Lee la entrada de |
|---|---|
| `AUTO` (por defecto) | Eventos de `_unhandled_input`, marcando la pulsación como manejada. Si la vista está en un `SubViewport` que no recibe eventos (uno usado como textura, como dentro de `DialogueView3D`), hace polling. |
| `EVENTS` | Solo eventos. |
| `POLLING` | `Input.is_action_just_pressed()` cada frame, en cualquier viewport. La pulsación no se consume. |
| `NONE` | Nada: maneja el diálogo tú mismo con `skip()`. |

`skip()` hace lo mismo que una pulsación: completa la línea que se está
escribiendo o avanza a la siguiente (salvo en modo de avance `AUTO`). Devuelve
`true` cuando hizo algo, así que puedes reenviar la entrada desde tu propio
sistema, por ejemplo por jugador:

```gdscript
func _process(_delta: float) -> void:
	if player.is_action_just_pressed("talk"):
		bubble.skip()
```

## Uso: personajes — nombre, retrato y voz

Un recurso `DialogueSpeaker` describe quién habla. Crea uno por personaje y
reutilízalo:

| Campo | Hace |
|---|---|
| `display_name` | Se muestra sobre el texto (pasa por `tr()` si el recurso usa traducción). Vacío = sin nombre. |
| `name_color` | Color del nombre. Transparente = el `name_color` del tema. |
| `portrait` | Se dibuja al lado del texto con el `portrait_size` del tema. Vacío = sin retrato. |
| `voice` | Sonido corto que suena mientras se escribe la línea. Vacío = silencio. |
| `voice_pitch`, `pitch_variation` | Tono base y el cambio aleatorio por sonido (`0.05` = ±5%). |
| `voice_every` | Suena cada esta cantidad de caracteres (sin contar espacios). |
| `voice_volume_db` | Volumen del sonido. |

Asigna `speaker` en el recurso para toda la secuencia, y `line_speakers` para
cambiar de personaje en ciertas líneas (por índice; una entrada vacía o que falta
usa `speaker`):

```gdscript
const ANA := preload("res://characters/ana_speaker.tres")
const BO := preload("res://characters/bo_speaker.tres")

resource.dialogues = ["¿Oíste eso?", "¿Oír qué?", "Nada, olvídalo."]
resource.speaker = ANA
resource.line_speakers = [null, BO]   # la línea 1 es de Bo, el resto de Ana
```

Funciona igual en la caja de pantalla y en los globos 2D/3D; el globo crece para
que quepan el retrato y el nombre. La voz suena en `voice_bus` (por defecto
`Master`). Saltar una línea la completa en silencio.

Para cualquier otra cosa por carácter — mover la boca, tu propio sistema de
sonido — conecta `character_typed(character)`, que se emite con cada carácter
que aparece.

## Uso: pausas, velocidad y eventos dentro de una línea

Escribe estas etiquetas dentro de una línea. Actúan mientras se escribe y nunca
se ven en pantalla ni en el historial:

| Etiqueta | Hace |
|---|---|
| `[wait=0.8]` | Pausa el tipeo ahí 0.8 s. `[wait]` solo pausa 0.5 s. |
| `[speed=2]...[/speed]` | Escribe esa parte 2× más rápido; `0.5` es la mitad. `[/speed]` vuelve a la normal. |
| `[emit=nombre]` | Emite `dialogue_event("nombre")` cuando el tipeo llega a ese punto. |

```gdscript
resource.dialogues = [
	"Espera...[wait=0.8] ¿escuchaste eso?[emit=thunder]",
	"[speed=0.3]Muy... despacio...[/speed] ¡AHORA RÁPIDO!",
]

func _ready() -> void:
	$DialogueView.dialogue_event.connect(_on_dialogue_event)

func _on_dialogue_event(event_name: String) -> void:
	match event_name:
		"thunder":
			$Camera.shake()
			$Thunder.play()
```

`[emit]` sirve para lo que el juego deba hacer en esa palabra exacta: sacudir la
cámara, un sonido, cambiar el retrato. El nombre es texto libre, así que
`[emit=cara:enojada]` también funciona; sepáralo tú.

- Las etiquetas se mezclan con BBCode (`[b]Corre[/b][wait] ¡ya!`) y funcionan en
  texto traducido, así cada traductor mueve las pausas donde su idioma las pida.
- Saltar una línea la muestra completa de una vez y emite los eventos que aún
  no había alcanzado, en orden, para que el juego no se pierda ninguno. Volver
  con `back()` a una línea no emite sus eventos otra vez.
- Una etiqueta con un valor inválido (`[wait=x]`, `[speed=0]`, `[emit=]`) se
  quita del texto con un aviso. Para mostrar una etiqueta como texto, escribe
  `[lb]wait]`.

`DialogueView3D` también reenvía `dialogue_event`.

## Uso: alfabetos propios y fuentes mezcladas

Una línea puede mezclar fuentes: una parte con la fuente de tu juego y otra con
otra distinta, como un alfabeto inventado (runas, una escritura alienígena o
antigua, un idioma construido). Las fuentes también pueden dibujar sus glifos en
el Área de Uso Privado de Unicode (U+E000 en adelante), que es donde la mayoría
de fuentes de alfabetos propios los ponen. El tipeo, la voz,
`character_typed` y las etiquetas funcionan igual a través de los cambios de
fuente.

Solo con BBCode:

```gdscript
"El letrero dice: [font=res://fonts/runas.ttf]hola viajero[/font]"
```

### Tu propio marcado: `text_processor`

Para escribir `[runa]...[/runa]` en vez del BBCode completo, o para convertir el
texto (un transliterador de tu idioma a los glifos del alfabeto), define
`text_processor`. Es un `Callable` opcional que recibe cada línea después de la
traducción y antes de leer las etiquetas, y devuelve el texto a mostrar:

```gdscript
# [runa]hola[/runa] -> el mismo texto con la fuente de runas
$DialogueView.text_processor = func(line: String) -> String:
	return line.replace("[runa]", "[font=res://fonts/runas.ttf]").replace("[/runa]", "[/font]")
```

- Deja `[wait]`, `[speed]` y `[emit]` fuera de tus bloques si tu procesador
  reescribe el texto dentro de ellos.
- Si los glifos se ven pequeños junto a tu fuente principal, es la fuente la que
  los dibuja pequeños: escálalos en la propia fuente, o envuelve el bloque en
  `[font_size=30]...[/font_size]` desde el procesador.
- `DialogueView3D` también tiene `text_processor`.

## Uso: historial y volver atrás

Cada línea que muestra una vista se escribe en su `history`, un recurso
`DialogueHistory`. Asigna el mismo a varias vistas (caja de pantalla, globos 2D y
3D) y junta a todos los personajes en un solo registro:

```gdscript
var log := DialogueHistory.new()

func _ready() -> void:
	$DialogueView.history = log
	$Npc/DialogueView3D.history = log
```

Cada entrada es `{"text", "speaker", "speaker_name", "resource", "index"}`, con el texto tal como se mostró
(traducido, con BBCode). El addon registra; tu juego decide cómo se ve el
historial:

```gdscript
func open_backlog() -> void:
	for entry in log.get_entries():
		backlog_list.append_text(entry["text"] + "\n")
```

`max_entries` (por defecto 200, `0` = sin límite) descarta las más viejas,
`clear()` lo vacía y `entry_added` se emite con cada línea nueva. Una vista sin
historial asignado guarda el suyo propio.

`back()`, o una pulsación de la acción opcional `back_action`, vuelve a mostrar la
línea anterior de la secuencia en curso, ya completa. Al avanzar de nuevo esas
líneas no se registran dos veces.

## Uso: ocultar todos los diálogos

Asigna una acción a `hide_action` y, mientras el jugador la mantenga presionada,
todos los diálogos (caja de pantalla, globos 2D y 3D) se ocultan para que se vea
la escena detrás. No se pausan: las líneas siguen escribiéndose y `skip_action`
sigue avanzando. Al soltar el botón vuelven a verse.

Asigna `hide_action` a un botón cercano al de `skip_action`: el jugador lo
mantiene para mirar, lo suelta para leer y presiona continuar como siempre.

> Usa el ocultar con el modo de avance `MANUAL`. En `AUTO` y `HYBRID` el
> temporizador sigue avanzando mientras el diálogo está oculto, así que el
> jugador puede perderse líneas.

Desde código, `DialogueView.set_all_hidden(true)` los oculta todos hasta
`set_all_hidden(false)`, sin depender del botón, y `DialogueView.is_all_hidden()`
dice si están ocultos. Las vistas creadas mientras están ocultos arrancan
ocultas.

## Uso: tiempos y animación

Todo vive en el recurso:

```gdscript
resource.text_speed = 0.075       # segundos por carácter visible
resource.time_to_start = 0.25     # espera entre play() y la aparición de la caja
resource.hold_after_line = 0.75   # pausa antes de avanzar automáticamente
resource.open_time = 0.55
resource.open_transition = Tween.TRANS_ELASTIC
resource.close_time = 0.20
```

## Uso: tematizar

Asigna un `DialogueTheme` al `dialogue_theme` de la vista. Sin uno, se aplica un
estilo oscuro incorporado.

```gdscript
dialogue_view.dialogue_theme = preload("res://ui/mi_dialogue_theme.tres")
dialogue_view.apply_theme()
```

El tema cubre la caja (`background_color`, `border_color`, `border_width`,
`corner_radius`, `padding`), el texto (`font_color`, `font_size`, `font`), el personaje (`name_color`,
`name_font_size`, `portrait_size`) y
`position_margin`, la distancia a los bordes izquierdo, derecho e inferior de la
vista (layout `SCREEN`), y `bubble_max_width`, donde el texto de un globo empieza
a saltar de línea (layout `BUBBLE`, por defecto 320 px).

Para una caja con textura, define `background_texture` (se dibuja como 9-slice,
con `texture_patch_margin` píxeles de borde sin estirar). `background_color`
entonces tiñe la textura, y el borde y las esquinas se ignoran.

## Uso: tu propia caja

Cuando el tema no alcanza (retrato a la derecha, una pestaña flotante con el
nombre, un marco de varias piezas, partes animadas), haz tu propia escena para
la caja y asígnala a `box_scene`:

```gdscript
dialogue_view.box_scene = preload("res://ui/mi_caja_dialogo.tscn")
```

La raíz de la escena es la caja. Hazla un `Container` (`PanelContainer`,
`VBoxContainer`...) para que tome el tamaño de su contenido. Dentro, en
cualquier lugar y a cualquier profundidad, la vista busca estos nodos por nombre:

| Nodo | Tipo | |
|---|---|---|
| `DialogueText` | `RichTextLabel` | Obligatorio. Activa `fit_content`. |
| `SpeakerName` | `Label` | Opcional. Se oculta cuando la línea no tiene personaje. |
| `Portrait` | `TextureRect` | Opcional. Se oculta cuando el personaje no tiene retrato. |
| `PortraitFrame` | cualquier `Control` | Opcional. Se muestra y oculta con el retrato, para un marco alrededor. |

```
MiCajaDialogo (VBoxContainer)
├── NameTag (PanelContainer)
│   └── SpeakerName (Label)
└── Body (PanelContainer)
    └── Row (HBoxContainer)
        ├── DialogueText (RichTextLabel)
        └── PortraitFrame (PanelContainer)
            └── Portrait (TextureRect)
```

- La vista sigue haciendo todo lo demás: tipeo, voz, etiquetas, entrada,
  historial, animaciones de abrir y cerrar, ocultar. Funciona en los dos layouts
  y en `DialogueView3D` (también tiene `box_scene`).
- La escena conserva su propio estilo: `dialogue_theme` entonces solo ubica la
  caja (`position_margin` en `SCREEN`, `bubble_max_width` en `BUBBLE`). El
  `name_color` de un personaje sigue mandando sobre el color de la escena.
- `get_box()` devuelve la caja, para llegar a tus propios nodos, por ejemplo para
  cambiar un marco según el personaje en `line_changed`.
- Asigna `box_scene` antes de que la vista entre al árbol. Una escena sin
  `DialogueText` vuelve a la caja incluida, con un error.

## BBCode

El revelado entiende BBCode: la línea completa se acomoda primero y se revela con
`RichTextLabel.visible_characters`, así que una línea como
`Búscalo en el [i]ala este[/i].` se escribe sin filtrar el marcado, y las
palabras nunca saltan a la siguiente línea a mitad del tipeo.

`BBCodeParser` sigue disponible como utilidad (`visible_length()`, `prefix()`)
para tu propio código.
