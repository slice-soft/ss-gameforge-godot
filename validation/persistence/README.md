# Persistence validation

A small game that uses `ss-gameforge-save` and `ss-gameforge-settings`, exported and run on
each platform to check that a player's data survives (#145).

| File | What it does |
|---|---|
| `project/` | The game. Each phase runs in its own process and writes PASS or FAIL lines. |
| `build.py` | Copies the addons of this checkout into the project and exports it. |
| `run.py` | Runs the export, kills it while it writes, and reports. |
| `run_web.py` | The same for the Web export, in a real browser. |
| `run_android.py` | The same for the Android export, on an emulator or a phone. |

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

For the Web, export with `--platforms web` and open it in Chromium, Firefox or WebKit (the engine
of Safari):

```bash
pip install playwright psutil && playwright install
python3 run_web.py /tmp/persistence/web --browser chromium
```

For Android, set `ANDROID_HOME` (with build-tools) and `JAVA_HOME`, export with
`--platforms android`, and turn on an emulator or connect a phone with USB debugging:

```bash
python3 run_android.py /tmp/persistence/android/validation.apk
```

It also closes the game as a player does (home and back buttons) with changes pending, and installs
an update over it. The game is uninstalled at the end.

For iOS you need a Mac with Xcode, but no developer account. Godot's official template only runs
on Intel simulators. On Apple silicon, compile the engine for the simulator first, from the source
of the same version:

```bash
scons platform=ios arch=arm64 simulator=yes target=template_release vulkan=no metal=no
python3 build.py --godot /path/to/godot --out /tmp/persistence --platforms ios \
  --ios-library bin/libgodot.ios.template_release.arm64.simulator.a
python3 run.py /tmp/persistence/ios/validation.app --ios-simulator "iPhone 17"
```

It creates a new simulator and deletes it at the end. A game cannot close itself on iOS, so each
phase ends by opening another app and killing the game, which is what happens to a player.

`.github/workflows/persistence.yml` does this on Windows, Linux, macOS, the Web, an Android
emulator and an iOS simulator with Godot 4.5 and 4.7.2.

## The Web is different

Godot writes files in memory and copies them to the browser (IndexedDB) from the next frame on. So:

- A write that returned `OK` can still be lost if the tab closes right away. The report shows how
  often a save was kept, by the time between saving and the kill. That is a measurement of one
  machine, not a promise, so it never fails the run.
- What is still waiting to be saved when the game quits or the tab closes is lost. Godot copies the
  files before the nodes leave the tree. This is reported too, not failed.
- What must always hold, and does fail the run: every stored file is whole, and never older than one
  already seen in the browser.

## What it does not prove

- **Power loss.** Killing the process leaves the data the system already accepted. A power cut
  can lose it, because Godot does not expose a way to force it to disk.
- **Every disk.** It uses the disk of each machine, not network or synced folders.
- **Real phones.** An emulator runs the real Android system on a computer's disk. It does not show
  what a manufacturer changes: battery savers that kill games, slow or full storage. The iOS
  simulator is further from a phone: the game runs as a process of the Mac, on its disk.
- **Safari itself.** WebKit is its engine, not the application. Private windows and the
  browser deleting old data are not tested.
