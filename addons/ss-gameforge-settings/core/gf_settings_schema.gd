## A game's settings layout: the definitions, their schema version and the
## appliers that push values into the engine. Edit it in the inspector.
class_name GFSettingsSchema
extends Resource

## Bump it when a key is renamed or its meaning changes, and add a migration.
@export var schema_version: int = 1
## The settings of the game.
@export var settings: Array[GFSettingDef] = []
## Appliers run for every changed value.
@export var appliers: Array[GFSettingsApplier] = []
