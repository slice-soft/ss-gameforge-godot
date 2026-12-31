# Persistence validation

A small game that uses `ss-gameforge-save` and `ss-gameforge-settings`, exported and run on
each platform to check that a player's data survives (#145).

| File | What it does |
|---|---|
| `project/` | The game. Each phase runs in its own process and writes PASS or FAIL lines. |
| `build.py` | Copies the addons of this checkout into the project and exports it. |
| `run.py` | Runs the export, kills it while it writes, and reports. |

## What it checks

- **First run and restart:** no files, defaults, saving, and what was pending when the game quit.
- **Damaged files:** garbage, truncated, empty, missing and one changed bit; backup recovery.
- **Versions:** migration from an older version, and files from a newer one.
- **Replacing a file:** over an existing one, while something else has it open, and when the write fails.
- **Killed while writing:** the game is killed at random moments. Afterwards every file must be
  whole, and at least as new as the last write that finished.
- **Interrupted at each step:** a kill rarely lands inside a single write, so the files each step
  can leave behind are also created on purpose and loaded.

## Run it

```bash
python3 build.py --godot /path/to/godot --out /tmp/persistence --platforms linux
python3 run.py /tmp/persistence/linux/validation.x86_64
```

On macOS, unzip `validation.zip` and pass the executable inside `Contents/MacOS`. The game uses
its own user folder, `gameforge_persistence_validation`, and clears its files on the first phase.

`.github/workflows/persistence.yml` does this on Windows, Linux and macOS with Godot 4.5 and 4.7.2.

## What it does not prove

- **Power loss.** Killing the process leaves the data the system already accepted. A power cut
  can lose it, because Godot does not expose a way to force it to disk.
- **Every disk.** It uses the disk of each machine, not network or synced folders.
- **Web, Android and iOS.** Not covered yet.
