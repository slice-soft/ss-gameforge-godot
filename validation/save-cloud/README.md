# Save Cloud validation

Runs `ss-gameforge-save-cloud` in a new project, with two pretend devices that share a pretend
cloud (#200).

```bash
GODOT=/path/to/godot validation/save-cloud/run.sh
```

It checks what a player can lose: progress on two devices, saving or deleting in the middle of a
transfer, changing accounts, lost connections and answers, damaged saves, and closing the game
halfway. It needs no network and no account.
