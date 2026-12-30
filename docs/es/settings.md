# Settings

`GFSettings` guarda los ajustes de usuario de tu juego: volumen, modo de ventana,
idioma y cualquier otro que declares. Los valores se validan, se guardan de forma
segura en `user://`, se migran cuando cambia la estructura de tus ajustes y se
recuperan si el archivo se daña. Los appliers opcionales llevan los valores a los
servidores de audio, pantalla y traducción de Godot.

El addon no incluye UI: construye tu menú de opciones con tus propios controles y
conéctalos a `GFSettings`.

> Requiere `ss-gameforge-singleton`: `GFSettings` extiende `SingletonNode`.
> Con addonkit se instala automáticamente.

## Cuándo usarlo

- Tu juego tiene un menú de opciones y lo que se elige debe sobrevivir a un reinicio.
- Cambias el nombre o el significado de un ajuste entre versiones y los jugadores no
  deben perder sus valores.
- Un cambio arriesgado (pantalla completa, resolución) necesita un "¿Mantener estos
  ajustes? 10s".

Los bindings de entrada no son ajustes aquí: el remapeo y los perfiles de entrada son
de [Wired](wired.md). Ver [Integración con Wired](#integración-con-wired).

## API principal

| Miembro | Qué hace |
|---|---|
| `GFSettings.i` | La instancia activa. |
| `GFSettings.ensure(root)` | Devuelve la instancia y la crea bajo `root` si no existe. |
| `schema: GFSettingsSchema` | Estructura de ajustes y appliers (un `.tres`). |
| `path` | Archivo de ajustes. Por defecto `user://settings.cfg`. |
| `autosave_delay` | Segundos tras el último cambio antes de guardar. Por defecto `0.5`; `0` guarda al instante. |
| `load_on_ready` | Cargar cuando el nodo está listo. Por defecto `true`. |
| `get_value(key)` / `set_value(key, value) -> bool` | Leer y cambiar un valor. |
| `reset(key)` / `reset_all()` | Volver al valor por defecto. |
| `register(def) -> bool` | Añade un ajuste en runtime. |
| `add_migration(from_version, fn)` | Convierte archivos de una versión anterior del schema. |
| `begin_preview(timeout_sec = 0)` / `confirm_preview()` / `revert_preview()` | Probar valores antes de quedárselos. |
| `preview_keys() -> Array[StringName]` | Claves que cubre el preview en curso. |
| `preview_time_left() -> float` | Segundos que faltan para revertir solo. |
| `load_settings() -> LoadStatus` / `save_now() -> Error` | Cargar y guardar a mano. |
| `add_applier(applier)` / `apply_all()` | Control de appliers. |
| `last_load_status` | Cómo se leyó el archivo la última vez. |

Señales: `changed(key, value)`, `loaded(status)`, `saved(error)`, `preview_expired`,
`confirm_requested(keys, time_left)`.

## Declarar ajustes

Crea un recurso `GFSettingsSchema` (**Nuevo recurso → GFSettingsSchema**) y añade un
`GFSettingDef` por ajuste:

| Campo | Significado |
|---|---|
| `key` | `seccion/nombre`, p. ej. `audio/master`. Lo que va antes de la primera `/` es la sección del archivo; el resto es el nombre y puede tener más `/`. |
| `type` | `bool`, `int`, `float`, `String`, `StringName`, `Vector2`, `Vector2i`, `Vector3`, `Vector3i` o `Color`. Nunca se aceptan objetos. |
| `default_value` | Valor cuando no hay nada válido guardado. Debe coincidir con `type`. |
| `min_value` / `max_value` | Rango para `int` y `float`. |
| `options` | Valores permitidos. Vacío significa cualquier valor del tipo correcto. |
| `platforms` | Tags de `OS.has_feature()`, p. ej. `mobile`. Vacío significa todas las plataformas. |
| `confirm_timeout` | Segundos que tiene el jugador para mantener un cambio. Mayor que `0` el ajuste pide confirmación (ver [Ajustes con confirmación](#ajustes-con-confirmación)). Por defecto `0`. |

Añade un nodo `GFSettings` a tu escena principal (o a una escena autoload) y asígnale el
schema. O créalo por código antes de que termine el primer frame:

```gdscript
func _enter_tree() -> void:
	var settings := GFSettings.ensure(get_tree().root)
	settings.schema = preload("res://settings/settings_schema.tres")
```

### Ajustes creados en runtime

Para ajustes que solo conoces en runtime, como uno por cada monitor detectado, usa
`register()`. Si el archivo ya tiene un valor para esa clave, se usa ese:

```gdscript
var def := GFSettingDef.make(&"display/monitor_%d_scale" % idx, TYPE_FLOAT, 1.0)
def.min_value = 0.5
def.max_value = 2.0
GFSettings.i.register(def)
```

Los valores guardados cuya clave no está registrada (todavía) se conservan en el
archivo; nunca se pierden.

## Leer y cambiar valores

```gdscript
var volume: float = GFSettings.i.get_value(&"audio/master")
GFSettings.i.set_value(&"audio/master", slider.value)
```

`set_value` valida primero:

- Los ajustes `int` y `float` aceptan valores `int`, `float` y `bool`, y luego se ajustan
  al rango. Los ajustes `bool` solo aceptan `bool`.
  `String` y `StringName` son intercambiables.
- Un valor que no se puede convertir, o que no está en `options`, se **ignora**: el
  valor actual se queda y se imprime un warning.
- Devuelve `true` cuando el valor guardado es igual al que pasaste, y `false` cuando se
  convirtió, se ajustó al rango, se ignoró o la clave no existe.

Cada cambio real ejecuta los appliers, emite `changed` y guarda tras `autosave_delay`.

## Preview y revert

Para cambios que pueden dejar al jugador con la pantalla rota:

```gdscript
func _on_apply_display_pressed() -> void:
	GFSettings.i.begin_preview(10.0)
	GFSettings.i.set_value(&"video/window_mode", mode_option.get_selected_id())
	GFSettings.i.set_value(&"video/window_size", sizes[size_option.selected])
	confirm_dialog.popup_centered()

func _process(_delta: float) -> void:
	if GFSettings.i.is_previewing():
		confirm_dialog.dialog_text = "¿Mantener estos ajustes? %d" % ceili(GFSettings.i.preview_time_left())

func _on_confirm_dialog_confirmed() -> void:
	GFSettings.i.confirm_preview()   # se queda y se guarda

func _on_confirm_dialog_canceled() -> void:
	GFSettings.i.revert_preview()    # se restaura, no se guarda nada
```

Con timeout, el nodo revierte solo y emite `preview_expired`. Los valores en preview
**nunca se escriben a disco**: si el juego se cierra o crashea durante un preview, el
archivo conserva los valores de antes. La cuenta atrás corre también con el juego en pausa.

`begin_preview()` cubre **todos** los ajustes: lo que cambie durante la cuenta atrás se
revierte con él. Cargar el archivo (`load_settings()`) cierra un preview en curso.

### Ajustes con confirmación

Marca solo los ajustes que lo necesitan y el resto del menú sigue funcionando normal.
Pon `confirm_timeout` en su definición:

```gdscript
var mode := GFSettingDef.make(&"video/window_mode", TYPE_INT, DisplayServer.WINDOW_MODE_WINDOWED)
mode.confirm_timeout = 10.0
```

Un cambio real con `GFSettings.set_value()` inicia un preview **solo de esa clave**, con
esa cuenta atrás, y emite `confirm_requested(keys, time_left)`. Cambiar otro ajuste con
confirmación durante la cuenta atrás lo suma al mismo preview. Los demás ajustes se
aplican y se guardan como siempre, y nunca se revierten.

```gdscript
func _ready() -> void:
	GFSettings.i.confirm_requested.connect(func(_keys, _t): confirm_dialog.popup_centered())
	GFSettings.i.preview_expired.connect(confirm_dialog.hide)
```

El diálogo llama a `confirm_preview()` o `revert_preview()`, como arriba. Poner el mismo
valor o uno inválido no inicia un preview. `reset()`, `reset_all()` y
`GFSettingsStore.set_value()` nunca piden confirmación.

## Migraciones

Cuando renombras una clave o cambias su significado, sube `schema_version` en el schema
y añade una migración desde la versión anterior. Una migración edita el `ConfigFile` en bruto:

```gdscript
# La versión 1 guardaba sound/volume como 0..100. La versión 2 usa audio/master 0..1.
settings.add_migration(1, func(cf: ConfigFile) -> void:
	cf.set_value("audio", "master", cf.get_value("sound", "volume", 100) / 100.0)
	cf.erase_section("sound"))
```

Las migraciones deben añadirse antes de cargar el archivo. Añádelas antes de que el nodo
entre al árbol, o desactiva `load_on_ready` y carga tú:

```gdscript
settings.load_on_ready = false
settings.add_migration(1, _migrate_v1)
settings.load_settings()
```

Un archivo sin versión cuenta como versión 0.

## Seguridad del archivo

- Se guarda primero en `settings.cfg.tmp`; el archivo anterior se conserva como
  `settings.cfg.bak`; después el temporal reemplaza al real. Un crash a mitad de guardado
  nunca deja un archivo escrito a medias.
- Un archivo que no se puede leer, o que está vacío, se mueve a `settings.cfg.corrupt` y
  se carga el backup. Un archivo se usa entero o no se usa.
- Los cambios pendientes se guardan al cerrar la ventana y, en móvil, cuando la app pasa
  a segundo plano o se pulsa el botón atrás.
- Los valores de tipo incorrecto o fuera de `options` vuelven a su valor por defecto.
- Un archivo de una versión **más nueva** de tu juego (el jugador volvió a una build
  anterior) se lee en lo posible: las claves conocidas se cargan y las desconocidas se
  conservan. Antes del primer guardado, el original se copia a `settings.cfg.v<N>`, así
  los datos nuevos quedan a salvo.

`last_load_status` y la señal `loaded` dicen qué pasó:

| `GFSettingsFile.LoadStatus` | Significado |
|---|---|
| `LOADED` | Se leyó el archivo. |
| `NO_FILE` | Primera ejecución: valores por defecto. |
| `RESTORED_FROM_BACKUP` | El archivo faltaba o estaba dañado; se usó el backup. |
| `CORRUPT_USING_DEFAULTS` | El archivo estaba dañado y no había backup: valores por defecto. |
| `NEWER_VERSION` | El archivo venía de una versión más nueva del schema, o faltaba una migración. En ambos casos se lee en lo posible y se copia a `.v<N>` antes del primer guardado. |

> En la Web, Godot copia los archivos al almacenamiento del navegador un momento después de
> cada escritura. Un cambio hecho justo antes de cerrar la pestaña, o que seguía pendiente
> al salir del juego, se pierde. Llama a `save_now()` cuando el jugador salga del menú de
> opciones.

> Nota de plataformas: reemplazar el archivo con rename está verificado en macOS y en la
> Web (Chromium y WebKit), en el emulador de Android y en el simulador de iOS. Windows,
> Linux y los teléfonos reales todavía no; si el rename falla, el archivo anterior se borra
> y se reintenta solo cuando la copia de backup salió bien.

## Appliers

Los appliers llevan los valores al motor. Añádelos a la lista `appliers` del schema o con
`add_applier()`. Se ejecutan una vez por ajuste tras cargar, y en cada cambio.

| Applier | Ajuste | Tipo |
|---|---|---|
| `GFAudioApplier` | uno por bus, mapeado en `buses` (`{&"audio/master": "Master"}`) | `float` 0..1, volumen lineal |
| `GFDisplayApplier` | `window_mode_key` | `int`, `DisplayServer.WindowMode` |
| `GFDisplayApplier` | `vsync_key` | `int`, `DisplayServer.VSyncMode` |
| `GFDisplayApplier` | `window_size_key` | `Vector2i` |
| `GFDisplayApplier` | `scale_3d_key` | `float`, 0.25..2.0 |
| `GFLocaleApplier` | `key` (por defecto `i18n/locale`) | `String` con el código de idioma |

Declara los ajustes con estos tipos. `GFDisplayApplier` no hace nada en ejecuciones
headless y omite el modo y el tamaño de ventana en Web y móvil. Deja una clave vacía para
no manejarla.

### Tu propio applier

```gdscript
class_name DifficultyApplier
extends GFSettingsApplier

func handles(key: StringName) -> bool:
	return key == &"game/difficulty"

func apply(_key: StringName, value: Variant) -> void:
	GameRules.difficulty = value
```

## Integración con Wired

Los bindings se quedan en los archivos propios de Wired. Settings puede recordar qué
perfil de Wired está activo, con un applier propio:

```gdscript
class_name InputProfileApplier
extends GFSettingsApplier

func handles(key: StringName) -> bool:
	return key == &"input/profile"

func apply(_key: StringName, value: Variant) -> void:
	if GWProfileManager.profile_exists(value):
		GWProfileManager.load_profile(GWInputManager.i, value)
```

## Integración con Event Bus

Reenvía los cambios al bus de tu juego para que otros sistemas no dependan de `GFSettings`:

```gdscript
GFSettings.i.changed.connect(func(key, value): GameEvents.i.setting_changed.emit(key, value))
```
