# SaveKit adapter validation

Runs `ss-gameforge-save-savekit` against the real SaveKit, at the version its `plugin.cfg` pins,
in a new project (#144).

```bash
GODOT=/path/to/godot validation/savekit/run.sh
```

It checks what a player can lose: renamed parents, objects added by an update, two levels loaded at
once, levels that unload, damaged files. One check loads SaveKit without the adapter and expects it to
free live nodes. If that one fails, SaveKit fixed the problem and the adapter can be simplified.

To move to a newer SaveKit, change `SAVEKIT_TAG` and `SAVEKIT_COMMIT` in `run.sh` and the range in
`plugin.cfg`, and run it again.
