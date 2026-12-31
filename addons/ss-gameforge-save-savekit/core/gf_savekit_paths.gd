extends RefCounted
## Follows nodes that were renamed or moved since a save was made.


## Applies the longest entry of renames that covers path. "" when it was removed.
static func new_path(path: String, renames: Dictionary) -> String:
	var best := ""
	for old: Variant in renames:
		var o := str(old)
		if (path == o or path.begins_with(o + "/")) and o.length() > best.length():
			best = o
	if best == "":
		return path
	var target: String = ""
	for old: Variant in renames:
		if str(old) == best:
			target = str(renames[old])
	return "" if target == "" else target + path.substr(best.length())
