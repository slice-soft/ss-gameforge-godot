# Save Cloud

`ss-gameforge-save-cloud` mantiene los slots de [Save](save.md) sincronizados con un servicio en la
nube, para que el jugador pueda continuar en otro dispositivo.

- **El juego no espera.** `save_slot()` funciona como siempre: escribe en el dispositivo, de una vez.
  La subida ocurre después, en segundo plano.
- **Funciona sin conexión.** Lo que no se pudo subir se sube cuando vuelve la conexión, o la próxima
  vez que se abre el juego.
- **Nunca elige un ganador.** Si dos dispositivos tienen progreso distinto, no se sobrescribe nada y
  decide el jugador.

> Todavía no hay conectores para servicios reales, solo uno de mentira para construir y probar tu
> juego. La API de los conectores aún puede cambiar con el primero real.

## Cómo encaja

```
tu juego → GFSave → el dispositivo, siempre primero
              ↓
         GFSaveCloud → conector → un servicio
```

`GFSaveCloud` decide qué subir y qué descargar. Un **conector** solo mueve bytes hacia un servicio, así
que cambiar de servicio no cambia tu juego.

Los dos dispositivos deben usar el mismo servicio y la misma cuenta: un conector no une cuentas de
tiendas distintas.

## Configuración

```gdscript
func _ready() -> void:
	var cloud := GFSaveCloud.ensure(get_tree().root)
	cloud.connector = GFSaveCloudMemoryConnector.new()  # una nube de mentira
	cloud.conflict_found.connect(_on_conflict)
	cloud.downloaded.connect(_on_downloaded)
	await cloud.sync()  # al iniciar el juego, después de iniciar sesión
```

Después de eso, los slots se suben solos unos segundos después de cada guardado.

## Cuando hay dos partidas distintas

```gdscript
func _on_conflict(slot: StringName, reason: GFSaveCloud.Reason) -> void:
	var c := GFSaveCloud.i.get_conflict(slot)
	# c.local y c.cloud son los meta de ambas partidas: timestamp, lugar, porcentaje...
	var keep: GFSaveCloud.Keep = await my_dialog.ask(c.local, c.cloud)
	GFSaveCloud.i.resolve(slot, keep)  # GFSaveCloud.Keep.LOCAL o CLOUD

func _on_downloaded(slot: StringName) -> void:
	if slot == GFSave.i.current_slot:
		GFSave.i.load_slot(slot)
```

La partida que no se elige se reemplaza. Mientras el jugador no responda, el slot sigue funcionando en
el dispositivo y no se sube.

| Motivo | Qué pasó |
|---|---|
| `BOTH_CHANGED` | Se jugó en dos dispositivos sin sincronizar entre medio. |
| `IN_USE` | La nube tiene progreso más nuevo, pero ese slot se está jugando ahora mismo. |
| `DELETED_IN_CLOUD` | Otro dispositivo lo borró. `Keep.CLOUD` lo borra aquí también. |
| `LOCAL_DAMAGED` | La partida de este dispositivo se dañó y se está usando su respaldo, más viejo. |
| `CLOUD_DAMAGED` | Lo que hay en la nube no se puede leer. `Keep.LOCAL` lo repara. |
| `OTHER_ACCOUNT` | La partida de este dispositivo es de otra cuenta. |

## Referencia

| Miembro | Qué hace |
|---|---|
| `connector` | El servicio. Null: no se sincroniza nada. |
| `sync()` | Compara todos los slots. Devuelve un `Status`; usa `await`. |
| `flush(timeout)` | Sube lo pendiente. Usa `await` antes de salir. |
| `has_pending()` | True mientras algo espera para subirse. |
| `get_conflicts()` / `get_conflict(slot)` / `resolve(slot, keep)` | Ver arriba. |
| `delete_slot(slot)` | Borra aquí y en la nube. Un slot borrado solo con `GFSave.delete_slot()` vuelve desde la nube. |
| `auto_sync`, `upload_delay`, `call_timeout`, `retry_delay`, `retry_max` | Cuándo trabaja por su cuenta. |
| `excluded_slots` | Slots que se quedan en este dispositivo. |

Señales: `sync_started`, `sync_finished(status)`, `uploaded(slot)`, `downloaded(slot)`,
`conflict_found(slot, reason)` y `failed(slot, status)`, para un slot que es muy grande (`TOO_BIG`), está
dañado (`DAMAGED`) o fue guardado por una versión más nueva del juego (`NEWER_VERSION`, un `save_version`
mayor).

### Al salir

Lo que no se alcanzó a subir al cerrar el juego espera al próximo inicio en ese dispositivo. Para darle una
oportunidad:

```gdscript
func quit_game() -> void:
	GFSave.i.save_slot(&"slot1")
	await GFSaveCloud.i.flush(3.0)
	get_tree().quit()
```

En teléfonos empieza a subir cuando la app pasa a segundo plano, pero el sistema puede detenerla antes.

## Escribir un conector

Extiende `GFSaveCloudConnector`. Todos los métodos menos los tres primeros pueden usar `await`:

| Método | Devuelve |
|---|---|
| `get_id()` | Un nombre fijo: `"my-server"`. |
| `get_account()` | Un id del jugador que nunca cambia, o `""` sin sesión iniciada. |
| `get_capabilities()` | `max_bytes` (0: sin límite) y `checks_revision`. |
| `list_slots()` | `{"status", "slots": {slot: revision}}` |
| `download(slot)` | `{"status", "bytes", "revision"}` |
| `upload(slot, bytes, expected_revision, meta)` | `{"status", "revision"}`, o `CHANGED` si el slot está en otra revisión. |
| `remove(slot, expected_revision)` | `{"status"}` |

Una **revisión** es cualquier texto que cambia en cada subida. Si el servicio puede compararla y escribir en
un solo paso, pon `checks_revision` en true: eso es lo que hace seguro que dos dispositivos suban a la vez. Si
no, la revisión se consulta justo antes de cada subida y queda un riesgo breve.

Devuelve `OFFLINE` cuando no se pueda llegar al servicio, para que se intente de nuevo.

Lo que se sube lleva un checksum, y leerlo nunca crea Objects. El addon no lo cifra, y un jugador puede
editar sus propias partidas.
