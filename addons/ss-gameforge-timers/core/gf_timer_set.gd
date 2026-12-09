## The time windows of one entity (hero, enemy, level...), saved as a .tres.
## Designers tune durations here; code only refers to the ids.
class_name GFTimerSet
extends Resource

@export var timers: Array[GFTimerDef] = []


## Returns the definition for `id`, or null.
func find(id: StringName) -> GFTimerDef:
	for def in timers:
		if def != null and def.id == id:
			return def
	return null


## Ids defined more than once, and empty ids (as &""). Empty when the set is valid.
func problems() -> Array[StringName]:
	var seen := {}
	var out: Array[StringName] = []
	for def in timers:
		if def == null:
			continue
		if def.id == &"" or seen.has(def.id):
			if not out.has(def.id):
				out.append(def.id)
		seen[def.id] = true
	return out
